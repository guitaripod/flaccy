//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverWorld.swift`.
//!
//! The catalogue made ready to be asked: whose albums are whose, and who a
//! name belongs to. The same for everybody.

use std::collections::HashMap;

use super::album::{Album, Family, Kind};
use super::catalog::Catalog;

/// How the library compares names, so an album here and the same one there
/// meet whatever their spelling. The library's own rules live with it.
#[derive(Clone, Copy)]
pub struct Keys {
    /// What an artist's name is compared by.
    pub artist: fn(&str) -> String,
    /// What an album's title is compared by, its edition left out.
    pub title: fn(&str) -> String,
}

pub struct World {
    pub catalog: Catalog,
    pub keys: Keys,
    by_artist: Vec<Vec<usize>>,
    named: HashMap<String, Vec<usize>>,
    /// Albums by nobody in particular, by title.
    unsigned: HashMap<String, Vec<usize>>,
    by_id: HashMap<String, usize>,
}

impl World {
    pub fn new(catalog: Catalog, keys: Keys) -> Self {
        let mut by_artist = vec![Vec::new(); catalog.artists.len()];
        let mut unsigned: HashMap<String, Vec<usize>> = HashMap::new();
        for (place, album) in catalog.albums.iter().enumerate() {
            album.artists.iter().for_each(|artist| by_artist[*artist].push(place));
            if album.artists.is_empty() {
                unsigned.entry((keys.title)(&album.title)).or_default().push(place);
            }
        }
        let mut named: HashMap<String, Vec<usize>> = HashMap::new();
        for (place, artist) in catalog.artists.iter().enumerate() {
            named.entry((keys.artist)(&artist.name)).or_default().push(place);
            if !artist.also.is_empty() {
                named.entry((keys.artist)(&artist.also)).or_default().push(place);
            }
        }
        let by_id = catalog.albums.iter().enumerate().map(|(place, album)| (album.id.clone(), place)).collect();
        Self { catalog, keys, by_artist, named, unsigned, by_id }
    }

    pub fn album(&self, place: usize) -> &Album {
        &self.catalog.albums[place]
    }

    /// Where the album with an id stands.
    pub fn place(&self, id: &str) -> Option<usize> {
        self.by_id.get(id).copied()
    }

    /// An artist's albums, the best known first.
    pub fn albums_of(&self, artist: usize) -> &[usize] {
        &self.by_artist[artist]
    }

    /// The artists whose name has a key; several acts can share a name.
    pub fn named(&self, key: &str) -> &[usize] {
        self.named.get(key).map_or(&[], Vec::as_slice)
    }

    /// How well known an artist is: as well as their best-known album.
    pub fn popularity(&self, artist: usize) -> u32 {
        self.by_artist[artist].iter().map(|album| self.album(*album).popularity).max().unwrap_or(0)
    }

    /// The artist a name most likely means: the best known of those who share
    /// it.
    pub fn artist(&self, key: &str) -> Option<usize> {
        self.named(key).iter().copied().max_by_key(|artist| (self.popularity(*artist), std::cmp::Reverse(*artist)))
    }

    /// The album an artist's key and a title's key name, told from others of
    /// the same name by its year when the year is known. `None` for an artist
    /// is an album by nobody in particular.
    pub fn find(&self, artist: Option<&str>, title: &str, year: i32) -> Option<usize> {
        let mut found: Vec<usize> = match artist {
            Some(key) => self.named(key).iter().flat_map(|artist| self.albums_of(*artist)).copied().filter(|album| self.is_called(*album, title)).collect(),
            None => self.unsigned.get(title).cloned().unwrap_or_default(),
        };
        found.sort_by_key(|album| {
            let known = self.album(*album);
            let apart = if year > 0 && known.year() > 0 { (known.year() - year).unsigned_abs() } else { 0 };
            (apart, known.kind != Kind::Album, std::cmp::Reverse(known.popularity), *album)
        });
        found.first().copied()
    }

    fn is_called(&self, album: usize, title: &str) -> bool {
        let album = self.album(album);
        (self.keys.title)(&album.title) == title || !album.also.is_empty() && (self.keys.title)(&album.also) == title
    }

    pub fn families(&self, album: usize) -> Vec<Family> {
        self.catalog.families(self.album(album))
    }

    pub fn is_in(&self, album: usize, family: Option<Family>) -> bool {
        family.is_none_or(|family| self.album(album).genres.iter().any(|genre| self.catalog.genres[*genre].family == Some(family)))
    }
}

#[cfg(test)]
pub mod sample {
    use super::*;
    use crate::discover::album::{Artist, Genre, Prize};

    fn key(text: &str) -> String {
        text.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
    }

    fn title(text: &str) -> String {
        key(text.split(" (").next().unwrap_or(text))
    }

    pub const KEYS: Keys = Keys { artist: key, title };

    /// Eight artists in two circles, rock and jazz, with three albums each.
    pub fn world() -> World {
        let names = ["Rook", "Heron", "Wren", "Finch", "Oak", "Elm", "Ash", "Yew"];
        let near = |place: usize| -> Vec<(usize, u32)> {
            let circle = place / 4 * 4;
            (circle..circle + 4).filter(|other| *other != place).enumerate().map(|(at, other)| (other, 99 - 20 * at as u32)).collect()
        };
        let artists = names.iter().enumerate().map(|(place, name)| Artist { id: format!("artist-{place}"), name: (*name).into(), near: near(place), ..Artist::default() }).collect();
        let genres = vec![Genre { name: "Rock".into(), family: Some(Family::Rock) }, Genre { name: "Jazz".into(), family: Some(Family::Jazz) }];
        let mut albums = Vec::new();
        for (artist, name) in names.iter().enumerate() {
            for (number, word) in ["First", "Second", "Third"].iter().enumerate() {
                albums.push(Album {
                    id: format!("Q{}{}", artist + 1, number + 1),
                    title: format!("{word} {name}"),
                    credit: (*name).into(),
                    artists: vec![artist],
                    date: format!("{}-06-15", 1971 + 10 * number + artist),
                    kind: if number == 2 { Kind::Live } else { Kind::Album },
                    genres: vec![artist / 4],
                    score: 70 + (artist * 3 + number * 5) as u32,
                    reviews: 8,
                    popularity: 90 - (artist * 6 + number * 10) as u32,
                    songs: 10,
                    ..Album::default()
                });
            }
        }
        albums.sort_by_key(|album| std::cmp::Reverse(album.popularity));
        let prizes = vec![Prize { key: "mercury".into(), title: "Mercury Prize".into(), family: None, albums: vec![0, 1, 2] }];
        World::new(Catalog { date: "2026-12-20".into(), genres, artists, albums, prizes, ..Catalog::default() }, KEYS)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn w1_an_album_is_found_by_its_artist_and_title_whatever_the_edition() {
        let world = sample::world();
        let place = world.find(Some("rook"), &(world.keys.title)("First Rook (Deluxe Edition)"), 0).unwrap();
        assert_eq!(world.album(place).id, "Q11");
        assert_eq!(world.find(Some("heron"), "firstrook", 0), None);
        assert_eq!(world.find(None, "firstrook", 0), None);
        assert_eq!(world.place("Q42").map(|place| world.album(place).title.as_str()), Some("Second Finch"));
    }

    #[test]
    fn w2_of_two_with_one_name_the_year_decides_and_then_the_better_known() {
        let mut catalog = sample::world().catalog;
        let album = |id: &str, date: &str, popularity| Album { id: id.into(), title: "Rook".into(), artists: vec![0], date: date.into(), popularity, ..Album::default() };
        catalog.albums.extend([album("Q91", "1994-05-10", 60), album("Q92", "2001-05-15", 40)]);
        let world = World::new(catalog, sample::KEYS);
        let found = |year| world.find(Some("rook"), "rook", year).map(|place| world.album(place).id.clone());
        assert_eq!((found(0).as_deref(), found(2001).as_deref(), found(1994).as_deref()), (Some("Q91"), Some("Q92"), Some("Q91")));
    }

    #[test]
    fn w3_an_artist_is_as_well_known_as_their_best_known_album() {
        let world = sample::world();
        assert_eq!((world.popularity(0), world.popularity(7)), (90, 48));
        assert_eq!(world.artist("yew"), Some(7));
        assert_eq!(world.artist("nobody"), None);
        assert_eq!(world.albums_of(0).len(), 3);
    }

    #[test]
    fn w4_another_name_finds_the_same_artist_and_album() {
        let mut catalog = sample::world().catalog;
        catalog.artists[0].also = "ルーク".into();
        let place = catalog.albums.iter().position(|album| album.id == "Q11").unwrap();
        catalog.albums[place].also = "最初".into();
        let world = World::new(catalog, sample::KEYS);
        assert_eq!(world.find(Some("ルーク"), "最初", 0), Some(place));
        assert_eq!(world.find(Some("rook"), "firstrook", 0), Some(place));
    }
}
