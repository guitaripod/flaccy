import Foundation

/// What `flaccy.link/api/(s|a)/<id>` answers: the same entity the page draws,
/// enough for a client to show the song or album without scraping the page.
nonisolated struct FlaccyLinkEntity: Decodable, Sendable {

    struct AlbumRef: Decodable, Sendable {
        let id: String
        let title: String
    }

    struct EntityLink: Decodable, Sendable {
        let key: String
        let url: String
        let search: Bool
    }

    struct EntityTrack: Decodable, Sendable {
        let id: String
        let disc: Int
        let number: Int
        let title: String
        let artist: String
        let durationMs: Int?
        let previewUrl: String?
    }

    let kind: String
    let id: String
    let title: String
    let artist: String
    let album: AlbumRef?
    let year: Int?
    let genre: String?
    let durationMs: Int?
    let explicit: Bool
    let artwork: String?
    let previewUrl: String?
    let links: [EntityLink]
    let tracks: [EntityTrack]
    let trackCount: Int?

    /// The cover at the size the share sheet draws it.
    var artworkURL: URL? {
        guard let artwork else { return nil }
        return URL(string: artwork.replacingOccurrences(of: "{s}", with: "600"))
    }

    var albumTitle: String? {
        album?.title
    }

    var shareFacts: String? {
        [year.map(String.init), genre, trackCount.map { count in
            count == 1 ? String(localized: "1 song") : String(localized: "\(count) songs")
        }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Everything the share sheet draws, built either from the person's own library
/// (sharing) or from a flaccy.link page someone sent them (opening).
nonisolated struct FlaccyShareContent: Sendable {
    let link: FlaccyLink
    let title: String
    let artist: String
    let subtitle: String?
    let artwork: PlatformImage?
    let artworkURL: URL?
    let platformLinks: [PlatformLink]
    let libraryTrack: Track?
    let libraryAlbum: Album?

    /// The keys the person's own cover is filed under: `albumInfo` and the
    /// artwork caches answer a release by its title and its performing artist, so
    /// a share that names a song asks with that song's album — a song title is
    /// not a key any cover is stored under.
    var artworkLookup: (title: String, artist: String) {
        if let track = libraryTrack { return (track.albumTitle, track.artist) }
        if let album = libraryAlbum { return (album.title, album.artist) }
        return (title, artist)
    }

    /// The cover the person's own library holds for the release this share
    /// names, nil when it holds none (a page someone sent, say).
    func libraryArtwork() async -> PlatformImage? {
        let keys = artworkLookup
        if let cached = AlbumArtworkCache.shared.artwork(forAlbum: keys.title, artist: keys.artist) {
            return cached
        }
        return await withCheckedContinuation { continuation in
            AlbumArtworkCache.shared.loadArtwork(forAlbum: keys.title, artist: keys.artist) { image in
                continuation.resume(returning: image)
            }
        }
    }

    /// A page someone sent: the app's own copy wins over the page's artwork, and
    /// a song or album already in the library gets a Play row.
    @MainActor
    static func opened(link: FlaccyLink, entity: FlaccyLinkEntity) -> FlaccyShareContent {
        let song = entity.kind == "song" ? Library.shared.song(on: entity) : nil
        let album = Library.shared.album(on: entity)
        return FlaccyShareContent(
            link: link,
            title: entity.title,
            artist: entity.artist,
            subtitle: entity.kind == "album" ? entity.shareFacts : entity.albumTitle,
            artwork: song?.artwork ?? album?.artwork,
            artworkURL: entity.artworkURL,
            platformLinks: SonglinkService.platformLinks(from: entity.links),
            libraryTrack: song,
            libraryAlbum: album
        )
    }
}
