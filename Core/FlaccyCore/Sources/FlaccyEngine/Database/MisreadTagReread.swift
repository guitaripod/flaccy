import FlaccyCore
import Foundation
import GRDB

/// The one-time pass that lets a library indexed before `LegacyTagText` read its misread tags again: a song in the
/// library folder whose stored title, artist or album is another code page's bytes read as Latin-1 loses its file
/// signature, so the next revision pass takes it for a retagged file and reads its tags through the repair. It loses
/// its analyzed mark too, because a retagged file keeps the names an identification gave it, and an identification
/// that left the misreading standing gave it none. Nothing is rewritten here, because the stored text was trimmed and
/// the file still has every byte. A server's songs are left to the server.
enum MisreadTagReread {

    static func run(_ db: Database) throws {
        let rows = try Row.fetchAll(
            db, sql: "SELECT id, title, artist, albumTitle, albumArtist FROM tracks WHERE remoteServer IS NULL")
        for row in rows {
            let texts: [String?] = [row["title"], row["artist"], row["albumTitle"], row["albumArtist"]]
            guard LegacyTagText.wasMisread(texts) else { continue }
            try db.execute(
                sql: "UPDATE tracks SET fileSize = NULL, fileModifiedMs = NULL, aiAnalyzed = 0 WHERE id = ?",
                arguments: [row["id"] as Int64])
        }
    }
}
