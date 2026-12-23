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

        public init(_ catalog: Catalog) {
            var byArtist = [[Int]](repeating: [], count: catalog.artists.count)
            var unsigned: [String: [Int]] = [:]
            for (place, album) in catalog.albums.enumerated() {
                for artist in album.artists { byArtist[artist].append(place) }
                if album.artists.isEmpty { unsigned[LibraryKeys.title(album.title), default: []].append(place) }
            }
            var named: [String: [Int]] = [:]
            named.reserveCapacity(catalog.artists.count)
            for (place, artist) in catalog.artists.enumerated() {
                named[LibraryKeys.artist(artist.name), default: []].append(place)
                if !artist.also.isEmpty { named[LibraryKeys.artist(artist.also), default: []].append(place) }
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

        /// The artists whose name has a key; several acts can share a name.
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

        /// The album an artist's key and a title's key name, told from others of the same name by its year when the year
        /// is known. `nil` for an artist is an album by nobody in particular.
        public func find(artist: String?, title: String, year: Int) -> Int? {
            let found: [Int] = if let artist {
                named(artist).flatMap(albums(of:)).filter { isCalled($0, title) }
            } else {
                unsigned[title] ?? []
            }
            return found.min { rank($0, year: year) < rank($1, year: year) }
        }

        /// What tells the album meant from others of its name: how far its year is off, whether it is the album itself
        /// and not a live tape or a single, and how well known it is.
        private func rank(_ place: Int, year: Int) -> (Int, Int, Int, Int) {
            let known = catalog.albums[place]
            let apart = year > 0 && known.year > 0 ? abs(known.year - year) : 0
            return (apart, known.kind == .album ? 0 : 1, -known.popularity, place)
        }

        private func isCalled(_ place: Int, _ title: String) -> Bool {
            let album = catalog.albums[place]
            return LibraryKeys.title(album.title) == title || (!album.also.isEmpty && LibraryKeys.title(album.also) == title)
        }

        public func families(_ place: Int) -> [Family] {
            catalog.families(catalog.albums[place])
        }

        public func isIn(_ place: Int, _ family: Family?) -> Bool {
            guard let family else { return true }
            return catalog.albums[place].genres.contains { catalog.genres[$0].family == family }
        }
    }

    /// How names are compared, by the library's own rules, so an album here and the same one there meet whatever their
    /// spelling. Uncached: the catalogue would push the library's own spellings out of the caches it shares.
    enum LibraryKeys {

        /// What an artist's whole name is compared by; a name of signs alone ("!!!") by the signs.
        static func artist(_ name: String) -> String {
            let key = LibraryHygiene.normalize(name)
            return key.isEmpty ? "\u{1}" + name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : key
        }

        static func title(_ title: String) -> String {
            LibraryHygiene.albumBaseTitle(title, keywords: LibraryHygiene.consolidationKeywords)
        }
    }
}
