import FlaccyCore
import Foundation

/// An album's page: what its card says at once, then its details, its songs and half a minute of each as they come, and
/// where it stands with the person. The same on the iPhone, the iPad and the Mac.
final class DiscoverAlbumModel {

    /// A song of the album.
    struct Line: Hashable {
        let song: Discover.Song
        /// Half a minute of it, when there is one.
        let clip: PreviewPlayer.Clip?
        /// Whether the library has it.
        let isOwned: Bool
        /// What stands under its title: who guests on it, or who wrote it on an album its songs have different writers.
        let under: String
    }

    /// The album the page is about: the catalogue's own once that is in hand, and until then what the page was opened with.
    private(set) var album: Discover.Album
    private let store: DiscoverStore
    private let files: DiscoverFiles
    private(set) var details: Discover.AlbumDetails?
    private(set) var story: DiscoverStory?
    /// Grokipedia's page on the album, `nil` when it has none.
    private var grokipedia: URL?
    /// Whether Grokipedia has said if it has the album.
    private var hasGrokipediaAnswered = false
    private(set) var lines: [Line] = []
    /// Whether anything is still on its way.
    private(set) var isReading = false
    /// Why there are no details, `nil` when there are or when nothing went wrong.
    private(set) var failure: DiscoverClient.Failure?
    /// The other albums of its artists, the newest first, and those heard with it.
    private(set) var others: [Int] = []
    private(set) var near: [Int] = []
    /// Whether the library's copy lacks songs or is a lossy one, so Get It stays beside it.
    private(set) var isToBeBettered = false
    private var samples: [Discover.Sample] = []
    private var ownTitles: Set<String> = []
    private var reading: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    var onChange: () -> Void = {}

    init(_ album: Discover.Album, store: DiscoverStore = .shared, files: DiscoverFiles = .shared) {
        self.album = album
        self.store = store
        self.files = files
        observer = NotificationCenter.default.addObserver(forName: DiscoverStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.standAgain() }
        }
        stand()
    }

    isolated deinit {
        reading?.cancel()
        asking?.cancel()
        observer.map(NotificationCenter.default.removeObserver)
    }

    var world: Discover.World? { store.edition?.world }
    var person: Discover.Person { store.person }
    var day: Discover.Day { store.day }

    /// Where the album stands in the catalogue, `nil` for one only Apple's store has.
    var place: Int? { world?.place(album.id) }

    /// Where it stands with the person.
    var standing: Discover.Place { store.standing(of: album) }

    /// Where the story is read on, `nil` until Grokipedia has answered, so the link never changes under a finger.
    var onward: DiscoverOnward? { hasGrokipediaAnswered ? DiscoverOnward(story, grokipedia: grokipedia) : nil }

    /// The artist the page is about, with what the person has of them.
    var artist: (name: String, standing: Discover.Standing, owned: Int, of: Int)? {
        guard let world, let first = album.artists.first, place != nil, let standing = store.person.artists[first] else { return nil }
        let works = world.albums(of: first).filter { world.album($0).kind.isAWork }
        return (world.catalog.artists[first].name, standing, works.count { store.person.owned[$0] != nil }, works.count)
    }

    /// Reads what is kept of the album and then whatever is newer, with the songs' half minutes at the same time, and has the
    /// catalogue brought in when it is not in hand yet.
    func read() {
        guard !isReading else { return }
        isReading = true
        store.open()
        reading = Task {
            async let samples = DiscoverSamples.shared.samples(of: album.apple)
            await readDetails()
            self.samples = await samples
            arrange()
            isReading = false
            onChange()
            await readOwnStory()
        }
    }

    private func readDetails() async {
        guard !album.isOnlyApples else { return }
        let shard = DiscoverClient.File.albums(Discover.shard(album.id))
        if let kept = await files.kept(shard) { await take(kept) }
        do {
            if let fresh = try await files.renewed(shard) { await take(fresh) }
            failure = nil
        } catch {
            failure = details == nil ? error : nil
        }
    }

    private func take(_ shard: Data) async {
        guard let found = await Self.details(of: album.id, in: shard), found != details else { return }
        if found.article != details?.article { askGrokipedia(about: found.article) }
        details = found
        story = DiscoverStory.english(found)
        arrange()
        onChange()
    }

    private func askGrokipedia(about article: String) {
        asking?.cancel()
        hasGrokipediaAnswered = false
        asking = Task {
            let page = await GrokipediaClient().page(titled: article)
            guard !Task.isCancelled else { return }
            grokipedia = page
            hasGrokipediaAnswered = true
            onChange()
        }
    }

    @concurrent
    private static func details(of id: String, in shard: Data) async -> Discover.AlbumDetails? {
        Discover.details(of: id, in: shard)
    }

    private func readOwnStory() async {
        guard let details, let own = await DiscoverStory.own(of: details.wikidata) else { return }
        story = own
        onChange()
    }

    /// Puts the songs, their half minutes and what the library has of them together.
    private func arrange() {
        let songs = details.map(\.tracks).flatMap { $0.isEmpty ? nil : $0 } ?? Discover.AppleStore.songs(of: samples)
        let places = Discover.AppleStore.matched(samples, to: songs)
        let namesWriters = details?.songwriters.isEmpty ?? true
        lines = songs.indices.map { index in
            let sample = places[index].map { samples[$0] }
            return Line(
                song: songs[index],
                clip: sample.flatMap { DiscoverDeeds.clip($0, titled: songs[index].title, at: index, of: album) },
                isOwned: ownTitles.contains(ListenHistory.titleKey(songs[index].title)),
                under: DiscoverCopy.under(songs[index], namesWriters: namesWriters)
            )
        }
    }

    private func stand() {
        ownTitles = Set(shelved?.tracks.map { ListenHistory.titleKey($0.title) } ?? [])
        isToBeBettered = store.isToBeBettered(album)
        guard let world, let place else { return }
        album = world.album(place)
        others = Discover.Taste.others(world, place)
        near = Discover.Taste.heardWith(world, album.artists, store.day, most: Discover.Page.onShelf)
    }

    private func standAgain() {
        stand()
        arrange()
        onChange()
    }

    /// The library's own copy of the album, the fullest when it has several.
    var shelved: Album? { store.shelved(album) }

    /// Every half minute there is, in the album's order.
    var clips: [PreviewPlayer.Clip] { lines.compactMap(\.clip) }

    /// Whether one of this album's half minutes is on.
    var isPlaying: Bool { PreviewPlayer.shared.isPlaying && PreviewPlayer.shared.isOn(album: album.id) }

    /// Plays half a minute of every song in a row, pauses it, or goes on where it was paused.
    func togglePreviews() {
        if PreviewPlayer.shared.isOn(album: album.id) {
            PreviewPlayer.shared.obey(.toggle)
        } else {
            PreviewPlayer.shared.play(clips)
        }
    }

    func want(_ isWanted: Bool) {
        store.want(album, isWanted)
    }

    /// The places that sell or give the album.
    var offers: [Discover.Offer] {
        Discover.offers(title: album.title, credit: album.credit, apple: album.apple, country: Locale.current.region?.identifier ?? "", pages: details?.stores ?? [])
    }
}
