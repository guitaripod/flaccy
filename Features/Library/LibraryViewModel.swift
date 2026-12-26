import Combine
import MidgarCore
import FlaccyCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

final class LibraryViewModel {

    /// Guards sort/meta caches shared by the background snapshot queue and main.
    let cacheLock = NSRecursiveLock()

    let library: LibraryProviding
    let audioPlayer: AudioPlaying

    let snapshotPublisher = PassthroughSubject<Snapshot, Never>()
    let miniPlayerStatePublisher = PassthroughSubject<MiniPlayerState?, Never>()
    let loadingPublisher = PassthroughSubject<Bool, Never>()
    let loadStatePublisher = PassthroughSubject<LibraryLoadState, Never>()

    struct MiniPlayerState {
        let track: Track
        let isPlaying: Bool
    }

    /// What launch chrome looks like to the UI: which surface the router asked
    /// for, and everything that surface could need to draw itself.
    ///
    /// There is deliberately no `showsFullScreen` / `showsBanner` / `hasLibrary`
    /// here. Those were two booleans derived at Combine delivery time, and a
    /// restored library flipping one of them between snapshots is exactly how
    /// the debut ring got painted once at 1% and then crossfaded away frozen.
    /// A client may render `surface` and nothing else.
    struct LibraryLoadState {
        let surface: LibrarySurface
        let progress: LibraryLoadProgress
        let fraction: Double
        let job: EnrichmentJobProgress
    }

    /// The state to paint at bind time, before a single notification has
    /// arrived — without it the first frame is an empty label at 0%.
    ///
    /// A launch that has loaded nothing yet reports `.openingLibrary` rather
    /// than `.idle`, because that is what the very next frame will be. Routing
    /// an idle phase here would take the Debut down for exactly one frame and
    /// raise it again, which is the flash this whole path exists to remove.
    /// Once the first load has settled an idle library is only that, empty or
    /// not: called opening, it would begin a Debut no load would ever end.
    var currentLoadState: LibraryLoadState {
        let load = library.loadProgress
        latestLoad = load.isActive || library.hasSettledFirstLoad || !library.albums.isEmpty
            ? load
            : LibraryLoadProgress(phase: .openingLibrary)
        latestFraction = library.loadFraction
        latestJob = EnrichmentCoordinator.shared.progress
        return routedState()
    }

    /// How many covers the Debut's mosaic is allowed to decode: what it can hold
    /// on screen plus what it can queue for rotation, so a three-thousand-album
    /// first launch decodes sixty thumbnails, not three thousand.
    static let mosaicCoverBudget = 60

    /// The albums whose covers fuel the Debut's mosaic once the library has been
    /// built. During Act I the covers arrive from `Library.albumCoversHoisted`
    /// instead, because this list is empty until the phase after the one the
    /// mosaic narrates.
    func mosaicAlbums() -> [Album] {
        Array(library.albums.prefix(Self.mosaicCoverBudget))
    }

    /// Which act the Debut is in. Read by the surface immediately after it
    /// receives a state, so the act and the snapshot it belongs to are the same
    /// pair the router just decided on.
    var debutAct: LibraryDebutAct = .indexing

    /// True while the Debut still has something to show but the library has
    /// become browsable, so the showpiece belongs in a sheet the reader opens
    /// rather than across the screen they are already using.
    var debutIsPending: Bool { surfaceRouter.debutIsPending }

    nonisolated enum LibrarySignal: Sendable {
        case load(LibraryLoadProgress, Double)
        case job(EnrichmentJobProgress)
        case tick
    }

    var surfaceCancellable: AnyCancellable?
    var surfaceRouter = LibrarySurfaceRouter()
    var debutDirector = LibraryDebutDirector()
    var latestLoad: LibraryLoadProgress = .idle
    var latestFraction: Double = 0
    var latestJob: EnrichmentJobProgress = .idle
    var finishingStartedAt: Date?
    var jobWatch = LibraryDebutJobWatch()
    let debutTick = PassthroughSubject<Void, Never>()
    var debutTicker: Task<Void, Never>?
    lazy var debutCompleted: Bool = Self.readDebutCompleted()

    private(set) var currentSegment: Segment = .albums
    var searchQuery: String = ""
    var isSearching: Bool { !searchQuery.isEmpty }
    private(set) var albumSort: AlbumSort = AlbumSort(rawValue: UserDefaults.standard.string(forKey: "albumSort") ?? "") ?? .title
    private(set) var songSort: SongSort = SongSort(rawValue: UserDefaults.standard.string(forKey: "songSort") ?? "") ?? .title
    private(set) var scrobbleRange: ChartPeriod = ChartPeriod(rawValue: UserDefaults.standard.string(forKey: "songScrobbleRange") ?? "") ?? .allTime
    private(set) var artistSort: ArtistSort = ArtistSort(rawValue: UserDefaults.standard.string(forKey: "artistSort") ?? "") ?? .name
    private(set) var genreSort: GenreSort = GenreSort(rawValue: UserDefaults.standard.string(forKey: "genreSort") ?? "") ?? .name
    private(set) var layoutMode: LibraryLayoutMode = .persisted
    private var chosenFilter: LibraryFilter = .persisted
    private(set) var source: LibrarySource? = LibrarySource.persisted(key: LibrarySource.iosStorageKey)

    /// The lit chip. A segment without chips shows everything and leaves the person's choice as it was for the next
    /// visit to Albums or Songs.
    var filter: LibraryFilter { chosenFilter.isAvailable(in: currentSegment) ? chosenFilter : .all }

    nonisolated struct TrackMeta: Sendable {
        let track: Track
        let dateAdded: Date
        let lastPlayed: Date?
    }

    /// Everything the quick-pivot chips read about albums, derived once per
    /// library generation from the warmed track metadata: the newest date added
    /// and last play across an album's songs, and the albums Rediscover hands
    /// back in order.
    ///
    /// It is the same derivation the Linux client makes from its loaded tracks
    /// (`Album::added_unix`, `last_played_unix`, the sum of `play_count`), so
    /// both answer "what is neglected" identically. It also replaced a scrobble
    /// table aggregate and a play-history read that ran on the main thread every
    /// time a chip was clicked, and a per-track `standardizedFileURL` that asked
    /// a library on an exFAT card about every file in it.
    nonisolated struct FilterSignals: Sendable {
        let added: [String: Date]
        let played: [String: Date]
        let rediscover: (keys: Set<String>, albums: [Album])
    }

    static let sharedMetaLock = NSLock()
    static var sharedMeta: [ObjectIdentifier: [String: TrackMeta]] = [:]
    static var sharedMetaGeneration = 0

    #if DEBUG
    private(set) static var debugMetaBuildCount = 0

    static func debugResetMetaBuildCount() {
        sharedMetaLock.lock()
        debugMetaBuildCount = 0
        sharedMetaLock.unlock()
    }

    static func debugInvalidateSharedMeta() { invalidateSharedMeta() }

    func debugTrackMetaCount() -> Int { trackMeta.count }
    #endif

    var cachedScrobbleCounts: (period: ChartPeriod, counts: [String: Int])?
    var scrobbleCountsWarming = false
    private var metaWarming: (generation: Int, task: Task<[String: TrackMeta], Never>)?
    var cachedFilterSignals: FilterSignals?
    var cachedFilterSignalsStamp: (day: Date, revision: Int)?

    /// The shared track metadata, read from the database on the spot when nothing has warmed it. On the main actor await
    /// `warmTrackMeta()` first: the read asks for every song, which on a library of thousands is a stall.
    var trackMeta: [String: TrackMeta] {
        let key = ObjectIdentifier(library)
        let (cached, generation) = Self.sharedMetaState(for: key)
        if let cached { return cached }
        Self.noteMetaBuild()
        return Self.storeSharedMeta(Self.buildTrackMeta(), for: key, generation: generation)
    }

    /// Builds the shared track metadata off the main actor when a library
    /// change has dropped it, so the snapshot that follows finds it ready.
    /// Building it inside `buildSnapshot` read every track from the database
    /// on the main thread, which froze a large library for seconds after each
    /// change whenever a pivot or sort needed a date added or a last play.
    func warmTrackMeta() async {
        while true {
            let key = ObjectIdentifier(library)
            let (cached, generation) = Self.sharedMetaState(for: key)
            guard cached == nil else { return }
            let map = await metaWarmTask(for: generation).value
            _ = Self.storeSharedMeta(map, for: key, generation: generation)
            if metaWarming?.generation == generation { metaWarming = nil }
            if Self.sharedMetaState(for: key).0 != nil { return }
        }
    }

    /// Whether the shared metadata is ready, so that reading it costs nothing.
    var isTrackMetaWarm: Bool { warmedTrackMeta != nil }

    /// The shared metadata if it is ready, and never a read of the database.
    private var warmedTrackMeta: [String: TrackMeta]? {
        Self.sharedMetaState(for: ObjectIdentifier(library)).0
    }

    /// The read already under way for this state of the library, or a new one. One that began before the library changed is
    /// not taken over: it would file the songs as they were under the state they are in now.
    private func metaWarmTask(for generation: Int) -> Task<[String: TrackMeta], Never> {
        if let metaWarming, metaWarming.generation == generation { return metaWarming.task }
        Self.noteMetaBuild()
        let task = Task.detached(priority: .userInitiated) { Self.buildTrackMeta() }
        metaWarming = (generation, task)
        return task
    }

    private static func sharedMetaState(for key: ObjectIdentifier) -> ([String: TrackMeta]?, Int) {
        sharedMetaLock.lock()
        defer { sharedMetaLock.unlock() }
        return (sharedMeta[key], sharedMetaGeneration)
    }

    /// Keeps `map` unless the library changed while it was being built, and
    /// returns whichever map the cache now holds.
    private static func storeSharedMeta(
        _ map: [String: TrackMeta], for key: ObjectIdentifier, generation: Int
    ) -> [String: TrackMeta] {
        sharedMetaLock.lock()
        defer { sharedMetaLock.unlock() }
        if generation == sharedMetaGeneration {
            sharedMeta[key] = map
        }
        return sharedMeta[key] ?? map
    }

    private static func noteMetaBuild() {
        #if DEBUG
        sharedMetaLock.lock()
        debugMetaBuildCount += 1
        sharedMetaLock.unlock()
        #endif
    }

    nonisolated static func buildTrackMeta() -> [String: TrackMeta] {
        var map = [String: TrackMeta]()
        guard let records = try? DatabaseManager.shared.fetchAllTracksLightweight() else { return map }
        map.reserveCapacity(records.count)
        for record in records {
            map[record.fileURL] = TrackMeta(
                track: Track.from(light: record, artwork: nil),
                dateAdded: record.dateAdded,
                lastPlayed: record.lastPlayed
            )
        }
        return map
    }

    static func invalidateSharedMeta() {
        sharedMetaLock.lock()
        sharedMeta.removeAll()
        sharedMetaGeneration &+= 1
        sharedMetaLock.unlock()
    }

    static func removeSharedMeta(for library: LibraryProviding) {
        sharedMetaLock.lock()
        sharedMeta.removeValue(forKey: ObjectIdentifier(library))
        sharedMetaLock.unlock()
    }

    #if os(macOS)
    static var documentsPath: String { LibraryPaths.rootPath }
    #else
    static let documentsPath = LibraryPaths.rootPath
    #endif

    func relativePath(for url: URL) -> String {
        LibraryPaths.relativePath(of: url)
    }

    /// Returns the codec-populated variant of a lightweight library track so its
    /// `qualityBadge`/`isLossless` resolve; falls back to the original if unknown.
    /// Tracks loaded via the light path already carry codec fields — skip the
    /// full-table meta lookup in that common case (it was hitching every Songs sort).
    func hydrate(_ track: Track) -> Track {
        if track.codec != nil { return track }
        return trackMeta[LibraryPaths.relativePath(of: track.fileURL)]?.track ?? track
    }

    /// The reader's own alphabetical order, for the short lists sorted pair by pair; long lists
    /// sort through `LibraryCollation.sorted`, which works out each key once.
    nonisolated static func titleOrder(_ a: String, _ b: String) -> Bool {
        LibraryCollation.current.key(a) < LibraryCollation.current.key(b)
    }

    func meta(for track: Track) -> TrackMeta? {
        trackMeta[LibraryPaths.relativePath(of: track.fileURL)]
    }

    /// The number of local plays for a track over the selected range, or nil
    /// when not yet warmed or never played. Reads only the warmed cache so it
    /// is cheap enough to call for every visible cell.
    func scrobbleCount(for track: Track) -> Int? {
        guard let cached = cachedScrobbleCounts, cached.period == scrobbleRange else { return nil }
        let count = cached.counts[LastFMStatsService.trackKey(track.title, track.artist)] ?? 0
        return count > 0 ? count : nil
    }

    /// Warms the play-count cache off-main the first time the Songs segment
    /// needs it, then republishes so cells pick up their counts without hitching.
    func warmScrobbleCountsIfNeeded() {
        guard currentSegment == .songs else { return }
        if let cached = cachedScrobbleCounts, cached.period == scrobbleRange { return }
        guard !scrobbleCountsWarming else { return }
        scrobbleCountsWarming = true
        let range = scrobbleRange
        Task.detached(priority: .userInitiated) { [weak self] in
            let counts = LastFMStatsService.shared.scrobbleCounts(period: range)
            await MainActor.run {
                guard let self else { return }
                self.scrobbleCountsWarming = false
                self.cachedScrobbleCounts = (range, counts)
                if self.currentSegment == .songs {
                    if self.songSort == .mostScrobbled { self.cachedSortedSongs = nil }
                    self.publishSnapshot()
                }
            }
        }
    }

    var cachedRepresentativeTracks = [String: Track]()
    var cachedFirstAlbumByArtist: [String: Album]?

    /// The album's best representative track for a quality badge: lossless first,
    /// then highest bit-depth and sample-rate. Cached per album because cells
    /// request it on every dequeue during a scroll. A cell is no place to read the
    /// database: until the metadata is warm it is shown what the album's own songs
    /// say, which is all of it unless one was loaded without its format.
    func representativeTrack(for album: Album) -> Track? {
        let key = Self.representativeTrackKey(for: album)
        cacheLock.lock()
        if let cached = cachedRepresentativeTracks[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let meta = warmedTrackMeta
        let best = Self.representativeTrack(in: album, meta: meta ?? [:])
        if let best, meta != nil || album.tracks.allSatisfy({ $0.codec != nil }) {
            cacheLock.lock()
            cachedRepresentativeTracks[key] = best
            cacheLock.unlock()
        }
        return best
    }

    nonisolated static func representativeTrackKey(for album: Album) -> String {
        "\(album.title)|\(album.artist)"
    }

    nonisolated static func representativeTrack(in album: Album, meta: [String: TrackMeta]) -> Track? {
        album.tracks.map { track in
            track.codec != nil ? track : (meta[LibraryPaths.relativePath(of: track.fileURL)]?.track ?? track)
        }.max { trackQualityRank($0) < trackQualityRank($1) }
    }

    nonisolated static func trackQualityRank(_ track: Track) -> Int {
        (track.isLossless ? 1 << 24 : 0) + (track.bitDepth ?? 0) * 100000 + (track.sampleRate ?? 0)
    }

    /// The first album of everyone in the library: their own record when they have one, else the first they play on.
    nonisolated static func firstAlbumIndex(albums: [Album]) -> [String: Album] {
        var index = [String: Album]()
        for album in albums where index[ArtistNames.key(album.artist)] == nil { index[ArtistNames.key(album.artist)] = album }
        for album in albums {
            for key in ArtistNames.keys(on: album) where index[key] == nil { index[key] = album }
        }
        return index
    }

    /// A representative album for the artist's avatar artwork, resolved through
    /// a lazily built index instead of a per-cell linear scan over all albums.
    ///
    /// Indexes performances as well as credits: a composer on a Various Artists
    /// soundtrack is credited with no album, and an index of credits alone
    /// would leave every such cell blank.
    func firstAlbum(forArtist name: String) -> Album? {
        if cachedFirstAlbumByArtist == nil {
            cachedFirstAlbumByArtist = Self.firstAlbumIndex(albums: library.albums)
        }
        return cachedFirstAlbumByArtist?[ArtistNames.key(name)]
    }

    var cachedSortedAlbums: [Album]?
    var cachedSortedSongs: [Track]?
    var cachedCleanSongs: CleanSongsCache?
    var cachedSortedArtists: [ArtistItem]?
    var cachedGenres: [GenreItem]?
    var cachedIndexTitles: [Segment: (key: IndexKey, titles: [String])] = [:]

    nonisolated struct IndexKey: Equatable, Sendable {
        let generation: Int
        let segment: Segment
        let query: String
        let filter: LibraryFilter
        let source: LibrarySource?
        let albumSort: AlbumSort
        let songSort: SongSort
        let artistSort: ArtistSort
        let genreSort: GenreSort
    }

    nonisolated struct CleanSongsCache: Sendable {
        let source: [Track]
        let tracks: [Track]
        let copies: [URL: [Track]]
    }
    var renderedGenres: [String: GenreItem] = [:]
    var cachedRecentAlbums: [Album]?
    var cachedPlaylists: [PlaylistItem]?
    var cachedFolders: [PlaylistFolderRecord]?
    var playlistFolderCounts: [Int64: Int] = [:]
    var cachedSuggestions: [SuggestedPlaylist]?
    var smartPlaylists: [SmartPlaylistItem] = []
    var smartPlaylistsGeneration = 0
    var suggestionsLoading = false
    var searchDebounceTask: Task<Void, Never>?
    var prewarmGeneration = 0
    var segmentWarmTasks: [Segment: Task<Void, Never>] = [:]
    var warmTokens: [Segment: Int] = [:]

    enum EmptyState {
        case none
        case noLibrary
        case noGenres
        case noSearchResults(String)
    }

    var emptyState: EmptyState = .none
    var visibleSongs: [Track] = []
    /// The albums on screen as the chips and the search leave them, each with only the songs a chip lets through.
    var visibleAlbums: [Album] = []
    var duplicateCopies: [URL: [Track]] = [:]

    init(library: LibraryProviding = Library.shared, audioPlayer: AudioPlaying = AudioPlayer.shared) {
        self.library = library
        self.audioPlayer = audioPlayer

        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryDidUpdate), name: Library.didUpdateNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryDidUpdate), name: SongVersions.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(trackDidChange), name: AudioPlayer.trackDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackStateDidChange), name: AudioPlayer.playbackStateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(loadingStateChanged), name: Library.loadingStateChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(tracksRevised(_:)), name: Library.tracksRevised, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(remoteAvailabilityChanged), name: RemoteAvailability.didChange, object: nil
        )

        bindLibrarySurface()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        Self.removeSharedMeta(for: library)
    }

    func loadLibrary() async {
        await library.reload()
    }

    func restorePlaybackState() {
        audioPlayer.restoreQueueState()
    }

    @discardableResult
    func importFiles(
        from urls: [URL],
        progress: @escaping @MainActor @Sendable (LibraryImportProgress) -> Void,
        decideReplacements: @escaping ImportReplacementDecider
    ) async -> LibraryImportOutcome {
        await library.importFiles(from: urls, progress: progress, decideReplacements: decideReplacements)
    }

    func setAlbumSort(_ sort: AlbumSort) {
        albumSort = sort
        cacheLock.lock()
        cachedSortedAlbums = nil
        cacheLock.unlock()
        UserDefaults.standard.set(sort.rawValue, forKey: "albumSort")
        publishSnapshot()
    }

    func setSongSort(_ sort: SongSort) {
        songSort = sort
        cacheLock.lock()
        cachedSortedSongs = nil
        cachedCleanSongs = nil
        cacheLock.unlock()
        UserDefaults.standard.set(sort.rawValue, forKey: "songSort")
        restartWarm(for: .songs)
        warmScrobbleCountsIfNeeded()
        publishSnapshot()
    }

    func setScrobbleRange(_ range: ChartPeriod) {
        guard scrobbleRange != range else { return }
        scrobbleRange = range
        cacheLock.lock()
        cachedScrobbleCounts = nil
        if songSort == .mostScrobbled {
            cachedSortedSongs = nil
            cachedCleanSongs = nil
        }
        cacheLock.unlock()
        UserDefaults.standard.set(range.rawValue, forKey: "songScrobbleRange")
        restartWarm(for: .songs)
        warmScrobbleCountsIfNeeded()
        publishSnapshot()
    }

    func setArtistSort(_ sort: ArtistSort) {
        artistSort = sort
        cacheLock.lock()
        cachedSortedArtists = nil
        cacheLock.unlock()
        UserDefaults.standard.set(sort.rawValue, forKey: "artistSort")
        restartWarm(for: .artists)
        publishSnapshot()
    }

    func setGenreSort(_ sort: GenreSort) {
        genreSort = sort
        UserDefaults.standard.set(sort.rawValue, forKey: "genreSort")
        publishSnapshot()
    }

    /// How Albums is laid out: the worn theme's view, or the one the person
    /// switched that theme to, with the remembered list density.
    var albumsLayoutMode: LibraryLayoutMode {
        LibraryLayoutMode(albums: WornTheme.look.albums, compactRows: layoutMode == .compact)
    }

    /// The layout of the segment that is showing.
    var currentLayoutMode: LibraryLayoutMode {
        currentSegment == .albums ? albumsLayoutMode : layoutMode
    }

    /// Steps the showing segment to its next layout. On Albums the choice is
    /// remembered with the theme; a grid or a list is also what Songs shows,
    /// as it was when the two shared one mode.
    func cycleLayoutMode() {
        guard currentSegment == .albums else {
            layoutMode = layoutMode.next(onAlbums: false)
            layoutMode.persist()
            return
        }
        let next = albumsLayoutMode.next(onAlbums: true)
        if LibraryLayoutMode.songModes.contains(next) {
            layoutMode = next
            next.persist()
        }
        WornTheme.showAlbums(as: next.albumsView)
    }

    func setFilter(_ filter: LibraryFilter) {
        guard chosenFilter != filter else { return }
        chosenFilter = filter
        filter.persist()
        publishSnapshot()
    }

    /// Back to All when the Offline chip is lit but no longer offered, because the last server was removed.
    func dropUnofferedFilter() {
        guard chosenFilter == .offline, sourceChoices().isEmpty else { return }
        setFilter(.all)
    }

    /// Narrows the songs and albums to one source, or to all of them for nil.
    func setSource(_ source: LibrarySource?) {
        guard self.source != source else { return }
        self.source = source
        LibrarySource.persist(source, key: LibrarySource.iosStorageKey)
        publishSnapshot()
    }

    /// The source chips for the servers the person added, none while there are no servers.
    func sourceChoices() -> [LibrarySourceChoice] {
        let servers = ((try? DatabaseManager.shared.fetchRemoteServers()) ?? []).map { (id: $0.id, name: $0.name) }
        return LibrarySourceChoice.choices(servers: servers)
    }

    /// Rebuilds and republishes the current snapshot without changing state,
    /// e.g. after loved state changes while the Favorites pivot is active.
    func refilter() {
        publishSnapshot()
    }

    func currentSnapshot() -> Snapshot {
        buildSnapshot()
    }

    var snapshotEpoch = 0

    /// Why the last snapshot was published.
    ///
    /// A list swap replaces every row and is cheaper to reload than to diff, but
    /// a library refresh keeps the same rows — and during the Debut's second act
    /// the AI is renaming albums under a reader who is already scrolling, so
    /// that one has to diff and move rather than tear the grid down.
    enum SnapshotIntent {
        case replaceList
        case refreshLibrary
    }

    private(set) var snapshotIntent: SnapshotIntent = .replaceList
    var cachedSongSearchKeys: [String: String]?
    var renderedAlbumSignatures = [String: String]()
    var revisedSongPaths = Set<String>()

    /// Builds the next snapshot on the next turn of the main actor, after the
    /// segmented control / menu animation that asked for it has started. A
    /// request that a newer one has superseded by then is dropped unbuilt.
    func publishSnapshot(intent: SnapshotIntent = .replaceList) {
        snapshotEpoch &+= 1
        let epoch = snapshotEpoch
        snapshotIntent = intent
        Task { @MainActor [weak self] in
            guard let self, epoch == self.snapshotEpoch else { return }
            repeat {
                await self.warmTrackMeta()
                await self.ensureWarm(self.currentSegment)
            } while epoch == self.snapshotEpoch && !self.isTrackMetaWarm
            guard epoch == self.snapshotEpoch else { return }
            self.snapshotPublisher.send(self.buildSnapshot())
        }
    }

    /// The chips for the segment; Offline only once a server's songs are in the library, since before that everything
    /// plays offline.
    func availableFilters() -> [LibraryFilter] {
        let hasServers = !sourceChoices().isEmpty
        return LibraryFilter.allCases.filter { $0.isAvailable(in: currentSegment) && ($0 != .offline || hasServers) }
    }

    var rediscoverAlbums: [Album] {
        rediscover.albums
    }

    /// Starts on `segment` before anything has been drawn, as the Library does on the one it was left on.
    func open(on segment: Segment) {
        currentSegment = segment
    }

    func switchSegment(to segment: Segment) {
        currentSegment = segment
        publishSnapshot()
        loadSuggestionsIfNeeded()
        if segment == .playlists, segmentWarmTasks[.playlists] == nil {
            reloadSmartPlaylists()
        }
        warmScrobbleCountsIfNeeded()
    }

}
