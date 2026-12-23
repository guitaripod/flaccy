import Foundation
import MidgarCore
import FlaccyCore
import GRDB

extension DatabaseManager {

    func fetchOrCreateArtist(name: String) throws -> ArtistRecord {
        try dbQueue.write { db in
            if let existing = try ArtistRecord.filter(Column("name") == name).fetchOne(db) {
                return existing
            }
            return try ArtistRecord(name: name).insertAndFetch(db, as: ArtistRecord.self)
        }
    }

    func updateArtist(_ artist: ArtistRecord) throws {
        try dbQueue.write { db in
            try artist.update(db)
        }
    }

    public func fetchArtist(name: String) throws -> ArtistRecord? {
        try dbQueue.read { db in
            try ArtistRecord.filter(Column("name") == name).fetchOne(db)
        }
    }

    public func fetchOrCreateAlbumInfo(title: String, artist: String) throws -> AlbumInfoRecord {
        try dbQueue.write { db in
            if let existing = try AlbumInfoRecord
                .filter(Column("title") == title && Column("artist") == artist)
                .fetchOne(db) {
                return existing
            }
            return try AlbumInfoRecord(title: title, artist: artist)
                .insertAndFetch(db, as: AlbumInfoRecord.self)
        }
    }

    /// Stores album artwork once per album (first-writer-wins) instead of
    /// duplicating the BLOB on every track row.
    public func saveAlbumCoverArtIfMissing(title: String, artist: String, data: Data) throws {
        try dbQueue.write { db in
            try Self.saveAlbumCoverArtIfMissing(title: title, artist: artist, data: data, in: db)
        }
    }

    /// Keeps `data` as the album's cover in place of the one it had. A cover the person chose still outranks it.
    public func replaceAlbumCoverArt(title: String, artist: String, data: Data) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO albumInfo (title, artist, coverArtData) VALUES (?, ?, ?)
                ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
                """, arguments: [title, artist, data])
        }
    }

    static func saveAlbumCoverArtIfMissing(title: String, artist: String, data: Data, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO albumInfo (title, artist, coverArtData) VALUES (?, ?, ?)
            ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
            WHERE albumInfo.coverArtData IS NULL
        """, arguments: [title, artist, data])
    }

    public func updateAlbumInfo(_ album: AlbumInfoRecord) throws {
        try dbQueue.write { db in
            try album.update(db)
        }
    }

    public func fetchAlbumInfo(title: String, artist: String) throws -> AlbumInfoRecord? {
        try dbQueue.read { db in
            try AlbumInfoRecord
                .filter(Column("title") == title && Column("artist") == artist)
                .fetchOne(db)
        }
    }

    /// Reports what an album is still missing without touching `coverArtData`,
    /// so deciding whether to enrich a thousand albums never pulls a thousand
    /// JPEGs through SQLite: its own row first, then what its songs state.
    public func fetchAlbumInfoStatus(title: String, artist: String) throws -> AlbumInfoStatus {
        try dbQueue.read { db in
            let row = try Row.fetchOne(db, sql: """
                SELECT coverArtData IS NOT NULL AS hasCover, year, genre, musicBrainzID
                FROM albumInfo WHERE title = ? AND artist = ?
                """, arguments: [title, artist])
            var year: String? = row?["year"]
            var genre: String? = row?["genre"]
            if year == nil || genre == nil {
                let songs = try Self.songDetails(ofRelease: title, artist: artist, in: db)
                year = year ?? songs.year
                genre = genre ?? songs.genre
            }
            return AlbumInfoStatus(
                hasCover: row?["hasCover"] ?? false,
                year: year.flatMap { $0.isEmpty ? nil : $0 },
                genre: genre.flatMap { $0.isEmpty ? nil : $0 },
                isYearKnown: year != nil,
                isGenreKnown: genre != nil,
                mbid: row?["musicBrainzID"]
            )
        }
    }

    /// Whether the library keeps a cover under `title` and `artist`.
    public func hasAlbumCover(title: String, artist: String) throws -> Bool {
        try dbQueue.read { db in
            try Bool.fetchOne(
                db, sql: "SELECT 1 FROM albumInfo WHERE title = ? AND artist = ? AND coverArtData IS NOT NULL", arguments: [title, artist]
            ) ?? false
        }
    }
}
