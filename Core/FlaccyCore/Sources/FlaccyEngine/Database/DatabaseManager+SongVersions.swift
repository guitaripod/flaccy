import Foundation
import GRDB

extension DatabaseManager {

    /// The person's own pick for each song with several copies: work key to the chosen copy's `fileURL`. Mirrors
    /// `Db::preferred_song_versions` in the Linux client; the choice stays on this device.
    public func preferredSongVersions() throws -> [String: String] {
        try dbQueue.read { db in
            var chosen: [String: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT workKey, fileURL FROM preferredSongVersions") {
                chosen[row["workKey"]] = row["fileURL"]
            }
            return chosen
        }
    }

    /// Stores the copy that stands for a work, or forgets the choice when `fileURL` is nil so the automatic pick
    /// returns.
    public func setPreferredSongVersion(workKey: String, fileURL: String?) throws {
        try dbQueue.write { db in
            guard let fileURL else {
                try db.execute(sql: "DELETE FROM preferredSongVersions WHERE workKey = ?", arguments: [workKey])
                return
            }
            try db.execute(
                sql: """
                    INSERT INTO preferredSongVersions (workKey, fileURL, chosenAt) VALUES (?1, ?2, ?3)
                    ON CONFLICT(workKey) DO UPDATE SET fileURL = excluded.fileURL, chosenAt = excluded.chosenAt
                    """,
                arguments: [workKey, fileURL, Date()]
            )
        }
    }
}
