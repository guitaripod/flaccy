import FlaccyEngine
import Foundation

nonisolated struct Album: Sendable, Hashable, Identifiable {

    var id: String { "\(title)|\(artist)" }

    let title: String
    let artist: String
    let artwork: PlatformImage?
    let tracks: [Track]
    let year: String?
    let genre: String?

    init(title: String, artist: String, artwork: PlatformImage?, tracks: [Track], year: String?, genre: String?) {
        self.title = title
        self.artist = artist
        self.artwork = artwork
        self.tracks = tracks
        self.year = year
        self.genre = genre
    }

    /// The album the database grouped its songs into. Artwork stays out: bitmaps held by long-lived models would defeat
    /// `AlbumArtworkCache` eviction.
    init(group: GroupedAlbum) {
        self.init(
            title: group.title,
            artist: group.artist,
            artwork: nil,
            tracks: group.tracks.map { Track.from(light: $0, artwork: nil) },
            year: group.info?.year,
            genre: group.info?.genre
        )
    }

    static func == (lhs: Album, rhs: Album) -> Bool {
        lhs.title == rhs.title && lhs.artist == rhs.artist
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(title)
        hasher.combine(artist)
    }
}
