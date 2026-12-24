import Foundation

extension Discover {

    /// The catalogue made ready to be asked: whose albums are whose, and who a name belongs to. The same for everybody.
    public struct World: Sendable {
        public let catalog: Catalog
        private let byArtist: [[Int]]
        private let named: [String: [Int]]
        /// Albums by nobody in particular, by title.
        private let unsigned: [String: [Int]]
        private let byID: [String: Int]
        /// What the titles asked about are compared by. A library asks about those of its artists again and again.
        private let bases = SpellingAnswers(Names.base)

        public init(_ catalog: Catalog) {
            var byArtist = [[Int]](repeating: [], count: catalog.artists.count)
            var unsigned: [String: [Int]] = [:]
            for (place, album) in catalog.albums.enumerated() {
                for artist in album.artists { byArtist[artist].append(place) }
                guard album.artists.isEmpty else { continue }
                for name in Set(album.names.map(Names.base)) { unsigned[name, default: []].append(place) }
            }
            var named: [String: [Int]] = [:]
            named.reserveCapacity(catalog.artists.count)
            for (place, artist) in catalog.artists.enumerated() {
                for name in Set(artist.names.map(Names.artist)) { named[name, default: []].append(place) }
            }
            self.catalog = catalog
            self.byArtist = byArtist
            self.unsigned = unsigned
            self.named = named
            byID = catalog.places
        }

        public func album(_ place: Int) -> Album {
            catalog.albums[place]
        }

        /// Where the album with an id stands.
        public func place(_ id: String) -> Int? {
            byID[id]
        }

        /// An artist's albums, the best known first.
        public func albums(of artist: Int) -> [Int] {
            byArtist[artist]
        }

        /// The artists a name with this key may mean; several acts can share one.
        func named(_ key: String) -> [Int] {
            named[key] ?? []
        }

        /// How well known an artist is: as well as their best-known album.
        public func popularity(_ artist: Int) -> Int {
            byArtist[artist].map { catalog.albums[$0].popularity }.max() ?? 0
        }

        /// Where the artist with a MusicBrainz id stands.
        public func artist(id: String) -> Int? {
            catalog.artists.firstIndex { $0.id == id }
        }

        /// The artist a name most likely means: the best known of those who share it.
        public func artist(_ key: String) -> Int? {
            named(key).max { (popularity($0), $1) < (popularity($1), $0) }
        }

        /// The album an artist's key and a title name, told from others the title may mean by how it is spelled and by its
        /// year when the year is known. `nil` for an artist is an album by nobody in particular.
        public func find(artist: String?, title: Title, year: Int) -> Int? {
            let among = artist.map { named($0).flatMap(albums(of:)) } ?? unsigned[title.base] ?? []
            return among.compactMap { rank($0, title, year) }.min(by: <)?.4
        }

        /// Whether a title may name the album at `place`, whoever it is by.
        func isCalled(_ place: Int, _ title: Title) -> Bool {
            match(catalog.albums[place], title) != nil
        }

        /// What tells the album meant from others the title may mean: how the title names it, how far its year is off,
        /// whether it is the album itself and not a live tape or a single, and how well known it is.
        private func rank(_ place: Int, _ title: Title, _ year: Int) -> (Match, Int, Int, Int, Int)? {
            let known = catalog.albums[place]
            guard let match = match(known, title) else { return nil }
            return (match, year > 0 && known.year > 0 ? abs(known.year - year) : 0, known.kind == .album ? 0 : 1, -known.popularity, place)
        }

        /// How a title names an album: by its own name, by another, by the two together as in "Weezer (The Blue Album)", or
        /// by one half of a double title.
        private func match(_ album: Album, _ title: Title) -> Match? {
            func read(_ name: String, alike: Match, otherwise: Match) -> Match? {
                guard bases(name) == title.base else { return nil }
                return Names.exact(name) == title.exact ? alike : otherwise
            }
            let own = read(album.title, alike: .exact, otherwise: .base)
            let others = album.also.flatMap { [$0, "\(album.title) \($0)"] }.map { read($0, alike: .exactOther, otherwise: .baseOther) }
            if let match = ([own] + others).compactMap(\.self).min() { return match }
            let halves = album.title.split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return halves.count == 2 && halves.contains { $0.unicodeScalars.count >= Self.half && bases($0) == title.base } ? .half : nil
        }

        /// How a title names an album, the surest first: spelled alike, by its own name or another of its names, as another
        /// edition or another way to write one of them, or as one half of a double title, as "The Love Below" is.
        private enum Match: Int, Comparable {
            case exact, exactOther, base, baseOther, half

            static func < (one: Match, other: Match) -> Bool { one.rawValue < other.rawValue }
        }

        /// The fewest letters a half of a double title has to name the album: "39" is no name for "39/Smooth".
        private static let half = 4

        public func families(_ place: Int) -> [Family] {
            catalog.families(catalog.albums[place])
        }

        public func isIn(_ place: Int, _ family: Family?) -> Bool {
            guard let family else { return true }
            return catalog.albums[place].genres.contains { catalog.genres[$0].family == family }
        }

        /// How many albums there are of a family, or of all without one.
        public func count(in family: Family?) -> Int {
            catalog.albums.indices.count { isIn($0, family) }
        }
    }
}
