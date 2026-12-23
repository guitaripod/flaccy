//! Names the songs of a queue for another device, and finds the songs another device named in this library, with the song keys
//! and the resolution ladder of the sync: MusicBrainz id, song key with album and duration, song key alone, then the relative
//! path, a copy on this computer before a server's. Mirrors FlaccyEngine `PlayOnLibrary`.

use super::engine::{Shelf, LOG};
use crate::db::Db;
use crate::library::Track;
use crate::logger;
use crate::server_sync::songref::{ref_for_play, ref_for_track, refresh_index, Resolver};
use flaccy_server_core::model::SongRef;
use flaccy_shared::play_on::Song;
use rusqlite::{Transaction, TransactionBehavior};

/// The Play On song for each track, in order. A track the database does not hold is named by its own tags.
pub fn songs_for(db: &Db, tracks: &[Track]) -> Vec<Option<Song>> {
    let conn = db.connection();
    let read = Transaction::new_unchecked(conn, TransactionBehavior::Deferred);
    let songs = tracks
        .iter()
        .map(|track| match ref_for_track(conn, &track.rel_path) {
            Ok(Some(found)) => Some(song_from(found)),
            Ok(None) => Some(song_from_tags(track)),
            Err(error) => {
                logger::warn(LOG, &format!("naming a song failed: {error}"));
                Some(song_from_tags(track))
            }
        })
        .collect();
    drop(read);
    songs
}

/// The library track each song names here, `None` for a song this library lacks. `refresh` first brings the song key index
/// level with the library, which a move needs and a glance at another device's queue does not.
pub fn tracks_for(db: &Db, songs: &[Song], refresh: bool) -> Vec<Option<Track>> {
    if songs.is_empty() {
        return Vec::new();
    }
    let conn = db.connection();
    if refresh {
        if let Err(error) = refresh_index(conn) {
            logger::warn(LOG, &format!("refreshing song keys failed: {error}"));
        }
    }
    let read = Transaction::new_unchecked(conn, TransactionBehavior::Deferred);
    let resolver = Resolver::new(conn);
    let paths: Vec<Option<String>> = songs
        .iter()
        .map(|song| match resolver.resolve(&song_ref(song)) {
            Ok(found) => found,
            Err(error) => {
                logger::warn(LOG, &format!("finding a song failed: {error}"));
                None
            }
        })
        .collect();
    drop(read);
    let wanted: Vec<String> = paths.iter().flatten().cloned().collect();
    let found = match db.tracks_by_file_urls(&wanted) {
        Ok(found) => found,
        Err(error) => {
            logger::warn(LOG, &format!("reading {} tracks failed: {error}", wanted.len()));
            return songs.iter().map(|_| None).collect();
        }
    };
    paths.into_iter().map(|path| path.and_then(|path| found.get(&path).cloned())).collect()
}

fn song_from(found: SongRef) -> Song {
    Song {
        song_key: found.song_key,
        title: found.title,
        artist: found.artist,
        album: found.album,
        duration_ms: found.duration_ms,
        mbid: found.mbid,
        album_key: found.album_key,
        rel_path: found.rel_path,
    }
}

fn song_ref(song: &Song) -> SongRef {
    SongRef {
        song_key: song.song_key.clone(),
        title: song.title.clone(),
        artist: song.artist.clone(),
        album: song.album.clone(),
        duration_ms: song.duration_ms,
        fp: None,
        mbid: song.mbid.clone(),
        album_key: song.album_key.clone(),
        rel_path: song.rel_path.clone(),
    }
}

fn song_from_tags(track: &Track) -> Song {
    let mut found = ref_for_play(&track.title, &track.artist, &track.album);
    found.duration_ms = (track.duration * 1000.0).round() as i64;
    song_from(found)
}

/// The library database as a [`Shelf`].
pub struct DbShelf {
    pub db: Db,
}

impl Shelf for DbShelf {
    fn songs(&mut self, tracks: &[Track]) -> Vec<Option<Song>> {
        songs_for(&self.db, tracks)
    }

    fn tracks(&mut self, songs: &[Song], refresh: bool) -> Vec<Option<Track>> {
        tracks_for(&self.db, songs, refresh)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::NewTrack;

    fn library() -> Db {
        let directory = std::env::temp_dir().join(format!("flaccy-play-on-{}", rand::random::<u64>()));
        let db = Db::open(&directory.join("library.sqlite")).expect("database");
        for (number, title) in [(1, "Glass Tide"), (2, "Low Orbit")] {
            let track = NewTrack {
                rel_path: format!("Meridian Wolde/Parallax Hours/0{number} {title}.flac"),
                title: title.into(),
                artist: "Meridian Wolde".into(),
                album: "Parallax Hours".into(),
                album_artist: None,
                track_number: number,
                duration: 200.0,
                codec: Some("FLAC".into()),
                bit_depth: Some(16),
                sample_rate: Some(44_100),
                channels: Some(2),
                artwork: None,
                signature: None,
                fingerprint: None,
                tagged: Default::default(),
            };
            db.insert_track(&track).expect("insert");
        }
        db
    }

    #[test]
    fn a_song_named_here_is_found_again_by_its_key_on_another_library() {
        let here = library();
        let tracks = here.fetch_all_tracks();
        let songs: Vec<Song> = songs_for(&here, &tracks).into_iter().flatten().collect();
        assert_eq!(songs.len(), 2);
        assert_eq!(songs[0].rel_path.as_deref(), Some("Meridian Wolde/Parallax Hours/01 Glass Tide.flac"));
        let mut moved = songs.clone();
        for song in &mut moved {
            song.rel_path = Some(format!("elsewhere/{}", song.title));
        }
        moved.push(Song { song_key: "nothing-here".into(), title: "Unknown".into(), ..Song::default() });
        let there = library();
        let found = tracks_for(&there, &moved, true);
        let titles: Vec<Option<String>> = found.iter().map(|track| track.as_ref().map(|track| track.title.clone())).collect();
        assert_eq!(titles, vec![Some("Glass Tide".into()), Some("Low Orbit".into()), None]);
    }
}
