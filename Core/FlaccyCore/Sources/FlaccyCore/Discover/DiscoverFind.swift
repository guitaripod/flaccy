import Foundation

extension Discover {

    /// Search over the catalogue on the device: albums and artists by the rules the library is searched by, how well a
    /// name answers first and how well known it is after that. What is searched is folded once.
    public struct Finder: Sendable {
        private let albums: [String]
        private let artists: [String]

        public struct Found: Sendable, Equatable {
            public var artists: [Int] = []
            public var albums: [Int] = []

            public init() {}
        }

        public init(_ world: World) {
            albums = world.catalog.albums.map { LibrarySearch.haystack([$0.title, $0.credit] + $0.also) }
            artists = world.catalog.artists.map { LibrarySearch.haystack([$0.name] + $0.also) }
        }

        /// Up to `artists` artists who have albums here and `albums` albums that answer `text`. An album answers as well as
        /// the best of its names or its artist does, and the better known comes first: an artist's name finds their best
        /// known albums before a box set that carries the name.
        public func found(_ world: World, _ text: String, artists mostArtists: Int, albums mostAlbums: Int) -> Found {
            let query = LibrarySearch.Query(text)
            guard !query.isEmpty else { return Found() }
            var found = Found()
            found.artists = best(artists, query, most: mostArtists) { place in
                guard !world.albums(of: place).isEmpty else { return nil }
                let artist = world.catalog.artists[place]
                return best(query, artist.name, artist.also).map { ($0, world.popularity(place)) }
            }
            found.albums = best(albums, query, most: mostAlbums) { place in
                let album = world.album(place)
                let ranks = [best(query, album.title, album.also, credit: album.credit), query.rank(name: album.credit)]
                return ranks.compactMap(\.self).min().map { ($0, album.popularity) }
            }
            return found
        }

        /// How well what is called `name`, and `also` otherwise, answers by whichever of its names answers best.
        private func best(_ query: LibrarySearch.Query, _ name: String, _ also: [String], credit: String = "") -> LibrarySearch.Rank? {
            ([query.rank(name: name, other: [credit] + also)] + also.map { query.rank(name: $0, other: [credit]) }).compactMap(\.self).min()
        }

        private func best(_ rows: [String], _ query: LibrarySearch.Query, most: Int, rank: (Int) -> (LibrarySearch.Rank, Int)?) -> [Int] {
            rows.indices
                .filter { query.matches(haystack: rows[$0]) }
                .compactMap { place in rank(place).map { (rank: $0.0, popularity: $0.1, place: place) } }
                .sorted { ($0.rank, -$0.popularity, $0.place) < ($1.rank, -$1.popularity, $1.place) }
                .prefix(most)
                .map(\.place)
        }
    }
}
