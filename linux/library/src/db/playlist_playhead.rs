//! Where each playlist was left: the song, its place, how far in and which
//! device wrote it, kept beside the playlist and sent to Flaccy Server as the
//! scalar `pref/playlist/<playlist id>`.

use crate::server_sync;
use flaccy_shared::playlist_playhead::{PlayheadState, PlaylistPlayhead};
use rusqlite::{params, Connection, OptionalExtension};

impl super::Db {
    pub fn playlist_playhead(&self, playlist_id: i64) -> Option<PlaylistPlayhead> {
        read_playhead(&self.conn, playlist_id).ok().flatten()
    }

    /// Writes the place a playlist is playing at, on this device and, when the
    /// playlist syncs, on Flaccy Server. Answers nil when the song is not in
    /// the playlist.
    pub fn record_playlist_playhead(
        &self,
        playlist_id: i64,
        rel_path: &str,
        offset_seconds: f64,
        playing: bool,
        device: &str,
    ) -> rusqlite::Result<Option<PlaylistPlayhead>> {
        server_sync::record(&self.conn, |recorder| {
            let Some(place) = place(&self.conn, playlist_id, rel_path)? else {
                return Ok(None);
            };
            let head = PlaylistPlayhead::new(
                place.entry,
                place.song_key,
                place.index,
                (offset_seconds * 1000.0).round().max(0.0) as i64,
                if playing { PlayheadState::Playing } else { PlayheadState::Paused },
                device.to_owned(),
                chrono::Utc::now().timestamp_millis(),
            );
            if !head.is_valid() {
                return Ok(None);
            }
            write_playhead(&self.conn, playlist_id, &head)?;
            let sync_id: Option<Option<String>> = self
                .conn
                .query_row(
                    "SELECT syncId FROM playlists WHERE id = ?1",
                    params![playlist_id],
                    |row| row.get(0),
                )
                .optional()?;
            if let Some(sync_id) = sync_id.flatten() {
                if let Some(value) = head.to_value() {
                    recorder.scalar(&PlaylistPlayhead::scalar_key(&sync_id), value)?;
                }
            }
            Ok(Some(head))
        })
    }
}

/// A playhead that arrived from the server, applied to the playlist it names.
pub(crate) fn apply_remote(conn: &Connection, sync_id: &str, head: &PlaylistPlayhead) -> rusqlite::Result<bool> {
    let Some(playlist_id) = conn
        .query_row(
            "SELECT id FROM playlists WHERE syncId = ?1",
            params![sync_id],
            |row| row.get::<_, i64>(0),
        )
        .optional()?
    else {
        return Ok(false);
    };
    if read_playhead(conn, playlist_id)?.as_ref() == Some(head) {
        return Ok(false);
    }
    write_playhead(conn, playlist_id, head)?;
    Ok(true)
}

struct Place {
    entry: Option<String>,
    song_key: String,
    index: i64,
}

fn place(conn: &Connection, playlist_id: i64, rel_path: &str) -> rusqlite::Result<Option<Place>> {
    let row = conn
        .query_row(
            "SELECT p.syncId, t.title, t.artist,
                    (SELECT COUNT(*) FROM playlistTracks q
                     WHERE q.playlistId = p.playlistId
                       AND (q.position < p.position OR (q.position = p.position AND q.id < p.id)))
             FROM playlistTracks p JOIN tracks t ON t.fileURL = p.trackFileURL
             WHERE p.playlistId = ?1 AND p.trackFileURL = ?2
             ORDER BY p.position, p.id LIMIT 1",
            params![playlist_id, rel_path],
            |row| {
                Ok((
                    row.get::<_, Option<String>>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, String>(2)?,
                    row.get::<_, i64>(3)?,
                ))
            },
        )
        .optional()?;
    Ok(row.map(|(entry, title, artist, index)| Place {
        entry,
        song_key: crate::server_sync::song_key_of(&title, &artist),
        index,
    }))
}

fn read_playhead(conn: &Connection, playlist_id: i64) -> rusqlite::Result<Option<PlaylistPlayhead>> {
    let row = conn
        .query_row(
            "SELECT entryId, songKey, entryIndex, offsetMs, playing, device, updatedAt
             FROM playlistPlayheads WHERE playlistId = ?1",
            params![playlist_id],
            |row| {
                Ok(PlaylistPlayhead::new(
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    if row.get::<_, bool>(4)? {
                        PlayheadState::Playing
                    } else {
                        PlayheadState::Paused
                    },
                    row.get(5)?,
                    row.get(6)?,
                ))
            },
        )
        .optional()?;
    Ok(row.filter(PlaylistPlayhead::is_valid))
}

fn write_playhead(conn: &Connection, playlist_id: i64, head: &PlaylistPlayhead) -> rusqlite::Result<()> {
    conn.execute(
        "INSERT INTO playlistPlayheads
             (playlistId, entryId, songKey, entryIndex, offsetMs, playing, device, updatedAt)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
         ON CONFLICT(playlistId) DO UPDATE SET
             entryId = excluded.entryId, songKey = excluded.songKey, entryIndex = excluded.entryIndex,
             offsetMs = excluded.offsetMs, playing = excluded.playing, device = excluded.device,
             updatedAt = excluded.updatedAt",
        params![
            playlist_id,
            head.entry,
            head.song_key,
            head.index,
            head.offset_ms,
            head.state == PlayheadState::Playing,
            head.device,
            head.updated_at
        ],
    )?;
    Ok(())
}
