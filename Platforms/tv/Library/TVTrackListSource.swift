import FlaccyCore
import FlaccyEngine
import Foundation

/// What a page of songs is a page of.
nonisolated enum TVTrackListSource: Sendable {

    case album(Album)
    case playlist(id: Int64, name: String)
    case smart(id: Int64, name: String)
    case mix(SuggestedPlaylist)
    case loved

    static var lovedTitle: String { String(localized: "Loved") }

    var title: String {
        switch self {
        case .album(let album): album.title
        case .playlist(_, let name), .smart(_, let name): name
        case .mix(let mix): mix.title
        case .loved: Self.lovedTitle
        }
    }

    /// Albums number their songs; every other list shows whose they are.
    var isAlbum: Bool {
        if case .album = self { return true }
        return false
    }

    var context: PlaybackContext {
        switch self {
        case .album(let album): HomeFeedBuilder.albumContext(album)
        case .playlist(let id, let name): PlaybackContext(kind: .playlist, id: String(id), title: name, subtitle: "")
        case .smart(let id, let name): PlaybackContext(kind: .playlist, id: "smart:\(id)", title: name, subtitle: "")
        case .mix(let mix): PlaybackContext(kind: .mix, id: mix.id, title: mix.title, subtitle: mix.subtitle)
        case .loved: PlaybackContext(kind: .mix, id: "loved", title: Self.lovedTitle, subtitle: "")
        }
    }

    nonisolated struct Page: Sendable {
        var tracks: [Track] = []
        var discs: [(name: String, tracks: [Track])] = []
        var covers: [TVCover.Key] = []
        var isGone = false
    }

    /// Reads the songs again, since any of them may have changed since the page opened.
    @concurrent
    func read(albums: [Album], library: [Track]) async -> Page {
        switch self {
        case .album(let album):
            guard let now = AlbumLookup.album(identifiedBy: album.id, in: albums) else { return Page(isGone: true) }
            let discs = TrackOrdering.sections(
                now.tracks, number: { $0.trackNumber }, path: { $0.fileURL.path }, disc: { $0.discNumber }
            )?.map { (name: DiscCopy.name($0.label), tracks: $0.items) } ?? []
            return Page(tracks: discs.isEmpty ? now.tracks : discs.flatMap(\.tracks), discs: discs, covers: [TVCover.Key(now)])
        case .playlist(let id, _):
            guard LibraryListing.playlists().contains(where: { $0.id == id }) else { return Page(isGone: true) }
            let tracks = HomeFeedBuilder.playlistTracks(id: id, library: library, database: .shared)
            if DatabaseManager.shared.hasPlaylistCover(id: id) {
                return Page(tracks: tracks, covers: [TVCover.Key(title: PlaylistCover.title(forPlaylist: id), artist: PlaylistCover.artist)])
            }
            return Page(tracks: tracks, covers: Self.mosaic(tracks))
        case .smart(let id, _):
            guard let loaded = await SmartPlaylistLibrary.load(id: id) else { return Page(isGone: true) }
            return Page(tracks: loaded.tracks, covers: Self.mosaic(loaded.tracks))
        case .mix(let mix):
            return Page(tracks: mix.tracks, covers: Self.mosaic(mix.tracks))
        case .loved:
            let loved = library.filter { LovedTracksService.shared.isLoved(track: $0) }
            return Page(tracks: LibraryCollation.current.sorted(loved) { [$0.title, $0.artist] }, covers: [])
        }
    }

    static func mosaic(_ tracks: [Track]) -> [TVCover.Key] {
        PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.credit) }).map { TVCover.Key(title: $0.title, artist: $0.artist) }
    }

    /// The picture beside the list.
    func cover(_ page: Page) -> TVCover {
        switch self {
        case .loved: .symbol("heart.fill", seed: "loved")
        case .album(let album): .album(album)
        case .playlist(_, let name), .smart(_, let name): Self.cover(page.covers, id: context.key, seed: name)
        case .mix(let mix): Self.cover(page.covers, id: context.key, seed: mix.title)
        }
    }

    static func cover(_ keys: [TVCover.Key], id: String, seed: String) -> TVCover {
        switch keys.count {
        case 0: .symbol("music.note.list", seed: seed)
        case 1: .album(keys[0])
        default: .mosaic(id: id, keys)
        }
    }
}
