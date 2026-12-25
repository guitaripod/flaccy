import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// The lists every client's library is browsed by, worked out from the albums and the database.
nonisolated enum LibraryListing {

    /// Every artist with an album or a performance, albums first counted apart from appearances. Credits that share an
    /// `ArtistNames.key` are one artist, under the name the library's roster gives them. Mirrors `build_artists` in Linux.
    static func artists(albums: [Album], roster: ArtistRoster) -> [ArtistItem] {
        var seen = [String: ArtistItem]()

        func touch(_ credit: String, artwork: PlatformImage?, credited: Bool) {
            let key = ArtistNames.key(credit)
            guard var existing = seen[key] else {
                seen[key] = ArtistItem(
                    name: roster.name(for: credit),
                    albumCount: credited ? 1 : 0,
                    appearanceCount: credited ? 0 : 1,
                    artwork: artwork
                )
                return
            }
            existing = ArtistItem(
                name: existing.name,
                albumCount: existing.albumCount + (credited ? 1 : 0),
                appearanceCount: existing.appearanceCount + (credited ? 0 : 1),
                artwork: existing.artwork ?? artwork
            )
            seen[key] = existing
        }

        for album in albums {
            let creditKey = ArtistNames.key(album.artist)
            touch(album.artist, artwork: album.artwork, credited: true)
            var performers: [String: String] = [:]
            for track in album.tracks {
                let key = ArtistNames.key(track.artist)
                guard key != creditKey else { continue }
                performers[key] = track.artist
            }
            for credit in performers.values {
                touch(credit, artwork: album.artwork, credited: false)
            }
        }
        return LibraryCollation.current.sorted(Array(seen.values)) { [$0.name] }
    }

    /// Every playlist with its song count and length.
    static func playlists() -> [PlaylistItem] {
        do {
            let records = try DatabaseManager.shared.fetchAllPlaylists()
            let summaries = (try? DatabaseManager.shared.fetchPlaylistSummaries()) ?? [:]
            return records.compactMap { record in
                guard let id = record.id else { return nil }
                let summary = summaries[id]
                return PlaylistItem(
                    id: id, name: record.name, trackCount: summary?.songCount ?? 0, seconds: summary?.seconds ?? 0,
                    folderId: record.folderId, createdAt: record.createdAt
                )
            }
        } catch {
            MidgarLog.error("Failed to fetch playlists: \(error.localizedDescription)", category: .database)
            return []
        }
    }
}
