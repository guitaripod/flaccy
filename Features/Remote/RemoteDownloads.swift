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
        /// Every song that is not here yet is on its way.
        case stopDownloading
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
    private nonisolated static func freeBytes() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        #if os(tvOS)
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(values?.volumeAvailableCapacity ?? 0)
        #else
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int64(values?.volumeAvailableCapacityForImportantUsage ?? 0)
        #endif
    }

    /// What downloading these songs in the person's quality is expected to take.
    nonisolated static func expectedBytes(of paths: [String]) -> Int64 {
        (try? DatabaseManager.shared.expectedDownloadBytes(of: paths, quality: RemoteStreamCache.downloadQuality)) ?? 0
    }

    /// Nil when these downloads fit the device beside the ones already here and on their way; the sentence to show
    /// when they do not.
    private nonisolated static func refusal(adding paths: [String], queued: [String]) -> String? {
        let verdict = RemoteDownloadBudget.verdict(
            adding: expectedBytes(of: Array(Set(paths + queued))), downloaded: usage().bytes, free: freeBytes())
        guard verdict != .fits else { return nil }
        return RemoteCopy.downloadsRefused(verdict)
    }

    /// Nil when none of the paths is a song on a server, so the menu leaves the entry out.
    static func menuState(for paths: [String]) -> MenuState? {
        let remote = paths.filter(RemoteTrackPath.isRemote)
        guard !remote.isEmpty else { return nil }
        let missing = RemoteAvailability.shared.notDownloaded(of: remote)
        if missing.isEmpty { return .removeDownload }
        return missing.allSatisfy(RemoteDownloadQueue.shared.contains) ? .stopDownloading : .download
    }

    static func menuState(for tracks: [Track]) -> MenuState? {
        menuState(for: tracks.compactMap { $0.remoteSong?.path })
    }

    /// Queues every song of `paths` that lives on a server and is not here yet. Returns nil when they are on their
    /// way, or the sentence to show when the device cannot hold them.
    static func request(paths: [String]) async -> String? {
        let queue = RemoteDownloadQueue.shared
        let wanted = RemoteAvailability.shared.notDownloaded(of: paths.filter(RemoteTrackPath.isRemote))
        guard !wanted.isEmpty else { return nil }
        let queued = queue.ledger.paths
        let refusal = await Task.detached(priority: .userInitiated) { refusal(adding: wanted, queued: queued) }.value
        if refusal == nil { queue.add(wanted) }
        return refusal
    }

    /// Carries on with the downloads that were still to come when the app last closed: the ones written down, and
    /// songs that are marked downloaded without being whole.
    static func restore() async {
        let paths = await Task.detached(priority: .utility) { () -> [String] in
            let database = DatabaseManager.shared
            let queued = (try? database.fetchQueuedDownloads()) ?? []
            let marked = (try? database.fetchPinnedRemotePaths()) ?? []
            return RemoteAvailability.shared.notDownloaded(of: queued + marked)
        }.value
        RemoteDownloadQueue.shared.restore(paths)
    }

    /// Downloads every remote song of `paths` and waits for the end, reporting how many are done. The exercises use
    /// it; the screens ask through `request(paths:)` and follow the queue.
    static func download(paths: [String], progress: @escaping @MainActor (_ done: Int, _ total: Int) -> Void) async -> Outcome {
        let songs = paths.filter(RemoteTrackPath.isRemote)
        var outcome = Outcome(total: songs.count)
        guard !songs.isEmpty else { return outcome }
        progress(0, songs.count)
        if let refusal = await request(paths: songs) {
            outcome.failureReason = refusal
            return outcome
        }
        let queue = RemoteDownloadQueue.shared
        var reported = 0
        while true {
            let left = songs.count(where: queue.contains)
            if songs.count - left > reported {
                reported = songs.count - left
                progress(reported, songs.count)
            }
            if case .stuck(let reason) = queue.standing { outcome.failureReason = reason }
            if left == 0 || outcome.failureReason != nil { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        outcome.downloaded = RemoteAvailability.shared.downloadedCount(of: songs)
        if outcome.downloaded < outcome.total {
            outcome.failureReason = outcome.failureReason ?? queue.lastOutcome?.reason
                ?? String(localized: "The download was interrupted. Try again.")
        }
        return outcome
    }

    /// Lets go of the downloads of `paths`, those still on their way included: the files stay as cache until the space is needed.
    static func remove(paths: [String]) async -> Int {
        RemoteDownloadQueue.shared.stop(paths)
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
        RemoteDownloadQueue.shared.stop(RemoteDownloadQueue.shared.ledger.paths)
        let before = usage()
        let paths = (try? DatabaseManager.shared.fetchPinnedRemotePaths()) ?? []
        _ = await remove(paths: paths)
        await RemoteStreamCache.shared.clearCache()
        let after = usage()
        return (max(0, before.songs - after.songs), max(0, before.bytes - after.bytes))
    }
}
