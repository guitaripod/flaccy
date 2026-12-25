import Foundation

extension Discover {

    /// The same content is always the same bytes, by which a device tells that there is nothing new to send.
    fileprivate static func steady(_ content: some Encodable) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(content)
    }

    /// What the watch shows of Discover, having no catalogue of its own: the album of each day of the week, the albums trending,
    /// and which of them the person has or wants. The phone sends it whenever it changes.
    public struct Wrist: Codable, Sendable, Equatable {

        /// How many of the trending albums it has.
        public static let ranks = 10

        public let week: [Leaf]
        public let trending: [Leaf]
        private let owned: [String]
        private let wanted: [String]
        /// Those they said they own elsewhere, `nil` for none and from a phone that knows of no such thing yet.
        private let held: [String]?

        /// `places` says where each album stands with the person: those of the week first and then the trending ones.
        public init(week: [Leaf], trending: [Leaf], places: [Place]) {
            self.week = week
            self.trending = trending
            let ids = { (place: Place) in Set(zip(week + trending, places).filter { $0.1 == place }.map(\.0.id)).sorted() }
            (owned, wanted) = (ids(.owned), ids(.wanted))
            let held = ids(.held)
            self.held = held.isEmpty ? nil : held
        }

        /// Reads what `encoded` wrote, `nil` for anything else.
        public init?(encoded: Data?) {
            guard let encoded, let wrist = try? JSONDecoder().decode(Self.self, from: encoded) else { return nil }
            self = wrist
        }

        public var encoded: Data? { Discover.steady(self) }

        /// The albums that lead the trending list of a catalogue.
        public static func trending(in world: World) -> [Leaf] {
            (world.catalog.lists[ShelfKind.trending.key] ?? []).prefix(ranks).map { Leaf(world, Pick(album: $0.album, because: nil, score: 0), day: 0) }
        }

        /// The album of the day `moment` falls in on the person's own clock, none once the week is over.
        public func today(at moment: Date, secondsFromGMT: Int) -> Leaf? {
            let day = Day(at: moment, secondsFromGMT: secondsFromGMT).number
            return week.first { $0.day == day }
        }

        public func place(of album: String) -> Place {
            owned.contains(album) ? .owned : held?.contains(album) == true ? .held : wanted.contains(album) ? .wanted : .none
        }

        public func album(_ id: String) -> Leaf? {
            (week + trending).first { $0.id == id }
        }
    }

    /// An album put on the Wantlist on the watch, or taken off it there.
    public struct Wish: Codable, Sendable, Equatable {
        public let album: Leaf
        public let isWanted: Bool

        public init(album: Leaf, isWanted: Bool) {
            self.album = album
            self.isWanted = isWanted
        }

        public init?(encoded: Data?) {
            guard let encoded, let wish = try? JSONDecoder().decode(Self.self, from: encoded) else { return nil }
            self = wish
        }

        public var encoded: Data? { Discover.steady(self) }
    }

    /// What the phone last sent, and what was wished for on the watch since: that stands there at once, and until the phone
    /// says the same.
    public struct Wrists: Codable, Sendable, Equatable {
        public private(set) var wrist: Wrist
        private var wishes: [String: Bool] = [:]

        public init(_ wrist: Wrist) {
            self.wrist = wrist
        }

        /// The wishes the phone has not confirmed yet.
        public var unheard: [Wish] {
            wishes.sorted { $0.key < $1.key }.compactMap { id, isWanted in wrist.album(id).map { Wish(album: $0, isWanted: isWanted) } }
        }

        public mutating func take(_ fresh: Wrist) {
            wrist = fresh
            wishes = wishes.filter { id, isWanted in
                let told = fresh.place(of: id)
                return fresh.album(id) != nil && !told.isTheirs && (told == .wanted) != isWanted
            }
        }

        public mutating func wish(_ wish: Wish) {
            wishes[wish.album.id] = wish.isWanted
        }

        public func place(of album: String) -> Place {
            let told = wrist.place(of: album)
            guard !told.isTheirs, let isWanted = wishes[album] else { return told }
            return isWanted ? .wanted : .none
        }
    }
}
