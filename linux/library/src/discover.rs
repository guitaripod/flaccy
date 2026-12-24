//! Holds the library against Discover's catalogue. What is worked out here
//! stays here: Discover asks no server about the person or their music.
//!
//! Mirrors `DiscoverLibrary` in FlaccyCore; both halves are pinned by the same
//! cases.

use std::collections::{HashMap, HashSet};

use flaccy_shared::discover::person::{Heard, Library as Known, Owned};
use flaccy_shared::discover::world::{Keys, World};

use crate::artist_names;
use crate::hygiene;
use crate::keys::normalize;
use crate::library::Album;

pub mod edition;
pub mod files;
pub mod listening;
pub mod memory;
pub mod region;
pub mod samples;
pub mod tracks;

/// How Discover compares names, by the library's own rules.
pub const KEYS: Keys = Keys { artist, title };

/// What an artist's whole name is compared by; a name of signs alone ("!!!")
/// by the signs.
fn artist(name: &str) -> String {
    let key = normalize(name);
    if key.is_empty() { format!("\u{1}{}", name.trim().to_lowercase()) } else { key }
}

fn title(title: &str) -> String {
    hygiene::consolidation_base_title(title)
}

/// Where the catalogue has the album a title and a credit name, as a Wantlist
/// line or an artist's page has them. `year` is 0 when it is not known.
pub fn find(world: &World, title: &str, credit: &str, year: i32) -> Option<usize> {
    let title = (KEYS.title)(title);
    names(credit).iter().find_map(|name| world.find(Some(name), &title, year)).or_else(|| world.find(None, &title, year))
}

/// Where the catalogue has an artist: by their MusicBrainz id when it is known,
/// or else by their whole name.
pub fn artist_named(world: &World, name: &str, id: Option<&str>) -> Option<usize> {
    let by_id = id.filter(|id| !id.is_empty()).and_then(|id| world.catalog.artists.iter().position(|artist| artist.id == id));
    by_id.or_else(|| world.artist(&(KEYS.artist)(name)))
}

/// The keys the artist of a credit may be known by, the fullest first: "Simon
/// & Garfunkel" is looked for before "Simon", and "deadmau5 & Kaskade", whom
/// nobody lists together, is found as deadmau5.
pub fn names(credit: &str) -> Vec<String> {
    let act = artist_names::act(credit);
    let mut names = vec![artist(act)];
    let lead = artist(hygiene::primary_artist_slice(act));
    if lead != names[0] {
        names.push(lead);
    }
    names
}

/// How often somebody played what is credited one way.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Plays {
    pub credit: String,
    pub all: u32,
    /// Of those, how many came in the last ninety days.
    pub recent: u32,
}

/// An album as the library lists it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shelved<'a> {
    pub title: &'a str,
    pub artist: &'a str,
    /// The year or the date its files give.
    pub year: Option<&'a str>,
    pub songs: u32,
}

impl<'a> From<&'a Album> for Shelved<'a> {
    fn from(album: &'a Album) -> Self {
        Self { title: &album.title, artist: &album.artist, year: album.year.as_deref(), songs: album.tracks.len() as u32 }
    }
}

/// What Discover needs to know of the person: their albums, and everyone they
/// have songs or plays of. `wanted` and `dismissed` are albums' ids.
pub fn known<'a>(albums: impl IntoIterator<Item: Into<Shelved<'a>>>, plays: &[Plays], wanted: HashSet<String>, dismissed: HashSet<String>) -> Known {
    let mut heard: HashMap<Vec<String>, Heard> = HashMap::new();
    let mut owned = Vec::new();
    for album in albums {
        let album: Shelved = album.into();
        let names = names(album.artist);
        heard.entry(names.clone()).or_default().songs += album.songs;
        let year = album.year.and_then(|year| year.get(..4)?.parse().ok()).unwrap_or(0);
        owned.push(Owned { names, title: title(album.title), year, songs: album.songs });
    }
    for played in plays {
        let known = heard.entry(names(&played.credit)).or_default();
        known.plays += played.all;
        known.recent += played.recent;
    }
    let mut heard: Vec<Heard> = heard.into_iter().map(|(names, known)| Heard { names, ..known }).collect();
    heard.sort_by(|a, b| a.names.cmp(&b.names));
    Known { heard, owned, wanted, dismissed }
}

#[cfg(test)]
mod golden;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_credit_is_looked_for_whole_and_then_by_its_lead() {
        assert_eq!(names("Simon & Garfunkel"), ["simongarfunkel", "simon"]);
        assert_eq!(names("Radiohead"), ["radiohead"]);
        assert_eq!(names("Pitbull feat. Ne-Yo"), ["pitbull"]);
        assert_eq!(names("!!!"), ["\u{1}!!!"]);
        assert_eq!((KEYS.title)("In Rainbows (Deluxe Edition)"), (KEYS.title)("In Rainbows"));
    }

    #[test]
    fn songs_and_plays_of_one_artist_are_one_line() {
        let albums = [
            Shelved { title: "Amnesiac", artist: "Radiohead", year: Some("2001-06-05"), songs: 11 },
            Shelved { title: "Kid A", artist: "RADIOHEAD", year: None, songs: 10 },
        ];
        let plays = [Plays { credit: "Radiohead".into(), all: 40, recent: 3 }, Plays { credit: "Radiohead feat. Nobody".into(), all: 2, recent: 1 }];
        let known = known(albums, &plays, HashSet::new(), HashSet::new());
        assert_eq!(known.heard, [Heard { names: vec!["radiohead".into()], songs: 21, plays: 42, recent: 4 }]);
        assert_eq!((known.owned.len(), known.owned[0].year, known.owned[1].year), (2, 2001, 0));
    }
}
