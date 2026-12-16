import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import Synchronization

/// The library's songs as works (`SongWorks`): which copy of a song that several releases carry stands for it on
/// artist pages, in the Songs list and in stations. Rebuilt off the main thread a moment after each library change and
/// keyed by a track's stored path, the key a choice is kept under; until the first build lands every list passes
/// through unchanged. Mirrors `SongVersions` in `linux/library/src/song_work.rs`; album pages keep the copy on the
/// release that was opened.
nonisolated final class SongVersions: Sendable {

    static let shared = SongVersions()
    static let didChange = Notification.Name("SongVersionsDidChange")

    struct Index: Sendable {
        let works: SongWorks
        let ids: [URL: String]
        let tracks: [String: Track]
    }

    private let current = Mutex<Index?>(nil)
    private let generation = Mutex(0)

    private struct BuildProgress: Sendable {
        var completed = 0
        var waiters: [(ticket: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let buildProgress = Mutex(BuildProgress())

    private init() {
        NotificationCenter.default.addObserver(forName: Library.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SongVersions.shared.refresh(after: .milliseconds(400)) }
        }
    }

    /// Starts the first build; called once the library has loaded at launch.
    @MainActor
    func start() {
        refresh(after: .zero)
    }

    /// Waits until the index matches the library as it was when this call was made,
    /// so a list prepared for the first visit never works with an earlier build.
    func waitUntilBuilt() async {
        let target = generation.withLock { $0 }
        let alreadyDone = buildProgress.withLock { $0.completed >= target }
        guard !alreadyDone else { return }
        await withCheckedContinuation { continuation in
            let done = buildProgress.withLock { progress -> Bool in
                guard progress.completed < target else { return true }
                progress.waiters.append((target, continuation))
                return false
            }
            if done { continuation.resume() }
        }
    }

    private func finishBuild(_ ticket: Int) {
        let ready = buildProgress.withLock { progress -> [CheckedContinuation<Void, Never>] in
            progress.completed = max(progress.completed, ticket)
            var waiting: [CheckedContinuation<Void, Never>] = []
            progress.waiters.removeAll { entry in
                guard entry.ticket <= progress.completed else { return false }
                waiting.append(entry.continuation)
                return true
            }
            return waiting
        }
        for continuation in ready { continuation.resume() }
    }

    var works: SongWorks { current.withLock { $0?.works } ?? .empty }

    /// The work `track` belongs to, when the index holds it.
    func work(for track: Track) -> SongWorks.Work? {
        guard let index = current.withLock({ $0 }), let id = index.ids[track.fileURL] else { return nil }
        return index.works.work(forID: id)
    }

    /// The copies of `track`'s work as library tracks, best first; empty when the index does not hold it.
    func copies(of track: Track) -> [(track: Track, version: SongWorks.Version)] {
        guard let index = current.withLock({ $0 }), let id = index.ids[track.fileURL],
              let work = index.works.work(forID: id) else { return [] }
        return work.versions.compactMap { version in index.tracks[version.copy.id].map { ($0, version) } }
    }

    /// `tracks` with every copy of a work but one left out, in their order: a copy in `preferring` stays, then the
    /// preferred copy, then the best one present. Tracks the index does not hold are kept.
    func onePerWork(_ tracks: [Track], preferring: [Track] = []) -> [Track] {
        guard let index = current.withLock({ $0 }) else { return tracks }
        let ids = tracks.map { index.ids[$0.fileURL] ?? $0.fileURL.absoluteString }
        let keeping = Set(preferring.compactMap { index.ids[$0.fileURL] })
        let hidden = index.works.hiddenIDs(in: ids, keeping: keeping)
        guard !hidden.isEmpty else { return tracks }
        return zip(tracks, ids).compactMap { hidden.contains($1) ? nil : $0 }
    }

    /// `onePerWork(_:)` with, for each copy that stayed, the copies of its song that were left out, so a list can still
    /// offer them on a long press.
    func onePerWorkWithCopies(_ tracks: [Track]) -> (tracks: [Track], copies: [URL: [Track]]) {
        let kept = onePerWork(tracks)
        guard kept.count < tracks.count, let index = current.withLock({ $0 }) else { return (kept, [:]) }
        let keptURLs = Set(kept.map(\.fileURL))
        var keeperOfWork: [String: URL] = [:]
        for track in kept {
            if let id = index.ids[track.fileURL], let work = index.works.work(forID: id) { keeperOfWork[work.key] = track.fileURL }
        }
        var copies: [URL: [Track]] = [:]
        for track in tracks where !keptURLs.contains(track.fileURL) {
            guard let id = index.ids[track.fileURL], let work = index.works.work(forID: id),
                  let keeper = keeperOfWork[work.key] else { continue }
            copies[keeper, default: []].append(track)
        }
        return (kept, copies)
    }

    /// Chart names (Last.fm's popular tracks) matched to the copy of each song that should play, from `owned`.
    func resolve(names: [String], owned: [Track]) -> [String: Track] {
        guard let index = current.withLock({ $0 }) else { return [:] }
        var byID: [String: Track] = [:]
        var ids: [String] = []
        for track in owned {
            guard let id = index.ids[track.fileURL] else { continue }
            byID[id] = track
            ids.append(id)
        }
        var resolved: [String: Track] = [:]
        for name in names {
            guard let id = index.works.resolve(names: [name], owned: ids).first, let track = byID[id] else { continue }
            resolved[name] = track
        }
        return resolved
    }

    /// Makes `track` the copy that stands for `work`, or returns the work to the automatic pick when `track` is nil.
    @MainActor
    func choose(_ track: Track?, for work: SongWorks.Work) {
        let fileURL = track.map { LibraryPaths.relativePath(of: $0.fileURL) }
        do {
            try DatabaseManager.shared.setPreferredSongVersion(workKey: work.key, fileURL: fileURL)
        } catch {
            MidgarLog.error("Preferred version not saved for \(work.title): \(error.localizedDescription)", category: .content)
            return
        }
        refresh(after: .zero)
    }

    /// Builds a new index from the library as it is now, after `delay` so a scan's burst of updates builds once.
    @MainActor
    private func refresh(after delay: Duration) {
        let ticket = generation.withLock { value in
            value += 1
            return value
        }
        Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard generation.withLock({ $0 }) == ticket else { return }
            let albums = Library.shared.albums
            let loved = albums.flatMap(\.tracks).filter { LovedTracksService.shared.isLoved(track: $0) }.map(\.fileURL)
            let index = await Task.detached(priority: .utility) { Self.build(albums: albums, loved: Set(loved)) }.value
            guard generation.withLock({ $0 }) == ticket else { return }
            current.withLock { $0 = index }
            finishBuild(ticket)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    private static func build(albums: [Album], loved: Set<URL>) -> Index {
        let overrides = (try? DatabaseManager.shared.preferredSongVersions()) ?? [:]
        var copies: [SongWorks.Copy] = []
        var ids: [URL: String] = [:]
        var tracks: [String: Track] = [:]
        for album in albums {
            for track in album.tracks where ids[track.fileURL] == nil {
                let id = LibraryPaths.relativePath(of: track.fileURL)
                ids[track.fileURL] = id
                tracks[id] = track
                copies.append(copy(of: track, id: id, year: album.year, loved: loved.contains(track.fileURL)))
            }
        }
        return Index(works: SongWorks(copies: copies, overrides: overrides), ids: ids, tracks: tracks)
    }

    /// The facts the ranking reads, with the track's own release title so a bonus disc folded into its album is
    /// still judged as the bonus disc it is.
    private static func copy(of track: Track, id: String, year: String?, loved: Bool) -> SongWorks.Copy {
        SongWorks.Copy(
            id: id,
            title: track.title,
            artist: track.artist,
            album: track.albumTitle,
            year: year,
            path: id,
            duration: track.duration,
            codec: track.codec,
            bitDepth: track.bitDepth,
            sampleRate: track.sampleRate,
            loved: loved,
            playCount: track.playCount
        )
    }
}
