//! The made-up catalogue the cases are drawn from, and a made-up person with a
//! library and plays in it. The same every time.

use std::collections::BTreeMap;

use flaccy_shared::discover::album::{Album, Artist, Family, Genre, Kind, Prize};
use flaccy_shared::discover::catalog::{Catalog, Placed};
use flaccy_shared::discover::world::World;

use super::super::Plays;

const FIRST: [&str; 16] = [
    "Glass", "Paper", "Northern", "Silver", "Hollow", "Electric", "Velvet", "Distant", "Winter", "Copper", "Quiet", "Burning", "Marble", "Salt", "Violet", "Broken",
];
const SECOND: [&str; 16] = [
    "Harbour", "Lanterns", "Meridian", "Orchard", "Signals", "Cathedral", "Rivers", "Engines", "Atlas", "Gardens", "Static", "Mirrors", "Tides", "Sparrows", "Monument", "Weather",
];

/// Numbers that look drawn and are the same every time.
pub struct Draw(pub u64);

impl Draw {
    fn below(&mut self, most: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) as usize % most
    }

    fn name(&mut self) -> String {
        format!("{} {}", FIRST[self.below(16)], SECOND[self.below(16)])
    }
}

fn genres() -> Vec<Genre> {
    [
        ("Alternative rock", Some(Family::Alternative)),
        ("Synth-pop", Some(Family::Electronic)),
        ("Hard bop", Some(Family::Jazz)),
        ("Doom metal", Some(Family::Metal)),
        ("Comedy", None),
        ("Dream pop", Some(Family::Pop)),
    ]
    .map(|(name, family)| Genre { name: name.into(), family })
    .to_vec()
}

/// Sixty artists, two of a name and some with a second one, each heard with a
/// dozen others.
fn artists(draw: &mut Draw) -> Vec<Artist> {
    let mut artists: Vec<Artist> = (0..60).map(|n| Artist { id: format!("artist-{n:02}"), name: draw.name(), ..Artist::default() }).collect();
    for (place, artist) in artists.iter_mut().enumerate() {
        let mut near: Vec<(usize, u32)> = Vec::new();
        while near.len() < 12 {
            let other = draw.below(60);
            if other != place && !near.iter().any(|(known, _)| *known == other) {
                near.push((other, 99 - near.len() as u32 * 7));
            }
        }
        artist.near = near;
    }
    artists[7].name = "Simon & Garfield".into();
    artists[8].name = "Simon".into();
    artists[9].also = vec!["\u{30c8}\u{30e0}".into(), "The Tomcats".into()];
    artists[10].name = artists[11].name.clone();
    artists[12].name = "!!!".into();
    artists[13].name = "Bj\u{f6}rn's".into();
    artists
}

fn date(draw: &mut Draw) -> String {
    let (month, day) = (1 + draw.below(12), 1 + draw.below(28));
    match draw.below(20) {
        0 => String::new(),
        1 => format!("{}", 1955 + draw.below(70)),
        2 => format!("2027-{month:02}"),
        3 | 4 => format!("2027-{month:02}-{day:02}"),
        5..=8 => format!("2026-{month:02}-{day:02}"),
        9 => format!("{}-12-2{}", 1956 + 5 * draw.below(14), draw.below(9)),
        _ => format!("{}-{month:02}-{day:02}", 1955 + draw.below(70)),
    }
}

/// Four hundred albums, the best known first, of every sort there is.
fn albums(draw: &mut Draw, artists: &[Artist], first: usize, count: usize) -> Vec<Album> {
    let mut found = Vec::new();
    for place in 0..count {
        let lead = draw.below(artists.len());
        let mut by = vec![lead];
        if draw.below(12) == 0 && lead != 0 {
            by.push(0);
        }
        let kind = if draw.below(4) == 0 { Kind::ALL[draw.below(7)] } else { Kind::Album };
        if kind == Kind::Compilation && draw.below(2) == 0 {
            by.clear();
        }
        let joined = by.iter().map(|artist| artists[*artist].name.as_str()).collect::<Vec<_>>().join(" & ");
        let reviews = draw.below(24) as u32;
        let genre = draw.below(6);
        let mut genres = vec![genre];
        if draw.below(3) == 0 {
            genres.push((genre + 1) % 6);
        }
        found.push(Album {
            id: format!("Q{}", first + place),
            title: if draw.below(15) == 0 { format!("{} (Live)", draw.name()) } else { draw.name() },
            also: if draw.below(30) == 0 { vec!["\u{590f}\u{306e}\u{65e5}".into(), format!("The {} Album", FIRST[place % 16])] } else { Vec::new() },
            credit: if by.is_empty() { "Various artists".into() } else if draw.below(20) == 0 { format!("{joined} and Friends") } else { joined },
            artists: by,
            date: date(draw),
            kind,
            genres,
            score: if reviews < 4 { 0 } else { 55 + draw.below(43) as u32 },
            reviews: if reviews < 4 { 0 } else { reviews },
            popularity: (100 - place * 100 / count) as u32,
            songs: draw.below(18) as u32,
            apple: draw.below(2_000_000_000) as u64,
            art: if draw.below(10) == 0 { String::new() } else { format!("Music126/dd50c790-99ac-d3d0-5ab8-{:012x}/{place}.png", draw.below(1 << 30)) },
            colour: draw.below(0x100_0000) as u32,
        });
    }
    found
}

pub fn catalogue(draw: &mut Draw) -> Catalog {
    let artists = artists(draw);
    let albums = albums(draw, &artists, 100, 400);
    let mut prizes: Vec<Prize> = [("mercury", "Mercury Prize", None), ("grammy-jazz", "Grammy, Best Jazz Album", Some(Family::Jazz)), ("tiny", "A Small Prize", None)]
        .map(|(key, title, family)| Prize { key: key.into(), title: title.into(), family, albums: (0..14).map(|_| draw.below(400)).collect() })
        .to_vec();
    prizes[2].albums.truncate(3);
    Catalog { date: "2026-12-20".into(), genres: genres(), artists, albums, prizes, lists: BTreeMap::new() }
}

/// The day's feed: some albums of the catalogue with newer facts, some it has
/// not got, two artists of its own and the lists that rank them.
pub fn feed(draw: &mut Draw, whole: &Catalog) -> Catalog {
    let mut genres = vec![whole.genres[2].clone(), whole.genres[0].clone()];
    genres.push(Genre { name: "Hyperpop".into(), family: Some(Family::Electronic) });
    let mut artists: Vec<Artist> = [5, 21, 33].into_iter().map(|place| Artist { near: Vec::new(), ..whole.artists[place].clone() }).collect();
    artists.push(Artist { id: "artist-90".into(), name: "Newest Signal".into(), ..Artist::default() });
    let mut fresh = albums(draw, &artists, 900, 24);
    fresh.iter_mut().for_each(|album| album.genres.retain(|genre| *genre < 3));
    for (n, album) in fresh.iter_mut().enumerate().take(8) {
        album.id = whole.albums[n * 9].id.clone();
    }
    let ranked = |step: usize| (0..12).map(|n| Placed { album: (n * step + 1) % 24, was: [0, 4, 3, 9, 1, 6][n % 6] }).collect::<Vec<_>>();
    let lists = [("trending", ranked(5)), ("bestsellers", ranked(7)), ("mostplayed", ranked(11))];
    Catalog { date: "2026-12-23".into(), genres, artists, albums: fresh, prizes: Vec::new(), lists: lists.map(|(key, list)| (key.to_string(), list)).into_iter().collect() }
}

/// The library as both sides read it: title, artist, the year its files give
/// and how many songs.
pub fn library(world: &World) -> Vec<(String, String, Option<String>, u32)> {
    let mut library: Vec<(String, String, Option<String>, u32)> = (0..world.catalog.albums.len())
        .step_by(11)
        .map(|place| {
            let album = world.album(place);
            (album.title.to_uppercase(), album.credit.clone(), (!album.date.is_empty() && place % 2 == 0).then(|| album.date.clone()), 1 + album.songs * (place as u32 % 3) / 2)
        })
        .collect();
    library.push((format!("{} (Deluxe Edition)", world.album(3).title), format!("{} feat. Nobody", world.album(3).credit), None, 12));
    library.push(("Nowhere To Be Found".into(), "Unheard Of".into(), Some("1999".into()), 9));
    library
}

pub fn plays(world: &World) -> Vec<Plays> {
    let mut plays: Vec<Plays> = (0..60).step_by(4).map(|n| Plays { credit: world.catalog.artists[n].name.clone(), all: (n * n % 97) as u32 * 6, recent: (n % 5) as u32 }).collect();
    plays.push(Plays { credit: "\u{30c8}\u{30e0}".into(), all: 120, recent: 9 });
    plays.push(Plays { credit: "Simon & Garfield feat. Someone".into(), all: 44, recent: 0 });
    plays
}
