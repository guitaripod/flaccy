//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverPerson.swift`.
//!
//! What a person's own library and listening say, held against the catalogue
//! on their device. Nothing here is ever sent anywhere.

use std::collections::{HashMap, HashSet};

use super::album::{Album, Family};
use super::world::{Title, World};

/// An artist as the person's own music and listening know them.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Heard {
    /// The keys their name may be known by here, the fullest first, so "Simon
    /// & Garfunkel" is looked for before "Simon".
    pub names: Vec<String>,
    /// How many songs of theirs the library has.
    pub songs: u32,
    /// How many plays they ever had.
    pub plays: u32,
    /// How many of those came in the last ninety days.
    pub recent: u32,
}

/// An album in the library.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Owned {
    /// The keys of its artist, the fullest first.
    pub names: Vec<String>,
    /// What its title is compared by.
    pub title: Title,
    /// The year its files give, 0 when they give none.
    pub year: i32,
    pub songs: u32,
}

/// What Discover needs to know of someone, as the client gathers it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Library {
    pub heard: Vec<Heard>,
    pub owned: Vec<Owned>,
    /// The ids of albums on the Wantlist, of those they said they own elsewhere
    /// and of those said no to.
    pub wanted: HashSet<String>,
    pub held: HashSet<String>,
    pub dismissed: HashSet<String>,
}

/// Where an artist of the catalogue stands with the person.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Standing {
    /// How much they mean, from their plays and their songs.
    pub weight: f64,
    pub recent: u32,
    pub plays: u32,
    pub songs: u32,
}

/// Where an album stands with the person, the strongest that is true.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    Owned,
    /// The person said they own it, on a disc or somewhere else the library
    /// does not see.
    Held,
    /// Only this many of its songs are in the library.
    Part(u32),
    Wanted,
    None,
}

impl Place {
    /// Whether the whole album is theirs, in the library or elsewhere.
    pub fn is_theirs(self) -> bool {
        matches!(self, Self::Owned | Self::Held)
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Person {
    pub artists: HashMap<usize, Standing>,
    /// How many songs of each album the library has.
    pub owned: HashMap<usize, u32>,
    pub wanted: HashSet<usize>,
    /// The albums they said they own elsewhere.
    pub held: HashSet<usize>,
    pub dismissed: HashSet<usize>,
    /// The families of their music, the most played first.
    pub families: Vec<Family>,
}

/// How many artists the catalogue must know before it can say what suits
/// someone.
pub const FEWEST_ARTISTS: usize = 3;

impl Person {
    pub fn new(world: &World, library: &Library) -> Self {
        let mut person = Self { owned: songs_of_each(world, &library.owned), held: library.held.iter().filter_map(|id| world.place(id)).collect(), ..Self::default() };
        for heard in &library.heard {
            let Some(artist) = heard.names.iter().find_map(|name| person.artist(world, name)) else { continue };
            let known = person.artists.entry(artist).or_default();
            known.recent += heard.recent;
            known.plays += heard.plays;
            known.songs += heard.songs;
        }
        person.artists.values_mut().for_each(|known| known.weight = weight(known));
        person.wanted = library.wanted.iter().filter_map(|id| world.place(id)).collect();
        person.dismissed = library.dismissed.iter().filter_map(|id| world.place(id)).collect();
        person.families = person.families(world);
        person
    }

    /// The artist a name means to this person: of several who share it, the
    /// one whose albums they have, else the best known.
    fn artist(&self, world: &World, key: &str) -> Option<usize> {
        let named = world.named(key);
        if named.len() > 1 {
            let count = |artist: &usize| world.albums_of(*artist).iter().filter(|album| self.has(**album)).count();
            if let Some(mine) = named.iter().max_by_key(|artist| (count(artist), world.popularity(**artist))).filter(|artist| count(artist) > 0) {
                return Some(*mine);
            }
        }
        world.artist(key)
    }

    /// The families of the artists they play, each artist's weight shared out
    /// over what their albums are filed under.
    fn families(&self, world: &World) -> Vec<Family> {
        let mut sums: HashMap<Family, f64> = HashMap::new();
        let mut artists: Vec<(&usize, &Standing)> = self.artists.iter().collect();
        artists.sort_by_key(|(place, _)| **place);
        for (artist, known) in artists {
            let mut mine: HashMap<Family, u32> = HashMap::new();
            for album in world.albums_of(*artist) {
                world.families(*album).into_iter().for_each(|family| *mine.entry(family).or_default() += 1);
            }
            let all: u32 = mine.values().sum();
            for (family, count) in mine {
                *sums.entry(family).or_default() += known.weight * f64::from(count) / f64::from(all);
            }
        }
        let mut ranked: Vec<(Family, f64)> = sums.into_iter().collect();
        ranked.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.cmp(&b.0)));
        ranked.into_iter().map(|(family, _)| family).collect()
    }

    /// Whether there is enough to go on.
    pub fn is_known(&self) -> bool {
        self.artists.len() >= FEWEST_ARTISTS
    }

    pub fn place(&self, world: &World, album: usize) -> Place {
        match self.owned.get(&album) {
            Some(songs) if !is_part(*songs, world.album(album)) => Place::Owned,
            _ if self.held.contains(&album) => Place::Held,
            Some(songs) => Place::Part(*songs),
            None if self.wanted.contains(&album) => Place::Wanted,
            None => Place::None,
        }
    }

    /// Whether they have it or some of it, in the library or elsewhere.
    pub fn has(&self, album: usize) -> bool {
        self.owned.contains_key(&album) || self.held.contains(&album)
    }

    /// Notes that an album went on the Wantlist or came off it, ahead of the
    /// library being held against the catalogue again.
    pub fn want(&mut self, album: usize, is_wanted: bool) {
        if is_wanted {
            self.wanted.insert(album);
            self.held.remove(&album);
        } else {
            self.wanted.remove(&album);
        }
    }

    /// Notes that they said they own an album elsewhere, which it is then no
    /// longer wanted for, or took that back.
    pub fn hold(&mut self, album: usize, is_held: bool) {
        if is_held {
            self.held.insert(album);
            self.wanted.remove(&album);
        } else {
            self.held.remove(&album);
        }
    }

    /// Whether a personal shelf may offer it: not theirs, not on the Wantlist
    /// and not said no to.
    pub fn may_be_offered(&self, album: usize) -> bool {
        !self.has(album) && !self.wanted.contains(&album) && !self.dismissed.contains(&album)
    }
}

/// How many songs of each album the library has: as many as the fullest edition
/// there, and those of both halves where a double album is filed as two.
fn songs_of_each(world: &World, shelf: &[Owned]) -> HashMap<usize, u32> {
    let mut by_name: HashMap<(usize, &str), u32> = HashMap::new();
    for album in shelf {
        let found = album.names.iter().find_map(|name| world.find(Some(name), &album.title, album.year)).or_else(|| world.find(None, &album.title, album.year));
        if let Some(place) = found {
            let songs = by_name.entry((place, &album.title.base)).or_default();
            *songs = (*songs).max(album.songs);
        }
    }
    let mut owned: HashMap<usize, u32> = HashMap::new();
    by_name.into_iter().for_each(|((place, _), songs)| *owned.entry(place).or_default() += songs);
    owned
}

/// Whether the library has so little of an album that it is a few songs of it
/// and not the album: under two thirds, since editions differ by a few.
fn is_part(songs: u32, album: &Album) -> bool {
    songs * 3 < album.songs * 2
}

/// What an artist means to someone: every play counts less than the one
/// before, one of late as four, and a shelf full of songs says something too.
fn weight(known: &Standing) -> f64 {
    (1.0 + f64::from(known.plays) + 3.0 * f64::from(known.recent)).ln() + 0.6 * (1.0 + f64::from(known.songs)).ln()
}

#[cfg(test)]
pub mod sample {
    use super::*;
    use crate::discover::world::sample::KEYS;

    pub fn heard(name: &str, songs: u32, plays: u32, recent: u32) -> Heard {
        Heard { names: vec![name.into()], songs, plays, recent }
    }

    pub fn owned(artist: &str, title: &str, songs: u32) -> Owned {
        Owned { names: vec![artist.into()], title: (KEYS.title)(title), year: 0, songs }
    }

    /// Someone who plays Rook the most, has two of Heron's albums and one of
    /// Oak's, and four of the ten songs of one by Wren.
    pub fn library() -> Library {
        Library {
            heard: vec![heard("rook", 10, 200, 40), heard("heron", 20, 60, 0), heard("oak", 10, 5, 0), heard("wren", 4, 1, 1), heard("nobody", 3, 9, 9)],
            owned: vec![owned("rook", "First Rook", 10), owned("heron", "First Heron", 10), owned("heron", "Second Heron", 12), owned("oak", "First Oak", 9), owned("wren", "First Wren", 4)],
            ..Library::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::discover::world::sample::{world, KEYS};

    #[test]
    fn p1_a_library_is_held_against_the_catalogue() {
        let world = world();
        let mut library = sample::library();
        library.wanted.insert("Q41".into());
        library.dismissed.insert("Q42".into());
        let person = Person::new(&world, &library);
        let place = |id: &str| person.place(&world, world.place(id).unwrap());
        assert_eq!((place("Q11"), place("Q22"), place("Q31"), place("Q41"), place("Q42")), (Place::Owned, Place::Owned, Place::Part(4), Place::Wanted, Place::None));
        assert_eq!(person.artists.len(), 4);
        assert!(person.is_known());
        assert!(!person.may_be_offered(world.place("Q42").unwrap()));
        assert!(person.may_be_offered(world.place("Q12").unwrap()));
        assert_eq!(person.families, [Family::Rock, Family::Jazz]);
    }

    #[test]
    fn p5_an_album_owned_elsewhere_is_theirs_and_never_offered() {
        let world = world();
        let mut library = sample::library();
        library.held.extend(["Q11", "Q12", "Q31"].map(String::from));
        let mut person = Person::new(&world, &library);
        let at = |id: &str| world.place(id).unwrap();
        assert_eq!(["Q11", "Q12", "Q31"].map(|id| person.place(&world, at(id))), [Place::Owned, Place::Held, Place::Held], "the library comes first, and their word before a few songs");
        assert!(person.has(at("Q12")) && !person.may_be_offered(at("Q12")));

        person.hold(at("Q12"), false);
        assert!(person.may_be_offered(at("Q12")));
        person.want(at("Q12"), true);
        person.hold(at("Q12"), true);
        assert_eq!(person.place(&world, at("Q12")), Place::Held);
        person.hold(at("Q12"), false);
        assert_eq!(person.place(&world, at("Q12")), Place::None, "what is owned is no longer wanted");
        person.hold(at("Q12"), true);
        person.want(at("Q12"), true);
        assert_eq!(person.place(&world, at("Q12")), Place::Wanted);
    }

    #[test]
    fn p2_plays_weigh_by_how_many_and_how_late() {
        let world = world();
        let person = Person::new(&world, &sample::library());
        let weight = |artist: usize| person.artists[&artist].weight;
        assert!((weight(0) - ((321.0f64).ln() + 0.6 * (11.0f64).ln())).abs() < 1e-12);
        assert!(weight(0) > weight(1) && weight(1) > weight(4) && weight(4) > weight(2));
    }

    #[test]
    fn p4_editions_are_one_album_and_halves_add_up() {
        let mut catalog = world().catalog;
        catalog.albums.push(Album { id: "double".into(), title: "Feathers/The Long Flight".into(), artists: vec![0], songs: 20, popularity: 40, ..Album::default() });
        let world = World::new(catalog, KEYS);
        let place = |owned: Vec<Owned>, id: &str| Person::new(&world, &Library { owned, ..Library::default() }).place(&world, world.place(id).unwrap());
        assert_eq!(place(vec![sample::owned("rook", "First Rook", 4), sample::owned("rook", "The First Rook", 5)], "Q11"), Place::Part(5));
        assert_eq!(place(vec![sample::owned("rook", "Feathers", 9)], "double"), Place::Part(9));
        assert_eq!(place(vec![sample::owned("rook", "Feathers", 9), sample::owned("rook", "The Long Flight", 11)], "double"), Place::Owned);
    }

    #[test]
    fn p3_nobody_is_known_by_two_artists() {
        let world = world();
        let library = Library { heard: vec![sample::heard("rook", 1, 1, 0), sample::heard("heron", 1, 1, 0)], ..Library::default() };
        assert!(!Person::new(&world, &library).is_known());
    }
}
