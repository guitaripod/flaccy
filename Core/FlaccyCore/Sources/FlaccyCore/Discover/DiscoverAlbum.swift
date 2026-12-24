import Foundation

/// What a person might own next, and whether it is any good. `docs/DISCOVER.md` is the design; everything here is mirrored
/// in Rust under `linux/shared/src/discover`, and both halves replay `Fixtures/discover-golden.json`.
public enum Discover {}

extension Discover {

    /// The sorts of music the chips and the filters offer. The order here is the order they stand in for someone whose
    /// own music says nothing yet.
    public enum Family: String, CaseIterable, Codable, Sendable, Comparable {
        case rock, pop, hiphop, alternative, electronic, soul, metal, jazz, folk, punk, country, classical, latin, blues, reggae, world, soundtrack

        private static let places = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

        public static func < (one: Family, other: Family) -> Bool {
            places[one, default: 0] < places[other, default: 0]
        }
    }

    /// What sort of release it is, by the letter the catalogue writes it as.
    public enum Kind: String, CaseIterable, Sendable, Comparable {
        case album = "a"
        case ep = "e"
        case live = "l"
        case compilation = "c"
        case soundtrack = "s"
        case mixtape = "m"
        case remix = "r"

        private static let places = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

        public static func < (one: Kind, other: Kind) -> Bool {
            places[one, default: 0] < places[other, default: 0]
        }

        /// Whether it is one of the records an artist is judged by, which the personal shelves pick from: not a live
        /// tape, a hits collection or a set of remixes.
        public var isAWork: Bool {
            self == .album || self == .mixtape || self == .soundtrack
        }
    }

    /// An album as Discover lists it. `artists` and `genres` are places in the catalogue's lists.
    public struct Album: Sendable, Hashable {
        /// "Q46529" for one with a Wikidata item, "a1109714933" for one only Apple's stores name.
        public var id: String
        public var title: String
        /// What else it is called: its title in the letters of its own language, "The White Album", the name it has in
        /// another country.
        public var also: [String]
        /// Who it is by, as the record words it.
        public var credit: String
        public var artists: [Int]
        /// "2007-10-10", "2007-10" or "2007"; empty when nobody knows.
        public var date: String
        public var kind: Kind
        public var genres: [Int]
        /// The critics out of 100, 0 when too few of them wrote.
        public var score: Int
        /// How many reviews the score stands on.
        public var reviews: Int
        /// How well known it is among the albums here, 100 the best known.
        public var popularity: Int
        /// How many songs it has, 0 when nobody counted.
        public var songs: Int
        /// Its id in Apple's stores, 0 when it has none.
        public var apple: Int64
        /// The cover's place on Apple's picture servers; `Discover.cover` writes it out.
        public var art: String
        /// The colour the cover is mostly in, as 0xRRGGBB.
        public var colour: UInt32

        public init(
            id: String = "", title: String = "", also: [String] = [], credit: String = "", artists: [Int] = [], date: String = "", kind: Kind = .album,
            genres: [Int] = [], score: Int = 0, reviews: Int = 0, popularity: Int = 0, songs: Int = 0, apple: Int64 = 0, art: String = "", colour: UInt32 = 0
        ) {
            self.id = id
            self.title = title
            self.also = also
            self.credit = credit
            self.artists = artists
            self.date = date
            self.kind = kind
            self.genres = genres
            self.score = score
            self.reviews = reviews
            self.popularity = popularity
            self.songs = songs
            self.apple = apple
            self.art = art
            self.colour = colour
        }

        /// Whether only Apple's store has it, and not the catalogue.
        public var isOnlyApples: Bool { id.hasPrefix("a") }

        /// Its title and everything else it is called.
        public var names: [String] { [title] + also }

        /// The year it came out, 0 when nobody knows.
        public var year: Int {
            Int(date.prefix(4)) ?? 0
        }

        /// The decade it came out in, "1970" for the seventies, 0 when nobody knows.
        public var decade: Int {
            year / 10 * 10
        }

        /// Whether it is still to come on `today`, a full date. One with a month or a year alone is to come until that
        /// month or year has passed.
        public func isComing(_ today: String) -> Bool {
            guard !date.isEmpty, date.utf8.count <= today.utf8.count else { return false }
            let now = today.prefix(date.count)
            return date.utf8.count == 10 ? date > now : date >= now
        }

        /// The score it is ranked by: its own drawn towards the usual one by how little it stands on, so three kind
        /// reviews do not lead a year. 0 when too few critics wrote.
        public var standing: Double {
            score == 0 ? 0 : Discover.weighted(score: score, reviews: reviews)
        }
    }

    /// `score` as if six more critics had given the usual 77.
    static func weighted(score: Int, reviews: Int) -> Double {
        let (usual, standIn) = (77.0, 6.0)
        return (Double(score) * Double(reviews) + usual * standIn) / (Double(reviews) + standIn)
    }

    /// An artist heard with another one, by place in the catalogue, and how closely out of 99.
    public struct Neighbour: Sendable, Hashable {
        public var artist: Int
        public var closeness: Int

        public init(artist: Int, closeness: Int) {
            self.artist = artist
            self.closeness = closeness
        }
    }

    /// Someone who makes the albums.
    public struct Artist: Sendable, Hashable {
        /// The MusicBrainz id.
        public var id: String
        public var name: String
        /// What else they are or were called: "Snoop Lion", a name in other letters.
        public var also: [String]
        /// Who is heard with them, the closest first.
        public var near: [Neighbour]

        public init(id: String = "", name: String = "", also: [String] = [], near: [Neighbour] = []) {
            self.id = id
            self.name = name
            self.also = also
            self.near = near
        }

        /// Their name and everything else they are called.
        public var names: [String] { [name] + also }
    }

    public struct Genre: Sendable, Hashable {
        public var name: String
        public var family: Family?

        public init(name: String, family: Family?) {
            self.name = name
            self.family = family
        }
    }

    /// A prize with the albums that won it, the newest first.
    public struct Prize: Sendable, Hashable {
        public var key: String
        public var title: String
        public var family: Family?
        public var albums: [Int]

        public init(key: String, title: String, family: Family?, albums: [Int]) {
            self.key = key
            self.title = title
            self.family = family
            self.albums = albums
        }
    }

    /// An album's place in a ranking is where it stands in the list.
    public struct Placed: Sendable, Hashable {
        public var album: Int
        /// The place it had the time before, the first being 1; 0 when it had none.
        public var was: Int

        public init(album: Int, was: Int) {
            self.album = album
            self.was = was
        }
    }
}
