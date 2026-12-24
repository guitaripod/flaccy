//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverLeaf.swift`.
//!
//! The album of a day on its own, as Home shows it: without the catalogue and
//! without a network. A week of them is picked ahead, so every morning finds
//! one waiting.

use std::collections::HashSet;

use serde::{Deserialize, Serialize};

use super::album::Album;
use super::dates;
use super::person::Person;
use super::taste::{self, Day, Pick};
use super::world::World;

/// How many days have their album picked, today being the first of them.
pub const DAYS: i64 = 7;

/// The album of one day and the artist of theirs that led to it.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Leaf {
    /// The listening day it is for.
    pub day: i64,
    /// Its id in the catalogue.
    pub album: String,
    pub title: String,
    pub credit: String,
    pub date: String,
    /// What the first of its genres is called, empty when it has none.
    pub genre: String,
    pub score: u32,
    pub reviews: u32,
    pub apple: u64,
    pub art: String,
    pub colour: u32,
    /// The artist that led to it by name, empty when nobody did.
    pub because: String,
    /// The same artist by their id in the catalogue.
    pub because_id: String,
}

impl Leaf {
    pub fn new(world: &World, pick: Pick, day: i64) -> Self {
        let album = world.album(pick.album).clone();
        let (because, because_id) = pick.because.map(|artist| &world.catalog.artists[artist]).map(|artist| (artist.name.clone(), artist.id.clone())).unwrap_or_default();
        Self {
            day,
            genre: album.genres.first().map(|genre| world.catalog.genres[*genre].name.clone()).unwrap_or_default(),
            album: album.id,
            title: album.title,
            credit: album.credit,
            date: album.date,
            score: album.score,
            reviews: album.reviews,
            apple: album.apple,
            art: album.art,
            colour: album.colour,
            because,
            because_id,
        }
    }

    /// The album as every other part of Discover knows one, with none of its
    /// artists and genres: those are places in a catalogue, and this has none.
    pub fn as_album(&self) -> Album {
        Album {
            id: self.album.clone(),
            title: self.title.clone(),
            credit: self.credit.clone(),
            date: self.date.clone(),
            score: self.score,
            reviews: self.reviews,
            apple: self.apple,
            art: self.art.clone(),
            colour: self.colour,
            ..Album::default()
        }
    }

    /// "2007 · Art Rock", as much of it as is known.
    pub fn facts(&self) -> String {
        let year = self.as_album().year();
        super::copy::joined([if year > 0 { year.to_string() } else { String::new() }, self.genre.clone()])
    }
}

/// The albums of the week from `day` on, `pick` being the one of `day` itself.
/// None of them comes twice, and none is one of `past`.
pub fn week(world: &World, person: &Person, day: &Day, pick: Pick, past: &HashSet<String>) -> Vec<Leaf> {
    let mut leaves = vec![Leaf::new(world, pick, day.number)];
    let mut gone = past.clone();
    for number in day.number + 1..day.number + DAYS {
        gone.extend(leaves.last().map(|leaf| leaf.album.clone()));
        let date = dates::written(number);
        let Some(pick) = taste::today(world, person, &Day { date: &date, number }, &gone) else { break };
        leaves.push(Leaf::new(world, pick, number));
    }
    leaves
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::discover::person::sample::library;
    use crate::discover::world::sample::{self, KEYS};

    const DAY: Day = Day { date: "2026-12-23", number: 20_810 };

    /// The sample's albums with a cover each, without which none is a day's.
    fn world() -> World {
        let mut catalog = sample::world().catalog;
        catalog.albums.iter_mut().for_each(|album| album.art = "Music/aabbcc/x.jpg".into());
        World::new(catalog, KEYS)
    }

    #[test]
    fn a_week_is_a_run_of_days_without_an_album_twice() {
        let world = world();
        let person = Person::new(&world, &library());
        let first = taste::today(&world, &person, &DAY, &HashSet::new()).unwrap();
        let leaves = week(&world, &person, &DAY, first, &HashSet::new());
        assert_eq!(leaves[0].album, world.album(first.album).id);
        assert!(leaves.len() as i64 <= DAYS);
        assert_eq!(leaves.iter().map(|leaf| leaf.day).collect::<Vec<_>>(), (0..leaves.len() as i64).map(|ahead| DAY.number + ahead).collect::<Vec<_>>());
        assert_eq!(leaves.iter().map(|leaf| &leaf.album).collect::<HashSet<_>>().len(), leaves.len());
    }

    #[test]
    fn a_leaf_says_what_is_known_of_its_album_without_the_catalogue() {
        let world = world();
        let person = Person::new(&world, &library());
        let pick = taste::today(&world, &person, &DAY, &HashSet::new()).unwrap();
        let leaf = Leaf::new(&world, pick, DAY.number);
        let album = world.album(pick.album);
        assert_eq!(leaf.as_album(), Album { also: String::new(), artists: vec![], genres: vec![], kind: Default::default(), popularity: 0, songs: 0, ..album.clone() });
        assert_eq!(leaf.because, pick.because.map(|artist| world.catalog.artists[artist].name.clone()).unwrap_or_default());
        assert_eq!(Leaf { date: "2007-10-10".into(), genre: "Art Rock".into(), ..Leaf::default() }.facts(), "2007\u{a0}\u{00B7} Art Rock");
        assert_eq!(Leaf { genre: "Jazz".into(), ..Leaf::default() }.facts(), "Jazz");
        assert_eq!(serde_json::from_str::<Leaf>(&serde_json::to_string(&leaf).unwrap()).unwrap(), leaf);
    }
}
