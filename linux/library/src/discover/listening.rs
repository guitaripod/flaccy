//! What the library, its plays and the Wantlist say of the person, held against
//! the catalogue off the main thread. None of it leaves the computer. Mirrors
//! `DiscoverListening` of the Apple clients.

use std::collections::HashSet;

use flaccy_shared::discover::person::Person;
use flaccy_shared::discover::world::World;

use super::{find, known, Shelved};
use crate::db::discover::OWNED;
use crate::db::{Db, WantlistItemRow};
use crate::library::{Album, Library};
use crate::logger;

/// How far back a play counts as one of late, in seconds.
const OF_LATE: i64 = 90 * 24 * 60 * 60;

/// An album of the library, copied so it can be held against the catalogue on
/// another thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mine {
    title: String,
    artist: String,
    year: Option<String>,
    songs: u32,
}

impl<'a> From<&'a Mine> for Shelved<'a> {
    fn from(album: &'a Mine) -> Self {
        Self { title: &album.title, artist: &album.artist, year: album.year.as_deref(), songs: album.songs }
    }
}

/// The library's albums without those that lie in `sample_folder`: the free
/// sample album says nothing of the person.
pub fn mine(library: &Library, sample_folder: &str) -> Vec<Mine> {
    let is_sample = |album: &Album| album.tracks.first().is_none_or(|track| track.rel_path.split('/').next() == Some(sample_folder));
    library
        .albums
        .iter()
        .filter(|album| !is_sample(album))
        .map(|album| Mine { title: album.title.clone(), artist: album.artist.clone(), year: album.year.clone(), songs: album.tracks.len() as u32 })
        .collect()
}

pub fn person(world: &World, albums: &[Mine], dismissed: HashSet<String>, db: &Db, now_unix: i64) -> Person {
    let plays = db.plays_by_credit(now_unix - OF_LATE).unwrap_or_else(|error| {
        logger::error("discover", &format!("could not read the plays: {error}"));
        Vec::new()
    });
    Person::new(world, &known(albums, &plays, wanted(world, db), held(world, db), dismissed))
}

/// The albums the person put on the Wantlist themselves. What Flaccy suggests
/// there stays free to be offered here.
fn wanted(world: &World, db: &Db) -> HashSet<String> {
    listed(world, &db.fetch_wanted_items(), "manual")
}

/// The albums they said they own elsewhere.
fn held(world: &World, db: &Db) -> HashSet<String> {
    listed(world, &db.fetch_held_albums(), OWNED)
}

/// The ids of the albums among lines of the Wantlist that came from `source`.
fn listed(world: &World, items: &[WantlistItemRow], source: &str) -> HashSet<String> {
    items
        .iter()
        .filter(|item| item.kind == "album" && item.source == source)
        .filter_map(|item| find(world, &item.title, &item.artist, 0))
        .map(|place| world.album(place).id.clone())
        .collect()
}

/// The library's own copy of the album at `place`, the fullest when it has
/// several.
pub fn shelved<'a>(world: &World, place: usize, library: &'a Library) -> Option<&'a Album> {
    let year = |album: &Album| album.year.as_deref().and_then(|year| year.get(..4)?.parse().ok()).unwrap_or(0);
    library.albums.iter().filter(|album| find(world, &album.title, &album.artist, year(album)) == Some(place)).max_by_key(|album| album.tracks.len())
}
