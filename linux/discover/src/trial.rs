//! Shows what somebody with a certain library would see, so the rules of taste
//! can be judged on real music and not on samples. It opens Flaccy's own
//! database read-only, on the machine it is on, and writes nothing down.

use std::collections::HashSet;
use std::path::Path;

use flaccy_library::discover::{known, Plays, KEYS};
use flaccy_library::library::Album as Shelved;
use flaccy_shared::discover::album::Family;
use flaccy_shared::discover::catalog::Catalog;
use flaccy_shared::discover::person::{Heard, Library, Owned, Person};
use flaccy_shared::discover::shelves::{Card, Leads, Move, Page, ShelfKind};
use flaccy_shared::discover::taste::{self, Day};
use flaccy_shared::discover::world::World;
use rusqlite::{Connection, OpenFlags};

use crate::out;
use crate::state::Result;

/// How many of what is not found are named.
const UNKNOWN: usize = 60;

/// A library as the trial reads it: its albums, how many songs of each it has,
/// and its plays.
struct Shelf {
    albums: Vec<Shelved>,
    songs: Vec<u32>,
    plays: Vec<Plays>,
}

fn shelf(database: &Path) -> Result<Shelf> {
    let db = Connection::open_with_flags(database, OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(|e| e.to_string())?;
    let mut read = db.prepare("SELECT COALESCE(albumArtist, artist), albumTitle, COUNT(*) FROM tracks GROUP BY 1, 2").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, u32>(2)?))).map_err(|e| e.to_string())?;
    let (mut albums, mut songs) = (Vec::new(), Vec::new());
    for row in rows {
        let (artist, title, count) = row.map_err(|e| e.to_string())?;
        albums.push(Shelved { title, artist, year: None, genre: None, tracks: Vec::new() });
        songs.push(count);
    }
    let mut read = db
        .prepare("SELECT artist, COUNT(*), SUM(timestamp >= datetime('now', '-90 days')) FROM scrobbles WHERE suppressed = 0 GROUP BY artist")
        .map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok(Plays { credit: row.get(0)?, all: row.get(1)?, recent: row.get(2)? })).map_err(|e| e.to_string())?;
    let plays = rows.collect::<rusqlite::Result<Vec<_>>>().map_err(|e| e.to_string())?;
    Ok(Shelf { albums, songs, plays })
}

/// The catalogue in `folder` with the day's feed and a country's charts over
/// it, as an app has them.
fn laid_over(folder: &Path, country: &str) -> Result<Catalog> {
    let mut catalog = crate::day::read_catalogue(folder)?;
    for name in [out::FEED.to_string(), format!("{}/{country}", out::CHARTS)] {
        if let Some(part) = out::read(folder, &name).ok().and_then(|text| Catalog::decoded(&text)) {
            catalog.merge(part);
        }
    }
    Ok(catalog)
}

pub fn show(folder: &Path, database: Option<&Path>, days: i64, family: Option<&str>, country: &str) -> Result<()> {
    let started = std::time::Instant::now();
    let catalog = laid_over(folder, country)?;
    let decoded = started.elapsed();
    let world = World::new(catalog, KEYS);
    println!("decoded in {decoded:.0?}, indexed in {:.0?}", started.elapsed() - decoded);
    let person = match database {
        Some(database) => {
            let shelf = shelf(database)?;
            let mut library = known(&shelf.albums, &shelf.plays, HashSet::new(), HashSet::new(), HashSet::new());
            library.owned.iter_mut().zip(&shelf.songs).for_each(|(owned, songs)| owned.songs = *songs);
            let started = std::time::Instant::now();
            let person = Person::new(&world, &library);
            println!("{} albums and {} artists held against it in {:.0?}: {} albums and {} artists known", library.owned.len(), library.heard.len(), started.elapsed(), person.owned.len(), person.artists.len());
            unknown(&world, &shelf, &library);
            person
        }
        None => Person::default(),
    };
    let mut top: Vec<_> = person.artists.iter().collect();
    top.sort_by(|a, b| b.1.weight.total_cmp(&a.1.weight));
    println!("weigh most: {}", top.iter().take(24).map(|(artist, known)| format!("{} {:.1}", world.catalog.artists[**artist].name, known.weight)).collect::<Vec<_>>().join(", "));
    println!("families: {:?}", person.families);
    let family = family.and_then(Family::from_key);
    let today = chrono::Local::now();
    let mut past = HashSet::new();
    for ahead in 0..days {
        let date = (today + chrono::Duration::days(ahead)).format("%Y-%m-%d").to_string();
        let number = flaccy_shared::day_order::day_of(today.timestamp(), i64::from(today.offset().local_minus_utc())) + ahead;
        let day = Day { date: &date, number };
        let started = std::time::Instant::now();
        let pick = taste::today(&world, &person, &day, &past);
        if let Some(pick) = pick {
            past.insert(world.album(pick.album).id.clone());
            println!("\n=== {date}: TODAY {}", line(&world, &Card { album: pick.album, because: pick.because, ..Card::default() }));
        }
        let page = Page::new(&world, &person, &day, family, pick);
        println!("page in {:.0?}", started.elapsed());
        if ahead == 0 {
            let lacking = taste::missing(&world, &person, &day, usize::MAX);
            println!("{} of their artists have an album they lack", lacking.len());
        }
        for shelf in page.shelves.iter().filter(|shelf| ahead == 0 || shelf.kind == ShelfKind::ForYou) {
            let name = match shelf.kind {
                ShelfKind::Because(artist) => format!("because you play {}", world.catalog.artists[artist].name),
                kind => format!("{kind:?}"),
            };
            println!("\n-- {name} ({})", shelf.cards.len().max(shelf.doors.len()));
            shelf.cards.iter().take(14).for_each(|card| println!("   {}", line(&world, card)));
            for door in &shelf.doors {
                let name = match door.leads {
                    Leads::Prize(prize) => world.catalog.prizes[prize].title.clone(),
                    Leads::Decade(decade) => format!("{decade}s"),
                };
                println!("   {name}: {} of {}", door.owned, door.albums);
            }
        }
    }
    Ok(())
}

/// Names what of the library is not found: the albums of artists the catalogue
/// has and the artists it has not, those with the most songs first. What
/// stands there and is in the catalogue under another name is a rule to mend.
fn unknown(world: &World, shelf: &Shelf, library: &Library) {
    let is_named = |names: &[String]| names.iter().any(|name| world.artist(name).is_some());
    let lost = |owned: &Owned| !owned.names.iter().any(|name| world.find(Some(name), &owned.title, owned.year).is_some()) && world.find(None, &owned.title, owned.year).is_none();
    let mut albums: Vec<(&Shelved, u32)> = library.owned.iter().zip(&shelf.albums).filter(|(owned, _)| is_named(&owned.names) && lost(owned)).map(|(owned, album)| (album, owned.songs)).collect();
    albums.sort_by_key(|(_, songs)| std::cmp::Reverse(*songs));
    println!("{} albums of artists it knows are not found:", albums.len());
    albums.iter().take(UNKNOWN).for_each(|(album, songs)| println!("   {songs:>3} {} \u{2014} {}", album.artist, album.title));
    let mut artists: Vec<&Heard> = library.heard.iter().filter(|heard| !is_named(&heard.names)).collect();
    artists.sort_by_key(|heard| std::cmp::Reverse((heard.songs, heard.plays)));
    println!("{} artists are not found: {}", artists.len(), artists.iter().take(UNKNOWN).map(|heard| format!("{} {}", heard.names[0], heard.songs)).collect::<Vec<_>>().join(", "));
}

fn line(world: &World, card: &Card) -> String {
    let album = world.album(card.album);
    let mut line = String::new();
    if card.rank > 0 {
        line += &format!("{:>3} ", card.rank);
    }
    line += &format!("{} \u{2014} {} ({}) [{} on {}, known {}]", album.credit, album.title, album.date, album.score, album.reviews, album.popularity);
    match card.moved {
        Move::Unsaid => {}
        moved => line += &format!(" {moved:?}"),
    }
    if let Some(artist) = card.because {
        line += &format!(" <- {}", world.catalog.artists[artist].name);
    }
    if let Some((have, of)) = card.shelf {
        line += &format!(" {have} of {of}");
    }
    if let Some(years) = card.years {
        line += &format!(" {years} years");
    }
    line
}
