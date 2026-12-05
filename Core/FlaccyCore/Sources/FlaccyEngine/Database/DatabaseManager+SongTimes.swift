import FlaccyCore
import Foundation
import GRDB

extension DatabaseManager {

    /// Every song the person gave a start or a stop time, by song key. Mirrors `Db::song_times` in the Linux client.
    public func songTimes() throws -> [String: SongTimes] {
        try dbQueue.read { db in try SongTimesTable.all(db) }
    }

    /// Sets where a song starts and stops and queues it for Flaccy Server; empty times forget them. Mirrors
    /// `Db::set_song_times` in the Linux client.
    public func setSongTimes(title: String, artist: String, times: SongTimes) throws {
        guard times.isValid else { return }
        let key = try ServerSongIdentity.songKey(title: title, artist: artist)
        try dbQueue.write { db in
            guard try SongTimesTable.write(db, songKey: key, times: times) else { return }
            try ServerSyncRecorder(db, gate: serverSyncGate)?.songTimes(songKey: key, times: times)
        }
    }
}

/// The `songTimes` table: one row per song with a start or a stop time of its own, keyed the way Flaccy Server keys it.
enum SongTimesTable {

    static func create(_ db: Database) throws {
        try db.create(table: "songTimes", options: [.withoutRowID]) { t in
            t.column("songKey", .text).primaryKey()
            t.column("startMs", .integer).notNull()
            t.column("stopMs", .integer)
        }
    }

    static func all(_ db: Database) throws -> [String: SongTimes] {
        var times: [String: SongTimes] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT songKey, startMs, stopMs FROM songTimes") {
            times[row["songKey"]] = SongTimes(startMs: row["startMs"], stopMs: row["stopMs"])
        }
        return times
    }

    static func read(_ db: Database, songKey: String) throws -> SongTimes? {
        try Row.fetchOne(db, sql: "SELECT startMs, stopMs FROM songTimes WHERE songKey = ?", arguments: [songKey])
            .map { SongTimes(startMs: $0["startMs"], stopMs: $0["stopMs"]) }
    }

    /// Stores a song's times, forgetting them when empty. True when what is stored changed.
    @discardableResult
    static func write(_ db: Database, songKey: String, times: SongTimes) throws -> Bool {
        if times.isEmpty {
            try db.execute(sql: "DELETE FROM songTimes WHERE songKey = ?", arguments: [songKey])
        } else {
            try db.execute(
                sql: """
                    INSERT INTO songTimes (songKey, startMs, stopMs) VALUES (?1, ?2, ?3)
                    ON CONFLICT(songKey) DO UPDATE SET startMs = excluded.startMs, stopMs = excluded.stopMs
                    WHERE startMs IS NOT excluded.startMs OR stopMs IS NOT excluded.stopMs
                    """,
                arguments: [songKey, times.startMs, times.stopMs]
            )
        }
        return db.changesCount > 0
    }
}
