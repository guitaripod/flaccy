import Foundation
import MidgarCore
import FlaccyCore
import GRDB

extension DatabaseManager {

    /// Settles `tracks.albumArtist` for every release in the library, which is
    /// the step that lets a compilation exist at all.
    ///
    /// A credit cannot be decided one file at a time — "eleven of thirty-one
    /// tracks" is only a fact about a whole release — so the scan stores the
    /// `ALBUMARTIST` tag and nothing else, and this pass fills in the rest once
    /// every track is on the table. Releases cluster by normalized album title
    /// within their containing folder, so `Album/CD1` and `Album/CD2` resolve
    /// separately and then group back together under one credit, while two
    /// unrelated "Greatest Hits" loose at the library root stay apart
    /// (`AlbumCredit.releaseScope` is nil there and the performing artist scopes
    /// the cluster instead, which is the behaviour that predates this pass).
    ///
    /// Mirrors `Db::resolve_album_credits` in the Linux client. Returns how many
    /// rows changed credit; idempotent over an unchanged library.
    @discardableResult
    public func resolveAlbumCredits() throws -> Int {
        let settled = try dbQueue.read { db in
            try Self.creditUpdates(in: db).isEmpty && !Self.hasCoversToAdopt(in: db)
        }
        guard !settled else { return 0 }
        return try dbQueue.write { db in
            let updates = try Self.creditUpdates(in: db)
            for (fileURL, credit) in updates {
                try db.execute(
                    sql: "UPDATE tracks SET albumArtist = ? WHERE fileURL = ?",
                    arguments: [credit, fileURL]
                )
            }
            try db.execute(sql: Self.adoptCoversForCreditedReleasesSQL)
            return updates.count
        }
    }

    /// The credit every track should carry where it differs from the one it
    /// has, keyed by `fileURL`, leaving alone a song whose album artist the
    /// person set in Get Info (the trigger would put it back on every launch). Read first on its own, so a launch over a
    /// settled library resolves the credits without ever taking the write lock
    /// that Home's first reads would queue behind; recomputed inside the write
    /// when there is work, so the rows it changes are the rows it read.
    private static func creditUpdates(in db: Database) throws -> [(String, String)] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT t.fileURL, t.albumTitle, t.artist, t.albumArtist, t.remoteAlbumId,
                   COALESCE(e.fields, 0) & 8 AS heldCredit
            FROM tracks t LEFT JOIN trackEdits e ON e.trackId = t.id
            """)

        var stored: [String: String] = [:]
        var held: Set<String> = []
        var resolverRows: [AlbumCredit.Row<String>] = []
        resolverRows.reserveCapacity(rows.count)
        for row in rows {
            let fileURL: String = row["fileURL"]
            let albumTitle: String = row["albumTitle"]
            let artist: String = row["artist"]
            let tag: String? = row["albumArtist"]
            let serverAlbum: String? = row["remoteAlbumId"]
            if let tag { stored[fileURL] = tag }
            if row["heldCredit"] as Int != 0 { held.insert(fileURL) }
            resolverRows.append(AlbumCredit.Row(
                id: fileURL,
                albumTitleKey: LibraryHygiene.normalize(LibraryHygiene.releaseTitle(albumTitle)),
                relativePath: fileURL,
                serverAlbum: serverAlbum,
                member: AlbumCredit.Member(
                    albumArtistTag: tag,
                    artistDisplay: artist,
                    artistKey: LibraryHygiene.artistKey(artist)
                )
            ))
        }
        return AlbumCredit.resolve(resolverRows).filter { stored[$0.0] != $0.1 && !held.contains($0.0) }
    }

    /// Whether `adoptCoversForCreditedReleasesSQL` would insert or fill any
    /// row, answered without reading a cover BLOB. The adoption cannot be gated
    /// on the credits having changed (a release's credit settles on the first
    /// pass, while the cover it adopts may only be fetched by enrichment several
    /// reloads later), but it can be gated on this. Mirrors
    /// `HAS_COVERS_TO_ADOPT_SQL` in the Linux client.
    private static func hasCoversToAdopt(in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: """
            SELECT 1
            FROM tracks t
            JOIN albumInfo ai ON ai.title = t.albumTitle AND ai.artist = t.artist
            LEFT JOIN albumInfo credited
                   ON credited.title = t.albumTitle AND credited.artist = t.albumArtist
            WHERE t.albumArtist IS NOT NULL
              AND t.albumArtist <> ''
              AND t.albumArtist <> t.artist
              AND ai.coverArtData IS NOT NULL
              AND (credited.id IS NULL OR credited.coverArtData IS NULL)
            LIMIT 1
            """) ?? false
    }

    /// Gives a credited release its own `albumInfo` row, seeded with the cover a
    /// member track already hoisted.
    ///
    /// Covers are hoisted per track as the scan commits, long before anything
    /// knows the release is a compilation, so they land under the performing
    /// artist. The album surface asks by *credit*, and a soundtrack credited to
    /// Various Artists would otherwise show a blank tile above thirty-one tracks
    /// whose art is already on disk. Run unconditionally rather than only when a
    /// credit changed: a release settles its credit on the first pass, while the
    /// cover it adopts may only be fetched by enrichment several reloads later.
    ///
    /// Of the covers the performers hold it takes the one most of them share,
    /// then the one over the most songs: the art in the files is the same for
    /// everyone, while a cover looked up for one performer of a soundtrack is
    /// often another record's. Covers are told apart by their length, which
    /// SQLite reads without the BLOB, so an adoption pass reads only the covers
    /// it adopts: a 1,139-track soundtrack with a 500 KB cover in every file
    /// once spent 570 MB here before the library had even loaded. Releases
    /// whose credited row already has a cover are left out.
    ///
    /// Year and genre need no equivalent — `Library.albumMetadata` resolves
    /// those field by field across the release's rows, and enrichment
    /// deliberately keeps asking under the performing artist, which is the name
    /// a metadata provider can answer.
    private static let adoptCoversForCreditedReleasesSQL = """
        INSERT INTO albumInfo (title, artist, coverArtData)
        SELECT pick.albumTitle, pick.albumArtist, chosen.coverArtData
        FROM (
            SELECT shared.*, ROW_NUMBER() OVER (
                PARTITION BY shared.albumTitle, shared.albumArtist
                ORDER BY shared.performers DESC, shared.songs DESC, shared.infoId
            ) AS place
            FROM (
                SELECT pair.albumTitle, pair.albumArtist, MIN(ai.id) AS infoId,
                       COUNT(*) AS performers, SUM(pair.songs) AS songs
                FROM (
                    SELECT albumTitle, albumArtist, artist, COUNT(*) AS songs
                    FROM tracks
                    WHERE albumArtist IS NOT NULL
                      AND albumArtist <> ''
                      AND albumArtist <> artist
                    GROUP BY albumTitle, albumArtist, artist
                ) AS pair
                JOIN albumInfo ai ON ai.title = pair.albumTitle AND ai.artist = pair.artist
                WHERE ai.coverArtData IS NOT NULL
                  AND NOT EXISTS (
                      SELECT 1 FROM albumInfo credited
                      WHERE credited.title = pair.albumTitle
                        AND credited.artist = pair.albumArtist
                        AND credited.coverArtData IS NOT NULL
                  )
                GROUP BY pair.albumTitle, pair.albumArtist, LENGTH(ai.coverArtData)
            ) AS shared
        ) AS pick
        JOIN albumInfo chosen ON chosen.id = pick.infoId
        WHERE pick.place = 1
        ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
        WHERE albumInfo.coverArtData IS NULL
        """

    /// Takes back every cover a credited release adopted from a performer, for
    /// the next pass to choose again. Adoption took an arbitrary one until
    /// 2026-12-22, so Final Fantasy VII Remake wore whatever a lookup had found
    /// for one of its composers. Mirrors `FORGET_ADOPTED_COVERS_SQL`.
    static let forgetAdoptedCoversSQL = """
        UPDATE albumInfo SET coverArtData = NULL
        WHERE id IN (
            SELECT credited.id
            FROM (
                SELECT DISTINCT albumTitle, albumArtist, artist
                FROM tracks
                WHERE albumArtist IS NOT NULL
                  AND albumArtist <> ''
                  AND albumArtist <> artist
            ) AS pair
            JOIN albumInfo credited ON credited.title = pair.albumTitle AND credited.artist = pair.albumArtist
            JOIN albumInfo own ON own.title = pair.albumTitle AND own.artist = pair.artist
            WHERE LENGTH(own.coverArtData) = LENGTH(credited.coverArtData)
              AND own.coverArtData = credited.coverArtData
        )
        """
}
