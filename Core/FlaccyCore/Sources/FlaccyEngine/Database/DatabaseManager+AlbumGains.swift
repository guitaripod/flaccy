import FlaccyCore
import Foundation
import GRDB

/// An album's own volume: how far every song of one album is raised or lowered together, in tenths of a decibel. It adds
/// to each song's own volume and is kept under a key of the album's title and artist as its page shows them, so every
/// library that holds the album finds it and songs added later take it. Mirrors `linux/library/src/db/album_gains.rs`.
extension DatabaseManager {

    /// Every album the person gave a volume of its own, by `ServerSongIdentity.albumGainKey`.
    public func albumGains() throws -> [String: Int] {
        try dbQueue.read { db in
            try AlbumGainTable.all(db).mapValues(\.tenths)
        }
    }

    /// Sets an album's own volume and queues it for Flaccy Server; 0 forgets it. Returns the level stored, kept inside
    /// what the controls offer.
    @discardableResult
    public func setAlbumGain(title: String, artist: String, tenths: Int) throws -> Int {
        guard !title.isEmpty else { return 0 }
        let document = AlbumGainDocument(title: title, artist: artist, tenths: tenths)
        let key = try ServerSongIdentity.albumGainKey(title: title, artist: artist)
        try dbQueue.write { db in
            guard try AlbumGainTable.write(db, albumKey: key, document: document),
                  let recorder = try ServerSyncRecorder(db, gate: serverSyncGate)
            else { return }
            let scalarKey = AlbumGainDocument.scalarKey(albumKey: key)
            if document.tenths == 0 {
                try recorder.scalarCleared(key: scalarKey)
            } else {
                try recorder.scalar(key: scalarKey, value: document.json)
            }
        }
        return document.tenths
    }
}

/// The `albumGains` table: one row per album with a volume of its own.
enum AlbumGainTable {

    static func create(_ db: Database) throws {
        try db.create(table: "albumGains", options: [.withoutRowID]) { t in
            t.column("albumKey", .text).primaryKey()
            t.column("title", .text).notNull()
            t.column("artist", .text).notNull()
            t.column("tenths", .integer).notNull()
        }
    }

    /// Every album's volume with the names it was set under, by key.
    static func all(_ db: Database) throws -> [String: AlbumGainDocument] {
        var levels: [String: AlbumGainDocument] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT albumKey, title, artist, tenths FROM albumGains") {
            levels[row["albumKey"]] = AlbumGainDocument(title: row["title"], artist: row["artist"], tenths: row["tenths"])
        }
        return levels
    }

    /// Stores a level, forgetting it at 0. True when the stored level changed.
    static func write(_ db: Database, albumKey: String, document: AlbumGainDocument) throws -> Bool {
        guard document.tenths != 0 else { return try clear(db, albumKey: albumKey) }
        try db.execute(
            sql: """
                INSERT INTO albumGains (albumKey, title, artist, tenths) VALUES (?1, ?2, ?3, ?4)
                ON CONFLICT(albumKey) DO UPDATE SET title = excluded.title, artist = excluded.artist, tenths = excluded.tenths
                WHERE tenths <> excluded.tenths
                """,
            arguments: [albumKey, document.title, document.artist, document.tenths]
        )
        return db.changesCount > 0
    }

    /// Forgets a level. True when there was one.
    static func clear(_ db: Database, albumKey: String) throws -> Bool {
        try db.execute(sql: "DELETE FROM albumGains WHERE albumKey = ?", arguments: [albumKey])
        return db.changesCount > 0
    }
}
