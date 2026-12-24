//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverCatalog.swift`.
//!
//! The catalogue: every album Discover knows, who made it and who is heard with
//! whom. It is one text the same for everybody, read whole on the device, so
//! picking what suits a person asks no server anything.
//!
//! The first line names the format and the day; every other line is one thing,
//! its fields divided by tabs, and its first field says what it is. Lists come
//! before what points into them, and a place in a list is how it is pointed at:
//!
//! ```text
//! flaccy-discover  1  2026-12-23
//! g  rock  Alternative rock
//! a  a74b1b7f-71a5-4011-9441-d0b5e4122711  Radiohead  4:99 12:61
//! r  Q46529  In Rainbows    0  2007-10-10  a  0 3  88  42  97  10  1109714933  Music126/dd…/634904032463.png  d3581f
//! p  mercury    Mercury Prize  17 204
//! l  trending  17:3 204:0
//! ```
//!
//! An album's credit is left empty when it is its artists' names joined with
//! an ampersand. An artist and an album called something else as well, by an
//! older name or in the letters of their own language, end their line with
//! those names, one sign between them that no name has.
//!
//! The day's feed and a country's charts are the same text with a few hundred
//! albums and the lists (`l`) that rank them, each album with the place it had
//! before. `merged` lays them over the catalogue.

use std::collections::{BTreeMap, HashMap};

use super::album::{Album, Artist, Family, Genre, Kind, Prize};

const FORMAT: &str = "flaccy-discover";
const VERSION: &str = "1";
/// What stands between the other names of one album or artist.
const BETWEEN_NAMES: &str = "\u{1f}";

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Catalog {
    /// The day it was made.
    pub date: String,
    pub genres: Vec<Genre>,
    pub artists: Vec<Artist>,
    /// The best known first.
    pub albums: Vec<Album>,
    pub prizes: Vec<Prize>,
    /// Rankings by what they are of: "trending", "bestsellers", "mostplayed".
    pub lists: BTreeMap<String, Vec<Placed>>,
}

/// An album's place in a ranking is where it stands in the list.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Placed {
    pub album: usize,
    /// The place it had the time before, the first being 1; 0 when it had none.
    pub was: u32,
}

impl Catalog {
    /// Reads the text, `None` when it is not a catalogue this version knows. A
    /// line of a sort it does not know is passed over, and so is a place that
    /// points at nothing.
    pub fn decoded(text: &str) -> Option<Self> {
        let mut lines = text.lines();
        let mut first = lines.next()?.split('\t');
        if first.next() != Some(FORMAT) || first.next() != Some(VERSION) {
            return None;
        }
        let mut catalog = Self { date: first.next()?.into(), ..Self::default() };
        for line in lines {
            let fields: Vec<&str> = line.split('\t').collect();
            match fields[0] {
                "g" => catalog.genres.push(Genre { family: Family::from_key(fields.get(1)?), name: (*fields.get(2)?).into() }),
                "a" => catalog.artists.push(Artist {
                    id: (*fields.get(1)?).into(),
                    name: (*fields.get(2)?).into(),
                    near: near(fields.get(3)?),
                    also: other_names(fields.get(4)),
                }),
                "r" => {
                    let album = catalog.album(&fields)?;
                    catalog.albums.push(album);
                }
                "p" => catalog.prizes.push(Prize {
                    key: (*fields.get(1)?).into(),
                    family: Family::from_key(fields.get(2)?),
                    title: (*fields.get(3)?).into(),
                    albums: places(fields.get(4)?, catalog.albums.len()),
                }),
                "l" => {
                    let known = catalog.albums.len();
                    let list = near(fields.get(2)?).into_iter().filter(|(album, _)| *album < known).map(|(album, was)| Placed { album, was }).collect();
                    catalog.lists.insert((*fields.get(1)?).into(), list);
                }
                _ => {}
            }
        }
        let known = catalog.artists.len();
        catalog.artists.iter_mut().for_each(|artist| artist.near.retain(|(place, _)| *place < known));
        Some(catalog)
    }

    fn album(&self, fields: &[&str]) -> Option<Album> {
        let artists = places(fields.get(4)?, self.artists.len());
        let credit = match *fields.get(3)? {
            "" => self.joined(&artists),
            credit => credit.into(),
        };
        let number = |at: usize| fields.get(at).and_then(|field| field.parse().ok()).unwrap_or(0);
        Some(Album {
            id: (*fields.get(1)?).into(),
            title: (*fields.get(2)?).into(),
            credit,
            artists,
            date: (*fields.get(5)?).into(),
            kind: Kind::from_letter(fields.get(6)?).unwrap_or_default(),
            genres: places(fields.get(7)?, self.genres.len()),
            score: number(8),
            reviews: number(9),
            popularity: number(10),
            songs: number(11),
            apple: fields.get(12)?.parse().unwrap_or(0),
            art: (*fields.get(13)?).into(),
            colour: u32::from_str_radix(fields.get(14)?, 16).unwrap_or(0),
            also: other_names(fields.get(15)),
        })
    }

    fn joined(&self, artists: &[usize]) -> String {
        artists.iter().map(|place| self.artists[*place].name.as_str()).collect::<Vec<_>>().join(" & ")
    }

    /// Writes the text `decoded` reads.
    pub fn encoded(&self) -> String {
        let clean = |text: &str| text.replace(['\t', '\n', '\r'], " ");
        let list = |places: &[usize]| places.iter().map(usize::to_string).collect::<Vec<_>>().join(" ");
        let family = |family: Option<Family>| family.map_or("", Family::key);
        let also = |names: &[String]| if names.is_empty() { String::new() } else { format!("\t{}", names.iter().map(|name| clean(name)).collect::<Vec<_>>().join(BETWEEN_NAMES)) };
        let mut out = format!("{FORMAT}\t{VERSION}\t{}\n", self.date);
        for genre in &self.genres {
            out += &format!("g\t{}\t{}\n", family(genre.family), clean(&genre.name));
        }
        for artist in &self.artists {
            let near: Vec<String> = artist.near.iter().map(|(place, how)| format!("{place}:{how}")).collect();
            out += &format!("a\t{}\t{}\t{}{}\n", artist.id, clean(&artist.name), near.join(" "), also(&artist.also));
        }
        for album in &self.albums {
            let credit = if album.credit == self.joined(&album.artists) { "" } else { &album.credit };
            out += &format!(
                "r\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{:06x}{}\n",
                album.id,
                clean(&album.title),
                clean(credit),
                list(&album.artists),
                album.date,
                album.kind.letter(),
                list(&album.genres),
                album.score,
                album.reviews,
                album.popularity,
                album.songs,
                album.apple,
                album.art,
                album.colour,
                also(&album.also),
            );
        }
        for prize in &self.prizes {
            out += &format!("p\t{}\t{}\t{}\t{}\n", prize.key, family(prize.family), clean(&prize.title), list(&prize.albums));
        }
        for (key, places) in &self.lists {
            let places: Vec<String> = places.iter().map(|placed| format!("{}:{}", placed.album, placed.was)).collect();
            out += &format!("l\t{key}\t{}\n", places.join(" "));
        }
        out
    }

    /// Lays a newer, smaller one over this: its albums take the place of the
    /// same ones here or join them, and so do its lists. Who is heard with whom
    /// stays as it is here.
    pub fn merge(&mut self, newer: Catalog) {
        let mut known: HashMap<String, usize> = self.genres.iter().enumerate().map(|(place, genre)| (genre.name.clone(), place)).collect();
        let genres: Vec<usize> = newer.genres.into_iter().map(|genre| *known.entry(genre.name.clone()).or_insert_with(|| push(&mut self.genres, genre))).collect();
        let mut known: HashMap<String, usize> = self.artists.iter().enumerate().map(|(place, artist)| (artist.id.clone(), place)).collect();
        let artists: Vec<usize> = newer
            .artists
            .into_iter()
            .map(|artist| *known.entry(artist.id.clone()).or_insert_with(|| push(&mut self.artists, Artist { near: Vec::new(), ..artist })))
            .collect();
        let mut known: HashMap<String, usize> = self.albums.iter().enumerate().map(|(place, album)| (album.id.clone(), place)).collect();
        let mut albums = Vec::with_capacity(newer.albums.len());
        for mut album in newer.albums {
            album.genres.iter_mut().for_each(|genre| *genre = genres[*genre]);
            album.artists.iter_mut().for_each(|artist| *artist = artists[*artist]);
            let place = match known.get(&album.id) {
                Some(place) => {
                    self.albums[*place] = album;
                    *place
                }
                None => {
                    known.insert(album.id.clone(), self.albums.len());
                    push(&mut self.albums, album)
                }
            };
            albums.push(place);
        }
        for (key, list) in newer.lists {
            self.lists.insert(key, list.into_iter().map(|placed| Placed { album: albums[placed.album], ..placed }).collect());
        }
    }

    /// Where each album stands, by its id.
    pub fn places(&self) -> HashMap<&str, usize> {
        self.albums.iter().enumerate().map(|(place, album)| (album.id.as_str(), place)).collect()
    }

    /// The families an album belongs to, each once, in its genres' order.
    pub fn families(&self, album: &Album) -> Vec<Family> {
        let mut found = Vec::new();
        for family in album.genres.iter().filter_map(|genre| self.genres.get(*genre)?.family) {
            if !found.contains(&family) {
                found.push(family);
            }
        }
        found
    }
}

fn push<T>(list: &mut Vec<T>, one: T) -> usize {
    list.push(one);
    list.len() - 1
}

fn places(text: &str, known: usize) -> Vec<usize> {
    text.split(' ').filter_map(|place| place.parse().ok()).filter(|place| *place < known).collect()
}

fn other_names(field: Option<&&str>) -> Vec<String> {
    field.map_or(vec![], |names| names.split(BETWEEN_NAMES).filter(|name| !name.is_empty()).map(String::from).collect())
}

fn near(text: &str) -> Vec<(usize, u32)> {
    text.split(' ')
        .filter_map(|pair| {
            let (place, how) = pair.split_once(':')?;
            Some((place.parse().ok()?, how.parse().ok()?))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEXT: &str = "flaccy-discover\t1\t2026-12-23\n\
        g\talternative\tAlternative rock\n\
        g\t\tComedy\n\
        a\ta74b1b7f\tRadiohead\t1:99 7:50\n\
        a\tb11b1b7f\tThom Yorke\t0:88\tトム・ヨーク\u{1f}Tchocky\n\
        x\tsomething newer\n\
        r\tQ46529\tIn Rainbows\t\t0\t2007-10-10\ta\t0\t88\t42\t97\t10\t1109714933\tMusic126/dd50c790/634904032463.png\td3581f\tイン・レインボウズ\n\
        r\tQ2\tTogether\tThom Yorke with Radiohead\t1 0 9\t\te\t\t0\t0\t3\t0\t0\t\t000000\n\
        p\tmercury\t\tMercury Prize\t1 0 5\n\
        l\ttrending\t1:0 9:1 0:2\n";

    #[test]
    fn c1_a_catalogue_reads_back() {
        let catalog = Catalog::decoded(TEXT).unwrap();
        assert_eq!((catalog.date.as_str(), catalog.genres.len(), catalog.artists.len(), catalog.albums.len()), ("2026-12-23", 2, 2, 2));
        assert_eq!(catalog.artists[0].near, [(1, 99)]);
        assert_eq!((catalog.artists[0].also.len(), catalog.artists[1].also.as_slice()), (0, &["トム・ヨーク".to_string(), "Tchocky".to_string()][..]));
        assert_eq!((catalog.albums[0].names().collect::<Vec<_>>(), catalog.albums[1].also.len()), (vec!["In Rainbows", "イン・レインボウズ"], 0));
        let album = &catalog.albums[0];
        assert_eq!((album.credit.as_str(), album.score, album.reviews, album.popularity, album.songs), ("Radiohead", 88, 42, 97, 10));
        assert_eq!((album.apple, album.colour, album.kind), (1109714933, 0xd3581f, Kind::Album));
        assert_eq!(catalog.families(album), [Family::Alternative]);
        let second = &catalog.albums[1];
        assert_eq!((second.credit.as_str(), second.artists.as_slice(), second.kind), ("Thom Yorke with Radiohead", &[1, 0][..], Kind::Ep));
        assert_eq!(catalog.prizes[0].albums, [1, 0]);
        assert_eq!(catalog.lists["trending"], [Placed { album: 1, was: 0 }, Placed { album: 0, was: 2 }]);
        assert_eq!(catalog.places()["Q2"], 1);
        assert_eq!(Catalog::decoded(&catalog.encoded()), Some(catalog));
    }

    #[test]
    fn c3_a_days_feed_is_laid_over_the_catalogue() {
        let mut catalog = Catalog::decoded(TEXT).unwrap();
        let feed = "flaccy-discover\t1\t2026-12-24\n\
            g\tpop\tPop\n\
            g\talternative\tAlternative rock\n\
            a\tnew\tNew Name\t\n\
            a\ta74b1b7f\tRadiohead\t\n\
            r\tQ3\tFirst\t\t0 1\t2026-12-18\ta\t0 1\t81\t9\t70\t11\t5\t\t102030\n\
            r\tQ46529\tIn Rainbows\t\t1\t2007-10-10\ta\t1\t89\t43\t98\t10\t1109714933\t\td3581f\n\
            l\ttrending\t1:4 0:0\n";
        catalog.merge(Catalog::decoded(feed).unwrap());
        assert_eq!((catalog.date.as_str(), catalog.genres.len(), catalog.artists.len(), catalog.albums.len()), ("2026-12-23", 3, 3, 3));
        assert_eq!((catalog.albums[0].score, catalog.albums[0].artists.as_slice(), catalog.albums[0].genres.as_slice()), (89, &[0][..], &[0][..]));
        assert_eq!((catalog.albums[2].credit.as_str(), catalog.albums[2].artists.as_slice(), catalog.albums[2].genres.as_slice()), ("New Name & Radiohead", &[2, 0][..], &[2, 0][..]));
        assert_eq!(catalog.artists[0].near, [(1, 99)]);
        assert_eq!(catalog.lists["trending"], [Placed { album: 0, was: 4 }, Placed { album: 2, was: 0 }]);
    }

    #[test]
    fn c2_what_is_not_a_catalogue_is_none() {
        assert_eq!(Catalog::decoded(""), None);
        assert_eq!(Catalog::decoded("flaccy-discover\t2\t2026-12-23\n"), None);
        assert_eq!(Catalog::decoded("{\"error\":\"not_found\"}"), None);
        assert_eq!(Catalog::decoded("flaccy-discover\t1\t2026-12-23\nr\tQ1\tCut off"), None);
    }
}
