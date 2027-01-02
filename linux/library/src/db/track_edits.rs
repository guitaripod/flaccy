//! Get Info: details a person sets by hand on a song, kept in `trackEdits` and
//! held against every other writer by the `trackEdits_hold` trigger.
//!
//! A song's details are written by many passes: the folder scan, the revision
//! pass after a re-tag, a server's refresh, library hygiene and the credit
//! pass. Rather than teach each of them about Get Info, the trigger runs after
//! any of them changes a detail of an edited song: it first keeps what that
//! pass said as the song's source value (what Revert goes back to) and then
//! puts the person's value back. SQLite does not fire a trigger from inside its
//! own body, so its write back is final. The row goes with its song
//! (`ON DELETE CASCADE`).
//!
//! Mirrors `TrackEditsSchema.swift` and `DatabaseManager+TrackEdits.swift`. The
//! Apple clients name the disc column `discNumber`; here it is `remoteDisc`,
//! which now holds a disc set by hand on a file as well as a server's.

use super::{now_string, write_song_gain, Db};
use crate::server_sync;
use flaccy_shared::song_times::SongTimes;
use flaccy_shared::track_info::{Edit, Field, Values};
use rusqlite::{params, Connection, OptionalExtension};
use std::collections::BTreeSet;

const SCHEMA_SQL: &str = "
    CREATE TABLE IF NOT EXISTS trackEdits (
        trackId INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
        fields INTEGER NOT NULL,
        title TEXT,
        artist TEXT,
        albumTitle TEXT,
        albumArtist TEXT,
        trackNumber INTEGER,
        discNumber INTEGER,
        sourceTitle TEXT,
        sourceArtist TEXT,
        sourceAlbumTitle TEXT,
        sourceAlbumArtist TEXT,
        sourceTrackNumber INTEGER,
        sourceDiscNumber INTEGER,
        editedAt DATETIME NOT NULL
    );
    CREATE TRIGGER IF NOT EXISTS trackEdits_hold
    AFTER UPDATE OF title, artist, albumTitle, albumArtist, trackNumber, remoteDisc ON tracks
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
            sourceDiscNumber = CASE WHEN fields & 32 AND NEW.remoteDisc IS NOT discNumber
                THEN NEW.remoteDisc ELSE sourceDiscNumber END
        WHERE trackId = NEW.id;
        UPDATE tracks SET
            title = CASE WHEN e.fields & 1 THEN e.title ELSE tracks.title END,
            artist = CASE WHEN e.fields & 2 THEN e.artist ELSE tracks.artist END,
            albumTitle = CASE WHEN e.fields & 4 THEN e.albumTitle ELSE tracks.albumTitle END,
            albumArtist = CASE WHEN e.fields & 8 THEN e.albumArtist ELSE tracks.albumArtist END,
            trackNumber = CASE WHEN e.fields & 16 THEN e.trackNumber ELSE tracks.trackNumber END,
            remoteDisc = CASE WHEN e.fields & 32 THEN e.discNumber ELSE tracks.remoteDisc END
        FROM (SELECT * FROM trackEdits WHERE trackId = NEW.id) AS e
        WHERE tracks.id = NEW.id;
    END;";

/// Creates the table and its trigger; safe to run on every open.
pub(super) fn migrate(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(SCHEMA_SQL)
}

/// One song's details as Get Info reads them, with the fields the person has set by hand.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackInfoSnapshot {
    pub track_id: i64,
    pub rel_path: String,
    pub values: Values,
    pub edited: Field,
}

/// A song's original details for the fields Revert changes, captured before
/// `Db::revert_track_info` so its file can be brought back too.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackInfoRestore {
    pub track_id: i64,
    pub rel_path: String,
    pub fields: Field,
    pub source: Values,
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
struct AlbumKey {
    title: String,
    artist: String,
}

impl Db {
    /// The details of `track_ids` as stored now, in the order asked, skipping ids with no row.
    pub fn track_info(&self, track_ids: &[i64]) -> rusqlite::Result<Vec<TrackInfoSnapshot>> {
        let mut snapshots = Vec::new();
        for id in track_ids {
            if let Some(snapshot) = snapshot(&self.conn, *id)? {
                snapshots.push(snapshot);
            }
        }
        Ok(snapshots)
    }

    /// The original values `revert_track_info` would put back for the edited
    /// songs among `track_ids`, skipping songs whose reverted details match
    /// what they already show. Read before reverting so each local FLAC file
    /// can follow. Mirrors `TrackInfoRestored` from
    /// `DatabaseManager.revertTrackInfo`.
    pub fn track_info_restores(&self, track_ids: &[i64]) -> rusqlite::Result<Vec<TrackInfoRestore>> {
        let mut restores = Vec::new();
        for id in track_ids {
            let Some(source) = source_of(&self.conn, *id)? else {
                continue;
            };
            let Some(before) = snapshot(&self.conn, *id)? else {
                continue;
            };
            let (fields, values) = source.resolved(&before.values);
            let after = Edit {
                fields,
                values: values.clone(),
            }
            .applied_to(&before.values);
            let changed = Edit::between(&before.values, &after).fields;
            if changed.is_empty() {
                continue;
            }
            restores.push(TrackInfoRestore {
                track_id: *id,
                rel_path: before.rel_path,
                fields: changed,
                source: values,
            });
        }
        Ok(restores)
    }

    /// Writes a Get Info edit to `track_ids` and remembers it, so no scan,
    /// re-tag, server refresh or cleanup pass changes those fields again until
    /// the person reverts them. A song whose title or artist changes keeps the
    /// volume the person gave it, and an album whose title or credit changes
    /// keeps its cover, year and genre. Returns the paths of the songs it
    /// rewrote. Mirrors `DatabaseManager.editTrackInfo`.
    pub fn edit_track_info(&self, track_ids: &[i64], edit: &Edit) -> rusqlite::Result<Vec<String>> {
        if edit.is_empty() || track_ids.is_empty() {
            return Ok(Vec::new());
        }
        let now = now_string();
        server_sync::record(&self.conn, |recorder| {
            let paths = apply_edit(&self.conn, track_ids, edit, &now, Some(recorder))?;
            super::library_edit_sync::record_song_edits(&self.conn, track_ids, recorder)?;
            Ok(paths)
        })
    }

    /// Forgets every hand-set detail of `track_ids` and puts back what the
    /// file's tags, the server or the cleanup pass last said. Returns the paths
    /// of the songs it rewrote. Mirrors `DatabaseManager.revertTrackInfo`.
    pub fn revert_track_info(&self, track_ids: &[i64]) -> rusqlite::Result<Vec<String>> {
        server_sync::record(&self.conn, |recorder| {
            let keys = if recorder.is_enabled() {
                super::library_edit_sync::source_song_keys(&self.conn, track_ids, true)?
            } else {
                Default::default()
            };
            let paths = apply_revert(&self.conn, track_ids, Some(recorder))?;
            let cleared: BTreeSet<&String> = keys.values().collect();
            for key in cleared {
                recorder.scalar_cleared(&flaccy_shared::library_edit_sync::SongEditDocument::scalar_key(key))?;
            }
            Ok(paths)
        })
    }

    /// Sets an album's year and genre by hand on every album row its songs are
    /// looked up under, so the details resolver finds the person's value
    /// whichever row it reads first. Enrichment fills only unknown details, so a
    /// value set here stays. `Some(None)` clears a detail, which then hides what
    /// the songs' own tags say as well; None leaves it. Mirrors
    /// `DatabaseManager.setAlbumDetails`.
    pub fn set_album_details(
        &self,
        track_ids: &[i64],
        display_title: &str,
        display_artist: &str,
        year: Option<Option<&str>>,
        genre: Option<Option<&str>>,
    ) -> rusqlite::Result<()> {
        if (year.is_none() && genre.is_none()) || track_ids.is_empty() {
            return Ok(());
        }
        let (year, genre) = (year.map(Option::unwrap_or_default), genre.map(Option::unwrap_or_default));
        server_sync::record(&self.conn, |recorder| {
            write_album_details(&self.conn, track_ids, display_title, display_artist, year, genre)?;
            super::library_edit_sync::record_album_details(&self.conn, display_title, display_artist, recorder)?;
            Ok(())
        })
    }
}

/// Writes `edit` to `track_ids` inside the caller's transaction and answers
/// the paths of the songs whose rows changed. With a recorder, a song volume
/// carried to a new name goes to Flaccy Server too.
pub(crate) fn apply_edit(
    conn: &Connection,
    track_ids: &[i64],
    edit: &Edit,
    now: &str,
    recorder: Option<&server_sync::recorder::Recorder>,
) -> server_sync::Result<Vec<String>> {
    let mut paths = Vec::new();
    for id in track_ids {
        let Some(before) = snapshot(conn, *id)? else {
            continue;
        };
        let after = edit.applied_to(&before.values);
        let changed = Edit::between(&before.values, &after).fields;
        remember(conn, edit, &before, now)?;
        if changed.is_empty() {
            continue;
        }
        write(conn, &after, changed, *id)?;
        carry_album_info(conn, &before.values, &after)?;
        carry_song_gain(conn, recorder, &before.values, &after)?;
        carry_song_times(conn, recorder, &before.values, &after)?;
        super::carry_hidden_song(conn, recorder, &before.values, &after)?;
        paths.push(before.rel_path);
    }
    conn.execute(flaccy_shared::enrichment_job::ORPHAN_SWEEP_SQL, [])?;
    Ok(paths)
}

/// Forgets the hand-set details of `track_ids` inside the caller's
/// transaction and answers the paths of the songs whose rows changed.
pub(crate) fn apply_revert(
    conn: &Connection,
    track_ids: &[i64],
    recorder: Option<&server_sync::recorder::Recorder>,
) -> server_sync::Result<Vec<String>> {
    let mut paths = Vec::new();
    for id in track_ids {
        let Some(source) = source_of(conn, *id)? else {
            continue;
        };
        let Some(before) = snapshot(conn, *id)? else {
            continue;
        };
        conn.execute("DELETE FROM trackEdits WHERE trackId = ?1", params![id])?;
        let (fields, source) = source.resolved(&before.values);
        let after = Edit { fields, values: source }.applied_to(&before.values);
        let changed = Edit::between(&before.values, &after).fields;
        if changed.is_empty() {
            continue;
        }
        write(conn, &after, changed, *id)?;
        carry_album_info(conn, &before.values, &after)?;
        carry_song_gain(conn, recorder, &before.values, &after)?;
        carry_song_times(conn, recorder, &before.values, &after)?;
        super::carry_hidden_song(conn, recorder, &before.values, &after)?;
        paths.push(before.rel_path);
    }
    conn.execute(flaccy_shared::enrichment_job::ORPHAN_SWEEP_SQL, [])?;
    Ok(paths)
}

/// `Db::set_album_details` inside the caller's transaction, where an empty text
/// is a cleared detail and stays apart from one nobody knows. Answers whether a
/// year or a genre changed.
pub(crate) fn write_album_details(
    conn: &Connection,
    track_ids: &[i64],
    display_title: &str,
    display_artist: &str,
    year: Option<&str>,
    genre: Option<&str>,
) -> rusqlite::Result<bool> {
    let mut keys = BTreeSet::new();
    keys.insert(AlbumKey {
        title: display_title.to_owned(),
        artist: display_artist.to_owned(),
    });
    for id in track_ids {
        let row = conn
            .query_row(
                "SELECT albumTitle, artist, albumArtist FROM tracks WHERE id = ?1",
                params![id],
                |row| {
                    Ok((
                        row.get::<_, String>(0)?,
                        row.get::<_, String>(1)?,
                        row.get::<_, Option<String>>(2)?,
                    ))
                },
            )
            .optional()?;
        let Some((title, artist, credit)) = row else {
            continue;
        };
        if let Some(credit) = credit.filter(|credit| !credit.is_empty()) {
            keys.insert(AlbumKey {
                title: title.clone(),
                artist: credit,
            });
        }
        keys.insert(AlbumKey { title, artist });
    }
    let mut changed = 0;
    for key in keys.iter().filter(|key| !key.title.is_empty()) {
        conn.execute(
            "INSERT OR IGNORE INTO albumInfo (title, artist) VALUES (?1, ?2)",
            params![key.title, key.artist],
        )?;
        if let Some(year) = year {
            changed += conn.execute(
                "UPDATE albumInfo SET year = ?1 WHERE title = ?2 AND artist = ?3 AND year IS NOT ?1",
                params![year, key.title, key.artist],
            )?;
        }
        if let Some(genre) = genre {
            changed += conn.execute(
                "UPDATE albumInfo SET genre = ?1 WHERE title = ?2 AND artist = ?3 AND genre IS NOT ?1",
                params![genre, key.title, key.artist],
            )?;
        }
    }
    Ok(changed > 0)
}

fn snapshot(conn: &Connection, track_id: i64) -> rusqlite::Result<Option<TrackInfoSnapshot>> {
    conn.query_row(
        "SELECT t.fileURL, t.title, t.artist, t.albumTitle, t.albumArtist, t.trackNumber,
                t.remoteDisc, COALESCE(e.fields, 0)
         FROM tracks t LEFT JOIN trackEdits e ON e.trackId = t.id
         WHERE t.id = ?1",
        params![track_id],
        |row| {
            Ok(TrackInfoSnapshot {
                track_id,
                rel_path: row.get(0)?,
                values: Values {
                    title: row.get(1)?,
                    artist: row.get(2)?,
                    album_title: row.get(3)?,
                    album_artist: row.get(4)?,
                    track_number: row.get(5)?,
                    disc_number: row.get(6)?,
                },
                edited: Field(row.get(7)?),
            })
        },
    )
    .optional()
}

/// What Revert puts back for one song: the fields it set by hand and the
/// source values recorded for them.
struct Source {
    fields: Field,
    title: Option<String>,
    artist: Option<String>,
    album_title: Option<String>,
    album_artist: Option<String>,
    track_number: Option<i64>,
    disc_number: Option<i64>,
}

impl Source {
    fn resolved(self, current: &Values) -> (Field, Values) {
        let values = Values {
            title: self.title.unwrap_or_else(|| current.title.clone()),
            artist: self.artist.unwrap_or_else(|| current.artist.clone()),
            album_title: self.album_title.unwrap_or_else(|| current.album_title.clone()),
            album_artist: self.album_artist,
            track_number: self.track_number.unwrap_or(current.track_number),
            disc_number: self.disc_number,
        };
        (self.fields, values)
    }
}

fn source_of(conn: &Connection, track_id: i64) -> rusqlite::Result<Option<Source>> {
    conn.query_row(
        "SELECT fields, sourceTitle, sourceArtist, sourceAlbumTitle, sourceAlbumArtist,
                sourceTrackNumber, sourceDiscNumber
         FROM trackEdits WHERE trackId = ?1",
        params![track_id],
        |row| {
            Ok(Source {
                fields: Field(row.get(0)?),
                title: row.get(1)?,
                artist: row.get(2)?,
                album_title: row.get(3)?,
                album_artist: row.get(4)?,
                track_number: row.get(5)?,
                disc_number: row.get(6)?,
            })
        },
    )
    .optional()
}

/// Records the edit on the song's `trackEdits` row. A field set for the first
/// time keeps the song's current value as its source; a field set again keeps
/// the source it already had.
fn remember(conn: &Connection, edit: &Edit, before: &TrackInfoSnapshot, now: &str) -> rusqlite::Result<()> {
    let values = &edit.values;
    let current = &before.values;
    conn.execute(
        "INSERT INTO trackEdits (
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
            editedAt = ?15",
        params![
            before.track_id,
            edit.fields.0,
            values.title,
            values.artist,
            values.album_title,
            values.album_artist,
            values.track_number,
            values.disc_number,
            current.title,
            current.artist,
            current.album_title,
            current.album_artist,
            current.track_number,
            current.disc_number,
            now,
        ],
    )?;
    Ok(())
}

fn write(conn: &Connection, values: &Values, fields: Field, track_id: i64) -> rusqlite::Result<()> {
    let mut assignments: Vec<&str> = Vec::new();
    let mut arguments: Vec<Box<dyn rusqlite::ToSql>> = Vec::new();
    if fields.contains(Field::TITLE) {
        assignments.push("title = ?");
        arguments.push(Box::new(values.title.clone()));
    }
    if fields.contains(Field::ARTIST) {
        assignments.push("artist = ?");
        arguments.push(Box::new(values.artist.clone()));
    }
    if fields.contains(Field::ALBUM_TITLE) {
        assignments.push("albumTitle = ?");
        arguments.push(Box::new(values.album_title.clone()));
    }
    if fields.contains(Field::ALBUM_ARTIST) {
        assignments.push("albumArtist = ?");
        arguments.push(Box::new(values.album_artist.clone()));
    }
    if fields.contains(Field::TRACK_NUMBER) {
        assignments.push("trackNumber = ?");
        arguments.push(Box::new(values.track_number));
    }
    if fields.contains(Field::DISC_NUMBER) {
        assignments.push("remoteDisc = ?");
        arguments.push(Box::new(values.disc_number));
    }
    if assignments.is_empty() {
        return Ok(());
    }
    arguments.push(Box::new(track_id));
    let sql = format!("UPDATE tracks SET {} WHERE id = ?", assignments.join(", "));
    conn.execute(&sql, rusqlite::params_from_iter(arguments.iter().map(|value| value.as_ref())))?;
    Ok(())
}

fn album_keys(values: &Values) -> Vec<AlbumKey> {
    let mut keys = vec![AlbumKey {
        title: values.album_title.clone(),
        artist: values.artist.clone(),
    }];
    if let Some(credit) = values
        .album_artist
        .as_ref()
        .filter(|credit| !credit.is_empty() && **credit != values.artist)
    {
        keys.push(AlbumKey {
            title: values.album_title.clone(),
            artist: credit.clone(),
        });
    }
    keys
}

/// Gives the album a song now belongs to the cover, custom cover, year, genre
/// and identifiers of the album it came from, under both keys albums are looked
/// up by (the release credit and the performing artist), filling only what the
/// destination lacks so moving a song onto an existing album never replaces
/// that album's cover.
fn carry_album_info(conn: &Connection, before: &Values, after: &Values) -> rusqlite::Result<()> {
    if after.album_title.is_empty() {
        return Ok(());
    }
    let old_keys = album_keys(before);
    let new_keys = album_keys(after);
    if old_keys == new_keys {
        return Ok(());
    }
    let columns = album_info_detail_columns(conn)?;
    if columns.is_empty() {
        return Ok(());
    }
    let names = columns.join(", ");
    let fills = columns
        .iter()
        .map(|column| format!("{column} = COALESCE(albumInfo.{column}, excluded.{column})"))
        .collect::<Vec<_>>()
        .join(", ");
    let sql = format!(
        "INSERT INTO albumInfo (title, artist, {names})
         SELECT ?1, ?2, {names} FROM albumInfo WHERE title = ?3 AND artist = ?4
         ON CONFLICT(title, artist) DO UPDATE SET {fills}"
    );
    for new in &new_keys {
        for old in old_keys.iter().filter(|old| *old != new) {
            conn.execute(&sql, params![new.title, new.artist, old.title, old.artist])?;
        }
    }
    Ok(())
}

fn album_info_detail_columns(conn: &Connection) -> rusqlite::Result<Vec<String>> {
    let mut stmt = conn.prepare("SELECT name FROM pragma_table_info('albumInfo')")?;
    let names = stmt.query_map([], |row| row.get::<_, String>(0))?;
    Ok(names
        .flatten()
        .filter(|name| !["id", "title", "artist"].contains(&name.as_str()))
        .collect())
}

/// Moves a song's start and stop times to its new name, as its volume moves.
fn carry_song_times(
    conn: &Connection,
    recorder: Option<&server_sync::recorder::Recorder>,
    before: &Values,
    after: &Values,
) -> server_sync::Result<()> {
    if before.title == after.title && before.artist == after.artist {
        return Ok(());
    }
    let old_key = server_sync::song_key_of(&before.title, &before.artist);
    let new_key = server_sync::song_key_of(&after.title, &after.artist);
    if old_key == new_key {
        return Ok(());
    }
    let Some(times) = crate::db::song_times_of(conn, &old_key)? else {
        return Ok(());
    };
    if crate::db::song_times_of(conn, &new_key)?.is_some() {
        return Ok(());
    }
    let still_used: bool = conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM tracks WHERE title = ?1 AND artist = ?2)",
        params![before.title, before.artist],
        |row| row.get(0),
    )?;
    if crate::db::write_song_times(conn, &new_key, times)? {
        if let Some(recorder) = recorder {
            recorder.song_times(&new_key, times)?;
        }
    }
    if !still_used && crate::db::write_song_times(conn, &old_key, SongTimes::default())? {
        if let Some(recorder) = recorder {
            recorder.song_times(&old_key, SongTimes::default())?;
        }
    }
    Ok(())
}

/// Moves the person's volume for a song to its new name when its title or
/// artist changes, unless the new name already has one, and tells Flaccy
/// Server about both keys when a recorder is given.
fn carry_song_gain(
    conn: &Connection,
    recorder: Option<&server_sync::recorder::Recorder>,
    before: &Values,
    after: &Values,
) -> server_sync::Result<()> {
    if before.title == after.title && before.artist == after.artist {
        return Ok(());
    }
    let old_key = server_sync::song_key_of(&before.title, &before.artist);
    let new_key = server_sync::song_key_of(&after.title, &after.artist);
    if old_key == new_key {
        return Ok(());
    }
    let gain = |key: &str| {
        conn.query_row(
            "SELECT tenths FROM songGains WHERE songKey = ?1",
            params![key],
            |row| row.get::<_, i32>(0),
        )
        .optional()
    };
    let Some(tenths) = gain(&old_key)? else {
        return Ok(());
    };
    if gain(&new_key)?.is_some() {
        return Ok(());
    }
    let still_used: bool = conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM tracks WHERE title = ?1 AND artist = ?2)",
        params![before.title, before.artist],
        |row| row.get(0),
    )?;
    if write_song_gain(conn, &new_key, tenths)? {
        if let Some(recorder) = recorder {
            recorder.song_gain(&new_key, tenths)?;
        }
    }
    if !still_used && write_song_gain(conn, &old_key, 0)? {
        if let Some(recorder) = recorder {
            recorder.song_gain(&old_key, 0)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::NewTrack;
    use std::path::PathBuf;

    struct TempDb {
        path: PathBuf,
        db: Db,
    }

    impl TempDb {
        fn open() -> Self {
            static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            let path = std::env::temp_dir().join(format!(
                "flaccy-track-edits-test-{}-{unique}.sqlite",
                std::process::id()
            ));
            remove_all(&path);
            let db = Db::open(&path).expect("temp db opens");
            Self { path, db }
        }
    }

    impl Drop for TempDb {
        fn drop(&mut self) {
            remove_all(&self.path);
        }
    }

    fn remove_all(path: &std::path::Path) {
        let _ = std::fs::remove_file(path);
        for suffix in ["-wal", "-shm"] {
            let _ = std::fs::remove_file(PathBuf::from(format!("{}{}", path.display(), suffix)));
        }
    }

    fn file(rel_path: &str, title: &str, artist: &str, album: &str, number: i32) -> NewTrack {
        NewTrack {
            rel_path: rel_path.to_string(),
            title: title.to_string(),
            artist: artist.to_string(),
            album: album.to_string(),
            album_artist: None,
            track_number: number,
            duration: 100.0,
            codec: Some("FLAC".to_string()),
            bit_depth: Some(16),
            sample_rate: Some(44_100),
            channels: Some(2),
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        }
    }

    fn id_of(db: &Db, rel_path: &str) -> i64 {
        db.fetch_all_tracks()
            .into_iter()
            .find(|track| track.rel_path == rel_path)
            .map(|track| track.id)
            .expect("track")
    }

    fn values(db: &Db, id: i64) -> Values {
        db.track_info(&[id]).expect("reads")[0].values.clone()
    }

    fn edit(fields: Field, values: Values) -> Edit {
        Edit { fields, values }
    }

    #[test]
    fn an_edit_outlasts_a_retag_and_revert_brings_back_the_latest_tags() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("a/01 Track 01.flac", "Track 01", "Mirage Coast", "Neon Harbor", 1))
            .unwrap();
        let id = id_of(db, "a/01 Track 01.flac");
        let mut wanted = values(db, id);
        wanted.title = "First Light".into();
        wanted.track_number = 7;
        let paths = db
            .edit_track_info(&[id], &edit(Field::TITLE.union(Field::TRACK_NUMBER), wanted))
            .unwrap();
        assert_eq!(paths, vec!["a/01 Track 01.flac".to_string()]);
        assert_eq!(db.track_info(&[id]).unwrap()[0].edited, Field::TITLE.union(Field::TRACK_NUMBER));

        db.refresh_track_in_place(&file("a/01 Track 01.flac", "Dawn", "Mirage Coast", "Neon Harbor", 2))
            .unwrap();
        let held = values(db, id);
        assert_eq!(held.title, "First Light");
        assert_eq!(held.track_number, 7);

        db.revert_track_info(&[id]).unwrap();
        let reverted = values(db, id);
        assert_eq!(reverted.title, "Dawn");
        assert_eq!(reverted.track_number, 2);
        assert!(db.track_info(&[id]).unwrap()[0].edited.is_empty());
    }

    #[test]
    fn a_second_edit_keeps_the_first_source() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("a.flac", "Original", "Artist", "Album", 1)).unwrap();
        let id = id_of(db, "a.flac");
        for title in ["One", "Two"] {
            let mut wanted = values(db, id);
            wanted.title = title.into();
            db.edit_track_info(&[id], &edit(Field::TITLE, wanted)).unwrap();
        }
        db.revert_track_info(&[id]).unwrap();
        assert_eq!(values(db, id).title, "Original");
    }

    #[test]
    fn the_credit_pass_leaves_a_hand_set_album_artist() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("Comp/01.flac", "A", "One", "Mix", 1)).unwrap();
        db.insert_track(&file("Comp/02.flac", "B", "Two", "Mix", 2)).unwrap();
        db.resolve_album_credits();
        let id = id_of(db, "Comp/01.flac");
        let mut wanted = values(db, id);
        wanted.album_artist = Some("My Credit".into());
        db.edit_track_info(&[id], &edit(Field::ALBUM_ARTIST, wanted)).unwrap();
        db.resolve_album_credits();
        assert_eq!(values(db, id).album_artist.as_deref(), Some("My Credit"));
    }

    #[test]
    fn retitling_an_album_carries_its_details_without_replacing_anothers() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("x/1.flac", "A", "Band", "Old", 1)).unwrap();
        db.insert_track(&file("x/2.flac", "B", "Band", "Old", 2)).unwrap();
        db.insert_track(&file("y/1.flac", "C", "Band", "Taken", 1)).unwrap();
        db.connection()
            .execute_batch(
                "INSERT INTO albumInfo (title, artist, coverArtData, year, genre) VALUES ('Old', 'Band', x'01', '2001', 'Rock');
                 INSERT INTO albumInfo (title, artist, coverArtData) VALUES ('Taken', 'Band', x'02');",
            )
            .unwrap();
        let ids = [id_of(db, "x/1.flac"), id_of(db, "x/2.flac")];
        let mut wanted = values(db, ids[0]);
        wanted.album_title = "New".into();
        db.edit_track_info(&ids, &edit(Field::ALBUM_TITLE, wanted.clone())).unwrap();
        assert_eq!(db.fetch_album_artwork("New", "Band"), Some(vec![1]));
        let meta = db.album_meta();
        assert_eq!(
            meta.get(&("New".into(), "Band".into())),
            Some(&(Some("2001".into()), Some("Rock".into())))
        );
        assert_eq!(values(db, ids[1]).title, "B");

        wanted.album_title = "Taken".into();
        db.edit_track_info(&ids, &edit(Field::ALBUM_TITLE, wanted)).unwrap();
        assert_eq!(db.fetch_album_artwork("Taken", "Band"), Some(vec![2]));
    }

    #[test]
    fn a_renamed_song_keeps_its_volume() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("a.flac", "Song", "Artist", "Album", 1)).unwrap();
        db.set_song_gain("Song", "Artist", -30).unwrap();
        let id = id_of(db, "a.flac");
        let mut wanted = values(db, id);
        wanted.title = "Renamed".into();
        db.edit_track_info(&[id], &edit(Field::TITLE, wanted)).unwrap();
        assert_eq!(db.song_gain("Renamed", "Artist").unwrap(), -30);
        assert_eq!(db.song_gain("Song", "Artist").unwrap(), 0);
    }

    #[test]
    fn album_details_land_under_every_key_and_clear() {
        let temp = TempDb::open();
        let db = &temp.db;
        let mut credited = file("a.flac", "Song", "Guest", "Album", 1);
        credited.album_artist = Some("Band".into());
        db.insert_track(&credited).unwrap();
        let id = id_of(db, "a.flac");
        db.set_album_details(&[id], "Album", "Band", Some(Some("1999")), Some(Some("Jazz")))
            .unwrap();
        let meta = db.album_meta();
        for artist in ["Band", "Guest"] {
            assert_eq!(
                meta.get(&("Album".into(), artist.into())),
                Some(&(Some("1999".into()), Some("Jazz".into()))),
                "{artist}"
            );
        }
        db.set_album_details(&[id], "Album", "Band", Some(None), None).unwrap();
        assert_eq!(
            db.album_meta().get(&("Album".into(), "Band".into())),
            Some(&(Some(String::new()), Some("Jazz".into())))
        );
    }

    #[test]
    fn edits_go_with_their_song() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("a.flac", "Song", "Artist", "Album", 1)).unwrap();
        let id = id_of(db, "a.flac");
        let mut wanted = values(db, id);
        wanted.title = "Mine".into();
        db.edit_track_info(&[id], &edit(Field::TITLE, wanted)).unwrap();
        db.delete_track_by_rel_path("a.flac").unwrap();
        let left: i64 = db
            .connection()
            .query_row("SELECT COUNT(*) FROM trackEdits", [], |row| row.get(0))
            .unwrap();
        assert_eq!(left, 0);
    }

    #[test]
    fn a_hand_set_disc_orders_and_labels_files() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&file("R/a.flac", "Late", "Band", "Set", 1)).unwrap();
        db.insert_track(&file("R/b.flac", "Early", "Band", "Set", 1)).unwrap();
        for (path, disc) in [("R/a.flac", 2), ("R/b.flac", 1)] {
            let id = id_of(db, path);
            let mut wanted = values(db, id);
            wanted.disc_number = Some(disc);
            db.edit_track_info(&[id], &edit(Field::DISC_NUMBER, wanted)).unwrap();
        }
        let mut tracks = db.fetch_all_tracks();
        crate::library::sort_album_tracks(&mut tracks);
        let sections = crate::library::disc_sections(&tracks).expect("two discs");
        assert_eq!(sections[0].label, "Disc 1");
        assert_eq!(sections[0].tracks[0].title, "Early");
        assert_eq!(sections[1].label, "Disc 2");
    }
}
