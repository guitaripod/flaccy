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

    /// Notes that the person owns `record` outside of the library, over whatever the list said of it, which is answered so it
    /// can be put back.
    @discardableResult
    public func ownByHand(_ record: WantlistRecord) throws -> WantlistRecord? {
        try dbQueue.write { db in
            let before = try WantlistRecord.filter(Column("normKey") == record.normKey).fetchOne(db)
            var owned = before ?? record
            owned.state = WantlistState.acquired.rawValue
            owned.source = WantlistSource.owned.rawValue
            owned.resolvedAt = Date()
            if before == nil { try owned.insert(db) } else { try owned.update(db) }
            return before
        }
    }

    /// Takes back that the person owns an album: its line goes back to how it stood `before`, or goes away.
    public func disown(normKey: String, before: WantlistRecord?) throws {
        try dbQueue.write { db in
            let line = WantlistRecord.filter(Column("normKey") == normKey && Column("source") == WantlistSource.owned.rawValue)
            guard try line.fetchCount(db) > 0 else { return }
            if let before { try before.update(db) } else { try line.deleteAll(db) }
        }
    }

    /// Crosses a line off the list because the person got it. An album is then theirs in Discover too; a line about a copy the
    /// library has already says nothing new of it.
    public func gotWantlistItem(normKey: String) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: """
                UPDATE wantlist SET state = 'acquired', resolvedAt = ?,
                    source = CASE WHEN kind = 'album' AND source NOT IN ('gap', 'upgrade') THEN 'owned' ELSE source END
                WHERE normKey = ?
                """,
                arguments: [Date(), normKey]
            )
        }
    }

    /// The albums the person said they own outside of the library.
    public func fetchHeldAlbums() throws -> [WantlistRecord] {
        try fetchWantlist(states: [WantlistState.acquired.rawValue]).filter {
            $0.source == WantlistSource.owned.rawValue && $0.kind == WantlistKind.album.rawValue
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
