//! An album's own volume in the running app: read from the library database,
//! laid over the files of the album's songs for the equalizer's element, and
//! moved along when Get Info renames the album. Mirrors `AlbumVolumeStore` on
//! the Apple clients.

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::library::{Album, Library, Track};
use flaccy_library::db::album_gain_key;
use flaccy_shared::equalizer::song_gain;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

/// The albums of the library that have a volume of their own, by title.
pub fn adjusted_albums(library: &Library, levels: &HashMap<String, i32>) -> Vec<(Album, i32)> {
    if levels.is_empty() {
        return Vec::new();
    }
    let mut albums: Vec<(Album, i32)> = library
        .albums
        .iter()
        .filter_map(|album| Some((album.clone(), *levels.get(&album_gain_key(&album.title, &album.artist))?)))
        .collect();
    albums.sort_by_cached_key(|(album, _)| (album.title.to_lowercase(), album.artist.to_lowercase()));
    albums
}

/// The level of every song whose album has one, by the song's file.
fn levels_by_file(library: &Library, levels: &HashMap<String, i32>) -> HashMap<String, i32> {
    adjusted_albums(library, levels)
        .iter()
        .flat_map(|(album, tenths)| album.tracks.iter().map(|track| (track.rel_path.clone(), *tenths)))
        .collect()
}

/// An album with a volume of its own whose songs are about to change their details.
pub struct Moving {
    album: Album,
    tenths: i32,
}

/// Where a volume goes once the library was read again: nowhere while an album
/// still answers to its key, else to the album that now holds most of its songs.
fn destination<'a>(moving: &Moving, library: &'a Library) -> Option<&'a Album> {
    let key = album_gain_key(&moving.album.title, &moving.album.artist);
    if library.albums.iter().any(|album| album_gain_key(&album.title, &album.artist) == key) {
        return None;
    }
    let songs: HashSet<&str> = moving.album.tracks.iter().map(|track| track.rel_path.as_str()).collect();
    let held = |album: &&Album| album.tracks.iter().filter(|track| songs.contains(track.rel_path.as_str())).count();
    library.albums.iter().max_by_key(held).filter(|album| held(album) > 0)
}

impl AppCore {
    /// An album's own volume, in tenths of a decibel: 0 when the person never set one.
    pub fn album_gain(&self, album: &Album) -> i32 {
        self.album_levels()
            .get(&album_gain_key(&album.title, &album.artist))
            .copied()
            .unwrap_or(0)
    }

    /// The volume of the album a song is on.
    pub fn album_gain_of(&self, track: &Track) -> i32 {
        self.eq.shared().album_level(&track.rel_path)
    }

    pub fn album_levels(&self) -> HashMap<String, i32> {
        self.db.album_gains().unwrap_or_else(|err| {
            crate::logger::error("database", &format!("album volumes read failed: {err}"));
            HashMap::new()
        })
    }

    /// Plays an album at `tenths` without saving it, while a slider is still moving.
    pub fn preview_album_gain(&self, album: &Album, tenths: i32) {
        self.eq
            .shared()
            .set_album_level(album.tracks.iter().map(|track| track.rel_path.as_str()), song_gain::clamped(tenths));
    }

    /// Sets an album's own volume everywhere, as `set_song_gain` does a song's.
    /// Returns the level in force.
    pub fn set_album_gain(&self, album: &Album, tenths: i32) -> i32 {
        let level = match self.db.set_album_gain(&album.title, &album.artist, tenths) {
            Ok(level) => level,
            Err(err) => {
                crate::logger::error("database", &format!("album volume save failed: {err}"));
                self.lay_album_levels();
                self.toast(&format!(
                    "Couldn't save the volume of “{}” — the library database refused the write ({err}). Try again.",
                    album.title
                ));
                return self.album_gain(album);
            }
        };
        self.lay_album_levels();
        crate::logger::info(
            "playback",
            &format!("album volume {} for {} — {}", song_gain::label(level), album.title, album.artist),
        );
        self.hub.emit(&AppEvent::SongGainChanged);
        self.poke_server_sync();
        level
    }

    /// Hands the element the album level of every song, after a level or the library changed.
    pub fn lay_album_levels(&self) {
        let library = self.library.borrow().clone();
        self.eq.shared().set_album_levels(levels_by_file(&library, &self.album_levels()));
    }

    /// The albums with a volume that hold any of `paths`, taken before their songs' details change.
    pub fn album_volumes_moving(&self, paths: &[String]) -> Vec<Moving> {
        let paths: HashSet<&str> = paths.iter().map(String::as_str).collect();
        adjusted_albums(&self.library.borrow(), &self.album_levels())
            .into_iter()
            .filter(|(album, _)| album.tracks.iter().any(|track| paths.contains(track.rel_path.as_str())))
            .map(|(album, tenths)| Moving { album, tenths })
            .collect()
    }

    /// Gives an album that was renamed the volume it had, unless its new name already has one.
    pub fn carry_album_volumes(&self, moving: &[Moving]) {
        let library: Rc<Library> = self.library.borrow().clone();
        for moved in moving {
            let Some(album) = destination(moved, &library) else {
                continue;
            };
            if self.album_gain(album) == 0 {
                self.set_album_gain(album, moved.tenths);
            }
            self.set_album_gain(&moved.album, 0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn album(title: &str, files: &[&str]) -> Album {
        let tracks = files
            .iter()
            .map(|file| Track { rel_path: file.to_string(), ..Track::default() })
            .collect();
        Album { title: title.into(), artist: "Artist".into(), year: None, genre: None, tracks }
    }

    fn library(albums: Vec<Album>) -> Library {
        Library { tracks: Vec::new(), albums, artists: Vec::new(), index: Default::default() }
    }

    #[test]
    fn a_level_reaches_every_file_of_its_album_and_no_other() {
        let library = library(vec![album("Loud", &["l/1", "l/2"]), album("Plain", &["p/1"])]);
        let levels = HashMap::from([(album_gain_key("Loud", "Artist"), -40), (album_gain_key("Gone", "Artist"), 30)]);
        let expected = HashMap::from([("l/1".to_owned(), -40), ("l/2".to_owned(), -40)]);
        assert_eq!(levels_by_file(&library, &levels), expected);
    }

    #[test]
    fn a_volume_moves_only_when_no_album_keeps_its_name() {
        let moving = Moving { album: album("Old", &["1", "2", "3"]), tenths: 20 };
        let renamed = library(vec![album("Other", &["3"]), album("New", &["1", "2"])]);
        assert_eq!(destination(&moving, &renamed).map(|album| album.title.as_str()), Some("New"));
        let one_song_left = library(vec![album("Old", &["1", "2"]), album("New", &["3"])]);
        assert!(destination(&moving, &one_song_left).is_none());
        assert!(destination(&moving, &library(vec![album("Other", &["9"])])).is_none());
    }
}
