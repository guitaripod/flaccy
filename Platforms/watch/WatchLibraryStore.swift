import FlaccyCore
import MidgarCore
import Foundation
import Observation

@MainActor
@Observable
final class WatchLibraryStore {

    private(set) var albums: [MediaAlbum] = []
    private(set) var newestAlbum: MediaAlbum?
    private(set) var allTracks: [MediaItem] = []
    /// The phone's playlists and smart playlists, each with its songs that are on this watch.
    private(set) var playlists: [WatchPlaylist] = []
    /// Each album's genre tag as the phone has it, by album id.
    private(set) var genreTags: [String: String] = [:]
    private(set) var isLoading: Bool = false
    private(set) var loadProgress: LibraryLoadProgress = .idle
    private(set) var loadFraction: Double = 0

    @ObservationIgnored let documentsDirectory: URL
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(documentsDirectory: URL) {
        self.documentsDirectory = documentsDirectory
    }

    var isEmpty: Bool { allTracks.isEmpty }

    func load() async {
        await performLoad(generation: nextGeneration())
    }

    /// Debounced, serialized rescan: sync delivers files back-to-back, so an
    /// N-track album collapses to one or two scans instead of N, and only the
    /// newest scan ever publishes — an older, smaller result can never
    /// overwrite a newer one.
    func reload() {
        let gen = nextGeneration()
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.performLoad(generation: gen)
        }
    }

    private func nextGeneration() -> Int {
        generation += 1
        return generation
    }

    private func performLoad(generation gen: Int) async {
        isLoading = true

        #if targetEnvironment(simulator)
        await SampleContent.seedIfNeeded(in: documentsDirectory)
        #endif

        let tracker = LibraryLoadProgressTracker()
        let relay = LoadProgressRelay(tracker: tracker)
        let delivery = Task { @MainActor [weak self] in
            for await snapshot in relay.snapshots {
                self?.apply(snapshot, generation: gen)
            }
        }

        relay.publish(LibraryLoadProgress(phase: .openingLibrary))
        let items = await LibraryScanner.scan(directory: documentsDirectory) { progress in
            relay.publish(progress)
        }
        relay.close()
        await delivery.value

        guard gen == generation, !Task.isCancelled else { return }
        let catalog = WatchCatalogStore.shared.catalog
        let listing = await Self.listing(of: withSampleCovers(items), catalog: catalog)
        guard gen == generation, !Task.isCancelled else { return }
        allTracks = listing.tracks
        albums = listing.albums
        playlists = catalog.resolvedPlaylists(in: allTracks).map(WatchPlaylist.init)
        genreTags = Self.genreTags(of: albums, catalog: catalog)
        newestAlbum = await Self.newestReceivedAlbum(in: albums, directory: documentsDirectory)
        guard gen == generation, !Task.isCancelled else { return }
        isLoading = false
        loadFraction = tracker.displayFraction
        loadProgress = tracker.finish()
        MidgarLog.info("Watch library: \(albums.count) albums, \(items.count) tracks", category: .watch)
    }

    /// The songs by title and the albums they make, with the phone's details laid over them. Worked out off the main thread,
    /// where the first sort of a launch asks the locale for its whole alphabet.
    nonisolated private static func listing(
        of items: [MediaItem], catalog: WatchCatalog
    ) async -> (tracks: [MediaItem], albums: [MediaAlbum]) {
        await Task.detached(priority: .userInitiated) {
            let credited = LibraryScanner.resolvingCredits(catalog.applyingDetails(to: items))
            return (LibraryCollation.current.sorted(credited) { [$0.title] }, LibraryScanner.albums(from: credited))
        }.value
    }

    /// How recently an album must have arrived to be offered as New.
    nonisolated static let newWindow: TimeInterval = 14 * 86_400

    /// The album whose newest file landed last, if that was recent: what the
    /// "New" row on the On Watch page points at.
    nonisolated static func newestReceivedAlbum(in albums: [MediaAlbum], directory: URL) async -> MediaAlbum? {
        await Task.detached(priority: .utility) {
            var newest: (album: MediaAlbum, date: Date)?
            for album in albums {
                for item in album.items {
                    let url = directory.appendingPathComponent(item.relativePath)
                    let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                    guard let date = [values?.creationDate, values?.contentModificationDate].compactMap({ $0 }).max() else { continue }
                    if newest == nil || date > newest!.date { newest = (album, date) }
                }
            }
            guard let newest, Date().timeIntervalSince(newest.date) <= newWindow else { return nil }
            return newest.album
        }.value
    }

    /// The seeded Simulator files carry no tags, so their covers are generated;
    /// on a device the items pass through untouched.
    /// The genre tag each album is filed under: the one most of its songs carry in the phone's catalog. The
    /// simulator's fictional albums carry their own.
    private static func genreTags(of albums: [MediaAlbum], catalog: WatchCatalog) -> [String: String] {
        var tags: [String: String] = [:]
        for album in albums {
            let counted = Dictionary(album.items.compactMap { catalog.genre(forPath: $0.relativePath) }.map { ($0, 1) }, uniquingKeysWith: +)
            if let tag = counted.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key {
                tags[album.id] = tag
            }
            #if targetEnvironment(simulator)
            if tags[album.id] == nil, let sample = SampleContent.genre(ofAlbum: album.title) { tags[album.id] = sample }
            #endif
        }
        return tags
    }

    private func withSampleCovers(_ items: [MediaItem]) -> [MediaItem] {
        #if targetEnvironment(simulator)
        SampleArtwork.filling(items)
        #else
        items
        #endif
    }

    private func apply(_ snapshot: LoadProgressRelay.Snapshot, generation gen: Int) {
        guard gen == generation else { return }
        loadProgress = snapshot.progress
        loadFraction = snapshot.fraction
    }
}

/// Carries scan progress to the main actor as whole snapshots, in order.
///
/// The scanner reports from whichever task finished a file first, so a detached
/// hop per update can land the phase and the fraction out of order — and a bar
/// that jitters backwards is at its most visible on the smallest screen there
/// is. Publishing under one lock makes "coalesce, read the fraction, enqueue"
/// a single step, and the stream preserves that order all the way to the one
/// assignment that moves both values together.
private nonisolated final class LoadProgressRelay: @unchecked Sendable {

    struct Snapshot: Sendable {
        let progress: LibraryLoadProgress
        let fraction: Double
    }

    let snapshots: AsyncStream<Snapshot>

    private let tracker: LibraryLoadProgressTracker
    private let continuation: AsyncStream<Snapshot>.Continuation
    private let gate = NSLock()

    init(tracker: LibraryLoadProgressTracker) {
        self.tracker = tracker
        (snapshots, continuation) = AsyncStream.makeStream(of: Snapshot.self)
    }

    func publish(_ progress: LibraryLoadProgress) {
        gate.lock()
        defer { gate.unlock() }
        guard let published = tracker.update({ $0 = progress }) else { return }
        continuation.yield(Snapshot(progress: published, fraction: tracker.displayFraction))
    }

    func close() {
        continuation.finish()
    }
}

/// A playlist as the watch shows it: the phone's playlist or smart playlist with the songs of it on this watch.
struct WatchPlaylist: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isSmart: Bool
    let items: [MediaItem]

    init(_ resolved: (playlist: WatchCatalog.Playlist, items: [MediaItem])) {
        id = resolved.playlist.id
        name = resolved.playlist.name
        isSmart = resolved.playlist.isSmart
        items = resolved.items
    }

    var totalDuration: TimeInterval {
        items.reduce(0) { $0 + $1.duration }
    }
}
