import FlaccyCore
import Foundation
import GRDB

/// The one-time pass that gives a library indexed before `TrackTitle` the titles a scan now writes: every song in the
/// library folder loses a track-number tag prefix ("04 - Jesus Walks" reads "Jesus Walks"), and every stored play of
/// such a title is counted under the key `ListenHistory.titleKey` now gives it, the key Flaccy Server and Linux use.
/// A server's songs are left to the server, which cleans its own titles and sends them on the next catalog sync.
enum SongTitleCleanup {

    static func run(_ db: Database) throws {
        try retitleLocalTracks(db)
        try rekeyNumberedScrobbles(db)
    }

    /// Rewrites each local title `TrackTitle.display` changes, keeping the row's id, revision and history.
    private static func retitleLocalTracks(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: "SELECT id, title, trackNumber FROM tracks WHERE remoteServer IS NULL")
        for row in rows {
            let title: String = row["title"]
            let cleaned = TrackTitle.display(title, trackNumber: row["trackNumber"])
            guard cleaned != title else { continue }
            try db.execute(sql: "UPDATE tracks SET title = ? WHERE id = ?", arguments: [cleaned, row["id"] as Int64])
        }
    }

    /// Recomputes the stored title key of every play whose title carries a track-number prefix.
    private static func rekeyNumberedScrobbles(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: "SELECT id, trackTitle, titleKey FROM scrobbles")
        for row in rows {
            let title: String = row["trackTitle"]
            guard TrackTitle.withoutTrackNumber(title) != title else { continue }
            let key = ListenHistory.titleKey(title)
            guard key != row["titleKey"] as String else { continue }
            try db.execute(sql: "UPDATE scrobbles SET titleKey = ? WHERE id = ?", arguments: [key, row["id"] as Int64])
        }
    }
}
