import Foundation

/// Holds the library against Discover's catalogue. What is worked out here stays here: Discover asks no server about the
/// person or their music.
///
/// Mirrored in Rust as `linux/library/src/discover.rs`; both halves are pinned by the same cases.
public enum DiscoverLibrary {

    /// How often somebody played what is credited one way.
    public struct Plays: Sendable, Hashable {
        public var credit: String
        public var all: Int
        /// Of those, how many came in the last ninety days.
        public var recent: Int

        public init(credit: String, all: Int, recent: Int) {
            self.credit = credit
            self.all = all
            self.recent = recent
        }
    }

    /// An album as the library lists it.
    public struct Shelved: Sendable, Hashable {
        public var title: String
        public var artist: String
        /// The year or the date its files give.
        public var year: String?
        public var songs: Int

        public init(title: String, artist: String, year: String?, songs: Int) {
            self.title = title
            self.artist = artist
            self.year = year
            self.songs = songs
        }
    }

    /// The keys the artist of a credit may be known by, the fullest first: "Simon & Garfunkel" is looked for before
    /// "Simon", and "deadmau5 & Kaskade", whom nobody lists together, is found as deadmau5.
    public static func names(_ credit: String) -> [String] {
        let act = ArtistNames.act(credit)
        let whole = Discover.Names.artist(act)
        let lead = Discover.Names.artist(LibraryHygiene.primaryArtist(act))
        return lead == whole ? [whole] : [whole, lead]
    }

    /// What Discover needs to know of the person: their albums, and everyone they have songs or plays of. `wanted`, `held`
    /// and `dismissed` are albums' ids.
    public static func known(albums: [Shelved], plays: [Plays], wanted: Set<String>, held: Set<String> = [], dismissed: Set<String>) -> Discover.Library {
        var heard: [[String]: Discover.Heard] = [:]
        var owned: [Discover.Owned] = []
        owned.reserveCapacity(albums.count)
        for album in albums {
            let names = names(album.artist)
            heard[names, default: Discover.Heard(names: names)].songs += album.songs
            owned.append(Discover.Owned(names: names, title: Discover.Names.title(album.title), year: album.year.flatMap { Int($0.prefix(4)) } ?? 0, songs: album.songs))
        }
        for played in plays {
            let names = names(played.credit)
            var known = heard[names] ?? Discover.Heard(names: names)
            known.plays += played.all
            known.recent += played.recent
            heard[names] = known
        }
        return Discover.Library(heard: heard.values.sorted { $0.names.lexicographicallyPrecedes($1.names) }, owned: owned, wanted: wanted, held: held, dismissed: dismissed)
    }

    /// Where the catalogue has the album a title and a credit name, as a Wantlist line or an artist's page has them.
    public static func find(_ world: Discover.World, title: String, credit: String, year: Int = 0) -> Int? {
        let title = Discover.Names.title(title)
        return names(credit).lazy.compactMap { world.find(artist: $0, title: title, year: year) }.first ?? world.find(artist: nil, title: title, year: year)
    }

    /// Whether a title and a credit name the album at `place`. Most titles are told apart without looking for them.
    public static func names(_ world: Discover.World, _ place: Int, title: String, credit: String, year: Int) -> Bool {
        world.isCalled(place, Discover.Names.title(title)) && find(world, title: title, credit: credit, year: year) == place
    }

    /// Where the catalogue has an artist: by their MusicBrainz id when it is known, or else by their whole name.
    public static func artist(_ world: Discover.World, named name: String, id: String?) -> Int? {
        id.flatMap(world.artist(id:)) ?? world.artist(Discover.Names.artist(name))
    }
}
