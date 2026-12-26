import FlaccyCore
import Foundation
import GRDB

/// The `playerBackdrops` table: what a person put behind Now Playing for an album, an artist or everything. The pictures are
/// theirs, not a cache, so nothing prunes them.
enum PlayerBackdropTable {

    static func create(_ db: Database) throws {
        try db.create(table: "playerBackdrops") { t in
            t.column("scope", .text).notNull()
            t.column("key", .text).notNull()
            t.column("kind", .text).notNull()
            t.column("strength", .integer).notNull()
            t.column("credit", .text).notNull()
            t.column("page", .text).notNull()
            t.column("picture", .blob)
            t.primaryKey(["scope", "key"])
        }
    }

    static func delete(_ db: Database, _ scope: BackdropScope, of subject: BackdropSubject) throws {
        try db.execute(
            sql: "DELETE FROM playerBackdrops WHERE scope = ? AND key = ?", arguments: [scope.rawValue, subject.key(scope)]
        )
    }

    /// Keeps `choice` and drops the narrower ones of the same song, which would hide it.
    static func write(_ db: Database, _ choice: BackdropChoice, picture: Data?, of subject: BackdropSubject) throws {
        guard let key = subject.key(choice.scope) else { return }
        for scope in choice.scope.narrower { try delete(db, scope, of: subject) }
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO playerBackdrops (scope, key, kind, strength, credit, page, picture)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [choice.scope.rawValue, key, choice.kind.rawValue, choice.strength, choice.credit, choice.page, picture]
        )
    }

    /// The choice that decides for `subject`, without its picture.
    static func deciding(_ db: Database, for subject: BackdropSubject) throws -> BackdropChoice? {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT scope, kind, strength, credit, page FROM playerBackdrops
                WHERE (scope = 'album' AND key = ?) OR (scope = 'artist' AND key = ?) OR (scope = 'everything' AND key = ?)
                """,
            arguments: [subject.key(.album), subject.key(.artist), subject.key(.everything)]
        )
        return BackdropChoice.deciding(among: rows.compactMap { row in
            guard let scope = BackdropScope(rawValue: row["scope"]), let kind = BackdropChoice.Kind(rawValue: row["kind"])
            else { return nil }
            return BackdropChoice(
                scope: scope, kind: kind, strength: row["strength"], credit: row["credit"], page: row["page"]
            )
        })
    }

    static func picture(_ db: Database, _ scope: BackdropScope, of subject: BackdropSubject) throws -> Data? {
        try Data.fetchOne(
            db, sql: "SELECT picture FROM playerBackdrops WHERE scope = ? AND key = ?",
            arguments: [scope.rawValue, subject.key(scope)]
        )
    }
}

extension DatabaseManager {

    public func playerBackdrop(for subject: BackdropSubject) throws -> BackdropChoice? {
        try dbQueue.read { db in try PlayerBackdropTable.deciding(db, for: subject) }
    }

    public func playerBackdropPicture(_ scope: BackdropScope, of subject: BackdropSubject) throws -> Data? {
        try dbQueue.read { db in try PlayerBackdropTable.picture(db, scope, of: subject) }
    }

    public func savePlayerBackdrop(_ choice: BackdropChoice, picture: Data?, of subject: BackdropSubject) throws {
        try dbQueue.write { db in try PlayerBackdropTable.write(db, choice, picture: picture, of: subject) }
    }

    /// Goes back to the artist's photo for `scope`. Where a wider choice stands, that has to be written down.
    public func resetPlayerBackdrop(_ scope: BackdropScope, of subject: BackdropSubject) throws {
        try dbQueue.write { db in
            for scope in scope.narrower + [scope] { try PlayerBackdropTable.delete(db, scope, of: subject) }
            guard let wider = try PlayerBackdropTable.deciding(db, for: subject), wider.kind != .automatic else { return }
            try PlayerBackdropTable.write(db, BackdropChoice(scope: scope, kind: .automatic), picture: nil, of: subject)
        }
    }

    public func setPlayerBackdropStrength(_ strength: Int, _ scope: BackdropScope, of subject: BackdropSubject) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE playerBackdrops SET strength = ? WHERE scope = ? AND key = ?",
                arguments: [strength, scope.rawValue, subject.key(scope)]
            )
        }
    }

    /// Takes what stands behind `subject` for one scope and puts it there for another.
    public func movePlayerBackdrop(from old: BackdropScope, to new: BackdropScope, of subject: BackdropSubject) throws {
        guard old != new, subject.key(new) != nil else { return }
        try dbQueue.write { db in
            guard var choice = try PlayerBackdropTable.deciding(db, for: subject), choice.scope == old else { return }
            let picture = try PlayerBackdropTable.picture(db, old, of: subject)
            try PlayerBackdropTable.delete(db, old, of: subject)
            choice.scope = new
            try PlayerBackdropTable.write(db, choice, picture: picture, of: subject)
        }
    }
}
