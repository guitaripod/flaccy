//! Get Info edits, album details and smart playlists through Flaccy Server:
//! what this computer records when the person changes one, and how a change
//! from another device lands here without being recorded again. The documents
//! are `flaccy_shared::library_edit_sync`'s. Mirrors
//! `DatabaseManager+LibraryEditSync.swift`.

use super::smart_playlists::SmartPlaylist;
use super::track_edits::{apply_edit, apply_revert, write_album_details};
use crate::hygiene::artist_key;
use crate::server_sync::{self, recorder::Recorder, song_key_of};
use flaccy_shared::library_edit_sync::{AlbumDetailsDocument, AlbumGainDocument, HiddenSongDocument, SmartPlaylistDocument, SongEditDocument};
use flaccy_shared::smart_playlist::SmartPlaylistRules;
use flaccy_shared::track_info::{Field, Values};
use flaccy_server_core::scalar::validate_scalar;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::Value;
use std::collections::{BTreeSet, HashMap};

/// The song key of each song's own tags (its title and artist before any hand
/// edit), by track id. With `edited_only`, songs with no hand edit are left out.
pub(crate) fn source_song_keys(
    conn: &Connection,
    track_ids: &[i64],
    edited_only: bool,
) -> rusqlite::Result<HashMap<i64, String>> {
    let mut keys = HashMap::new();
    let mut stmt = conn.prepare_cached(
        "SELECT t.title, t.artist, e.fields, e.sourceTitle, e.sourceArtist
         FROM tracks t LEFT JOIN trackEdits e ON e.trackId = t.id WHERE t.id = ?1",
    )?;
    for id in track_ids {
        let row = stmt
            .query_row(params![id], |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, Option<i64>>(2)?,
                    row.get::<_, Option<String>>(3)?,
                    row.get::<_, Option<String>>(4)?,
                ))
            })
            .optional()?;
        let Some((title, artist, fields, source_title, source_artist)) = row else {
            continue;
        };
        if edited_only && fields.is_none() {
            continue;
        }
        let (title, artist) = source_identity(title, artist, fields.unwrap_or(0), source_title, source_artist);
        keys.insert(*id, song_key_of(&title, &artist));
    }
    Ok(keys)
}

/// The title and artist a song had in its tags.
fn source_identity(
    title: String,
    artist: String,
    fields: i64,
    source_title: Option<String>,
    source_artist: Option<String>,
) -> (String, String) {
    let fields = Field(fields);
    let title = if fields.contains(Field::TITLE) { source_title.unwrap_or(title) } else { title };
    let artist = if fields.contains(Field::ARTIST) { source_artist.unwrap_or(artist) } else { artist };
    (title, artist)
}

/// The edit the person made to a song here, as Flaccy Server carries it; `None` when there is none.
pub(crate) fn stored_edit_document(conn: &Connection, track_id: i64) -> rusqlite::Result<Option<SongEditDocument>> {
    let row = conn
        .query_row(
            "SELECT fields, title, artist, albumTitle, albumArtist, trackNumber, discNumber FROM trackEdits WHERE trackId = ?1",
            params![track_id],
            |row| {
                Ok((
                    row.get::<_, i64>(0)?,
                    Values {
                        title: row.get::<_, Option<String>>(1)?.unwrap_or_default(),
                        artist: row.get::<_, Option<String>>(2)?.unwrap_or_default(),
                        album_title: row.get::<_, Option<String>>(3)?.unwrap_or_default(),
                        album_artist: row.get(4)?,
                        track_number: row.get::<_, Option<i64>>(5)?.unwrap_or(0),
                        disc_number: row.get(6)?,
                    },
                ))
            },
        )
        .optional()?;
    Ok(row
        .filter(|(fields, _)| *fields & Field::ALL.0 != 0)
        .map(|(fields, values)| SongEditDocument::new(Field(fields), &values)))
}

/// Queues each song's edit as it stands now under its tags' song key.
pub(crate) fn record_song_edits(conn: &Connection, track_ids: &[i64], recorder: &Recorder) -> server_sync::Result<()> {
    if !recorder.is_enabled() {
        return Ok(());
    }
    let keys = source_song_keys(conn, track_ids, true)?;
    let mut sent = BTreeSet::new();
    for id in track_ids {
        let Some(key) = keys.get(id) else {
            continue;
        };
        if !sent.insert(key.clone()) {
            continue;
        }
        let scalar_key = SongEditDocument::scalar_key(key);
        match stored_edit_document(conn, *id)? {
            Some(document) => recorder.scalar(&scalar_key, document.to_json())?,
            None => recorder.scalar_cleared(&scalar_key)?,
        }
    }
    Ok(())
}

/// Queues an album's year and genre as they read now under the album's title and artist.
pub(crate) fn record_album_details(
    conn: &Connection,
    title: &str,
    artist: &str,
    recorder: &Recorder,
) -> server_sync::Result<()> {
    if title.is_empty() || !recorder.is_enabled() {
        return Ok(());
    }
    let (year, genre) = album_details(conn, title, artist)?.unwrap_or_default();
    let document = AlbumDetailsDocument {
        title: title.to_owned(),
        artist: artist.to_owned(),
        year,
        genre,
    };
    recorder.scalar(
        &AlbumDetailsDocument::scalar_key(&song_key_of(title, artist)),
        document.to_json(),
    )
}

fn album_details(conn: &Connection, title: &str, artist: &str) -> rusqlite::Result<Option<(Option<String>, Option<String>)>> {
    conn.query_row(
        "SELECT year, genre FROM albumInfo WHERE title = ?1 AND artist = ?2",
        params![title, artist],
        |row| Ok((row.get(0)?, row.get(1)?)),
    )
    .optional()
}

/// Which songs here carry a tags' song key: those without a hand-set title or
/// artist through `sync_song_keys`, and edited ones through their remembered
/// source title and artist, worked out once per materialize pass.
#[derive(Default)]
pub(crate) struct SourceSongKeyIndex {
    edited: Option<HashMap<String, Vec<i64>>>,
}

impl SourceSongKeyIndex {
    pub(crate) fn tracks(&mut self, conn: &Connection, song_key: &str) -> rusqlite::Result<Vec<i64>> {
        let mut stmt = conn.prepare_cached(
            "SELECT k.trackId FROM sync_song_keys k JOIN tracks t ON t.id = k.trackId AND t.title = k.title AND t.artist = k.artist
             WHERE k.songKey = ?1 AND NOT EXISTS (SELECT 1 FROM trackEdits e WHERE e.trackId = k.trackId AND e.fields & 3 <> 0)",
        )?;
        let mut ids: Vec<i64> = stmt
            .query_map(params![song_key], |row| row.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        ids.extend(self.edited(conn)?.get(song_key).cloned().unwrap_or_default());
        Ok(ids)
    }

    fn edited(&mut self, conn: &Connection) -> rusqlite::Result<&HashMap<String, Vec<i64>>> {
        if self.edited.is_none() {
            let mut stmt = conn.prepare(
                "SELECT t.id, t.title, t.artist, e.fields, e.sourceTitle, e.sourceArtist
                 FROM trackEdits e JOIN tracks t ON t.id = e.trackId WHERE e.fields & 3 <> 0",
            )?;
            let rows = stmt.query_map([], |row| {
                Ok((
                    row.get::<_, i64>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, String>(2)?,
                    row.get::<_, i64>(3)?,
                    row.get::<_, Option<String>>(4)?,
                    row.get::<_, Option<String>>(5)?,
                ))
            })?;
            let mut index: HashMap<String, Vec<i64>> = HashMap::new();
            for row in rows {
                let (id, title, artist, fields, source_title, source_artist) = row?;
                let (title, artist) = source_identity(title, artist, fields, source_title, source_artist);
                index.entry(song_key_of(&title, &artist)).or_default().push(id);
            }
            self.edited = Some(index);
        }
        Ok(self.edited.get_or_insert_with(HashMap::new))
    }
}

/// Lays an edit made on another device over every song here whose tags carry
/// `song_key`, or reverts them when it was reverted there. Records nothing.
/// Answers the ids of the songs whose edit changed.
pub(crate) fn apply_synced_song_edit(
    conn: &Connection,
    song_key: &str,
    document: Option<&SongEditDocument>,
    index: &mut SourceSongKeyIndex,
    now: &str,
) -> server_sync::Result<Vec<i64>> {
    let mut changed = Vec::new();
    for id in index.tracks(conn, song_key)? {
        let stored = stored_edit_document(conn, id)?;
        if stored.as_ref() == document {
            continue;
        }
        if stored.is_some() {
            apply_revert(conn, &[id], None)?;
        }
        if let Some(document) = document {
            apply_edit(conn, &[id], &document.edit(), now, None)?;
        }
        changed.push(id);
    }
    Ok(changed)
}

/// Sets an album's year and genre as another device set them, leaving a detail
/// it did not know. Records nothing. Answers whether anything changed.
///
/// The album's songs are found by the key of its artist, not the spelling: a
/// device on an older version names the artist by their lead alone, "Simon" for
/// Simon & Garfunkel.
pub(crate) fn apply_synced_album_details(conn: &Connection, document: &AlbumDetailsDocument) -> rusqlite::Result<bool> {
    let artist = artist_key(&document.artist);
    let songs: Vec<(i64, String, Option<String>)> = {
        let mut stmt = conn.prepare_cached("SELECT id, artist, albumArtist FROM tracks WHERE albumTitle = ?1")?;
        let rows = stmt.query_map(params![document.title], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    let ids: Vec<i64> = songs
        .into_iter()
        .filter(|(_, performer, credit)| {
            artist_key(performer) == artist || credit.as_deref().is_some_and(|credit| artist_key(credit) == artist)
        })
        .map(|(id, ..)| id)
        .collect();
    write_album_details(
        conn,
        &ids,
        &document.title,
        &document.artist,
        document.year.as_deref(),
        document.genre.as_deref(),
    )
}

/// Creates, renames, re-rules or deletes the smart playlist another device
/// synced under `sync_id`. Records nothing. Answers whether anything changed.
pub(crate) fn apply_synced_smart_playlist(
    conn: &Connection,
    sync_id: &str,
    document: Option<&SmartPlaylistDocument>,
) -> rusqlite::Result<bool> {
    let existing: Option<(i64, String, String)> = conn
        .query_row(
            "SELECT id, name, rules FROM smartPlaylists WHERE syncId = ?1",
            params![sync_id],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .optional()?;
    let Some(document) = document else {
        let Some((id, _, _)) = existing else {
            return Ok(false);
        };
        conn.execute("DELETE FROM smartPlaylists WHERE id = ?1", params![id])?;
        return Ok(true);
    };
    if let Some((id, name, rules)) = existing {
        if name == document.name && SmartPlaylistRules::decoded(&rules).as_ref() == Some(&document.rules) {
            return Ok(false);
        }
        conn.execute(
            "UPDATE smartPlaylists SET name = ?1, rules = ?2 WHERE id = ?3",
            params![document.name, document.rules.encoded(), id],
        )?;
        return Ok(true);
    }
    let created_at = if document.created_at_ms > 0 {
        super::string_from_unix(document.created_at_ms / 1000)
    } else {
        super::now_string()
    };
    conn.execute(
        "INSERT INTO smartPlaylists (name, rules, createdAt, syncId) VALUES (?1, ?2, ?3, ?4)",
        params![document.name, document.rules.encoded(), created_at, sync_id],
    )?;
    Ok(true)
}

/// The document a stored smart playlist travels as.
fn smart_document(playlist: &SmartPlaylist) -> SmartPlaylistDocument {
    SmartPlaylistDocument {
        name: playlist.name.clone(),
        rules: playlist.rules.clone(),
        created_at_ms: playlist.created_at * 1000,
    }
}

/// Queues a smart playlist as it stands, or its deletion when `playlist` is `None`.
pub(crate) fn record_smart_playlist(
    sync_id: &str,
    playlist: Option<&SmartPlaylist>,
    recorder: &Recorder,
) -> server_sync::Result<()> {
    let key = SmartPlaylistDocument::scalar_key(sync_id);
    let Some(playlist) = playlist else {
        return recorder.scalar_cleared(&key);
    };
    let json = smart_document(playlist).to_json();
    if validate_scalar(&key, &json).is_err() {
        crate::logger::info(
            "sync",
            &format!("smart playlist {sync_id} is too large to sync and stays on this computer"),
        );
        return Ok(());
    }
    recorder.scalar(&key, json)
}

/// Every edit, smart playlist and song start and stop this library holds, as the scalars that put
/// them on a server for the first time.
pub(crate) fn library_edit_import(conn: &Connection) -> rusqlite::Result<Vec<(String, Value)>> {
    let edited: Vec<i64> = {
        let mut stmt = conn.prepare("SELECT trackId FROM trackEdits ORDER BY trackId")?;
        let rows = stmt.query_map([], |row| row.get(0))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    let keys = source_song_keys(conn, &edited, true)?;
    let mut sent = BTreeSet::new();
    let mut scalars = Vec::new();
    for id in edited {
        let Some(key) = keys.get(&id) else {
            continue;
        };
        if !sent.insert(key.clone()) {
            continue;
        }
        if let Some(document) = stored_edit_document(conn, id)? {
            scalars.push((SongEditDocument::scalar_key(key), document.to_json()));
        }
    }
    let smart: Vec<(String, SmartPlaylist)> = {
        let mut stmt = conn.prepare("SELECT syncId, id, name, rules, createdAt FROM smartPlaylists WHERE syncId IS NOT NULL")?;
        let rows = stmt.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                SmartPlaylist {
                    id: row.get(1)?,
                    name: row.get(2)?,
                    rules: SmartPlaylistRules::decoded(&row.get::<_, String>(3)?).unwrap_or_default(),
                    created_at: super::unix_from_string(&row.get::<_, String>(4)?),
                },
            ))
        })?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    for (sync_id, playlist) in smart {
        let key = SmartPlaylistDocument::scalar_key(&sync_id);
        let json = smart_document(&playlist).to_json();
        if validate_scalar(&key, &json).is_ok() {
            scalars.push((key, json));
        }
    }
    let mut times: Vec<_> = super::read_song_times(conn)?.into_iter().collect();
    times.sort_by(|a, b| a.0.cmp(&b.0));
    for (song_key, times) in times {
        scalars.push((flaccy_shared::song_times::SongTimes::scalar_key(&song_key), times.to_json()));
    }
    for (album_key, gain) in super::read_album_gains(conn)? {
        scalars.push((AlbumGainDocument::scalar_key(&album_key), gain.to_json()));
    }
    for (song_key, song) in super::read_hidden_songs(conn)? {
        scalars.push((HiddenSongDocument::scalar_key(&song_key), song.to_json()));
    }
    Ok(scalars)
}
