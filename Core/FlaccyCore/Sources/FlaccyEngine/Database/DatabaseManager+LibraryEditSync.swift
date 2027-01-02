import FlaccyCore
import Foundation
import GRDB
import MidgarCore

/// Get Info edits, album details and smart playlists through Flaccy Server: what each device records when the person
/// changes one, and how a change from another device lands here without being recorded again. The documents are
/// `SongEditDocument`, `AlbumDetailsDocument` and `SmartPlaylistDocument`. Mirrors
/// `linux/library/src/db/library_edit_sync.rs`.
extension DatabaseManager {

    /// The song key of each song's own tags (its title and artist before any hand edit), by track id. With
    /// `editedOnly`, songs that have no hand edit are left out.
    static func sourceSongKeys(trackIDs: [Int64], editedOnly: Bool, in db: Database) throws -> [Int64: String] {
        var keys: [Int64: String] = [:]
        for id in trackIDs {
            guard let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT t.title, t.artist, e.fields, e.sourceTitle, e.sourceArtist
                    FROM tracks t LEFT JOIN trackEdits e ON e.trackId = t.id WHERE t.id = ?
                    """,
                arguments: [id]
            ) else { continue }
            let fields: Int? = row["fields"]
            if editedOnly, fields == nil { continue }
            let identity = sourceIdentity(row)
            keys[id] = try SyncSongRefs.songKey(title: identity.title, artist: identity.artist)
        }
        return keys
    }

    /// The title and artist a row's song had in its tags, from a row with `title`, `artist`, `fields`,
    /// `sourceTitle` and `sourceArtist`.
    private static func sourceIdentity(_ row: Row) -> (title: String, artist: String) {
        let fields = TrackInfoField(rawValue: row["fields"] ?? 0)
        let sourceTitle: String? = row["sourceTitle"]
        let sourceArtist: String? = row["sourceArtist"]
        let title: String = fields.contains(.title) ? sourceTitle ?? row["title"] : row["title"]
        let artist: String = fields.contains(.artist) ? sourceArtist ?? row["artist"] : row["artist"]
        return (title, artist)
    }

    /// The edit the person made to a song here, as the document Flaccy Server carries; nil when there is none.
    static func storedEditDocument(trackID: Int64, in db: Database) throws -> SongEditDocument? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM trackEdits WHERE trackId = ?", arguments: [trackID]) else {
            return nil
        }
        let fields = TrackInfoField(rawValue: row["fields"])
        guard !fields.isEmpty else { return nil }
        let values = TrackInfoValues(
            title: row["title"] ?? "",
            artist: row["artist"] ?? "",
            albumTitle: row["albumTitle"] ?? "",
            albumArtist: row["albumArtist"],
            trackNumber: row["trackNumber"] ?? 0,
            discNumber: row["discNumber"]
        )
        return SongEditDocument(fields: fields, values: values)
    }

    /// Queues each song's edit as it stands now under its tags' song key.
    static func recordSongEdits(trackIDs: [Int64], recorder: ServerSyncRecorder, in db: Database) throws {
        let keys = try sourceSongKeys(trackIDs: trackIDs, editedOnly: true, in: db)
        var sent = Set<String>()
        for id in trackIDs {
            guard let key = keys[id], sent.insert(key).inserted else { continue }
            let scalarKey = SongEditDocument.scalarKey(songKey: key)
            if let document = try storedEditDocument(trackID: id, in: db) {
                try recorder.scalar(key: scalarKey, value: document.json)
            } else {
                try recorder.scalarCleared(key: scalarKey)
            }
        }
    }

    /// Queues an album's year and genre as they read now under the album's title and artist.
    static func recordAlbumDetails(title: String, artist: String, recorder: ServerSyncRecorder, in db: Database) throws {
        guard !title.isEmpty else { return }
        let row = try Row.fetchOne(
            db, sql: "SELECT year, genre FROM albumInfo WHERE title = ? AND artist = ?", arguments: [title, artist]
        )
        let document = AlbumDetailsDocument(title: title, artist: artist, year: row?["year"], genre: row?["genre"])
        let key = try SyncSongRefs.songKey(title: title, artist: artist)
        try recorder.scalar(key: AlbumDetailsDocument.scalarKey(albumKey: key), value: document.json)
    }

    /// Lays an edit made on another device over every song here whose tags carry `songKey`, or reverts them when the
    /// edit was reverted there. Records nothing. Answers the ids of the songs whose edit changed.
    static func applySyncedSongEdit(
        songKey: String, document: SongEditDocument?, index: SourceSongKeyIndex, at now: Date, in db: Database
    ) throws -> [Int64] {
        var changed: [Int64] = []
        for id in try index.tracks(songKey: songKey, in: db) {
            let stored = try storedEditDocument(trackID: id, in: db)
            guard stored != document else { continue }
            if stored != nil { _ = try applyRevert(trackIDs: [id], recorder: nil, in: db) }
            if let document { _ = try applyEdit(document.edit, trackIDs: [id], at: now, recorder: nil, in: db) }
            changed.append(id)
        }
        return changed
    }

    /// Sets an album's year and genre as another device set them, leaving a detail it did not know. Records nothing. Answers
    /// whether anything changed.
    ///
    /// The album's songs are found by the key of its artist, not the spelling: a device on an older version names the artist by
    /// their lead alone, "Simon" for Simon & Garfunkel.
    static func applySyncedAlbumDetails(_ document: AlbumDetailsDocument, in db: Database) throws -> Bool {
        let artist = LibraryHygiene.artistKey(document.artist)
        let songs = try Row.fetchAll(
            db, sql: "SELECT id, artist, albumArtist FROM tracks WHERE albumTitle = ?", arguments: [document.title]
        )
        let ids: [Int64] = songs.filter { song in
            let credit: String? = song["albumArtist"]
            return [song["artist"], credit].contains { $0.map(LibraryHygiene.artistKey) == artist }
        }.map { $0["id"] }
        return try writeAlbumDetails(
            trackIDs: ids, displayTitle: document.title, displayArtist: document.artist,
            year: document.year, genre: document.genre, in: db
        )
    }

    /// Creates, renames, re-rules or deletes the smart playlist another device synced under `syncID`. Records
    /// nothing. Answers whether anything changed.
    static func applySyncedSmartPlaylist(syncID: String, document: SmartPlaylistDocument?, in db: Database) throws -> Bool {
        let existing = try SmartPlaylistRecord.filter(Column("syncId") == syncID).fetchOne(db)
        guard let document else {
            guard let existing else { return false }
            return try existing.delete(db)
        }
        let rules = document.rules.encoded()
        if var existing {
            guard existing.name != document.name || SmartPlaylistRules.decoded(existing.rules) != document.rules else { return false }
            existing.name = document.name
            existing.rules = rules
            try existing.update(db)
            return true
        }
        let createdAt = document.createdAtMs > 0 ? Date(timeIntervalSince1970: Double(document.createdAtMs) / 1000) : Date()
        try SmartPlaylistRecord(name: document.name, rules: rules, createdAt: createdAt, syncId: syncID).insert(db)
        return true
    }

    /// Queues a smart playlist as it stands, or its deletion when `record` is nil.
    static func recordSmartPlaylist(syncID: String, record: SmartPlaylistRecord?, recorder: ServerSyncRecorder) throws {
        let key = SmartPlaylistDocument.scalarKey(syncID: syncID)
        guard let record else { return try recorder.scalarCleared(key: key) }
        let document = SmartPlaylistDocument(
            name: record.name, rules: record.decodedRules, createdAtMs: Int64(record.createdAt.timeIntervalSince1970 * 1000)
        )
        let json = document.json
        guard ServerScalarRules.isValid(key: key, value: json) else {
            MidgarLog.info("Smart playlist \(syncID) is too large to sync and stays on this device", category: .sync)
            return
        }
        try recorder.scalar(key: key, value: json)
    }

    /// Every edit, smart playlist, song's times, album volume and hidden song this library holds, as the mutations that put them on a server for the first
    /// time. Stamped at the floor, so a value the server already has from another device wins.
    static func libraryEditImport(_ db: Database, stamp: Int64) throws -> [NewMutation] {
        var batch: [NewMutation] = []
        let edited = try Int64.fetchAll(db, sql: "SELECT trackId FROM trackEdits ORDER BY trackId")
        let keys = try sourceSongKeys(trackIDs: edited, editedOnly: true, in: db)
        var sent = Set<String>()
        for id in edited {
            guard let key = keys[id], sent.insert(key).inserted, let document = try storedEditDocument(trackID: id, in: db) else { continue }
            let scalarKey = SongEditDocument.scalarKey(songKey: key)
            batch.append(NewMutation(
                "scalar.set", ["key": .string(scalarKey), "value": document.json], touches: [SyncPending.scalarKey(scalarKey)], stamp: stamp
            ))
        }
        for record in try SmartPlaylistRecord.fetchAll(db) {
            guard let syncID = record.syncId else { continue }
            let key = SmartPlaylistDocument.scalarKey(syncID: syncID)
            let document = SmartPlaylistDocument(
                name: record.name, rules: record.decodedRules, createdAtMs: Int64(record.createdAt.timeIntervalSince1970 * 1000)
            )
            let json = document.json
            guard ServerScalarRules.isValid(key: key, value: json) else { continue }
            batch.append(NewMutation(
                "scalar.set", ["key": .string(key), "value": json], touches: [SyncPending.scalarKey(key)], stamp: stamp
            ))
        }
        for (songKey, times) in try SongTimesTable.all(db).sorted(by: { $0.key < $1.key }) {
            let key = SongTimes.scalarKey(songKey: songKey)
            batch.append(NewMutation(
                "scalar.set", ["key": .string(key), "value": times.json], touches: [SyncPending.scalarKey(key)], stamp: stamp
            ))
        }
        for (albumKey, document) in try AlbumGainTable.all(db).sorted(by: { $0.key < $1.key }) {
            let key = AlbumGainDocument.scalarKey(albumKey: albumKey)
            batch.append(NewMutation(
                "scalar.set", ["key": .string(key), "value": document.json], touches: [SyncPending.scalarKey(key)], stamp: stamp
            ))
        }
        for hidden in try HiddenSongTable.all(db) {
            let key = HiddenSongDocument.scalarKey(songKey: hidden.key)
            batch.append(NewMutation(
                "scalar.set", ["key": .string(key), "value": hidden.song.json], touches: [SyncPending.scalarKey(key)], stamp: stamp
            ))
        }
        return batch
    }
}

/// Which songs here carry a tags' song key: those without a hand-set title or artist through `sync_song_keys`, and
/// edited ones through their remembered source title and artist, worked out once per materialize pass.
final class SourceSongKeyIndex {

    private var edited: [String: [Int64]]?

    func tracks(songKey: String, in db: Database) throws -> [Int64] {
        var ids = try Int64.fetchAll(
            db,
            sql: """
                SELECT k.trackId FROM sync_song_keys k JOIN tracks t ON t.id = k.trackId AND t.title = k.title AND t.artist = k.artist
                WHERE k.songKey = ? AND NOT EXISTS (SELECT 1 FROM trackEdits e WHERE e.trackId = k.trackId AND e.fields & 3 <> 0)
                """,
            arguments: [songKey]
        )
        ids.append(contentsOf: try editedIndex(db)[songKey] ?? [])
        return ids
    }

    private func editedIndex(_ db: Database) throws -> [String: [Int64]] {
        if let edited { return edited }
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT t.id, t.title, t.artist, e.fields, e.sourceTitle, e.sourceArtist
                FROM trackEdits e JOIN tracks t ON t.id = e.trackId WHERE e.fields & 3 <> 0
                """
        )
        let pairs = rows.map { row -> (artistKey: String, titleKey: String) in
            let fields = TrackInfoField(rawValue: row["fields"])
            let title: String = fields.contains(.title) ? (row["sourceTitle"] as String?) ?? row["title"] : row["title"]
            let artist: String = fields.contains(.artist) ? (row["sourceArtist"] as String?) ?? row["artist"] : row["artist"]
            return (ListenHistory.artistKey(artist), ListenHistory.titleKey(title))
        }
        var index: [String: [Int64]] = [:]
        for (row, key) in zip(rows, try ServerCoreBridge.songKeys(pairs)) {
            index[key, default: []].append(row["id"])
        }
        edited = index
        return index
    }
}
