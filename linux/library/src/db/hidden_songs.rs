//! Songs the person hid: they leave the library, its albums, search, shuffle
//! and stations, while their files and their rows stay where they are. A song
//! is hidden by its title, artist and album, so it stays hidden through a
//! rescan, a move of its file and every edition of the album, and a song of the
//! same name on another album is left alone.
//! Mirrors `DatabaseManager+HiddenSongs.swift`.

use super::{Db, TrackRow};
use crate::hygiene::{artist_key, consolidation_base_title};
use crate::keys::album_title_key;
use crate::server_sync::{self, recorder::Recorder};
use flaccy_server_core::song::song_key;
use flaccy_shared::library_edit_sync::HiddenSongDocument;
use flaccy_shared::track_info::Values;
use rusqlite::{params, Connection, OptionalExtension};
use std::collections::{HashMap, HashSet};

/// The key a hidden song is filed under.
pub fn hidden_song_key(song: &HiddenSongDocument) -> String {
    let title = format!("{}\u{1f}{}", album_title_key(&song.title), consolidation_base_title(&song.album));
    song_key(&artist_key(&song.artist), &title)
}

/// Tells which songs are hidden. Most songs are told apart by their title
/// alone, so a library is read through it without working out every key.
#[derive(Default)]
pub struct HiddenSongs {
    by_title: HashMap<String, Vec<(String, String)>>,
}

impl HiddenSongs {
    pub fn new<'a>(songs: impl IntoIterator<Item = &'a HiddenSongDocument>) -> Self {
        let mut by_title: HashMap<String, Vec<(String, String)>> = HashMap::new();
        for song in songs {
            by_title
                .entry(album_title_key(&song.title))
                .or_default()
                .push((artist_key(&song.artist), consolidation_base_title(&song.album)));
        }
        Self { by_title }
    }

    pub fn is_empty(&self) -> bool {
        self.by_title.is_empty()
    }

    pub fn holds(&self, title: &str, artist: &str, album: &str) -> bool {
        if self.by_title.is_empty() {
            return false;
        }
        self.by_title.get(&album_title_key(title)).is_some_and(|songs| {
            let (artist, album) = (artist_key(artist), consolidation_base_title(album));
            songs.iter().any(|(hidden_artist, hidden_album)| *hidden_artist == artist && *hidden_album == album)
        })
    }
}

impl Db {
    /// Every hidden song with the key it is filed under, by title.
    pub fn hidden_songs(&self) -> rusqlite::Result<Vec<(String, HiddenSongDocument)>> {
        read_hidden_songs(&self.conn)
    }

    /// What tells the library's hidden songs from the rest.
    pub fn hidden_song_index(&self) -> rusqlite::Result<HiddenSongs> {
        let songs = read_hidden_songs(&self.conn)?;
        Ok(HiddenSongs::new(songs.iter().map(|(_, song)| song)))
    }

    /// The paths of the library's songs that are hidden.
    pub fn hidden_paths(&self) -> rusqlite::Result<HashSet<String>> {
        let hidden = self.hidden_song_index()?;
        if hidden.is_empty() {
            return Ok(HashSet::new());
        }
        let mut stmt = self.conn.prepare_cached("SELECT fileURL, title, artist, albumTitle FROM tracks")?;
        let rows = stmt.query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, String>(2)?, row.get::<_, String>(3)?))
        })?;
        let mut paths = HashSet::new();
        for row in rows {
            let (path, title, artist, album) = row?;
            if hidden.holds(&title, &artist, &album) {
                paths.insert(path);
            }
        }
        Ok(paths)
    }

    /// Hides the songs at `paths` and queues them for Flaccy Server. Returns
    /// the keys that were not hidden before, which is what Undo shows again.
    pub fn hide_songs(&self, paths: &[String]) -> rusqlite::Result<Vec<String>> {
        server_sync::record(&self.conn, |recorder| {
            let mut hidden = Vec::new();
            for path in paths {
                let Some(song) = song_at(&self.conn, path)? else { continue };
                let key = hidden_song_key(&song);
                if write_hidden_song(&self.conn, &key, &song)? {
                    recorder.scalar(&HiddenSongDocument::scalar_key(&key), song.to_json())?;
                    hidden.push(key);
                }
            }
            Ok(hidden)
        })
    }

    /// Shows hidden songs again, by key. Returns how many were hidden.
    pub fn show_hidden_songs(&self, keys: &[String]) -> rusqlite::Result<usize> {
        server_sync::record(&self.conn, |recorder| {
            let mut shown = 0;
            for key in keys {
                if clear_hidden_song(&self.conn, key)? {
                    recorder.scalar_cleared(&HiddenSongDocument::scalar_key(key))?;
                    shown += 1;
                }
            }
            Ok(shown)
        })
    }
}

/// Leaves the hidden songs out of `tracks`. A list that cannot be read hides
/// nothing, so a fault never empties a library.
pub(crate) fn without_hidden(db: &Db, mut tracks: Vec<TrackRow>) -> Vec<TrackRow> {
    match db.hidden_song_index() {
        Ok(hidden) if !hidden.is_empty() => {
            tracks.retain(|track| !hidden.holds(&track.title, &track.artist, &track.album));
        }
        Ok(_) => {}
        Err(error) => crate::logger::error("database", &format!("hidden songs could not be read: {error}")),
    }
    tracks
}

fn song_at(conn: &Connection, path: &str) -> rusqlite::Result<Option<HiddenSongDocument>> {
    conn.prepare_cached("SELECT title, artist, albumTitle FROM tracks WHERE fileURL = ?1")?
        .query_row(params![path], |row| {
            Ok(HiddenSongDocument { title: row.get(0)?, artist: row.get(1)?, album: row.get(2)? })
        })
        .optional()
}

pub(crate) fn read_hidden_songs(conn: &Connection) -> rusqlite::Result<Vec<(String, HiddenSongDocument)>> {
    let mut stmt = conn.prepare_cached(
        "SELECT songKey, title, artist, album FROM hiddenSongs ORDER BY title COLLATE NOCASE, artist COLLATE NOCASE, songKey",
    )?;
    let rows = stmt.query_map([], |row| {
        Ok((row.get(0)?, HiddenSongDocument { title: row.get(1)?, artist: row.get(2)?, album: row.get(3)? }))
    })?;
    rows.collect()
}

/// Files a song as hidden. True when it was not before.
pub(crate) fn write_hidden_song(conn: &Connection, key: &str, song: &HiddenSongDocument) -> rusqlite::Result<bool> {
    let changed = conn
        .prepare_cached("INSERT OR IGNORE INTO hiddenSongs (songKey, title, artist, album) VALUES (?1, ?2, ?3, ?4)")?
        .execute(params![key, song.title, song.artist, song.album])?;
    Ok(changed > 0)
}

pub(crate) fn clear_hidden_song(conn: &Connection, key: &str) -> rusqlite::Result<bool> {
    let changed = conn.prepare_cached("DELETE FROM hiddenSongs WHERE songKey = ?1")?.execute(params![key])?;
    Ok(changed > 0)
}

/// Keeps a hidden song hidden under its new name when Get Info changes its
/// title, artist or album. The old name stays hidden while another copy has it.
pub(crate) fn carry_hidden_song(
    conn: &Connection,
    recorder: Option<&Recorder>,
    before: &Values,
    after: &Values,
) -> server_sync::Result<()> {
    let (old, new) = (document(before), document(after));
    let (old_key, new_key) = (hidden_song_key(&old), hidden_song_key(&new));
    if old_key == new_key {
        return Ok(());
    }
    let hidden: bool =
        conn.query_row("SELECT EXISTS (SELECT 1 FROM hiddenSongs WHERE songKey = ?1)", params![old_key], |row| row.get(0))?;
    if !hidden {
        return Ok(());
    }
    if write_hidden_song(conn, &new_key, &new)? {
        if let Some(recorder) = recorder {
            recorder.scalar(&HiddenSongDocument::scalar_key(&new_key), new.to_json())?;
        }
    }
    let still_used: bool = conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM tracks WHERE title = ?1 AND artist = ?2 AND albumTitle = ?3)",
        params![old.title, old.artist, old.album],
        |row| row.get(0),
    )?;
    if !still_used && clear_hidden_song(conn, &old_key)? {
        if let Some(recorder) = recorder {
            recorder.scalar_cleared(&HiddenSongDocument::scalar_key(&old_key))?;
        }
    }
    Ok(())
}

fn document(values: &Values) -> HiddenSongDocument {
    HiddenSongDocument {
        title: values.title.clone(),
        artist: values.artist.clone(),
        album: values.album_title.clone(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn song(title: &str, artist: &str, album: &str) -> HiddenSongDocument {
        HiddenSongDocument { title: title.into(), artist: artist.into(), album: album.into() }
    }

    #[test]
    fn a_hidden_song_is_known_in_every_edition_and_spelling_but_not_on_another_album() {
        let hidden = HiddenSongs::new([&song("Intro", "The xx", "xx")]);
        assert!(hidden.holds("INTRO", "the XX", "xx (Deluxe Edition)"));
        assert!(!hidden.holds("Intro", "The xx", "Coexist"));
        assert!(!hidden.holds("Intro", "Alt-J", "xx"));
        assert!(!hidden.holds("Islands", "The xx", "xx"));
        assert!(!HiddenSongs::default().holds("Intro", "The xx", "xx"));
    }

    #[test]
    fn songs_titled_in_signs_are_told_apart() {
        let hidden = HiddenSongs::new([&song("÷", "Ed Sheeran", "Signs")]);
        assert!(hidden.holds("÷", "Ed Sheeran", "Signs"));
        assert!(!hidden.holds("+", "Ed Sheeran", "Signs"));
    }

    #[test]
    fn the_key_is_the_one_the_apple_clients_make() {
        assert_eq!(hidden_song_key(&song("Intro", "The xx", "xx (Deluxe Edition)")), hidden_song_key(&song("intro", "The xx", "xx")));
        assert_eq!(hidden_song_key(&song("Intro", "The xx", "xx")), "17dbc07385b538a99d9a2997ad36133e");
    }

    fn library(songs: &[(&str, &str)]) -> (std::path::PathBuf, Db) {
        static COUNT: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        let number = COUNT.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!("flaccy-hidden-{}-{number}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let db = Db::open(&path).unwrap();
        for (title, album) in songs {
            add(&db, title, album);
        }
        (path, db)
    }

    fn add(db: &Db, title: &str, album: &str) {
        db.insert_track(&crate::db::NewTrack {
            rel_path: format!("{album}/{title}.flac"),
            title: title.to_string(),
            artist: "The Artist".into(),
            album: album.to_string(),
            album_artist: None,
            track_number: 1,
            duration: 200.0,
            codec: Some("FLAC".into()),
            bit_depth: None,
            sample_rate: None,
            channels: None,
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        })
        .unwrap();
    }

    fn shown(db: &Db) -> Vec<String> {
        let mut titles: Vec<String> = crate::library::load(db, true).tracks.into_iter().map(|track| track.title).collect();
        titles.sort();
        titles
    }

    #[test]
    fn a_hidden_song_leaves_the_library_keeps_its_playlist_place_and_comes_back() {
        let (path, db) = library(&[("Intro", "One"), ("Song", "One"), ("Intro", "Two")]);
        let playlist = db.create_playlist("Mix").unwrap();
        db.add_track_to_playlist(playlist, "One/Intro.flac").unwrap();
        let keys = db.hide_songs(&["One/Intro.flac".to_string()]).unwrap();
        assert_eq!(keys.len(), 1);
        assert!(db.hide_songs(&["One/Intro.flac".to_string()]).unwrap().is_empty());
        assert_eq!(shown(&db), ["Intro", "Song"]);
        assert_eq!(db.hidden_paths().unwrap(), HashSet::from(["One/Intro.flac".to_string()]));
        assert_eq!(db.playlist_tracks(playlist).len(), 1);
        assert_eq!(db.show_hidden_songs(&keys).unwrap(), 1);
        assert_eq!(shown(&db), ["Intro", "Intro", "Song"]);
        let _ = std::fs::remove_file(path);
    }

    #[test]
    fn a_hidden_song_stays_hidden_when_its_file_leaves_and_returns_elsewhere() {
        let (path, db) = library(&[("Intro", "One"), ("Song", "One")]);
        db.hide_songs(&["One/Intro.flac".to_string()]).unwrap();
        db.connection().execute("DELETE FROM tracks WHERE title = 'Intro'", []).unwrap();
        add(&db, "Intro", "One (Deluxe Edition)");
        assert_eq!(shown(&db), ["Song"]);
        let _ = std::fs::remove_file(path);
    }

    #[test]
    fn a_hidden_song_stays_hidden_under_the_name_get_info_gives_it() {
        let (path, db) = library(&[("Intro", "One"), ("Song", "One")]);
        db.hide_songs(&["One/Intro.flac".to_string()]).unwrap();
        let id = db.fetch_all_tracks().into_iter().find(|track| track.title == "Intro").unwrap().id;
        let values = Values { title: "Opening".into(), ..Default::default() };
        let edit = flaccy_shared::track_info::Edit { fields: flaccy_shared::track_info::Field::TITLE, values };
        db.edit_track_info(&[id], &edit).unwrap();
        assert_eq!(shown(&db), ["Song"]);
        let names: Vec<String> = db.hidden_songs().unwrap().into_iter().map(|(_, song)| song.title).collect();
        assert_eq!(names, ["Opening"]);
        db.revert_track_info(&[id]).unwrap();
        assert_eq!(shown(&db), ["Song"]);
        let _ = std::fs::remove_file(path);
    }
}
