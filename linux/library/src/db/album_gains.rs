//! An album's own volume: how far every song of one album is raised or lowered
//! together, in tenths of a decibel. It adds to each song's own volume and is
//! kept under a key of the album's title and artist as its page shows them, so
//! every library that holds the album finds it and songs added later take it.
//! Mirrors `DatabaseManager+AlbumGains.swift`.

use super::Db;
use crate::hygiene::artist_key;
use crate::keys::{album_title_key, release_title};
use crate::server_sync;
use flaccy_server_core::song::song_key;
use flaccy_shared::equalizer::song_gain;
use flaccy_shared::library_edit_sync::AlbumGainDocument;
use rusqlite::{params, Connection};
use std::collections::HashMap;

/// The key an album's volume is filed under. A remaster keeps a key of its
/// own, because it is mastered at a level of its own.
pub fn album_gain_key(title: &str, artist: &str) -> String {
    song_key(&artist_key(artist), &album_title_key(&release_title(title)))
}

impl Db {
    /// Every album the person gave a volume of its own, by `album_gain_key`.
    pub fn album_gains(&self) -> rusqlite::Result<HashMap<String, i32>> {
        let mut stmt = self.conn.prepare_cached("SELECT albumKey, tenths FROM albumGains")?;
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
        rows.collect()
    }

    /// Sets an album's own volume and queues it for Flaccy Server; 0 forgets
    /// it. Returns the level stored, kept inside what the controls offer.
    pub fn set_album_gain(&self, title: &str, artist: &str, tenths: i32) -> rusqlite::Result<i32> {
        let level = song_gain::clamped(tenths);
        if title.is_empty() {
            return Ok(0);
        }
        let key = album_gain_key(title, artist);
        let document = AlbumGainDocument {
            title: title.to_owned(),
            artist: artist.to_owned(),
            tenths: level,
        };
        server_sync::record(&self.conn, |recorder| {
            if write_album_gain(&self.conn, &key, &document)? {
                let scalar_key = AlbumGainDocument::scalar_key(&key);
                if level == 0 {
                    recorder.scalar_cleared(&scalar_key)?;
                } else {
                    recorder.scalar(&scalar_key, document.to_json())?;
                }
            }
            Ok(())
        })?;
        Ok(level)
    }
}

/// Every album's volume with the names it was set under, by key.
pub(crate) fn read_album_gains(conn: &Connection) -> rusqlite::Result<Vec<(String, AlbumGainDocument)>> {
    let mut stmt = conn.prepare_cached("SELECT albumKey, title, artist, tenths FROM albumGains ORDER BY albumKey")?;
    let rows = stmt.query_map([], |row| {
        Ok((
            row.get(0)?,
            AlbumGainDocument {
                title: row.get(1)?,
                artist: row.get(2)?,
                tenths: row.get(3)?,
            },
        ))
    })?;
    rows.collect()
}

/// Stores an album's volume, forgetting it at 0. True when the level changed.
pub(crate) fn write_album_gain(conn: &Connection, key: &str, document: &AlbumGainDocument) -> rusqlite::Result<bool> {
    if document.tenths == 0 {
        return clear_album_gain(conn, key);
    }
    let changed = conn
        .prepare_cached(
            "INSERT INTO albumGains (albumKey, title, artist, tenths) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT(albumKey) DO UPDATE SET title = excluded.title, artist = excluded.artist, tenths = excluded.tenths
             WHERE tenths <> excluded.tenths",
        )?
        .execute(params![key, document.title, document.artist, document.tenths])?;
    Ok(changed > 0)
}

pub(crate) fn clear_album_gain(conn: &Connection, key: &str) -> rusqlite::Result<bool> {
    let changed = conn
        .prepare_cached("DELETE FROM albumGains WHERE albumKey = ?1")?
        .execute(params![key])?;
    Ok(changed > 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_albums_volume_is_found_under_any_spelling_but_a_remaster_keeps_its_own() {
        let key = album_gain_key("Bookends", "Simon & Garfunkel");
        assert_eq!(album_gain_key("BOOKENDS", "Simon"), key);
        assert_eq!(album_gain_key("Bookends (Disc 2)", "Simon & Garfunkel"), key);
        assert_ne!(album_gain_key("Bookends (Remastered)", "Simon & Garfunkel"), key);
        assert_ne!(album_gain_key("Bookends", "Somebody Else"), key);
        assert_ne!(album_gain_key("÷", "Ed Sheeran"), album_gain_key("+", "Ed Sheeran"));
    }

    #[test]
    fn the_key_is_the_one_the_apple_clients_make() {
        assert_eq!(album_gain_key("Bookends", "Simon & Garfunkel"), "ea89fc5c2327cd316cb87feec622a6f8");
    }
}
