import Foundation
import MidgarCore
import FlaccyCore
import GRDB

extension DatabaseManager {

    @discardableResult
    public func insertTrack(_ track: TrackRecord) throws -> TrackRecord {
        try dbQueue.write { db in
            try track.insertAndFetch(db, as: TrackRecord.self)
        }
    }

    func updateTrack(_ track: TrackRecord) throws {
        try dbQueue.write { db in
            try track.update(db)
        }
    }

    /// Writes what an identification pass read from a song's filename: its title, artist, album and track number, and that
    /// it was analyzed. Only those columns, since the pass reads its rows long before it answers, and a love, a play or a move
    /// to a server made in between must survive it. Returns false when no row has that path any more.
    @discardableResult
    public func applyIdentification(
        fileURL: String, title: String, artist: String, albumTitle: String, trackNumber: Int
    ) throws -> Bool {
        try dbQueue.write { db in
            try db.execute(
                sql: """
                    UPDATE tracks SET title = ?, artist = ?, albumTitle = ?, trackNumber = ?, aiAnalyzed = 1
                    WHERE fileURL = ? AND remoteServer IS NULL
                    """,
                arguments: [title, artist, albumTitle, trackNumber, fileURL]
            )
            return db.changesCount > 0
        }
    }

    /// Inserts each row independently inside the batch transaction so one
    /// conflicting row (e.g. a duplicate fileURL from a concurrent import)
    /// never rolls back the other tracks in the batch. Embedded artwork is
    /// hoisted into `albumInfo` once per album rather than duplicated on every
    /// track row, which is what lets the enrichment queue see that an album
    /// already has a cover and skip it.
    public func insertTracks(_ tracks: [TrackRecord]) throws {
        guard !tracks.isEmpty else { return }
        try dbQueue.write { db in
            for track in tracks {
                do {
                    try Self.hoistingCoverArt(track, in: db).insert(db)
                } catch {
                    MidgarLog.error("Skipped track insert for \(track.fileURL): \(error.localizedDescription)", category: .database)
                }
            }
        }
    }

    /// Moves a track's embedded artwork to its album and returns the row to
    /// store. A track with no album title keeps its own artwork, since there is
    /// no album row that could hold it — the same rule migration v10 applies.
    private static func hoistingCoverArt(_ track: TrackRecord, in db: Database) throws -> TrackRecord {
        guard !track.albumTitle.isEmpty, let artwork = track.artworkData else { return track }
        try saveAlbumCoverArtIfMissing(title: track.albumTitle, artist: track.artist, data: artwork, in: db)
        var stripped = track
        stripped.artworkData = nil
        return stripped
    }

    /// Fetches every track without the artwork BLOB column so full-library reads stay lean;
    /// `artworkData` decodes as nil. Use `fetchAlbumArtwork(title:artist:)` for images.
    /// Every track without its artwork. Only copying the rows holds the
    /// database; decoding them into records, the slow part on a library of
    /// twelve thousand songs, happens after it is released, so the Library's
    /// launch read does not keep Home's covers waiting.
    public func fetchAllTracks() throws -> [TrackRecord] {
        let rows = try dbQueue.read { db in
            try Row.fetchAll(db, TrackRecord.select(Self.trackColumnsWithoutArtwork))
        }
        return try rows.map { try TrackRecord(row: $0) }
    }

    /// Every song's light row in no order, for a map that is looked up by path.
    public func fetchAllTracksLightweight() throws -> [LightTrackRecord] {
        try dbQueue.read { db in
            try LightTrackRecord.fetchAll(db, TrackRecord.select(LightTrackRecord.columns))
        }
    }

    private static let trackColumnsWithoutArtworkOrVersion: [Column] = [
        Column("id"), Column("fileURL"), Column("title"), Column("artist"),
        Column("albumTitle"), Column("albumArtist"), Column("trackNumber"), Column("duration"),
        Column("lastFMArtworkURL"), Column("musicBrainzID"), Column("albumMusicBrainzID"),
        Column("dateAdded"), Column("lastPlayed"), Column("playCount"),
        Column("aiAnalyzed"), Column("analysisAttemptedAt"),
        Column("codec"), Column("bitDepth"), Column("sampleRate"), Column("channels"),
        Column("loved"), Column("lovedPendingOp"),
        Column("taggedYear"), Column("taggedGenre"),
    ]

    /// The lean read list: everything but the artwork BLOB. The version columns
    /// ride along on reads only, so a row written back from an older snapshot
    /// can never roll a newer revision back.
    private static let trackColumnsWithoutArtwork: [Column] = trackColumnsWithoutArtworkOrVersion + [
        Column("fileSize"), Column("fileModifiedMs"), Column("audioFingerprint"),
        Column("revision"), Column("revisedAt"),
        Column("remoteServer"), Column("remoteSuffix"), Column("remoteSize"),
        Column("remoteCoverArt"), Column("remoteAlbumId"), Column("pinned"),
    ]

    private static let remoteRowPattern = RemoteTrackPath.scheme + "%"

    /// The paths of the rows that stand for a file in the library folder. A song on a
    /// server has no file to find there, so the folder scan must never see its row.
    public func fetchAllTrackRelativePaths() throws -> Set<String> {
        try dbQueue.read { db in
            let paths = try String.fetchAll(
                db, sql: "SELECT fileURL FROM tracks WHERE remoteServer IS NULL"
            )
            return Set(paths)
        }
    }

    /// The library-folder songs filed with no place on their release.
    public func fetchLocalPathsWithoutTrackNumber() throws -> [String] {
        try dbQueue.read { db in
            try String.fetchAll(
                db, sql: "SELECT fileURL FROM tracks WHERE remoteServer IS NULL AND trackNumber <= 0 ORDER BY fileURL"
            )
        }
    }

    /// Writes the places a fresh read of the tags found into the rows that
    /// still have none, so a number set meanwhile by hand or by a re-tag is
    /// never overwritten. Returns how many rows changed.
    @discardableResult
    public func fillMissingTrackNumbers(_ numbers: [String: Int]) throws -> Int {
        guard !numbers.isEmpty else { return 0 }
        return try dbQueue.write { db in
            var changed = 0
            for (path, number) in numbers where number > 0 {
                try db.execute(
                    sql: "UPDATE tracks SET trackNumber = ? WHERE fileURL = ? AND trackNumber <= 0",
                    arguments: [number, path]
                )
                changed += db.changesCount
            }
            return changed
        }
    }

    /// When each song that has been played was last played, by its row id.
    public func lastPlayedByTrackID() throws -> [Int64: Date] {
        try dbQueue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT id, lastPlayed FROM tracks WHERE lastPlayed IS NOT NULL")
            return Dictionary(rows.compactMap { row in (row["lastPlayed"] as Date?).map { (row["id"] as Int64, $0) } }, uniquingKeysWith: { first, _ in first })
        }
    }

    public func fetchTrackSortKeys() throws -> [(fileURL: String, lastPlayed: Date?)] {
        try dbQueue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT fileURL, lastPlayed FROM tracks")
            return rows.map { (fileURL: $0["fileURL"], lastPlayed: $0["lastPlayed"]) }
        }
    }

    /// Every track's relative path with the date it entered the library.
    public func fetchTrackDateAddedByPath() throws -> [(path: String, dateAdded: Date)] {
        try dbQueue.read { db in try Self.trackDateAddedByPath(db) }
    }

    static func trackDateAddedByPath(_ db: Database) throws -> [(path: String, dateAdded: Date)] {
        let rows = try Row.fetchAll(db, sql: "SELECT fileURL, dateAdded FROM tracks")
        return rows.map { (path: $0["fileURL"], dateAdded: $0["dateAdded"]) }
    }

    public func fetchTrack(byRelativePath path: String) throws -> TrackRecord? {
        try dbQueue.read { db in
            try TrackRecord.filter(Column("fileURL") == path).fetchOne(db)
        }
    }

    /// The rows for `paths` keyed by path, read in one transaction a few
    /// hundred paths at a time; a path with no row is simply absent.
    public func fetchTracks(byRelativePaths paths: [String]) throws -> [String: TrackRecord] {
        let unique = Array(Set(paths))
        guard !unique.isEmpty else { return [:] }
        return try dbQueue.read { db in
            var byPath: [String: TrackRecord] = [:]
            byPath.reserveCapacity(unique.count)
            var start = 0
            while start < unique.count {
                let chunk = Array(unique[start..<min(start + Self.pathLookupChunk, unique.count)])
                for record in try TrackRecord.filter(chunk.contains(Column("fileURL"))).fetchAll(db) {
                    byPath[record.fileURL] = record
                }
                start += Self.pathLookupChunk
            }
            return byPath
        }
    }

    private static let pathLookupChunk = 500

    public func deleteTrack(id: Int64) throws {
        try dbQueue.write { db in
            if let fileURL = try String.fetchOne(db, sql: "SELECT fileURL FROM tracks WHERE id = ?", arguments: [id]) {
                _ = try PlaylistTrackRecord.filter(Column("trackFileURL") == fileURL).deleteAll(db)
            }
            _ = try TrackRecord.deleteOne(db, id: id)
        }
    }

    /// Drops the library-folder rows whose file is gone. Rows of songs on a server, and the
    /// playlist places that hold them, stay: the folder scan knows nothing about them.
    public func deleteTracksNotIn(relativePaths: Set<String>) throws {
        try dbQueue.write { db in
            let isLocalPlaylistPlace = !Column("trackFileURL").like(Self.remoteRowPattern)
            let isLocalRow = Column("remoteServer") == nil
            if relativePaths.isEmpty {
                _ = try PlaylistTrackRecord.filter(isLocalPlaylistPlace).deleteAll(db)
                _ = try TrackRecord.filter(isLocalRow).deleteAll(db)
            } else {
                _ = try PlaylistTrackRecord
                    .filter(isLocalPlaylistPlace && !relativePaths.contains(Column("trackFileURL")))
                    .deleteAll(db)
                _ = try TrackRecord
                    .filter(isLocalRow && !relativePaths.contains(Column("fileURL")))
                    .deleteAll(db)
            }
            try Self.sweepOrphanedAlbumEnrichment(in: db)
        }
    }

    /// Forgets every song stored on this device in one transaction, apart from the files still at `paths`: their rows, the
    /// playlist places that held them, their previous versions and preferred versions, and the moves to a server whose files
    /// had not left yet. Songs on a server, their places, plays and loves, and every playlist stay. Returns how many rows went.
    @discardableResult
    public func deleteLocalTracks(keeping paths: Set<String> = []) throws -> Int {
        try dbQueue.write { db in
            let localPlace = !Column("trackFileURL").like(Self.remoteRowPattern) && !paths.contains(Column("trackFileURL"))
            _ = try PlaylistTrackRecord.filter(localPlace).deleteAll(db)
            let removed = try TrackRecord.filter(Column("remoteServer") == nil && !paths.contains(Column("fileURL"))).deleteAll(db)
            try db.execute(sql: "DELETE FROM previousVersions WHERE trackFileURL NOT IN (SELECT fileURL FROM tracks)")
            try db.execute(sql: "DELETE FROM preferredSongVersions WHERE fileURL NOT IN (SELECT fileURL FROM tracks)")
            try db.execute(sql: "DELETE FROM serverMoves WHERE done = 0")
            try Self.sweepOrphanedAlbumEnrichment(in: db)
            return removed
        }
    }

    /// Drops enrichment state for albums the library no longer contains, for
    /// callers that retitle without deleting a track — an AI identification
    /// pass rewrites `albumTitle`/`artist`, which changes the key, so the old
    /// one would otherwise keep its exhausted verdict and keep inflating the
    /// report's "Gave up" count forever. Run it once per batch: it is a
    /// full-table anti-join, not per-row work.
    public func sweepOrphanedAlbumEnrichment() throws {
        try dbQueue.write { db in try Self.sweepOrphanedAlbumEnrichment(in: db) }
    }

    /// Drops enrichment state for albums the library no longer contains, in the
    /// same transaction as the track delete so the two can never disagree. An
    /// AI retitle changes the key, so the renamed album arrives as a new pending
    /// entity instead of inheriting the old one's exhausted verdict.
    static func sweepOrphanedAlbumEnrichment(in db: Database) throws {
        try db.execute(sql: """
            DELETE FROM enrichmentState
            WHERE scope = 'album'
              AND key NOT IN (
                  SELECT flaccy_norm(albumTitle) || char(31) || flaccy_norm(artist)
                  FROM tracks WHERE albumTitle <> ''
              )
            """)
    }

    public func setPlayCount(relativePath: String, count: Int) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE tracks SET playCount = ? WHERE fileURL = ?", arguments: [count, relativePath])
        }
    }

    func rewriteAlbumTitle(from oldTitle: String, to newTitle: String, artist: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE tracks SET albumTitle = ? WHERE albumTitle = ? AND artist = ?", arguments: [newTitle, oldTitle, artist])
        }
    }

    /// Applies a whole library-hygiene plan in ONE transaction: album-info of
    /// each redundant variant is COALESCE-merged into the canonical album, the
    /// variant tracks are retitled, and each surviving duplicate keeper inherits
    /// the loved flag and highest play count of its group. File trashing happens
    /// outside this call (files can't participate in a DB transaction).
    public func applyHygiene(
        retitles: [AlbumRetitle],
        keeperUpdates: [KeeperUpdate],
        albumInfoMerges: [AlbumInfoMerge],
        loserRelativePaths: [String]
    ) throws {
        try dbQueue.write { db in
            for path in loserRelativePaths {
                _ = try PlaylistTrackRecord.filter(Column("trackFileURL") == path).deleteAll(db)
                _ = try TrackRecord.filter(Column("fileURL") == path).deleteAll(db)
            }
            for merge in albumInfoMerges {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO albumInfo (title, artist) VALUES (?, ?)",
                    arguments: [merge.canonicalTitle, merge.canonicalArtist]
                )
                for variant in merge.variants where !(variant.title == merge.canonicalTitle && variant.artist == merge.canonicalArtist) {
                    try db.execute(sql: """
                        UPDATE albumInfo SET
                            coverArtURL = COALESCE(coverArtURL, (SELECT coverArtURL FROM albumInfo WHERE title = :vt AND artist = :va)),
                            coverArtData = COALESCE(coverArtData, (SELECT coverArtData FROM albumInfo WHERE title = :vt AND artist = :va)),
                            customCoverData = COALESCE(customCoverData, (SELECT customCoverData FROM albumInfo WHERE title = :vt AND artist = :va)),
                            musicBrainzID = COALESCE(musicBrainzID, (SELECT musicBrainzID FROM albumInfo WHERE title = :vt AND artist = :va)),
                            year = COALESCE(year, (SELECT year FROM albumInfo WHERE title = :vt AND artist = :va)),
                            genre = COALESCE(genre, (SELECT genre FROM albumInfo WHERE title = :vt AND artist = :va)),
                            lastFetched = COALESCE(lastFetched, (SELECT lastFetched FROM albumInfo WHERE title = :vt AND artist = :va))
                        WHERE title = :ct AND artist = :ca
                    """, arguments: ["vt": variant.title, "va": variant.artist, "ct": merge.canonicalTitle, "ca": merge.canonicalArtist])
                    try db.execute(
                        sql: "DELETE FROM albumInfo WHERE title = ? AND artist = ?",
                        arguments: [variant.title, variant.artist]
                    )
                }
            }
            for retitle in retitles {
                try db.execute(
                    sql: """
                        UPDATE tracks SET albumTitle = ?, artist = ?
                        WHERE albumTitle = ? AND artist = ? AND COALESCE(NULLIF(albumArtist, ''), artist) = ? AND remoteServer IS NULL
                        """,
                    arguments: [retitle.toTitle, retitle.toArtist, retitle.fromTitle, retitle.fromArtist, retitle.fromCredit]
                )
            }
            for update in keeperUpdates {
                try db.execute(
                    sql: "UPDATE tracks SET loved = ?, playCount = ? WHERE fileURL = ?",
                    arguments: [update.loved, update.playCount, update.relativePath]
                )
            }
            try Self.sweepOrphanedAlbumEnrichment(in: db)
        }
    }

    func findTrack(title: String, artist: String) throws -> TrackRecord? {
        try dbQueue.read { db in
            try TrackRecord
                .filter(Column("title").collating(.nocase) == title && Column("artist").collating(.nocase) == artist)
                .fetchOne(db)
        }
    }

    public func fetchRecentlyPlayedAlbums(limit: Int) throws -> [(albumTitle: String, artist: String)] {
        try dbQueue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT albumTitle, COALESCE(NULLIF(albumArtist, ''), artist) AS artist
                FROM tracks
                WHERE lastPlayed IS NOT NULL
                ORDER BY lastPlayed DESC
                LIMIT ?
            """, arguments: [limit])
            return rows.map { (albumTitle: $0["albumTitle"], artist: $0["artist"]) }
        }
    }
}
