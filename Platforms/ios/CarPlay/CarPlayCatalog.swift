import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// The album or playlist picture a CarPlay row shows, by the key `AlbumArtworkCache` files it under.
nonisolated struct CarPlayCover: Sendable, Hashable {
    let title: String
    let artist: String

    init(title: String, artist: String) {
        self.title = title
        self.artist = artist
    }

    init(album: Album) {
        self.init(title: album.title, artist: album.artist)
    }

    /// The person's own picture for a playlist when it has one, else its one album or its first.
    static func playlist(id: Int64, hasCustomCover: Bool, tracks: [Track]) -> CarPlayCover? {
        if hasCustomCover {
            return CarPlayCover(title: PlaylistCover.title(forPlaylist: id), artist: PlaylistCover.artist)
        }
        let albums = tracks.map { (title: $0.albumTitle, artist: $0.credit) }
        return (PlaylistCover.singleAlbum(albums) ?? albums.first).map { CarPlayCover(title: $0.title, artist: $0.artist) }
    }
}

/// Everything the car's lists show, gathered once off the main actor from the same library, history and playlists
/// the phone reads: Home's feed, the albums and artists in library order, and every playlist with its song count.
nonisolated struct CarPlayCatalog: Sendable {

    nonisolated struct Artist: Sendable {
        let id: String
        let name: String
        let albums: [Album]
    }

    nonisolated struct Playlist: Sendable {
        nonisolated enum Kind: Sendable, Equatable {
            case saved
            case smart
        }

        let id: Int64
        let name: String
        let kind: Kind
        let songCount: Int
        let cover: CarPlayCover?
    }

    let trackCount: Int
    let feed: HomeFeed
    let albums: [Album]
    let artists: [Artist]
    let playlists: [Playlist]

    static func build(_ inputs: HomeFeedInputs, database: DatabaseManager = .shared) -> CarPlayCatalog {
        let collation = LibraryCollation.current
        let feed = HomeFeedBuilder.build(inputs, database: database)
        let albums = collation.sorted(inputs.albums) { [$0.title, $0.artist] }
        return CarPlayCatalog(
            trackCount: inputs.tracks.count,
            feed: feed,
            albums: albums,
            artists: artists(albums: albums, tracks: inputs.tracks, roster: inputs.roster, collation: collation),
            playlists: savedPlaylists(tracks: inputs.tracks, database: database) + smartPlaylists(tracks: inputs.tracks, database: database)
        )
    }

    /// Every artist a song is credited to, each with the albums filed under them, newest first.
    static func artists(albums: [Album], tracks: [Track], roster: ArtistRoster, collation: LibraryCollation) -> [Artist] {
        let byArtist = Dictionary(grouping: albums) { ArtistNames.key($0.artist) }
        let named = ArtistEntity.all(in: CleanLibrarySetting.uniquePool(tracks), roster: roster)
        let artists = named.map { entity in
            let theirs = byArtist[ArtistNames.key(entity.name)] ?? []
            return Artist(id: entity.id, name: entity.name, albums: newestFirst(theirs, collation: collation))
        }
        return collation.sorted(artists) { [$0.name] }
    }

    /// An artist's albums by year, newest first, with undated ones after in library order.
    static func newestFirst(_ albums: [Album], collation: LibraryCollation) -> [Album] {
        let ordered = collation.sorted(albums) { [$0.title] }
        let dated = ordered.filter { year(of: $0) != nil }.sorted { (year(of: $0) ?? 0) > (year(of: $1) ?? 0) }
        return dated + ordered.filter { year(of: $0) == nil }
    }

    private static func year(of album: Album) -> Int? {
        album.year.flatMap { Int($0.prefix(4)) }
    }

    private static func savedPlaylists(tracks: [Track], database: DatabaseManager) -> [Playlist] {
        let records = (try? database.fetchAllPlaylists()) ?? []
        let withCovers = (try? database.playlistIdsWithCovers()) ?? []
        return records.compactMap { record in
            guard let id = record.id else { return nil }
            let songs = HomeFeedBuilder.playlistTracks(id: id, library: tracks, database: database)
            return Playlist(
                id: id, name: record.name, kind: .saved, songCount: songs.count,
                cover: CarPlayCover.playlist(id: id, hasCustomCover: withCovers.contains(id), tracks: songs)
            )
        }
    }

    private static func smartPlaylists(tracks: [Track], database: DatabaseManager) -> [Playlist] {
        let records = (try? database.fetchSmartPlaylists()) ?? []
        guard !records.isEmpty else { return [] }
        let summaries = (try? database.smartPlaylistSummaries()) ?? [:]
        return records.compactMap { record in
            guard let id = record.id else { return nil }
            let paths = summaries[id]?.fileURLs ?? []
            let first = SmartPlaylistLibrary.resolve(Array(paths.prefix(1)), in: tracks)
            return Playlist(
                id: id, name: record.name, kind: .smart, songCount: paths.count,
                cover: CarPlayCover.playlist(id: id, hasCustomCover: false, tracks: first)
            )
        }
    }
}
