import Foundation

extension Discover {

    public enum ShelfKind: Sendable, Hashable {
        case forYou
        /// New albums by artists in the library.
        case fromYours
        case trending
        /// New and well received.
        case notable
        /// Heard with one artist, by place in the catalogue.
        case because(Int)
        /// The best reviewed of a year.
        case critics(Int)
        case soon
        case missing
        case bestSellers
        case mostPlayed
        case prizes
        case onThisDay
        case gems
        case decades

        /// Whether it is made from the person's own music.
        public var isPersonal: Bool {
            switch self {
            case .forYou, .fromYours, .because, .missing: true
            default: false
            }
        }

        /// What it is called where a name is kept: in signals, routes and lists.
        public var key: String {
            switch self {
            case .forYou: "foryou"
            case .fromYours: "fromyours"
            case .trending: "trending"
            case .notable: "notable"
            case .because: "because"
            case .critics: "critics"
            case .soon: "soon"
            case .missing: "missing"
            case .bestSellers: "bestsellers"
            case .mostPlayed: "mostplayed"
            case .prizes: "prizes"
            case .onThisDay: "onthisday"
            case .gems: "gems"
            case .decades: "decades"
            }
        }
    }

    /// How an album moved in a ranking since the time before.
    public enum Move: Sendable, Hashable {
        /// Nothing is said, as in a ranking narrowed by a chip.
        case unsaid
        case new
        case same
        case up(Int)
        case down(Int)
    }

    /// An album on a shelf, with what the shelf says of it.
    public struct Card: Sendable, Hashable {
        public var album: Int
        /// Its place in a ranking, 0 on a shelf that ranks nothing.
        public var rank: Int
        public var moved: Move
        /// The artist of theirs that led to it.
        public var because: Int?
        /// "You own 4 of 9": how many of the artist's albums they have, of how many.
        public var shelf: Share?
        /// How many years ago today or this week it came out.
        public var years: Int?

        public struct Share: Sendable, Hashable {
            public var have: Int
            public var of: Int

            public init(have: Int, of: Int) {
                self.have = have
                self.of = of
            }
        }

        public init(album: Int, rank: Int = 0, moved: Move = .unsaid, because: Int? = nil, shelf: Share? = nil, years: Int? = nil) {
            self.album = album
            self.rank = rank
            self.moved = moved
            self.because = because
            self.shelf = shelf
            self.years = years
        }

        init(_ pick: Pick) {
            self.init(album: pick.album, because: pick.because)
        }
    }

    /// A door to many albums: a prize or a decade.
    public struct Door: Sendable, Hashable {
        public var leads: Leads
        public var albums: Int
        public var owned: Int
        /// Four of its albums for its picture.
        public var covers: [Int]

        public enum Leads: Sendable, Hashable {
            /// A prize, by its place in the catalogue's list.
            case prize(Int)
            /// A decade by its first year.
            case decade(Int)
        }
    }

    public struct Shelf: Sendable, Hashable {
        public var kind: ShelfKind
        public var cards: [Card]
        /// What stands in it in place of albums on the shelves of prizes and of decades.
        public var doors: [Door]

        /// Whether it holds enough to stand.
        var stands: Bool {
            max(cards.count, doors.count) >= Taste.fewest
        }
    }

    /// The page: which shelves it has for a person on a day, what stands in each and in what order. A chip narrows every
    /// shelf to one family of music.
    public struct Page: Sendable, Equatable {
        public var today: Pick?
        /// The chips, the person's own families first.
        public var families: [Family] = []
        public var shelves: [Shelf] = []

        /// How many albums a shelf shows before See All.
        public static let onShelf = 30
        /// How many See All shows.
        public static let inAll = 300

        public init() {}

        /// The page for `person` on `day`, narrowed to `family` when there is one. `today` is the album already picked
        /// for the day, which stays for the whole of it.
        public init(_ world: World, _ person: Person, _ day: Day, family: Family?, today: Pick?) {
            self.today = today
            families = Self.chips(world, person)
            var shown = Set([today?.album].compactMap(\.self))
            let opening: [ShelfKind] = [.forYou, .fromYours, .trending, .notable]
            let rest: [ShelfKind] = [.critics(Self.criticsYear(world, day)), .soon, .missing, .bestSellers, .mostPlayed, .prizes, .onThisDay, .gems, .decades]
            for kind in opening {
                let shelf = Self.shelf(world, person, day, kind, family: family, most: Self.onShelf, shown: shown)
                if kind == .forYou { shown.formUnion(shelf.cards.map(\.album)) }
                if shelf.stands { shelves.append(shelf) }
            }
            if person.isKnown {
                for (artist, picks) in Taste.because(world, person, day, shelves: 2, most: Self.onShelf, shown: shown) {
                    let shelf = Shelf(kind: .because(artist), cards: picks.filter { world.isIn($0.album, family) }.map(Card.init), doors: [])
                    if shelf.stands { shelves.append(shelf) }
                }
            }
            shelves += rest.map { Self.shelf(world, person, day, $0, family: family, most: Self.onShelf, shown: shown) }.filter(\.stands)
        }

        /// How many albums the personal shelves hold, which is what the card in their place says is waiting.
        public var personal: Int {
            shelves.filter(\.kind.isPersonal).map(\.cards.count).reduce(0, +)
        }

        /// The chips: the families of the person's own music and then the rest.
        private static func chips(_ world: World, _ person: Person) -> [Family] {
            let there = Set(world.catalog.genres.compactMap(\.family))
            return (person.families + Family.allCases.filter { !person.families.contains($0) }).filter(there.contains)
        }

        /// One shelf with up to `most` albums, none of `shown` on the personal ones. The world's rankings keep what the
        /// person owns, because a chart with holes is not a chart.
        public static func shelf(_ world: World, _ person: Person, _ day: Day, _ kind: ShelfKind, family: Family?, most: Int, shown: Set<Int>) -> Shelf {
            func inside(_ pick: Pick) -> Bool { world.isIn(pick.album, family) }
            var cards: [Card] = []
            var doors: [Door] = []
            switch kind {
            case .forYou where person.isKnown:
                let hand = Taste.forYou(world, person, day, most: family == nil ? most + shown.count : .max)
                cards = hand.filter { inside($0) && !shown.contains($0.album) }.prefix(most).map(Card.init)
            case .fromYours:
                cards = Taste.fromYours(world, person, day, most: .max).filter(inside).prefix(most).map(Card.init)
            case .because(let artist):
                let found = Taste.because(world, person, day, shelves: .max, most: most, shown: shown)
                cards = found.first { $0.artist == artist }?.picks.filter(inside).map(Card.init) ?? []
            case .missing where person.isKnown:
                cards = Taste.missing(world, person, day, most: .max).filter { inside($0.pick) }.prefix(most).map {
                    Card(album: $0.pick.album, because: $0.pick.because, shelf: Card.Share(have: $0.have, of: $0.of))
                }
            case .forYou, .missing:
                break
            case .trending, .bestSellers, .mostPlayed:
                cards = Array(ranking(world, world.catalog.lists[kind.key] ?? [], family).prefix(most))
            case .notable:
                cards = plain(best(world, family, where: { isNotable($0, day) }, worth: Taste.quality), most)
            case .critics(let year):
                cards = plain(best(world, family, where: { $0.year == year && isJudged($0, day) }, worth: \.standing), most)
                for place in cards.indices { cards[place].rank = place + 1 }
            case .soon:
                cards = plain(coming(world, day, family: family), most)
            case .onThisDay:
                cards = Array(anniversaries(world, day, family).prefix(most))
            case .gems:
                cards = plain(gems(world, person, day, family), most)
            case .prizes:
                doors = prizes(world, person, family)
            case .decades:
                doors = decades(world, person, day, family)
            }
            return Shelf(kind: kind, cards: cards, doors: doors)
        }

        private static func plain(_ albums: [Int], _ most: Int) -> [Card] {
            albums.prefix(most).map { Card(album: $0) }
        }

        /// Every album in `family` that `wants` takes, the highest by `worth` first.
        private static func best(_ world: World, _ family: Family?, where wants: (Album) -> Bool, worth: (Album) -> Double) -> [Int] {
            let found = world.catalog.albums.indices.filter { wants(world.album($0)) && world.isIn($0, family) }
            let rated: [(worth: Double, popularity: Int, place: Int)] = found.map { place in
                let album = world.album(place)
                return (worth(album), album.popularity, place)
            }
            return rated.sorted { ($0.worth, $0.popularity, $1.place) > ($1.worth, $1.popularity, $0.place) }.map(\.place)
        }

        /// Whether an album came out in the last sixty days.
        private static func isNotable(_ album: Album, _ day: Day) -> Bool {
            guard album.kind != .compilation, let ahead = Dates.ahead(album.date, of: day.date) else { return false }
            return (-60...0).contains(ahead)
        }

        /// Whether enough critics wrote about an album that is out to rank it by them.
        private static func isJudged(_ album: Album, _ day: Day) -> Bool {
            album.score > 0 && album.reviews >= 4 && !album.isComing(day.date)
        }

        /// The year Critics' Choice is of: this one, or the last while this one is too young to have been judged.
        public static func criticsYear(_ world: World, _ day: Day) -> Int {
            let year = Int(day.date.prefix(4)) ?? 0
            let judged = world.catalog.albums.count { $0.year == year && isJudged($0, day) }
            return judged < 20 ? year - 1 : year
        }

        /// A list the feed ranks. Narrowed by a chip it is numbered anew, and how an album moved is not said, since that
        /// was in the whole.
        private static func ranking(_ world: World, _ list: [Placed], _ family: Family?) -> [Card] {
            list.enumerated().filter { world.isIn($1.album, family) }.enumerated().map { rank, placed in
                Card(album: placed.element.album, rank: rank + 1, moved: family == nil ? move(from: placed.element.was, to: placed.offset + 1) : .unsaid)
            }
        }

        private static func move(from was: Int, to now: Int) -> Move {
            if was == 0 { return .new }
            return was == now ? .same : was > now ? .up(was - now) : .down(now - was)
        }

        /// What is announced for the year ahead, the soonest first; one that has only a month stands after those with a
        /// day in it.
        public static func coming(_ world: World, _ day: Day, family: Family?) -> [Int] {
            var found: [(when: String, popularity: Int, place: Int)] = []
            for (place, album) in world.catalog.albums.enumerated() where album.date.utf8.count >= 7 && album.isComing(day.date) && world.isIn(place, family) {
                found.append((album.date.utf8.count == 10 ? album.date : album.date + "-99", album.popularity, place))
            }
            return found.sorted { ($0.when, -$0.popularity, $0.place) < ($1.when, -$1.popularity, $1.place) }.map(\.place)
        }

        /// Albums with a round birthday within three days, the best known first.
        private static func anniversaries(_ world: World, _ day: Day, _ family: Family?) -> [Card] {
            let year = Int(day.date.prefix(4)) ?? 0
            var found: [Int: Int] = [:]
            for (place, album) in world.catalog.albums.enumerated() {
                guard album.date.utf8.count == 10, album.kind == .album || album.kind == .live, world.isIn(place, family) else { continue }
                let near = (year - 1...year + 1).first { year in
                    guard let ahead = Dates.ahead("\(year)\(album.date.dropFirst(4))", of: day.date) else { return false }
                    return abs(ahead) <= 3
                }
                if let near, near - album.year >= 5, (near - album.year) % 5 == 0 { found[place] = near - album.year }
            }
            return bestKnown(world, Array(found.keys)).map { Card(album: $0, years: found[$0]) }
        }

        /// Albums the critics loved and few know, the person's own families more often, a fresh hand every day.
        private static func gems(_ world: World, _ person: Person, _ day: Day, _ family: Family?) -> [Int] {
            let found = best(world, family, where: { $0.standing >= 82 && $0.popularity <= 45 && $0.kind.isAWork && !$0.isComing(day.date) }, worth: \.standing)
                .filter(person.mayBeOffered)
            let mine = person.families.prefix(3)
            return DayStableOrder.ordered(found, day: day.number, name: { world.album($0).id }) { place in
                (world.album(place).standing - 80) * (world.families(place).contains(where: mine.contains) ? 4 : 1)
            }
        }

        /// The prizes with how many of their albums the person has. A chip leaves the ones given in its music, and of the
        /// others those with enough of it.
        private static func prizes(_ world: World, _ person: Person, _ family: Family?) -> [Door] {
            world.catalog.prizes.enumerated().compactMap { place, prize in
                let isItsOwn = prize.family != nil && prize.family == family
                let albums = prize.albums.filter { isItsOwn || world.isIn($0, family) }
                guard albums.count >= Taste.fewest, prize.family == nil || family == nil || isItsOwn else { return nil }
                return door(world, person, .prize(place), albums)
            }
        }

        private static func decades(_ world: World, _ person: Person, _ day: Day, _ family: Family?) -> [Door] {
            let last = (Int(day.date.prefix(3)) ?? 0) * 10
            return stride(from: last, through: 1950, by: -10).compactMap { decade in
                let albums = ofDecade(world, day, decade, family: family)
                return albums.count >= Taste.fewest ? door(world, person, .decade(decade), albums) : nil
            }
        }

        /// The best reviewed albums of a decade, first.
        public static func ofDecade(_ world: World, _ day: Day, _ decade: Int, family: Family?) -> [Int] {
            let isOf = { (album: Album) in album.decade == decade && album.kind.isAWork && album.score > 0 && !album.isComing(day.date) }
            return Array(best(world, family, where: isOf, worth: \.standing).prefix(inAll))
        }

        private static func door(_ world: World, _ person: Person, _ leads: Door.Leads, _ albums: [Int]) -> Door {
            let covers = bestKnown(world, albums.filter { !world.album($0).art.isEmpty }).prefix(4)
            return Door(leads: leads, albums: albums.count, owned: albums.count { person.owned[$0] != nil }, covers: Array(covers))
        }

        private static func bestKnown(_ world: World, _ albums: [Int]) -> [Int] {
            albums.sorted { (world.album($0).popularity, $1) > (world.album($1).popularity, $0) }
        }
    }
}
