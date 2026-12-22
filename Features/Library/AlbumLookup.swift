import FlaccyCore
import FlaccyEngine
import Foundation

/// Finds the album a song, a play or something saved belongs to.
///
/// An album shows its release title without a disc marker and its release credit without guests, so the album title and
/// artist a song carries often spell neither: a song by "Simon & Garfunkel feat. Percy Faith" plays on an album by
/// "Simon & Garfunkel", and "Mellon Collie (Disc 2)" on "Mellon Collie". What was saved or played before 2026-12-22 also
/// names an artist by the lead alone, "Simon", or a compilation by its busiest performer. Comparing names with an album's
/// own therefore loses albums the library holds; every way from a song, a play or something saved asks here instead.
nonisolated enum AlbumLookup {

    /// The album that holds `track`. A song whose file has since moved, or whose copy was folded into a better one, is
    /// found by its names.
    static func album(holding track: Track, in albums: [Album]) -> Album? {
        let holds = { (album: Album) in album.tracks.contains { $0.fileURL == track.fileURL } }
        return albums.first { $0.title == track.albumTitle && holds($0) }
            ?? albums.first(where: holds)
            ?? album(titled: track.albumTitle, by: [track.credit, track.artist], in: albums)
    }

    /// The album called `title` that one of `artists` made or plays on: spelled exactly so, else the same release
    /// under another spelling, else another edition of it. One they made comes before one they only play on.
    static func album(titled title: String, by artists: [String], in albums: [Album]) -> Album? {
        if let exact = albums.first(where: { $0.title == title && artists.contains($0.artist) }) { return exact }
        let keys = Set(artists.map(LibraryHygiene.artistKey))
        return album(titled: title, by: keys, in: albums) { HomeKeys.fold(LibraryHygiene.releaseTitle($0)) }
            ?? album(titled: title, by: keys, in: albums, spelled: LibraryHygiene.consolidationBaseTitle)
    }

    /// The albums `plays` name, in their order and each once, since two discs of a release are one album here, and so are
    /// two songs of one when a guest is on one of them.
    static func albums(named plays: [(albumTitle: String, artist: String)], in albums: [Album]) -> [Album] {
        var seen = Set<Album.ID>()
        return plays
            .compactMap { album(titled: $0.albumTitle, by: [$0.artist], in: albums) }
            .filter { seen.insert($0.id).inserted }
    }

    /// The album a saved `Album.id` names.
    static func album(identifiedBy id: Album.ID, in albums: [Album]) -> Album? {
        if let exact = albums.first(where: { $0.id == id }) { return exact }
        let titled = albums.compactMap { album in
            id.hasPrefix(album.title + "|")
                ? (album: album, artist: Set([LibraryHygiene.artistKey(String(id.dropFirst(album.title.count + 1)))])) : nil
        }
        return (titled.first { isMade(by: $0.artist, $0.album) } ?? titled.first { isPlayed(by: $0.artist, $0.album) })?.album
    }

    /// The album a saved Home key (`HomeKeys.album`) names.
    static func album(filedUnder key: String, in albums: [Album]) -> Album? {
        if let exact = albums.first(where: { HomeKeys.album(title: $0.title, credit: $0.artist) == key }) { return exact }
        guard let separator = key.range(of: HomeKeys.separator) else { return nil }
        return album(titled: String(key[..<separator.lowerBound]), by: [String(key[separator.upperBound...])], in: albums)
    }

    /// An artist's records: the albums credited to them, and the others with a song by them. A composer on a Various
    /// Artists soundtrack is credited with no album at all, so their page is made of the second kind. Mirrors
    /// `artist_albums` in the Linux client.
    static func records(of artist: String, in albums: [Album]) -> (credited: [Album], appearsOn: [Album]) {
        let key = ArtistNames.key(artist)
        var credited: [Album] = []
        var appearsOn: [Album] = []
        for album in albums {
            if ArtistNames.key(album.artist) == key {
                credited.append(album)
            } else if album.tracks.contains(where: { ArtistNames.key($0.artist) == key }) {
                appearsOn.append(album)
            }
        }
        return (credited, appearsOn)
    }

    private static func album(
        titled title: String, by artistKeys: Set<String>, in albums: [Album], spelled spelling: (String) -> String
    ) -> Album? {
        let wanted = spelling(title)
        guard !wanted.isEmpty else { return nil }
        let titled = albums.filter { spelling($0.title) == wanted }
        return titled.first { isMade(by: artistKeys, $0) } ?? titled.first { isPlayed(by: artistKeys, $0) }
    }

    private static func isMade(by artistKeys: Set<String>, _ album: Album) -> Bool {
        artistKeys.contains(LibraryHygiene.artistKey(album.artist))
    }

    private static func isPlayed(by artistKeys: Set<String>, _ album: Album) -> Bool {
        album.tracks.contains { track in
            artistKeys.contains(LibraryHygiene.artistKey(track.artist)) || artistKeys.contains(LibraryHygiene.artistKey(track.credit))
        }
    }
}

nonisolated extension ArtistNames {

    /// The keys of everyone on `album`: the artist it is credited to and each performer on its songs.
    static func keys(on album: Album) -> Set<String> {
        var credits = Set(album.tracks.map(\.artist))
        credits.insert(album.artist)
        return Set(credits.map(key))
    }
}

extension LibraryProviding {

    /// The album a song is filed under in the library as it stands, or nil once the song has left it.
    func album(holding track: Track) -> Album? {
        AlbumLookup.album(holding: track, in: albums)
    }
}
