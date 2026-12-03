import FlaccyCore
import Foundation

/// Keeps remote songs on this device on request: the Download and Remove Download entries of
/// every song, album and playlist menu go through here. A download is a pin the person asked
/// for, which lands the whole file outside the cache limit.
@MainActor
enum RemoteDownloads {

    /// What a menu's download entry should offer for some songs.
    enum MenuState: Equatable {
        case download
        case removeDownload
    }

    struct Outcome: Equatable {
        var total = 0
        var downloaded = 0
        var failureReason: String?
    }

    /// What this device holds of downloads: how many songs, and how many bytes. Downloads are
    /// outside the cache's limit, so these are the numbers the person is actually promising.
    struct Usage: Equatable {
        var songs = 0
        var bytes: Int64 = 0
    }

    nonisolated static func usage() -> Usage {
        var usage = Usage()
        let root = RemoteCacheLayout.pinnedRoot()
        guard
            let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return usage }
        for case let url as URL in walker {
            guard url.pathExtension != "json",
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                values.isRegularFile == true
            else { continue }
            usage.songs += 1
            usage.bytes += Int64(values.fileSize ?? 0)
        }
        return usage
    }

    /// The device's free space, in the number macOS gives for work that has to fit rather than for
    /// a report: purgeable space is counted as available, because it is.
    private static func freeBytes() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int64(values?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    /// What the songs being asked for are expected to take, from the catalogue's own sizes.
    private static func expectedBytes(of songs: [RemoteTrackPath]) -> Int64 {
        songs.reduce(Int64(0)) { total, song in
            total + max(0, RemoteSongDirectory.shared.source(for: song)?.size ?? 0)
        }
    }

    /// Nil when these downloads fit the device; the sentence to show when they do not.
    private static func refusal(for songs: [RemoteTrackPath]) -> String? {
        let verdict = RemoteDownloadBudget.verdict(
            adding: expectedBytes(of: songs), downloaded: usage().bytes, free: freeBytes())
        guard verdict != .fits else { return nil }
        return RemoteCopy.downloadsRefused(verdict)
    }

    private static let parallelism = 3

    /// Nil when none of the paths is a song on a server, so the menu leaves the entry out.
    static func menuState(for paths: [String]) -> MenuState? {
        let remote = paths.filter(RemoteTrackPath.isRemote)
        guard !remote.isEmpty else { return nil }
        return remote.allSatisfy { RemoteAvailability.shared.isPinned(path: $0) } ? .removeDownload : .download
    }

    static func menuState(for tracks: [Track]) -> MenuState? {
        menuState(for: tracks.compactMap { $0.remoteSong?.path })
    }

    /// Downloads every remote song of `paths` that is not downloaded yet, three at a time,
    /// reporting how many are done after each one.
    static func download(paths: [String], progress: @escaping @MainActor (_ done: Int, _ total: Int) -> Void) async -> Outcome {
        let songs = paths.compactMap { RemoteTrackPath(path: $0) }
        var outcome = Outcome(total: songs.count)
        guard !songs.isEmpty else { return outcome }
        if let refusal = refusal(for: songs) {
            outcome.failureReason = refusal
            return outcome
        }
        progress(0, songs.count)
        await withTaskGroup(of: String?.self) { group in
            var pending = songs.makeIterator()
            func addNext(_ group: inout TaskGroup<String?>) -> Bool {
                guard let song = pending.next() else { return false }
                group.addTask { await fetch(song) }
                return true
            }
            for _ in 0..<parallelism { _ = addNext(&group) }
            var finished = 0
            for await failure in group {
                finished += 1
                if let failure {
                    outcome.failureReason = outcome.failureReason ?? failure
                } else {
                    outcome.downloaded += 1
                }
                progress(finished, songs.count)
                _ = addNext(&group)
            }
        }
        RemoteLog.info("Downloaded \(outcome.downloaded) of \(outcome.total) songs")
        return outcome
    }

    /// Lets go of the downloads of `paths`: the files stay as cache until the space is needed.
    static func remove(paths: [String]) async -> Int {
        var removed = 0
        for path in paths {
            guard let song = RemoteTrackPath(path: path), RemoteAvailability.shared.isPinned(path: path) else { continue }
            do {
                try await RemoteStreamCache.shared.unpin(song, reason: .user)
                removed += 1
            } catch {
                RemoteLog.error("Could not remove the download of \(path): \(error.localizedDescription)")
            }
        }
        return removed
    }

    /// Takes every download back at once, and the space with it: unpinning only moves a file into
    /// the cache, so the cache is emptied afterwards or the gift would stay on the disk under
    /// another name.
    static func removeAll() async -> (songs: Int, bytes: Int64) {
        let before = usage()
        let paths = (try? DatabaseManager.shared.fetchPinnedRemotePaths()) ?? []
        _ = await remove(paths: paths)
        await RemoteStreamCache.shared.clearCache()
        let after = usage()
        return (max(0, before.songs - after.songs), max(0, before.bytes - after.bytes))
    }

    private nonisolated static func fetch(_ song: RemoteTrackPath) async -> String? {        do {
            try await RemoteStreamCache.shared.download(song, quality: RemoteStreamCache.downloadQuality)
            return nil
        } catch is CancellationError {
            return String(localized: "The download was interrupted. Try again.")
        } catch {
            let host = await RemoteServers.shared.displayHost(for: song.serverID)
            return RemoteFailure.from(error, host: host).errorDescription
        }
    }
}
