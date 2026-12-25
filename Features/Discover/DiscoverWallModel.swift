import FlaccyCore
import Foundation

/// A wall of albums and what it is a wall of.
nonisolated enum DiscoverWall: Hashable, Sendable {
    case shelf(Discover.ShelfKind)
    /// A prize, by its place in the catalogue's list.
    case prize(Int)
    case decade(Int)
    /// Everything by an artist, by place in the catalogue.
    case artist(Int)
    case everything

    init(_ door: Discover.Door) {
        switch door.leads {
        case .prize(let place): self = .prize(place)
        case .decade(let decade): self = .decade(decade)
        }
    }
}

/// The albums of a wall as its filters leave them, with how many each other choice would leave. The same on the iPhone, the
/// iPad and the Mac.
final class DiscoverWallModel {

    /// What the filters offer, each with how many albums it would leave.
    struct Choices: Sendable {
        var families: [(value: Discover.Family, count: Int)] = []
        var genres: [(value: Int, count: Int)] = []
        var decades: [(value: Int, count: Int)] = []
        var kinds: [(value: Discover.Kind, count: Int)] = []
    }

    private struct Hung: Sendable {
        let cards: [Discover.Card]
        let choices: Choices
    }

    let wall: DiscoverWall
    private let store: DiscoverStore
    private(set) var filter: Discover.Filter
    private(set) var sort = Discover.Sort.listed
    private(set) var cards: [Discover.Card] = []
    private(set) var choices = Choices()
    private(set) var isHung = false
    private var all: [Discover.Card]?
    private var hanging: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    var onChange: () -> Void = {}

    /// Narrows the wall to the family whose chip was lit where it was opened from. An artist is asked for by name, so theirs
    /// is always whole.
    init(_ wall: DiscoverWall, family: Discover.Family? = nil, store: DiscoverStore = .shared) {
        self.wall = wall
        self.store = store
        if case .artist = wall { filter = Discover.Filter() } else { filter = Discover.Filter(family: family) }
        observer = NotificationCenter.default.addObserver(forName: DiscoverStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hang() }
        }
        hang()
    }

    isolated deinit {
        hanging?.cancel()
        observer.map(NotificationCenter.default.removeObserver)
    }

    var world: Discover.World? { store.edition?.world }
    var person: Discover.Person { store.person }
    var day: Discover.Day { store.day }

    /// The shelf whose words the cards speak in.
    var kind: Discover.ShelfKind? {
        if case .shelf(let kind) = wall { kind } else { nil }
    }

    var title: String {
        guard let world else { return DiscoverCopy.discover }
        return switch wall {
        case .shelf(let kind): DiscoverCopy.title(of: kind, in: world)
        case .prize(let place): DiscoverCopy.title(of: .prize(place), in: world)
        case .decade(let decade): DiscoverCopy.decade(decade)
        case .artist(let place): world.catalog.artists[place].name
        case .everything: DiscoverCopy.browseAll
        }
    }

    /// How many albums there are, and of a prize or a decade how many of them the person has.
    var summary: String {
        guard case .prize = wall, let all, let world else { return DiscoverCopy.albums(cards.count) }
        return DiscoverCopy.ownedOf(all.count { person.place(world, $0.album) == .owned }, all.count)
    }

    func choose(_ filter: Discover.Filter) {
        guard filter != self.filter else { return }
        self.filter = filter
        hang()
    }

    func choose(_ sort: Discover.Sort) {
        guard sort != self.sort else { return }
        self.sort = sort
        hang()
    }

    private func hang() {
        guard let world else { return }
        hanging?.cancel()
        let (wall, person, day, filter, sort) = (wall, store.person, store.day, filter, sort)
        hanging = Task {
            let all = await Self.all(of: wall, world, person, day)
            let hung = await Self.hung(all, world, person, filter, sort)
            guard !Task.isCancelled else { return }
            (self.all, cards, choices, isHung) = (all, hung.cards, hung.choices, true)
            onChange()
        }
    }

    @concurrent
    private static func all(of wall: DiscoverWall, _ world: Discover.World, _ person: Discover.Person, _ day: Discover.Day) async -> [Discover.Card] {
        switch wall {
        case .shelf(let kind):
            Discover.Page.shelf(world, person, day, kind, family: nil, most: Discover.Page.inAll, shown: []).cards
        case .prize(let place):
            world.catalog.prizes[place].albums.map { Discover.Card(album: $0) }
        case .decade(let decade):
            Discover.Page.ofDecade(world, day, decade, family: nil).enumerated().map { Discover.Card(album: $1, rank: $0 + 1) }
        case .artist(let place):
            world.albums(of: place).map { Discover.Card(album: $0) }
        case .everything:
            world.catalog.albums.indices.map { Discover.Card(album: $0) }
        }
    }

    /// The cards the filter leaves, each album once. Sorted another way or narrowed, a ranking's numbers would say something untrue, so they
    /// go.
    @concurrent
    private static func hung(_ all: [Discover.Card], _ world: Discover.World, _ person: Discover.Person, _ filter: Discover.Filter, _ sort: Discover.Sort) async -> Hung {
        let albums = all.map(\.album)
        let byAlbum = Dictionary(all.map { ($0.album, $0) }, uniquingKeysWith: { first, _ in first })
        let isWhole = filter.count == 0 && sort == .listed
        var hung: Set<Int> = []
        let cards = filter.applied(world, person, to: albums, sort: sort).filter { hung.insert($0).inserted }.compactMap { byAlbum[$0] }.map { card in
            var card = card
            if !isWhole { (card.rank, card.moved) = (0, .unsaid) }
            return card
        }
        let choices = Choices(
            families: filter.families(world, person, albums), genres: filter.genres(world, person, albums),
            decades: filter.decades(world, person, albums), kinds: filter.kinds(world, person, albums)
        )
        return Hung(cards: cards, choices: choices)
    }
}
