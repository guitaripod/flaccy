import FlaccyCore
import Foundation
import GRDB
import MidgarCore

/// One song's details as Get Info reads them, with the fields the person has set by hand.
public struct TrackInfoSnapshot: Sendable, Equatable {
    public let trackID: Int64
    public let fileURL: String
    public let values: TrackInfoValues
    public let edited: TrackInfoField
}

/// What a Get Info save changed: the songs whose rows it rewrote, by stored path.
public struct TrackInfoSaveResult: Sendable, Equatable {
    public let paths: [String]
}

/// One song whose hand-set details Revert put back, with the fields it restored and the original values it used.
public struct TrackInfoRestored: Sendable, Equatable {
    public let fileURL: String
    public let fields: TrackInfoField
    public let source: TrackInfoValues
}

/// What a Get Info revert changed: the songs whose rows it rewrote and what it put back on each.
public struct TrackInfoRevertResult: Sendable, Equatable {
    public let paths: [String]
    public let restored: [TrackInfoRestored]
}

extension DatabaseManager {

    /// The details of `trackIDs` as stored now, in the order asked, skipping ids with no row.
    public func trackInfo(trackIDs: [Int64]) throws -> [TrackInfoSnapshot] {
        try dbQueue.read { db in
            try trackIDs.compactMap { id in try Self.snapshot(trackID: id, in: db) }
        }
    }

    /// Writes a Get Info edit to `trackIDs` and remembers it, so no scan, re-tag, server refresh or cleanup pass
    /// changes those fields again until the person reverts them (`TrackEditsSchema`). A song whose title or artist
    /// changes keeps the volume the person gave it, and an album whose title or credit changes keeps its cover, year
    /// and genre. Mirrors `Db::edit_track_info` in the Linux client.
    @discardableResult
    public func editTrackInfo(trackIDs: [Int64], edit: TrackInfoEdit, at now: Date = Date()) throws -> TrackInfoSaveResult {
        guard !edit.isEmpty, !trackIDs.isEmpty else { return TrackInfoSaveResult(paths: []) }
        return try dbQueue.write { db in
            let recorder = try ServerSyncRecorder(db, gate: serverSyncGate)
            let paths = try Self.applyEdit(edit, trackIDs: trackIDs, at: now, recorder: recorder, in: db)
            if let recorder { try Self.recordSongEdits(trackIDs: trackIDs, recorder: recorder, in: db) }
            return TrackInfoSaveResult(paths: paths)
        }
    }

    /// Writes `edit` to `trackIDs` inside the caller's transaction and answers the stored paths of the songs whose
    /// rows changed. With a recorder, a song volume carried to a new name goes to Flaccy Server too.
    static func applyEdit(
        _ edit: TrackInfoEdit, trackIDs: [Int64], at now: Date, recorder: ServerSyncRecorder?, in db: Database
    ) throws -> [String] {
        var paths: [String] = []
        for id in trackIDs {
            guard let before = try snapshot(trackID: id, in: db) else { continue }
            let after = edit.applied(to: before.values)
            let changed = TrackInfoEdit.between(before.values, after).fields
            try remember(edit, over: before, at: now, in: db)
            guard !changed.isEmpty else { continue }
            try write(after, fields: changed, trackID: id, in: db)
            try carryAlbumInfo(from: before.values, to: after, in: db)
            try carrySongGain(from: before.values, to: after, recorder: recorder, in: db)
            try carrySongTimes(from: before.values, to: after, recorder: recorder, in: db)
            try carryHiddenSong(from: before.values, to: after, recorder: recorder, in: db)
            paths.append(before.fileURL)
        }
        try sweepOrphanedAlbumEnrichment(in: db)
        return paths
    }

    /// Forgets every hand-set detail of `trackIDs` and puts back what the file's tags, the server or the cleanup
    /// pass last said. Returns the paths rewritten and, for each, the fields and original values put back so the
    /// files can follow. Mirrors `Db::revert_track_info` in the Linux client.
    @discardableResult
    public func revertTrackInfo(trackIDs: [Int64]) throws -> TrackInfoRevertResult {
        try dbQueue.write { db in
            let recorder = try ServerSyncRecorder(db, gate: serverSyncGate)
            let keys = recorder == nil ? [:] : try Self.sourceSongKeys(trackIDs: trackIDs, editedOnly: true, in: db)
            let result = try Self.applyRevert(trackIDs: trackIDs, recorder: recorder, in: db)
            for key in Set(keys.values) {
                try recorder?.scalarCleared(key: SongEditDocument.scalarKey(songKey: key))
            }
            return result
        }
    }

    /// Forgets the hand-set details of `trackIDs` inside the caller's transaction and answers the stored paths of the
    /// songs whose rows changed with the original values Revert put back on each.
    static func applyRevert(trackIDs: [Int64], recorder: ServerSyncRecorder?, in db: Database) throws -> TrackInfoRevertResult {
        var paths: [String] = []
        var restored: [TrackInfoRestored] = []
        for id in trackIDs {
            guard let edits = try Row.fetchOne(db, sql: "SELECT * FROM trackEdits WHERE trackId = ?", arguments: [id]),
                  let before = try snapshot(trackID: id, in: db)
            else { continue }
            try db.execute(sql: "DELETE FROM trackEdits WHERE trackId = ?", arguments: [id])
            let fields = TrackInfoField(rawValue: edits["fields"])
            let source = TrackInfoValues(
                title: edits["sourceTitle"] ?? before.values.title,
                artist: edits["sourceArtist"] ?? before.values.artist,
                albumTitle: edits["sourceAlbumTitle"] ?? before.values.albumTitle,
                albumArtist: edits["sourceAlbumArtist"],
                trackNumber: edits["sourceTrackNumber"] ?? before.values.trackNumber,
                discNumber: edits["sourceDiscNumber"]
            )
            let after = TrackInfoEdit(fields: fields, values: source).applied(to: before.values)
            let changed = TrackInfoEdit.between(before.values, after).fields
            guard !changed.isEmpty else { continue }
            try write(after, fields: changed, trackID: id, in: db)
            try carryAlbumInfo(from: before.values, to: after, in: db)
            try carrySongGain(from: before.values, to: after, recorder: recorder, in: db)
            try carrySongTimes(from: before.values, to: after, recorder: recorder, in: db)
            try carryHiddenSong(from: before.values, to: after, recorder: recorder, in: db)
            paths.append(before.fileURL)
            restored.append(TrackInfoRestored(fileURL: before.fileURL, fields: changed, source: source))
        }
        try sweepOrphanedAlbumEnrichment(in: db)
        return TrackInfoRevertResult(paths: paths, restored: restored)
    }

    /// Sets an album's year and genre by hand on every album row its songs are looked up under, so the details
    /// resolver finds the person's value whichever row it reads first. Enrichment fills only unknown details, so a
    /// value set here stays. `.some(nil)` clears a detail, which then hides what the songs' own tags say as well; nil
    /// leaves it. Mirrors `Db::set_album_details`.
    public func setAlbumDetails(
        trackIDs: [Int64], displayTitle: String, displayArtist: String, year: String??, genre: String??
    ) throws {
        guard year != nil || genre != nil, !trackIDs.isEmpty else { return }
        try dbQueue.write { db in
            try Self.writeAlbumDetails(
                trackIDs: trackIDs, displayTitle: displayTitle, displayArtist: displayArtist,
                year: year.map { $0 ?? "" }, genre: genre.map { $0 ?? "" }, in: db
            )
            if let recorder = try ServerSyncRecorder(db, gate: serverSyncGate) {
                try Self.recordAlbumDetails(title: displayTitle, artist: displayArtist, recorder: recorder, in: db)
            }
        }
    }

    /// `setAlbumDetails` inside the caller's transaction, where an empty text is a cleared detail and stays apart from one
    /// nobody knows. Answers whether a year or a genre changed.
    @discardableResult
    static func writeAlbumDetails(
        trackIDs: [Int64], displayTitle: String, displayArtist: String, year: String?, genre: String?, in db: Database
    ) throws -> Bool {
        var keys: [AlbumKey] = [AlbumKey(title: displayTitle, artist: displayArtist)]
        for id in trackIDs {
            guard let row = try Row.fetchOne(
                db, sql: "SELECT albumTitle, artist, albumArtist FROM tracks WHERE id = ?", arguments: [id]
            ) else { continue }
            let title: String = row["albumTitle"]
            let artist: String = row["artist"]
            let credit: String? = row["albumArtist"]
            keys.append(AlbumKey(title: title, artist: artist))
            if let credit, !credit.isEmpty { keys.append(AlbumKey(title: title, artist: credit)) }
        }
        var changed = false
        for key in Set(keys) where !key.title.isEmpty {
            try db.execute(
                sql: "INSERT OR IGNORE INTO albumInfo (title, artist) VALUES (?, ?)",
                arguments: [key.title, key.artist]
            )
            if let year {
                try db.execute(
                    sql: "UPDATE albumInfo SET year = ?1 WHERE title = ?2 AND artist = ?3 AND year IS NOT ?1",
                    arguments: [year, key.title, key.artist]
                )
                changed = changed || db.changesCount > 0
            }
            if let genre {
                try db.execute(
                    sql: "UPDATE albumInfo SET genre = ?1 WHERE title = ?2 AND artist = ?3 AND genre IS NOT ?1",
                    arguments: [genre, key.title, key.artist]
                )
                changed = changed || db.changesCount > 0
            }
        }
        return changed
    }

    struct AlbumKey: Hashable {
        let title: String
        let artist: String
    }

    static func snapshot(trackID: Int64, in db: Database) throws -> TrackInfoSnapshot? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT t.fileURL, t.title, t.artist, t.albumTitle, t.albumArtist, t.trackNumber, t.discNumber,
                       COALESCE(e.fields, 0) AS edited
                FROM tracks t LEFT JOIN trackEdits e ON e.trackId = t.id
                WHERE t.id = ?
                """,
            arguments: [trackID]
        ) else { return nil }
        return TrackInfoSnapshot(
            trackID: trackID,
            fileURL: row["fileURL"],
            values: TrackInfoValues(
                title: row["title"],
                artist: row["artist"],
                albumTitle: row["albumTitle"],
                albumArtist: row["albumArtist"],
                trackNumber: row["trackNumber"],
                discNumber: row["discNumber"]
            ),
            edited: TrackInfoField(rawValue: row["edited"])
        )
    }

    /// Records the edit on the song's `trackEdits` row. A field set for the first time keeps the song's current
    /// value as its source; a field set again keeps the source it already had.
    private static func remember(_ edit: TrackInfoEdit, over before: TrackInfoSnapshot, at now: Date, in db: Database) throws {
        let current = before.values
        let values = edit.values
        let arguments: [(any DatabaseValueConvertible)?] = [
            before.trackID, edit.fields.rawValue,
            values.title, values.artist, values.albumTitle, values.albumArtist, values.trackNumber, values.discNumber,
            current.title, current.artist, current.albumTitle, current.albumArtist, current.trackNumber, current.discNumber,
            now,
        ]
        try db.execute(
            sql: """
                INSERT INTO trackEdits (
                    trackId, fields, title, artist, albumTitle, albumArtist, trackNumber, discNumber,
                    sourceTitle, sourceArtist, sourceAlbumTitle, sourceAlbumArtist, sourceTrackNumber, sourceDiscNumber,
                    editedAt
                ) VALUES (?1, ?2,
                    CASE WHEN ?2 & 1 THEN ?3 END, CASE WHEN ?2 & 2 THEN ?4 END, CASE WHEN ?2 & 4 THEN ?5 END,
                    CASE WHEN ?2 & 8 THEN ?6 END, CASE WHEN ?2 & 16 THEN ?7 END, CASE WHEN ?2 & 32 THEN ?8 END,
                    CASE WHEN ?2 & 1 THEN ?9 END, CASE WHEN ?2 & 2 THEN ?10 END, CASE WHEN ?2 & 4 THEN ?11 END,
                    CASE WHEN ?2 & 8 THEN ?12 END, CASE WHEN ?2 & 16 THEN ?13 END, CASE WHEN ?2 & 32 THEN ?14 END,
                    ?15)
                ON CONFLICT(trackId) DO UPDATE SET
                    title = CASE WHEN ?2 & 1 THEN ?3 ELSE title END,
                    artist = CASE WHEN ?2 & 2 THEN ?4 ELSE artist END,
                    albumTitle = CASE WHEN ?2 & 4 THEN ?5 ELSE albumTitle END,
                    albumArtist = CASE WHEN ?2 & 8 THEN ?6 ELSE albumArtist END,
                    trackNumber = CASE WHEN ?2 & 16 THEN ?7 ELSE trackNumber END,
                    discNumber = CASE WHEN ?2 & 32 THEN ?8 ELSE discNumber END,
                    sourceTitle = CASE WHEN ?2 & 1 AND NOT fields & 1 THEN ?9 ELSE sourceTitle END,
                    sourceArtist = CASE WHEN ?2 & 2 AND NOT fields & 2 THEN ?10 ELSE sourceArtist END,
                    sourceAlbumTitle = CASE WHEN ?2 & 4 AND NOT fields & 4 THEN ?11 ELSE sourceAlbumTitle END,
                    sourceAlbumArtist = CASE WHEN ?2 & 8 AND NOT fields & 8 THEN ?12 ELSE sourceAlbumArtist END,
                    sourceTrackNumber = CASE WHEN ?2 & 16 AND NOT fields & 16 THEN ?13 ELSE sourceTrackNumber END,
                    sourceDiscNumber = CASE WHEN ?2 & 32 AND NOT fields & 32 THEN ?14 ELSE sourceDiscNumber END,
                    fields = fields | ?2,
                    editedAt = ?15
                """,
            arguments: StatementArguments(arguments)
        )
    }

    private static func write(_ values: TrackInfoValues, fields: TrackInfoField, trackID: Int64, in db: Database) throws {
        var assignments: [String] = []
        var arguments: [(any DatabaseValueConvertible)?] = []
        if fields.contains(.title) { assignments.append("title = ?"); arguments.append(values.title) }
        if fields.contains(.artist) { assignments.append("artist = ?"); arguments.append(values.artist) }
        if fields.contains(.albumTitle) { assignments.append("albumTitle = ?"); arguments.append(values.albumTitle) }
        if fields.contains(.albumArtist) { assignments.append("albumArtist = ?"); arguments.append(values.albumArtist) }
        if fields.contains(.trackNumber) { assignments.append("trackNumber = ?"); arguments.append(values.trackNumber) }
        if fields.contains(.discNumber) { assignments.append("discNumber = ?"); arguments.append(values.discNumber) }
        guard !assignments.isEmpty else { return }
        arguments.append(trackID)
        try db.execute(
            sql: "UPDATE tracks SET \(assignments.joined(separator: ", ")) WHERE id = ?",
            arguments: StatementArguments(arguments)
        )
    }

    /// Gives the album a song now belongs to the cover, custom cover, year, genre and identifiers of the album it
    /// came from, under both keys albums are looked up by (the release credit and the performing artist), filling
    /// only what the destination lacks so moving a song onto an existing album never replaces that album's cover.
    private static func carryAlbumInfo(from before: TrackInfoValues, to after: TrackInfoValues, in db: Database) throws {
        guard !after.albumTitle.isEmpty else { return }
        let oldKeys = albumKeys(of: before)
        let newKeys = albumKeys(of: after)
        guard oldKeys != newKeys else { return }
        let columns = try albumInfoDetailColumns(in: db)
        guard !columns.isEmpty else { return }
        let names = columns.joined(separator: ", ")
        let fills = columns.map { "\($0) = COALESCE(albumInfo.\($0), excluded.\($0))" }.joined(separator: ", ")
        for new in newKeys {
            for old in oldKeys where old != new {
                try db.execute(
                    sql: """
                        INSERT INTO albumInfo (title, artist, \(names))
                        SELECT ?, ?, \(names) FROM albumInfo WHERE title = ? AND artist = ?
                        ON CONFLICT(title, artist) DO UPDATE SET \(fills)
                        """,
                    arguments: [new.title, new.artist, old.title, old.artist]
                )
            }
        }
    }

    private static func albumKeys(of values: TrackInfoValues) -> [AlbumKey] {
        var keys = [AlbumKey(title: values.albumTitle, artist: values.artist)]
        if let credit = values.albumArtist, !credit.isEmpty, credit != values.artist {
            keys.append(AlbumKey(title: values.albumTitle, artist: credit))
        }
        return keys
    }

    private static func albumInfoDetailColumns(in db: Database) throws -> [String] {
        try db.columns(in: "albumInfo").map(\.name).filter { !["id", "title", "artist"].contains($0) }
    }

    /// Moves the person's volume for a song to its new name when its title or artist changes, unless the new name
    /// already has one, and tells Flaccy Server about both keys when a recorder is given.
    private static func carrySongGain(
        from before: TrackInfoValues, to after: TrackInfoValues, recorder: ServerSyncRecorder?, in db: Database
    ) throws {
        guard before.title != after.title || before.artist != after.artist else { return }
        let oldKey = try ServerSongIdentity.songKey(title: before.title, artist: before.artist)
        let newKey = try ServerSongIdentity.songKey(title: after.title, artist: after.artist)
        guard oldKey != newKey,
              let tenths = try Int.fetchOne(db, sql: "SELECT tenths FROM songGains WHERE songKey = ?", arguments: [oldKey]),
              try Int.fetchOne(db, sql: "SELECT tenths FROM songGains WHERE songKey = ?", arguments: [newKey]) == nil
        else { return }
        let stillUsed = try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS (SELECT 1 FROM tracks WHERE title = ? AND artist = ?)",
            arguments: [before.title, before.artist]
        ) ?? false
        if try SongGainTable.write(db, songKey: newKey, tenths: tenths) {
            try recorder?.songGain(songKey: newKey, tenths: tenths)
        }
        if !stillUsed, try SongGainTable.write(db, songKey: oldKey, tenths: 0) {
            try recorder?.songGain(songKey: oldKey, tenths: 0)
        }
    }

    /// Moves a song's start and stop times to its new title and artist, as its volume moves.
    private static func carrySongTimes(
        from before: TrackInfoValues, to after: TrackInfoValues, recorder: ServerSyncRecorder?, in db: Database
    ) throws {
        guard before.title != after.title || before.artist != after.artist else { return }
        let oldKey = try ServerSongIdentity.songKey(title: before.title, artist: before.artist)
        let newKey = try ServerSongIdentity.songKey(title: after.title, artist: after.artist)
        guard oldKey != newKey, let times = try SongTimesTable.read(db, songKey: oldKey),
              try SongTimesTable.read(db, songKey: newKey) == nil
        else { return }
        if try SongTimesTable.write(db, songKey: newKey, times: times) {
            try recorder?.songTimes(songKey: newKey, times: times)
        }
        if try !stillUsed(before, in: db), try SongTimesTable.write(db, songKey: oldKey, times: SongTimes()) {
            try recorder?.songTimes(songKey: oldKey, times: SongTimes())
        }
    }

    private static func stillUsed(_ values: TrackInfoValues, in db: Database) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM tracks WHERE title = ? AND artist = ?)", arguments: [values.title, values.artist]
        ) ?? false
    }
}
