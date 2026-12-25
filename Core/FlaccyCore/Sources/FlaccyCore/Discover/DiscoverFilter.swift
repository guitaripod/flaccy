import Foundation

extension Discover {

    public enum Sort: String, CaseIterable, Codable, Sendable {
        /// As the shelf has them.
        case listed
        case bestReviewed
        case bestKnown
        case newest
        case oldest

        /// Whether one album comes before another by this alone, `nil` when it does not tell them apart.
        fileprivate func puts(_ one: Album, before other: Album) -> Bool? {
            switch self {
            case .listed, .bestKnown:
                return nil
            case .bestReviewed:
                return one.standing == other.standing ? nil : one.standing > other.standing
            case .newest:
                return one.date == other.date ? nil : one.date > other.date
            case .oldest:
                if one.date == other.date { return nil }
                return one.date.isEmpty || other.date.isEmpty ? other.date.isEmpty : one.date < other.date
            }
        }
    }

    /// The one set of filters every grid of Discover shares, with how many albums each choice would leave, so none leads
    /// to an empty page. An empty one leaves everything.
    public struct Filter: Sendable, Hashable {
        public var family: Family?
        /// A genre by its place in the catalogue.
        public var genre: Int?
        public var decade: Int?
        /// The least the critics must have given, 0 for no limit.
        public var score: Int
        public var kind: Kind?
        public var hidesOwned: Bool

        /// The scores the filter offers to start at.
        public static let scores = [70, 80, 85, 90]

        public init(family: Family? = nil, genre: Int? = nil, decade: Int? = nil, score: Int = 0, kind: Kind? = nil, hidesOwned: Bool = false) {
            self.family = family
            self.genre = genre
            self.decade = decade
            self.score = score
            self.kind = kind
            self.hidesOwned = hidesOwned
        }

        /// How many of its parts are set, which the button says.
        public var count: Int {
            [family != nil || genre != nil, decade != nil, score > 0, kind != nil, hidesOwned].count { $0 }
        }

        public func takes(_ world: World, _ person: Person, _ place: Int) -> Bool {
            let album = world.album(place)
            guard world.isIn(place, family), score == 0 || album.score >= score else { return false }
            if let genre, !album.genres.contains(genre) { return false }
            if let decade, decade != album.decade { return false }
            if let kind, kind != album.kind { return false }
            return !hidesOwned || !person.place(world, place).isTheirs
        }

        /// The albums it leaves of `albums`, sorted.
        public func applied(_ world: World, _ person: Person, to albums: [Int], sort: Sort) -> [Int] {
            let left = albums.filter { takes(world, person, $0) }
            guard sort != .listed else { return left }
            return left.map { (place: $0, album: world.album($0)) }.sorted { one, other in
                sort.puts(one.album, before: other.album) ?? ((one.album.popularity, other.place) > (other.album.popularity, one.place))
            }.map(\.place)
        }

        /// The families there are with how many albums each would leave, the largest first. The rest of the filter holds.
        public func families(_ world: World, _ person: Person, _ albums: [Int]) -> [(value: Family, count: Int)] {
            var open = self
            (open.family, open.genre) = (nil, nil)
            return counted(albums.filter { open.takes(world, person, $0) }.flatMap(world.families))
        }

        /// The genres of its family there are, the largest first.
        public func genres(_ world: World, _ person: Person, _ albums: [Int]) -> [(value: Int, count: Int)] {
            var open = self
            open.genre = nil
            let genres = albums.filter { open.takes(world, person, $0) }.flatMap { world.album($0).genres }
            return counted(genres.filter { family == nil || world.catalog.genres[$0].family == family })
        }

        /// The decades there are, the latest first.
        public func decades(_ world: World, _ person: Person, _ albums: [Int]) -> [(value: Int, count: Int)] {
            var open = self
            open.decade = nil
            return counted(albums.filter { open.takes(world, person, $0) }.map { world.album($0).decade }.filter { $0 > 0 }).sorted { $0.value > $1.value }
        }

        public func kinds(_ world: World, _ person: Person, _ albums: [Int]) -> [(value: Kind, count: Int)] {
            var open = self
            open.kind = nil
            return counted(albums.filter { open.takes(world, person, $0) }.map { world.album($0).kind }).sorted { $0.value < $1.value }
        }

        private func counted<Value: Hashable & Comparable>(_ all: [Value]) -> [(value: Value, count: Int)] {
            var counts: [Value: Int] = [:]
            for one in all { counts[one, default: 0] += 1 }
            return counts.map { (value: $0.key, count: $0.value) }.sorted { ($0.count, $1.value) > ($1.count, $0.value) }
        }
    }
}
