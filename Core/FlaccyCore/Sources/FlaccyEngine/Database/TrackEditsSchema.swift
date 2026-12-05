import Foundation
import GRDB

/// The `trackEdits` table and the trigger that makes a hand-set detail outlast every other writer.
///
/// A song's details are written by many passes: the folder scan, the revision pass after a re-tag, a server's
/// refresh, the identification pass, library hygiene and the credit pass. Rather than teach each of them about
/// Get Info, the trigger runs after any of them changes a detail of an edited song: it first keeps what that pass
/// said as the song's source value (what Revert goes back to) and then puts the person's value back. SQLite does
/// not fire a trigger from inside its own body, so its write back is final. The row goes with its song
/// (`ON DELETE CASCADE`), and a song moved to a server keeps its id and so its edits.
///
/// Mirrors `linux/library/src/db/track_edits.rs`; the bit values are `TrackInfoField`'s.
enum TrackEditsSchema {

    static func create(_ db: Database) throws {
        try db.create(table: "trackEdits") { t in
            t.column("trackId", .integer).primaryKey().references("tracks", onDelete: .cascade)
            t.column("fields", .integer).notNull()
            t.column("title", .text)
            t.column("artist", .text)
            t.column("albumTitle", .text)
            t.column("albumArtist", .text)
            t.column("trackNumber", .integer)
            t.column("discNumber", .integer)
            t.column("sourceTitle", .text)
            t.column("sourceArtist", .text)
            t.column("sourceAlbumTitle", .text)
            t.column("sourceAlbumArtist", .text)
            t.column("sourceTrackNumber", .integer)
            t.column("sourceDiscNumber", .integer)
            t.column("editedAt", .datetime).notNull()
        }
        try db.execute(sql: holdTrigger)
    }

    /// For each edited field: a pass that wrote a value other than the person's leaves it as the source, and the
    /// person's value goes back. A field the person did not set is left as the pass wrote it.
    static let holdTrigger = """
        CREATE TRIGGER trackEdits_hold
        AFTER UPDATE OF title, artist, albumTitle, albumArtist, trackNumber, discNumber ON tracks
        FOR EACH ROW WHEN EXISTS (SELECT 1 FROM trackEdits WHERE trackId = NEW.id)
        BEGIN
            UPDATE trackEdits SET
                sourceTitle = CASE WHEN fields & 1 AND NEW.title IS NOT title THEN NEW.title ELSE sourceTitle END,
                sourceArtist = CASE WHEN fields & 2 AND NEW.artist IS NOT artist THEN NEW.artist ELSE sourceArtist END,
                sourceAlbumTitle = CASE WHEN fields & 4 AND NEW.albumTitle IS NOT albumTitle
                    THEN NEW.albumTitle ELSE sourceAlbumTitle END,
                sourceAlbumArtist = CASE WHEN fields & 8 AND NEW.albumArtist IS NOT albumArtist
                    THEN NEW.albumArtist ELSE sourceAlbumArtist END,
                sourceTrackNumber = CASE WHEN fields & 16 AND NEW.trackNumber IS NOT trackNumber
                    THEN NEW.trackNumber ELSE sourceTrackNumber END,
                sourceDiscNumber = CASE WHEN fields & 32 AND NEW.discNumber IS NOT discNumber
                    THEN NEW.discNumber ELSE sourceDiscNumber END
            WHERE trackId = NEW.id;
            UPDATE tracks SET
                title = CASE WHEN e.fields & 1 THEN e.title ELSE tracks.title END,
                artist = CASE WHEN e.fields & 2 THEN e.artist ELSE tracks.artist END,
                albumTitle = CASE WHEN e.fields & 4 THEN e.albumTitle ELSE tracks.albumTitle END,
                albumArtist = CASE WHEN e.fields & 8 THEN e.albumArtist ELSE tracks.albumArtist END,
                trackNumber = CASE WHEN e.fields & 16 THEN e.trackNumber ELSE tracks.trackNumber END,
                discNumber = CASE WHEN e.fields & 32 THEN e.discNumber ELSE tracks.discNumber END
            FROM (SELECT * FROM trackEdits WHERE trackId = NEW.id) AS e
            WHERE tracks.id = NEW.id;
        END
        """
}
