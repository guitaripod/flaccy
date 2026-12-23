import Foundation
import MidgarCore
import FlaccyCore
import GRDB

extension DatabaseManager {

    public func fetchWantlist(states: [String]) throws -> [WantlistRecord] {
        try dbQueue.read { db in
            try WantlistRecord
                .filter(states.contains(Column("state")))
                .order(Column("score").desc, Column("addedAt").desc)
                .fetchAll(db)
        }
    }

    /// Inserts unseen suggestions and refreshes still-wanted ones; rows the
    /// user has dismissed or acquired are left untouched so a suggestion can
    /// never resurrect itself.
    public func mergeWantlistSuggestions(_ records: [WantlistRecord]) throws {
        try dbQueue.write { db in
            for record in records {
                if var existing = try WantlistRecord.filter(Column("normKey") == record.normKey).fetchOne(db) {
                    guard existing.state == WantlistState.wanted.rawValue else { continue }
                    existing.title = record.title
                    existing.artist = record.artist
                    existing.score = record.score
                    existing.reason = record.reason
                    existing.playCount = record.playCount
                    if existing.imageURL == nil { existing.imageURL = record.imageURL }
                    try existing.update(db)
                } else {
                    try record.insert(db)
                }
            }
        }
    }

    /// Puts `record` on the list because the person asked for it: over a suggestion of the same thing, and also when they had
    /// taken it off before.
    public func wantByHand(_ record: WantlistRecord) throws {
        try dbQueue.write { db in
            guard var existing = try WantlistRecord.filter(Column("normKey") == record.normKey).fetchOne(db) else { return try record.insert(db) }
            let known = (id: existing.id, imageURL: existing.imageURL)
            existing = record
            existing.id = known.id
            existing.imageURL = record.imageURL ?? known.imageURL
            try existing.update(db)
        }
    }

    /// Gives the wantlist's albums titled in signs, such as "÷", the title half their key was stored without, so one taken
    /// off the list stays off it.
    static func keyWantlistAlbumsTitledInSigns(_ db: Database) throws {
        for row in try Row.fetchAll(db, sql: "SELECT normKey, title FROM wantlist WHERE kind = 'album'") {
            let key: String = row["normKey"]
            var parts = key.split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
            guard parts.count > 2, parts[2].isEmpty else { continue }
            parts[2] = LibraryHygiene.albumBaseTitle(row["title"])
            try db.execute(
                sql: "UPDATE OR IGNORE wantlist SET normKey = ? WHERE normKey = ?",
                arguments: [parts.joined(separator: "\u{0}"), key]
            )
        }
    }

    public func updateWantlistState(normKey: String, state: String, resolvedAt: Date?) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE wantlist SET state = ?, resolvedAt = ? WHERE normKey = ?",
                arguments: [state, resolvedAt, normKey]
            )
        }
    }

    public func acknowledgeWantlist() throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE wantlist SET acknowledged = 1 WHERE acknowledged = 0")
        }
    }

    public func unacknowledgedWantedCount() throws -> Int {
        try dbQueue.read { db in
            try WantlistRecord
                .filter(Column("state") == WantlistState.wanted.rawValue && Column("acknowledged") == false)
                .fetchCount(db)
        }
    }

    public func replaceNewReleases(_ records: [NewReleaseRecord]) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM newReleaseCache")
            for record in records {
                try record.insert(db)
            }
        }
    }

    public func fetchNewReleases() throws -> [NewReleaseRecord] {
        try dbQueue.read { db in
            try NewReleaseRecord.order(Column("releaseDate").desc).fetchAll(db)
        }
    }

    public func newReleasesFetchedAt() throws -> Date? {
        try dbQueue.read { db in
            try Date.fetchOne(db, sql: "SELECT MAX(fetchedAt) FROM newReleaseCache")
        }
    }
}
