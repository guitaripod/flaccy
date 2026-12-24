import Foundation

extension Discover {

    /// The catalogue: every album Discover knows, who made it and who is heard with whom. It is one text the same for
    /// everybody, read whole on the device, so picking what suits a person asks no server anything.
    ///
    /// The first line names the format and the day; every other line is one thing, its fields divided by tabs, and its
    /// first field says what it is. Lists come before what points into them, and a place in a list is how it is pointed
    /// at. `linux/shared/src/discover/catalog.rs` has an example.
    ///
    /// The day's feed and a country's charts are the same text with a few hundred albums and the lists that rank them.
    /// `merge` lays them over the catalogue.
    public struct Catalog: Sendable, Equatable {
        /// The day it was made.
        public var date: String
        public var genres: [Genre]
        public var artists: [Artist]
        /// The best known first.
        public var albums: [Album]
        public var prizes: [Prize]
        /// Rankings by what they are of: "trending", "bestsellers", "mostplayed".
        public var lists: [String: [Placed]]

        public init(date: String = "", genres: [Genre] = [], artists: [Artist] = [], albums: [Album] = [], prizes: [Prize] = [], lists: [String: [Placed]] = [:]) {
            self.date = date
            self.genres = genres
            self.artists = artists
            self.albums = albums
            self.prizes = prizes
            self.lists = lists
        }

        /// Reads the text, `nil` when it is not a catalogue this version knows. A line of a sort it does not know is
        /// passed over, and so is a place that points at nothing.
        public init?(text: Data) {
            self.init()
            let isRead = text.withUnsafeBytes { bytes in read(bytes.bindMemory(to: UInt8.self)) }
            guard isRead else { return nil }
        }

        private mutating func read(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
            var line = Line(bytes: bytes)
            guard line.next(), line.text(0) == "flaccy-discover", line.text(1) == "1", line.count > 2 else { return false }
            date = line.text(2)
            while line.next() {
                switch line.kind {
                case UInt8(ascii: "g"):
                    guard line.count > 2 else { return false }
                    genres.append(Genre(name: line.text(2), family: Family(rawValue: line.text(1))))
                case UInt8(ascii: "a"):
                    guard line.count > 3 else { return false }
                    artists.append(Artist(
                        id: line.text(1), name: line.text(2), also: line.names(4), near: line.pairs(3).map { Neighbour(artist: $0, closeness: $1) }
                    ))
                case UInt8(ascii: "r"):
                    guard let album = album(line) else { return false }
                    albums.append(album)
                case UInt8(ascii: "p"):
                    guard line.count > 4 else { return false }
                    prizes.append(Prize(key: line.text(1), title: line.text(3), family: Family(rawValue: line.text(2)), albums: line.places(4, below: albums.count)))
                case UInt8(ascii: "l"):
                    guard line.count > 2 else { return false }
                    lists[line.text(1)] = line.pairs(2).filter { $0.0 < albums.count }.map { Placed(album: $0, was: $1) }
                default:
                    break
                }
            }
            let known = artists.count
            for place in artists.indices where artists[place].near.contains(where: { $0.artist >= known }) {
                artists[place].near.removeAll { $0.artist >= known }
            }
            return true
        }

        private func album(_ line: Line) -> Album? {
            guard line.count > 14 else { return nil }
            let artists = line.places(4, below: artists.count)
            return Album(
                id: line.text(1),
                title: line.text(2),
                also: line.names(15),
                credit: line.isEmpty(3) ? joined(artists) : line.text(3),
                artists: artists,
                date: line.text(5),
                kind: Kind(rawValue: line.text(6)) ?? .album,
                genres: line.places(7, below: genres.count),
                score: line.number(8),
                reviews: line.number(9),
                popularity: line.number(10),
                songs: line.number(11),
                apple: Int64(line.number(12)),
                art: line.text(13),
                colour: UInt32(line.text(14), radix: 16) ?? 0
            )
        }

        private func joined(_ artists: [Int]) -> String {
            artists.count == 1 ? self.artists[artists[0]].name : artists.map { self.artists[$0].name }.joined(separator: " & ")
        }

        /// Lays a newer, smaller one over this: its albums take the place of the same ones here or join them, and so do
        /// its lists. Who is heard with whom stays as it is here.
        public mutating func merge(_ newer: Catalog) {
            var knownGenres = Dictionary(genres.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { _, last in last })
            let genrePlaces = newer.genres.map { genre in
                Self.place(of: genre.name, in: &knownGenres) {
                    genres.append(genre)
                    return genres.count - 1
                }
            }
            var knownArtists = Dictionary(artists.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { _, last in last })
            let artistPlaces = newer.artists.map { artist in
                Self.place(of: artist.id, in: &knownArtists) {
                    artists.append(Artist(id: artist.id, name: artist.name, also: artist.also))
                    return artists.count - 1
                }
            }
            var knownAlbums = places
            var albumPlaces: [Int] = []
            albumPlaces.reserveCapacity(newer.albums.count)
            for var album in newer.albums {
                album.genres = album.genres.map { genrePlaces[$0] }
                album.artists = album.artists.map { artistPlaces[$0] }
                let place = Self.place(of: album.id, in: &knownAlbums) {
                    albums.append(album)
                    return albums.count - 1
                }
                albums[place] = album
                albumPlaces.append(place)
            }
            for (key, list) in newer.lists {
                lists[key] = list.map { Placed(album: albumPlaces[$0.album], was: $0.was) }
            }
        }

        private static func place(of key: String, in known: inout [String: Int], adding: () -> Int) -> Int {
            if let place = known[key] { return place }
            let place = adding()
            known[key] = place
            return place
        }

        /// Where each album stands, by its id.
        public var places: [String: Int] {
            Dictionary(albums.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { _, last in last })
        }

        /// The families an album belongs to, each once, in its genres' order.
        public func families(_ album: Album) -> [Family] {
            var found: [Family] = []
            for genre in album.genres where genre < genres.count {
                if let family = genres[genre].family, !found.contains(family) { found.append(family) }
            }
            return found
        }
    }
}

/// Steps through the lines of the text, each cut at its tabs without copying any of it.
private struct Line {

    private let bytes: UnsafeBufferPointer<UInt8>
    private var at = 0
    private var fields: [Range<Int>] = []

    init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
        fields.reserveCapacity(20)
    }

    var count: Int { fields.count }

    /// The letter a line of one letter's sort opens with, 0 for any other.
    var kind: UInt8 {
        fields[0].count == 1 ? bytes[fields[0].lowerBound] : 0
    }

    mutating func next() -> Bool {
        fields.removeAll(keepingCapacity: true)
        guard at < bytes.count else { return false }
        var start = at
        while at < bytes.count, bytes[at] != UInt8(ascii: "\n") {
            if bytes[at] == UInt8(ascii: "\t") {
                fields.append(start..<at)
                start = at + 1
            }
            at += 1
        }
        fields.append(start..<at)
        at += 1
        return true
    }

    func isEmpty(_ field: Int) -> Bool {
        field >= fields.count || fields[field].isEmpty
    }

    func text(_ field: Int) -> String {
        guard field < fields.count else { return "" }
        return String(decoding: UnsafeBufferPointer(rebasing: bytes[fields[field]]), as: UTF8.self)
    }

    /// The other names of an album or an artist, one sign between them that no name has.
    func names(_ field: Int) -> [String] {
        guard !isEmpty(field) else { return [] }
        return bytes[fields[field]].split(separator: 0x1f).map { String(decoding: $0, as: UTF8.self) }
    }

    func number(_ field: Int) -> Int {
        guard field < fields.count else { return 0 }
        return Self.number(bytes[fields[field]]) ?? 0
    }

    /// The numbers of a field below `limit`: "0 3 17".
    func places(_ field: Int, below limit: Int) -> [Int] {
        guard !isEmpty(field) else { return [] }
        return bytes[fields[field]].split(separator: UInt8(ascii: " ")).compactMap { Self.number($0) }.filter { $0 < limit }
    }

    /// The pairs of a field: "17:3 204:0".
    func pairs(_ field: Int) -> [(Int, Int)] {
        guard !isEmpty(field) else { return [] }
        return bytes[fields[field]].split(separator: UInt8(ascii: " ")).compactMap { pair in
            guard let colon = pair.firstIndex(of: UInt8(ascii: ":")), let one = Self.number(pair[..<colon]), let other = Self.number(pair[(colon + 1)...]) else { return nil }
            return (one, other)
        }
    }

    private static func number(_ digits: Slice<UnsafeBufferPointer<UInt8>>) -> Int? {
        guard !digits.isEmpty, digits.count < 19 else { return nil }
        var number = 0
        for digit in digits {
            guard digit >= UInt8(ascii: "0"), digit <= UInt8(ascii: "9") else { return nil }
            number = number * 10 + Int(digit - UInt8(ascii: "0"))
        }
        return number
    }
}
