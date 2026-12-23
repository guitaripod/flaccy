//! What each country buys and plays, read every day and held against the
//! catalogue, so an album in a chart is the same album as everywhere else.

use std::collections::HashMap;

use flaccy_library::discover::{names, KEYS};
use flaccy_shared::discover::album::{Album, Genre};
use flaccy_shared::discover::catalog::{Catalog, Placed};
use flaccy_shared::discover::world::World;
use rusqlite::params;

use crate::apple::{self, Collection, COUNTRIES};
use crate::gather::say;
use crate::genres;
use crate::http::Http;
use crate::state::{Result, State};

/// The rankings by the names they have in the text the apps read.
pub const LISTS: [&str; 2] = ["bestsellers", "mostplayed"];
/// How well known an album only a chart names counts as.
const ONLY_HERE: u32 = 30;
/// How many days of charts are kept.
const KEPT: i64 = 14;

/// Reads today's charts of every country. A country without one keeps what it
/// had, and too many of those are a failure.
pub fn read(state: &mut State, http: &mut Http, day: i64) -> Result<()> {
    let mut missing = Vec::new();
    for country in COUNTRIES {
        for (list, found) in LISTS.into_iter().zip([apple::best_sellers(http, country), apple::most_played(http, country)]) {
            match found {
                Ok(albums) if !albums.is_empty() => {
                    let text = serde_json::to_string(&albums).map_err(|e| e.to_string())?;
                    state.db.execute("INSERT OR REPLACE INTO chart VALUES (?1, ?2, ?3, ?4)", params![country, list, day, text]).map_err(|e| e.to_string())?;
                }
                Ok(_) => missing.push(format!("{country} {list}")),
                Err(trouble) => missing.push(format!("{country} {list} ({trouble})")),
            }
        }
    }
    state.db.execute("DELETE FROM chart WHERE day < ?1", [day - KEPT]).map_err(|e| e.to_string())?;
    say(&format!("charts of {} countries, without {}", COUNTRIES.len(), if missing.is_empty() { "a gap".into() } else { missing.join(", ") }));
    if missing.len() > COUNTRIES.len() / 2 { Err(format!("{} charts are missing", missing.len())) } else { Ok(()) }
}

/// The latest chart of a country and the places its albums had the day before
/// that is stored.
fn stored(state: &State, country: &str, list: &str) -> Result<(Vec<Collection>, HashMap<u64, u32>)> {
    let mut read = state.db.prepare("SELECT albums FROM chart WHERE country = ?1 AND list = ?2 ORDER BY day DESC LIMIT 2").map_err(|e| e.to_string())?;
    let rows = read.query_map([country, list], |row| row.get::<_, String>(0)).map_err(|e| e.to_string())?;
    let mut days = Vec::new();
    for row in rows {
        days.push(serde_json::from_str::<Vec<Collection>>(&row.map_err(|e| e.to_string())?).map_err(|e| e.to_string())?);
    }
    let mut days = days.into_iter();
    let latest = days.next().unwrap_or_default();
    let before = days.next().unwrap_or_default().iter().enumerate().map(|(place, album)| (album.id, place as u32 + 1)).collect();
    Ok((latest, before))
}

/// Every cover the charts show.
pub fn covers(state: &State) -> Result<Vec<String>> {
    let mut found = Vec::new();
    for country in COUNTRIES {
        for list in LISTS {
            found.extend(stored(state, country, list)?.0.into_iter().map(|album| album.art));
        }
    }
    found.sort_unstable();
    found.dedup();
    Ok(found)
}

/// The charts of each country as the apps read them, over `world`, which is
/// the catalogue with the day's news.
pub fn built(state: &State, world: &World, colours: &HashMap<String, u32>) -> Result<Vec<(&'static str, Catalog)>> {
    let by_apple: HashMap<u64, usize> = world.catalog.albums.iter().enumerate().filter(|(_, album)| album.apple > 0).map(|(place, album)| (album.apple, place)).rev().collect();
    let mut found = Vec::new();
    for country in COUNTRIES {
        let mut catalog = world.catalog.clone();
        catalog.lists.clear();
        let mut places: HashMap<u64, usize> = HashMap::new();
        for list in LISTS {
            let (albums, before) = stored(state, country, list)?;
            let mut ranked: Vec<Placed> = Vec::new();
            for album in &albums {
                let place = match places.get(&album.id).or(by_apple.get(&album.id)).copied().or_else(|| known(world, album)) {
                    Some(place) => place,
                    None => {
                        let row = row(world, &mut catalog.genres, album, colours);
                        catalog.albums.push(row);
                        catalog.albums.len() - 1
                    }
                };
                places.insert(album.id, place);
                if ranked.iter().all(|placed| placed.album != place) {
                    ranked.push(Placed { album: place, was: before.get(&album.id).copied().unwrap_or(0) });
                }
            }
            if !ranked.is_empty() {
                catalog.lists.insert(list.into(), ranked);
            }
        }
        if !catalog.lists.is_empty() {
            let used: Vec<usize> = catalog.lists.values().flatten().map(|placed| placed.album).collect();
            found.push((*country, cut(&catalog, &used)));
        }
    }
    Ok(found)
}

/// The album of the catalogue a chart means.
fn known(world: &World, album: &Collection) -> Option<usize> {
    let title = (KEYS.title)(&album.title);
    let year = album.released.get(..4).and_then(|year| year.parse().ok()).unwrap_or(0);
    names(&album.artist).iter().find_map(|name| world.find(Some(name), &title, year)).filter(|place| year == 0 || world.album(*place).year() == 0 || (world.album(*place).year() - year).abs() <= 1 || world.album(*place).year() < year)
}

/// The line of an album only a chart names.
fn row(world: &World, genres: &mut Vec<Genre>, album: &Collection, colours: &HashMap<String, u32>) -> Album {
    let genre = genres::named(&album.genre).map(|name| {
        genres.iter().position(|genre| genre.name == name).unwrap_or_else(|| {
            genres.push(Genre { family: genres::family(&name), name });
            genres.len() - 1
        })
    });
    Album {
        id: format!("a{}", album.id),
        title: album.title.clone(),
        credit: album.artist.clone(),
        artists: names(&album.artist).iter().find_map(|name| world.artist(name)).into_iter().collect(),
        date: album.released.clone(),
        kind: flaccy_shared::discover::apple::kind(&album.title),
        genres: genre.into_iter().collect(),
        popularity: ONLY_HERE,
        songs: album.songs,
        apple: album.id,
        art: album.art.clone(),
        colour: colours.get(&album.art).copied().unwrap_or(0),
        ..Album::default()
    }
}

/// The part of `catalog` that holds the albums at `places` with everything
/// they and the rankings point at, and nothing else.
pub fn cut(catalog: &Catalog, places: &[usize]) -> Catalog {
    let mut part = Catalog { date: catalog.date.clone(), ..Catalog::default() };
    let mut genres: HashMap<usize, usize> = HashMap::new();
    let mut artists: HashMap<usize, usize> = HashMap::new();
    let mut albums: HashMap<usize, usize> = HashMap::new();
    for place in places {
        if albums.contains_key(place) {
            continue;
        }
        let mut album = catalog.albums[*place].clone();
        for genre in &mut album.genres {
            *genre = *genres.entry(*genre).or_insert_with(|| {
                part.genres.push(catalog.genres[*genre].clone());
                part.genres.len() - 1
            });
        }
        for artist in &mut album.artists {
            *artist = *artists.entry(*artist).or_insert_with(|| {
                let whole = &catalog.artists[*artist];
                part.artists.push(flaccy_shared::discover::album::Artist { near: Vec::new(), ..whole.clone() });
                part.artists.len() - 1
            });
        }
        albums.insert(*place, part.albums.len());
        part.albums.push(album);
    }
    for (key, list) in &catalog.lists {
        part.lists.insert(key.clone(), list.iter().filter_map(|placed| Some(Placed { album: *albums.get(&placed.album)?, was: placed.was })).collect());
    }
    part
}

#[cfg(test)]
mod tests {
    use super::*;
    use flaccy_shared::discover::album::Artist;

    fn catalog() -> Catalog {
        let artist = |name: &str| Artist { id: name.into(), name: name.into(), near: vec![(0, 9)], ..Artist::default() };
        let album = |id: &str, title: &str, artist, genre, apple| Album { id: id.into(), title: title.into(), credit: "x".into(), artists: vec![artist], genres: vec![genre], apple, date: "2024-05-17".into(), ..Album::default() };
        Catalog {
            date: "2026-12-23".into(),
            genres: vec![Genre { name: "Rock".into(), family: None }, Genre { name: "Pop".into(), family: None }],
            artists: vec![artist("Rook"), artist("Wren")],
            albums: vec![album("Q1", "One", 0, 0, 11), album("Q2", "Two", 1, 1, 0), album("Q3", "Three", 1, 1, 0)],
            ..Catalog::default()
        }
    }

    #[test]
    fn a_part_of_the_catalogue_stands_on_its_own() {
        let mut whole = catalog();
        whole.lists.insert("trending".into(), vec![Placed { album: 1, was: 4 }, Placed { album: 0, was: 0 }]);
        let part = cut(&whole, &[1, 1, 0]);
        assert_eq!(part.albums.iter().map(|album| album.id.as_str()).collect::<Vec<_>>(), ["Q2", "Q1"]);
        assert_eq!((part.artists[0].name.as_str(), part.artists[0].near.len(), part.genres[0].name.as_str()), ("Wren", 0, "Pop"));
        assert_eq!((part.albums[0].artists.as_slice(), part.albums[0].genres.as_slice()), (&[0][..], &[0][..]));
        assert_eq!(part.lists["trending"], [Placed { album: 0, was: 4 }, Placed { album: 1, was: 0 }]);
        assert_eq!(Catalog::decoded(&part.encoded()), Some(part));
    }

    #[test]
    fn an_edition_in_a_chart_is_the_album_it_is_an_edition_of() {
        let world = World::new(catalog(), KEYS);
        let sold = |title: &str, artist: &str, released: &str| Collection { title: title.into(), artist: artist.into(), released: released.into(), ..Collection::default() };
        assert_eq!(known(&world, &sold("Two (Deluxe Edition)", "Wren", "2024-05-17")), Some(1));
        assert_eq!(known(&world, &sold("Two", "Wren & Friend", "2025-01-01")), Some(1));
        assert_eq!(known(&world, &sold("Two", "Wren", "1990-01-01")), None);
        assert_eq!(known(&world, &sold("Four", "Wren", "2024-05-17")), None);
    }
}
