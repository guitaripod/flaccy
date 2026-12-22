import FlaccyCore
import Foundation

/// Finds the album a song or a play belongs to.
///
/// An album shows its release title without a disc marker and the lead of the artist most of its songs are by, so the
/// album title and artist a song carries often spell neither: "Noriko Matsueda & Takahito Eguchi" plays on an album
/// filed under "Noriko Matsueda", and "Mellon Collie (Disc 2)" on "Mellon Collie". Comparing a song's own names with
/// an album's therefore loses albums the library holds; every way from a song to its album asks here instead.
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
    /// under another spelling, else another edition of it.
    static func album(titled title: String, by artists: [String], in albums: [Album]) -> Album? {
        if let exact = albums.first(where: { $0.title == title && artists.contains($0.artist) }) { return exact }
        let keys = Set(artists.map(LibraryHygiene.artistKey))
        return album(titled: title, by: keys, in: albums) { HomeKeys.fold(LibraryHygiene.releaseTitle($0)) }
            ?? album(titled: title, by: keys, in: albums, spelled: LibraryHygiene.consolidationBaseTitle)
    }

    /// The albums `plays` name, in their order and each once, since two discs of a release are one album here.
    static func albums(named plays: [(albumTitle: String, artist: String)], in albums: [Album]) -> [Album] {
        var seen = Set<String>()
        return plays
            .compactMap { album(titled: $0.albumTitle, by: [$0.artist], in: albums) }
            .filter { seen.insert($0.id).inserted }
    }

    private static func album(
        titled title: String, by artistKeys: Set<String>, in albums: [Album], spelled spelling: (String) -> String
    ) -> Album? {
        let wanted = spelling(title)
        guard !wanted.isEmpty else { return nil }
        return albums.first { spelling($0.title) == wanted && isBy(artistKeys, $0) }
    }

    private static func isBy(_ artistKeys: Set<String>, _ album: Album) -> Bool {
        artistKeys.contains(LibraryHygiene.artistKey(album.artist)) || album.tracks.contains { track in
            artistKeys.contains(LibraryHygiene.artistKey(track.artist)) || artistKeys.contains(LibraryHygiene.artistKey(track.credit))
        }
    }
}

extension LibraryProviding {

    /// The album a song is filed under in the library as it stands, or nil once the song has left it.
    func album(holding track: Track) -> Album? {
        AlbumLookup.album(holding: track, in: albums)
    }
}
