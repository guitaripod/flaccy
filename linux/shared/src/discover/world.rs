//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverWorld.swift`.
//!
//! The catalogue made ready to be asked: whose albums are whose, and who a
//! name belongs to. The same for everybody.

use std::collections::HashMap;

use super::album::{Album, Family, Kind};
use super::catalog::Catalog;

/// What an album's title is compared by.
#[derive(Clone, Debug, Default, PartialEq, Eq, Hash)]
pub struct Title {
    /// The same for every edition of it and every way to write it.
    pub base: String,
    /// The same only for what the library itself takes for one title. Of two
    /// albums with one base it tells which is meant: "Grateful Dead" and "The
    /// Grateful Dead" are two records.
    pub exact: String,
}

/// How names are compared, so an album here and the same one in the library
/// meet whatever their spelling. The rules live with the library's own.
#[derive(Clone, Copy)]
pub struct Keys {
    /// What an artist's name is compared by.
    pub artist: fn(&str) -> String,
    /// What an album's title is compared by.
    pub title: fn(&str) -> Title,
}

/// How a title names an album, the surest first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Match {
    /// It is spelled alike.
    Exact,
    /// It is another edition or another way to write it.
    Base,
    /// It is one half of a double title, as "The Love Below" is.
    Half,
}

/// The fewest letters a half of a double title has to name the album: "39" is
/// no name for "39/Smooth".
const HALF: usize = 4;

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
                album.names().for_each(|name| add(&mut unsigned, (keys.title)(name).base, place));
            }
        }
        let mut named: HashMap<String, Vec<usize>> = HashMap::new();
        for (place, artist) in catalog.artists.iter().enumerate() {
            std::iter::once(&artist.name).chain(&artist.also).for_each(|name| add(&mut named, (keys.artist)(name), place));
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

    /// The artists a name with this key may mean; several acts can share one.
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

    /// The album an artist's key and a title name, told from others the title
    /// may mean by how it is spelled and by its year when the year is known.
    /// `None` for an artist is an album by nobody in particular.
    pub fn find(&self, artist: Option<&str>, title: &Title, year: i32) -> Option<usize> {
        let among: Vec<usize> = match artist {
            Some(key) => self.named(key).iter().flat_map(|artist| self.albums_of(*artist)).copied().collect(),
            None => self.unsigned.get(&title.base).cloned().unwrap_or_default(),
        };
        let rank = |place: usize| {
            let known = self.album(place);
            let apart = if year > 0 && known.year() > 0 { (known.year() - year).unsigned_abs() } else { 0 };
            Some((self.names(known, title)?, apart, known.kind != Kind::Album, std::cmp::Reverse(known.popularity), place))
        };
        among.into_iter().filter_map(rank).min().map(|(.., place)| place)
    }

    /// How a title names an album and whether by another name than its own: by
    /// that name, by the two together as in "Weezer (The Blue Album)", or by
    /// one half of a double title.
    fn names(&self, album: &Album, title: &Title) -> Option<(Match, bool)> {
        let read = |name: &str| {
            let name = (self.keys.title)(name);
            (name.base == title.base).then_some(if name.exact == title.exact { Match::Exact } else { Match::Base })
        };
        let own = read(&album.title).map(|how| (how, false));
        let others = album.also.iter().flat_map(|also| [read(also), read(&format!("{} {also}", album.title))]).flatten().map(|how| (how, true));
        own.into_iter().chain(others).min().or_else(|| {
            let (one, other) = album.title.split_once('/')?;
            [one, other].into_iter().filter(|half| half.trim().chars().count() >= HALF).find_map(read).map(|_| (Match::Half, false))
        })
    }

    pub fn families(&self, album: usize) -> Vec<Family> {
        self.catalog.families(self.album(album))
    }

    pub fn is_in(&self, album: usize, family: Option<Family>) -> bool {
        family.is_none_or(|family| self.album(album).genres.iter().any(|genre| self.catalog.genres[*genre].family == Some(family)))
    }

    /// How many albums there are of a family, or of all without one.
    pub fn count(&self, family: Option<Family>) -> usize {
        (0..self.catalog.albums.len()).filter(|album| self.is_in(*album, family)).count()
    }
}

fn add(places: &mut HashMap<String, Vec<usize>>, key: String, place: usize) {
    let known = places.entry(key).or_default();
    if known.last() != Some(&place) {
        known.push(place);
    }
}

#[cfg(test)]
pub mod sample {
    use super::*;
    use crate::discover::album::{Artist, Genre, Prize};

    fn key(text: &str) -> String {
        text.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
    }

    fn title(text: &str) -> Title {
        let exact = key(text.split(" (Deluxe").next().unwrap_or(text));
        Title { base: exact.strip_prefix("the").map_or(exact.clone(), String::from), exact }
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
    use crate::discover::filter::Filter;
    use crate::discover::person::{Library, Person};

    #[test]
    fn w1_an_album_is_found_by_its_artist_and_title_whatever_the_edition() {
        let world = sample::world();
        let place = world.find(Some("rook"), &(world.keys.title)("First Rook (Deluxe Edition)"), 0).unwrap();
        assert_eq!(world.album(place).id, "Q11");
        assert_eq!(world.find(Some("heron"), &(world.keys.title)("First Rook"), 0), None);
        assert_eq!(world.find(None, &(world.keys.title)("First Rook"), 0), None);
        assert_eq!(world.place("Q42").map(|place| world.album(place).title.as_str()), Some("Second Finch"));
    }

    #[test]
    fn w2_of_two_with_one_name_the_year_decides_and_then_the_better_known() {
        let mut catalog = sample::world().catalog;
        let album = |id: &str, date: &str, popularity| Album { id: id.into(), title: "Rook".into(), artists: vec![0], date: date.into(), popularity, ..Album::default() };
        catalog.albums.extend([album("Q91", "1994-05-10", 60), album("Q92", "2001-05-15", 40)]);
        let world = World::new(catalog, sample::KEYS);
        let found = |year| world.find(Some("rook"), &(world.keys.title)("Rook"), year).map(|place| world.album(place).id.clone());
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
        catalog.artists[0].also = vec!["ルーク".into(), "The Castle".into()];
        let place = catalog.albums.iter().position(|album| album.id == "Q11").unwrap();
        catalog.albums[place].also = vec!["最初".into(), "The Black Album".into()];
        let world = World::new(catalog, sample::KEYS);
        for (artist, title) in [("ルーク", "最初"), ("rook", "First Rook"), ("thecastle", "Black Album"), ("rook", "First Rook (The Black Album)")] {
            assert_eq!(world.find(Some(artist), &(world.keys.title)(title), 0), Some(place), "{title}");
        }
        assert_eq!(world.artist("thecastle"), Some(0));
    }

    #[test]
    fn w8_a_family_counts_the_albums_a_wall_narrowed_to_it_holds() {
        let world = sample::world();
        let all: Vec<usize> = (0..world.catalog.albums.len()).collect();
        assert_eq!(world.count(None), all.len());
        let families = Filter::default().families(&world, &Person::new(&world, &Library::default()), &all);
        assert!(families.len() > 1);
        for (family, count) in families {
            assert_eq!(world.count(Some(family)), count, "{family:?}");
        }
    }

    #[test]
    fn w5_of_two_with_one_base_the_one_spelled_alike_is_meant() {
        let mut catalog = sample::world().catalog;
        let album = |id: &str, title: &str, date: &str, popularity| Album { id: id.into(), title: title.into(), artists: vec![0], date: date.into(), popularity, ..Album::default() };
        catalog.albums.extend([album("Q91", "The Rook", "1967", 60), album("Q92", "Rook", "1971", 80)]);
        let world = World::new(catalog, sample::KEYS);
        let found = |title: &str, year| world.find(Some("rook"), &(world.keys.title)(title), year).map(|place| world.album(place).id.clone());
        assert_eq!((found("The Rook", 1971).as_deref(), found("Rook", 0).as_deref(), found("The Rook (Deluxe)", 0).as_deref()), (Some("Q91"), Some("Q92"), Some("Q91")));
    }

    #[test]
    fn w7_an_album_of_that_title_comes_before_one_that_is_also_called_so() {
        let mut catalog = sample::world().catalog;
        let place = catalog.albums.iter().position(|album| album.id == "Q11").unwrap();
        catalog.albums[place].also = vec!["Second Rook".into()];
        let world = World::new(catalog, sample::KEYS);
        assert_eq!(world.find(Some("rook"), &(world.keys.title)("Second Rook"), 0).map(|place| world.album(place).id.as_str()), Some("Q12"));
    }

    #[test]
    fn w6_half_a_double_title_names_the_album_when_nothing_else_does() {
        let mut catalog = sample::world().catalog;
        let album = |id: &str, title: &str| Album { id: id.into(), title: title.into(), artists: vec![0], popularity: 50, ..Album::default() };
        catalog.albums.extend([album("Q91", "Feathers/The Long Flight"), album("Q92", "39/Moult"), album("Q93", "The Long Flight")]);
        let world = World::new(catalog, sample::KEYS);
        let found = |title: &str| world.find(Some("rook"), &(world.keys.title)(title), 0).map(|place| world.album(place).id.clone());
        assert_eq!((found("Feathers").as_deref(), found("Moult").as_deref(), found("39"), found("The Long Flight").as_deref()), (Some("Q91"), Some("Q92"), None, Some("Q93")));
    }
}
