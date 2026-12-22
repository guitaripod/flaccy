import Foundation

/// An artist and the albums filed under them, for the watch, which holds its songs as `MediaAlbum`s.
///
/// The rules are the phone's: every credit that shares an `ArtistNames.key` is one artist, shown under the name the whole
/// library gives them (`ArtistRoster`). Derived on demand from the albums, so it can never disagree with them about who is
/// on the watch.
public struct MediaArtist: Identifiable, Sendable, Hashable {

    public let id: String
    public let name: String
    public let albums: [MediaAlbum]

    public static func artists(of albums: [MediaAlbum]) -> [MediaArtist] {
        let roster = ArtistRoster(credits: albums.flatMap { album in [album.artist] + album.items.map(\.artist) })
        let artists = Dictionary(grouping: albums) { ArtistNames.key($0.artist) }.map { key, albums in
            MediaArtist(
                id: key,
                name: roster.name(for: albums[0].artist),
                albums: LibraryCollation.current.sorted(albums) { [$0.title] }
            )
        }
        return LibraryCollation.current.sorted(artists) { [$0.name, $0.id] }
    }

    /// The artist of `albums` who is, or once was, shown as `name`.
    public static func named(_ name: String, in albums: [MediaAlbum]) -> MediaArtist? {
        artists(of: albums).first { $0.id == ArtistNames.key(name) }
    }
}
