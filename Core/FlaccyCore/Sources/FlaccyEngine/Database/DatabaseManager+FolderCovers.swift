import Foundation
import GRDB

/// A song of the library folder with the names its cover is stored under and the credit its album is grouped by.
public struct FolderSong: Sendable, Equatable {
    public let path: String
    public let albumTitle: String
    public let artist: String
    public let credit: String
}

extension DatabaseManager {

    /// The songs of the library folder with no cover stored under their names, neither found nor chosen, in the order of
    /// their paths. A song without an album title is left out: no row could hold a cover for it. Reads no picture.
    public func fetchFolderSongsWithoutCover() throws -> [FolderSong] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT t.fileURL, t.albumTitle, t.artist, COALESCE(NULLIF(t.albumArtist, ''), t.artist) AS credit
                FROM tracks t
                WHERE t.remoteServer IS NULL AND t.albumTitle <> '' AND NOT EXISTS (
                    SELECT 1 FROM albumInfo i
                    WHERE i.title = t.albumTitle AND i.artist = t.artist
                      AND (i.coverArtData IS NOT NULL OR i.customCoverData IS NOT NULL)
                )
                ORDER BY t.fileURL
                """).map { FolderSong(path: $0["fileURL"], albumTitle: $0["albumTitle"], artist: $0["artist"], credit: $0["credit"]) }
        }
    }

    /// The path of every song of the library folder with the album title it is filed under.
    public func fetchFolderAlbumTitles() throws -> [(path: String, albumTitle: String)] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT fileURL, albumTitle FROM tracks WHERE remoteServer IS NULL")
                .map { (path: $0["fileURL"], albumTitle: $0["albumTitle"]) }
        }
    }
}
