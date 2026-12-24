import FlaccyCore
import Foundation

/// One row of the Library's Genres list: the genre's name, how much of the
/// library it holds, and the covers of its biggest albums for its mosaic.
nonisolated struct GenreItem: Hashable, Sendable {
    let key: String
    let name: String
    let albumCount: Int
    let songCount: Int
    let covers: [Cover]

    nonisolated struct Cover: Hashable, Sendable {
        let title: String
        let artist: String
    }

    nonisolated static func == (lhs: GenreItem, rhs: GenreItem) -> Bool {
        lhs.key == rhs.key
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(key)
    }

    /// Whether a row showing `self` must be drawn again to show `other`.
    nonisolated func drawsDifferently(from other: GenreItem) -> Bool {
        name != other.name || albumCount != other.albumCount || songCount != other.songCount || covers != other.covers
    }
}

/// The library seen by genre, on every Apple client: the album genre the album
/// page shows, grouped by the shared `Genres` rules so the Linux client lists
/// the same genres with the same albums.
nonisolated enum LibraryGenres {

    /// Every genre in `albums`, in the reader's alphabetical order.
    static func items(_ albums: [Album]) -> [GenreItem] {
        let items = Genres.group(albums.map(entry)).map { group in
            item(key: group.key, name: group.name, albums: group.members.map { albums[$0] })
        }
        return LibraryCollation.current.sorted(items) { [$0.name, $0.key] }
    }

    /// The genre `key` names as it stands in `albums` now, or nil once no album carries it.
    static func genre(key: String, in albums: [Album]) -> (item: GenreItem, albums: [Album])? {
        guard let group = Genres.group(albums.map(entry)).first(where: { $0.key == key }) else { return nil }
        let members = ordered(group.members.map { albums[$0] })
        return (item(key: group.key, name: group.name, albums: members), members)
    }

    /// The genre's songs as Play queues them: album by album in page order,
    /// each album in its own order, one copy of a song when Clean Library is on.
    static func tracks(of albums: [Album]) -> [Track] {
        CleanLibrarySetting.uniquePool(albums.flatMap(\.tracks))
    }

    /// A genre page's albums: by artist, then year, then title, in the reader's alphabetical order.
    static func ordered(_ albums: [Album]) -> [Album] {
        LibraryCollation.current.sorted(albums) { [$0.artist, $0.year ?? "", $0.title] }
    }

    private static func item(key: String, name: String, albums: [Album]) -> GenreItem {
        let biggest = albums.sorted { $0.tracks.count > $1.tracks.count }
        let covers = PlaylistCover.mosaicAlbums(biggest.map { (title: $0.title, artist: $0.artist) })
        return GenreItem(
            key: key,
            name: name,
            albumCount: albums.count,
            songCount: tracks(of: albums).count,
            covers: covers.map { GenreItem.Cover(title: $0.title, artist: $0.artist) }
        )
    }

    /// What the shared rules need of an album: its genre tag and everyone
    /// credited on it, so a tag that only names one of them is not a genre.
    private static func entry(_ album: Album) -> Genres.Album {
        var artists = [album.artist]
        for track in album.tracks where !artists.contains(track.artist) {
            artists.append(track.artist)
        }
        return Genres.Album(tag: album.genre, artists: artists)
    }
}

/// The words of the Genres pages on every Apple client.
nonisolated enum GenreCopy {
    static var genres: String { String(localized: "Genres") }
    static var genre: String { String(localized: "Genre") }
    static var artwork: String { String(localized: "Genre artwork") }
    static var sortTooltip: String { String(localized: "Sort genres") }
    static var emptyTitle: String { String(localized: "No Genres Yet") }
    static var emptyMessage: String {
        String(localized: "Albums gather here by genre once they have one, from their own tags or from Last.fm.")
    }

    static func size(albums: Int, songs: Int) -> String {
        String(localized: "\(albums) albums · \(songs) songs").dotsKept
    }
}
