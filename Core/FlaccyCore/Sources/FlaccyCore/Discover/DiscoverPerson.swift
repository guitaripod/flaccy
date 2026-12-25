import Foundation

extension Discover {

    /// An artist as the person's own music and listening know them.
    public struct Heard: Sendable, Hashable {
        /// The keys their name may be known by here, the fullest first, so "Simon & Garfunkel" is looked for before
        /// "Simon".
        public var names: [String]
        /// How many songs of theirs the library has.
        public var songs: Int
        /// How many plays they ever had.
        public var plays: Int
        /// How many of those came in the last ninety days.
        public var recent: Int

        public init(names: [String], songs: Int = 0, plays: Int = 0, recent: Int = 0) {
            self.names = names
            self.songs = songs
            self.plays = plays
            self.recent = recent
        }
    }

    /// An album in the library.
    public struct Owned: Sendable, Hashable {
        /// The keys of its artist, the fullest first.
        public var names: [String]
        /// What its title is compared by.
        public var title: Title
        /// The year its files give, 0 when they give none.
        public var year: Int
        public var songs: Int

        public init(names: [String], title: Title, year: Int, songs: Int) {
            self.names = names
            self.title = title
            self.year = year
            self.songs = songs
        }
    }

    /// What Discover needs to know of someone, as the client gathers it.
    public struct Library: Sendable, Hashable {
        public var heard: [Heard]
        public var owned: [Owned]
        /// The ids of albums on the Wantlist, of those they said they own elsewhere and of those said no to.
        public var wanted: Set<String>
        public var held: Set<String>
        public var dismissed: Set<String>

        public init(heard: [Heard] = [], owned: [Owned] = [], wanted: Set<String> = [], held: Set<String> = [], dismissed: Set<String> = []) {
            self.heard = heard
            self.owned = owned
            self.wanted = wanted
            self.held = held
            self.dismissed = dismissed
        }
    }

    /// Where an artist of the catalogue stands with the person.
    public struct Standing: Sendable, Hashable {
        /// How much they mean, from their plays and their songs.
        public var weight = 0.0
        public var recent = 0
        public var plays = 0
        public var songs = 0

        /// What an artist means to someone: every play counts less than the one before, one of late as four, and a shelf
        /// full of songs says something too.
        fileprivate mutating func weigh() {
            weight = log(1 + Double(plays) + 3 * Double(recent)) + 0.6 * log(1 + Double(songs))
        }
    }

    /// Where an album stands with the person, the strongest that is true.
    public enum Place: Sendable, Hashable {
        case owned
        /// The person said they own it, on a disc or somewhere else the library does not see.
        case held
        /// Only this many of its songs are in the library.
        case part(Int)
        case wanted
        case none

        /// Whether the whole album is theirs, in the library or elsewhere.
        public var isTheirs: Bool { self == .owned || self == .held }
    }

    /// What a person's own library and listening say, held against the catalogue on their device. Nothing here is ever
    /// sent anywhere.
    public struct Person: Sendable, Equatable {
        public internal(set) var artists: [Int: Standing] = [:]
        /// How many songs of each album the library has.
        public internal(set) var owned: [Int: Int] = [:]
        public internal(set) var wanted: Set<Int> = []
        /// The albums they said they own elsewhere.
        public internal(set) var held: Set<Int> = []
        public internal(set) var dismissed: Set<Int> = []
        /// The families of their music, the most played first.
        public internal(set) var families: [Family] = []

        /// How many artists the catalogue must know before it can say what suits someone.
        public static let fewestArtists = 3

        /// Somebody nothing is known of.
        public init() {}

        public init(_ world: World, _ library: Library) {
            owned = Self.songsOfEach(world, library.owned)
            held = Set(library.held.compactMap(world.place))
            for heard in library.heard {
                guard let artist = artist(world, heard.names) else { continue }
                artists[artist, default: Standing()].recent += heard.recent
                artists[artist, default: Standing()].plays += heard.plays
                artists[artist, default: Standing()].songs += heard.songs
            }
            for artist in artists.keys { artists[artist]?.weigh() }
            wanted = Set(library.wanted.compactMap(world.place))
            dismissed = Set(library.dismissed.compactMap(world.place))
            families = ranked(world)
        }

        /// How many songs of each album the library has: as many as the fullest edition there, and those of both halves where
        /// a double album is filed as two.
        private static func songsOfEach(_ world: World, _ shelf: [Owned]) -> [Int: Int] {
            struct Name: Hashable { let place: Int, base: String }
            var byName: [Name: Int] = [:]
            for album in shelf {
                let named = album.names.lazy.compactMap { world.find(artist: $0, title: album.title, year: album.year) }.first
                guard let place = named ?? world.find(artist: nil, title: album.title, year: album.year) else { continue }
                byName[Name(place: place, base: album.title.base), default: 0] = max(byName[Name(place: place, base: album.title.base)] ?? 0, album.songs)
            }
            return Dictionary(byName.map { ($0.key.place, $0.value) }, uniquingKeysWith: +)
        }

        /// The artist the first known of these names means to this person: of several who share one, the one whose
        /// albums they have, else the best known.
        private func artist(_ world: World, _ names: [String]) -> Int? {
            for name in names {
                let named = world.named(name)
                if named.count > 1 {
                    let counted = named.map { artist in (count: world.albums(of: artist).count(where: has), popularity: world.popularity(artist), artist: artist) }
                    if let mine = counted.max(by: <), mine.count > 0 { return mine.artist }
                }
                if let artist = world.artist(name) { return artist }
            }
            return nil
        }

        /// The families of the artists they play, each artist's weight shared out over what their albums are filed under.
        private func ranked(_ world: World) -> [Family] {
            var sums: [Family: Double] = [:]
            for (artist, known) in artists.sorted(by: { $0.key < $1.key }) {
                var mine: [Family: Int] = [:]
                for album in world.albums(of: artist) {
                    for family in world.families(album) { mine[family, default: 0] += 1 }
                }
                let all = mine.values.reduce(0, +)
                for (family, count) in mine { sums[family, default: 0] += known.weight * Double(count) / Double(all) }
            }
            return sums.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        }

        /// Whether there is enough to go on.
        public var isKnown: Bool {
            artists.count >= Self.fewestArtists
        }

        public func place(_ world: World, _ album: Int) -> Place {
            let songs = owned[album]
            if let songs, !isPart(songs, world.album(album)) { return .owned }
            if held.contains(album) { return .held }
            return songs.map(Place.part) ?? (wanted.contains(album) ? .wanted : .none)
        }

        /// Whether they have it or some of it, in the library or elsewhere.
        public func has(_ album: Int) -> Bool {
            owned[album] != nil || held.contains(album)
        }

        /// Whether a personal shelf may offer it: not theirs, not on the Wantlist and not said no to.
        public func mayBeOffered(_ album: Int) -> Bool {
            !has(album) && !wanted.contains(album) && !dismissed.contains(album)
        }

        /// Notes that an album went on the Wantlist or came off it, ahead of the library being held against the catalogue
        /// again.
        public mutating func want(_ album: Int, _ isWanted: Bool) {
            if isWanted {
                wanted.insert(album)
                held.remove(album)
            } else {
                wanted.remove(album)
            }
        }

        /// Notes that they said they own an album elsewhere, which it is then no longer wanted for, or took that back.
        public mutating func hold(_ album: Int, _ isHeld: Bool) {
            if isHeld {
                held.insert(album)
                wanted.remove(album)
            } else {
                held.remove(album)
            }
        }

        /// Notes that an album was said no to, or that this was taken back.
        public mutating func dismiss(_ album: Int, _ isDismissed: Bool) {
            if isDismissed { dismissed.insert(album) } else { dismissed.remove(album) }
        }

        /// Whether the library has so little of an album that it is a few songs of it and not the album: under two
        /// thirds, since editions differ by a few.
        private func isPart(_ songs: Int, _ album: Album) -> Bool {
            songs * 3 < album.songs * 2
        }
    }
}
