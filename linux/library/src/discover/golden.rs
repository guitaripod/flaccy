//! The cases both halves of Discover replay: Rust writes them to
//! `discover-golden.json` and checks the stored copy is current, and
//! `DiscoverGoldenTests` in FlaccyCore reads the same file.
//!
//! The catalogue in it is made up, and made up the same way every time.

use std::collections::{BTreeMap, HashSet};
use std::path::PathBuf;

use serde_json::{json, Value};

use flaccy_shared::discover::album::{Album, Artist, Family, Genre, Kind, Prize};
use flaccy_shared::discover::board::{Front, Grid, Sheet};
use flaccy_shared::discover::catalog::{Catalog, Placed};
use flaccy_shared::discover::details::{shard, AlbumDetails, Shard, StorePage};
use flaccy_shared::discover::filter::{Filter, Sort, SCORES};
use flaccy_shared::discover::find::Finder;
use flaccy_shared::discover::person::{Person, Place};
use flaccy_shared::discover::shelves::{shelf, Card, Door, Leads, Move, Page, Shelf, ShelfKind, IN_ALL};
use flaccy_shared::discover::stores::{offers, Gives};
use flaccy_shared::discover::taste::{today, Day, Pick};
use flaccy_shared::discover::world::World;
use flaccy_shared::discover::{covers, dates};

use super::{find, known, names, Plays, Shelved, KEYS};

const FIRST: [&str; 16] = [
    "Glass", "Paper", "Northern", "Silver", "Hollow", "Electric", "Velvet", "Distant", "Winter", "Copper", "Quiet", "Burning", "Marble", "Salt", "Violet", "Broken",
];
const SECOND: [&str; 16] = [
    "Harbour", "Lanterns", "Meridian", "Orchard", "Signals", "Cathedral", "Rivers", "Engines", "Atlas", "Gardens", "Static", "Mirrors", "Tides", "Sparrows", "Monument", "Weather",
];

/// Numbers that look drawn and are the same every time.
struct Draw(u64);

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
    artists[9].also = "\u{30c8}\u{30e0}".into();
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
            also: if draw.below(30) == 0 { "\u{590f}\u{306e}\u{65e5}".into() } else { String::new() },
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

fn catalogue(draw: &mut Draw) -> Catalog {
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
fn feed(draw: &mut Draw, whole: &Catalog) -> Catalog {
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
fn library(world: &World) -> Vec<(String, String, Option<String>, u32)> {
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

fn plays(world: &World) -> Vec<Plays> {
    let mut plays: Vec<Plays> = (0..60).step_by(4).map(|n| Plays { credit: world.catalog.artists[n].name.clone(), all: (n * n % 97) as u32 * 6, recent: (n % 5) as u32 }).collect();
    plays.push(Plays { credit: "\u{30c8}\u{30e0}".into(), all: 120, recent: 9 });
    plays.push(Plays { credit: "Simon & Garfield feat. Someone".into(), all: 44, recent: 0 });
    plays
}

fn person_of(world: &World, library: &[(String, String, Option<String>, u32)], plays: &[Plays], wanted: &[String], dismissed: &[String]) -> Person {
    let albums = library.iter().map(|(title, artist, year, songs)| Shelved { title, artist, year: year.as_deref(), songs: *songs });
    let set = |ids: &[String]| ids.iter().cloned().collect::<HashSet<String>>();
    Person::new(world, &known(albums, plays, set(wanted), set(dismissed)))
}

fn id(world: &World, album: usize) -> &str {
    &world.album(album).id
}

fn describe_album(world: &World, album: &Album) -> String {
    let catalog = &world.catalog;
    let artists: Vec<&str> = album.artists.iter().map(|artist| catalog.artists[*artist].id.as_str()).collect();
    let genres: Vec<&str> = album.genres.iter().map(|genre| catalog.genres[*genre].name.as_str()).collect();
    format!(
        "{} | {} | {} | {} | {} | {} | {} | {} | {}/{} {:.3} | {} | {} | {} | {} | {:06x}",
        album.id,
        album.title,
        album.also,
        album.credit,
        artists.join(" "),
        album.date,
        album.kind.letter(),
        genres.join(", "),
        album.score,
        album.reviews,
        album.standing(),
        album.popularity,
        album.songs,
        album.apple,
        album.art,
        album.colour
    )
}

fn describe_card(world: &World, card: &Card) -> String {
    let mut said = id(world, card.album).to_string();
    if card.rank > 0 {
        said += &format!(" #{}", card.rank);
    }
    said += &match card.moved {
        Move::Unsaid => String::new(),
        Move::New => " new".into(),
        Move::Same => " same".into(),
        Move::Up(places) => format!(" up {places}"),
        Move::Down(places) => format!(" down {places}"),
    };
    if let Some(artist) = card.because {
        said += &format!(" < {}", world.catalog.artists[artist].id);
    }
    if let Some((have, of)) = card.shelf {
        said += &format!(" {have} of {of}");
    }
    if let Some(years) = card.years {
        said += &format!(" {years} years");
    }
    said
}

fn describe_door(world: &World, door: &Door) -> String {
    let leads = match door.leads {
        Leads::Prize(place) => world.catalog.prizes[place].key.clone(),
        Leads::Decade(decade) => decade.to_string(),
    };
    let covers: Vec<&str> = door.covers.iter().map(|album| id(world, *album)).collect();
    format!("{leads}: {} of {}, {}", door.owned, door.albums, covers.join(" "))
}

fn describe_shelf(world: &World, shelf: &Shelf) -> String {
    let name = match shelf.kind {
        ShelfKind::Because(artist) => format!("because {}", world.catalog.artists[artist].id),
        ShelfKind::Critics(year) => format!("critics {year}"),
        kind => kind.key().into(),
    };
    let inside: Vec<String> = shelf.cards.iter().map(|card| describe_card(world, card)).chain(shelf.doors.iter().map(|door| describe_door(world, door))).collect();
    format!("{name} = {}", inside.join("; "))
}

fn describe_pick(world: &World, pick: Option<Pick>) -> String {
    pick.map_or("none".into(), |pick| format!("{} < {} {:.6}", id(world, pick.album), pick.because.map_or("nobody", |artist| world.catalog.artists[artist].id.as_str()), pick.score))
}

fn describe_person(world: &World, person: &Person) -> Vec<String> {
    let mut artists: Vec<_> = person.artists.iter().collect();
    artists.sort_by_key(|(place, _)| **place);
    let mut lines: Vec<String> = artists
        .into_iter()
        .map(|(place, known)| format!("{} {:.6} {} {} {}", world.catalog.artists[*place].id, known.weight, known.recent, known.plays, known.songs))
        .collect();
    lines.push(person.families.iter().map(|family| family.key()).collect::<Vec<_>>().join(" "));
    lines.extend((0..world.catalog.albums.len()).filter_map(|place| match person.place(world, place) {
        Place::Owned => Some(format!("{} owned", id(world, place))),
        Place::Part(songs) => Some(format!("{} part {songs}", id(world, place))),
        Place::Wanted => Some(format!("{} wanted", id(world, place))),
        Place::None if person.dismissed.contains(&place) => Some(format!("{} dismissed", id(world, place))),
        Place::None => None,
    }));
    lines
}

fn pages(world: &World, people: &[(&str, &Person)]) -> Vec<Value> {
    let mut pages = Vec::new();
    for (who, person) in people {
        for (date, family) in [("2026-12-23", None), ("2026-12-24", None), ("2026-12-23", Some(Family::Jazz)), ("2027-02-11", Some(Family::Electronic)), ("2026-02-02", None)] {
            let day = Day { date, number: dates::days(date).unwrap_or(0) };
            let first = today(world, person, &day, &HashSet::new());
            let past: Vec<String> = first.iter().map(|pick| id(world, pick.album).to_string()).collect();
            let second = today(world, person, &day, &past.iter().cloned().collect());
            let page = Page::new(world, person, &day, family, first);
            pages.push(json!({
                "who": who, "date": date, "number": day.number, "family": family.map(Family::key),
                "today": describe_pick(world, first), "past": past, "instead": describe_pick(world, second),
                "families": page.families.iter().map(|family| family.key()).collect::<Vec<_>>(),
                "personal": page.personal(),
                "shelves": page.shelves.iter().map(|shelf| describe_shelf(world, shelf)).collect::<Vec<_>>(),
            }));
        }
    }
    pages
}

fn whole_shelves(world: &World, person: &Person) -> Vec<Value> {
    let day = Day { date: "2026-12-23", number: 20_810 };
    let kinds = [
        ShelfKind::ForYou, ShelfKind::FromYours, ShelfKind::Trending, ShelfKind::Notable, ShelfKind::Because(4), ShelfKind::Critics(2026), ShelfKind::Critics(1990), ShelfKind::Soon,
        ShelfKind::Missing, ShelfKind::BestSellers, ShelfKind::MostPlayed, ShelfKind::Prizes, ShelfKind::OnThisDay, ShelfKind::Gems, ShelfKind::Decades,
    ];
    let mut shelves = Vec::new();
    for kind in kinds {
        for family in [None, Some(Family::Alternative)] {
            let (key, number) = match kind {
                ShelfKind::Because(artist) => ("because", artist as i32),
                ShelfKind::Critics(year) => ("critics", year),
                kind => (kind.key(), 0),
            };
            shelves.push(json!({
                "kind": key, "number": number, "family": family.map(Family::key),
                "shelf": describe_shelf(world, &shelf(world, person, &day, kind, family, IN_ALL, &HashSet::new())),
            }));
        }
    }
    shelves
}

fn searches(world: &World) -> Vec<Value> {
    let finder = Finder::new(world);
    ["glass", "GLASS har", "simon", "bjorn", "\u{30c8}\u{30e0}", "\u{590f}", "!!!", "  ", "signals quiet", "newest", "zzz", "friends winter"]
        .into_iter()
        .map(|text| {
            let found = finder.found(world, text, 4, 12);
            json!({
                "text": text,
                "artists": found.artists.iter().map(|artist| world.catalog.artists[*artist].id.as_str()).collect::<Vec<_>>(),
                "albums": found.albums.iter().map(|album| id(world, *album)).collect::<Vec<_>>(),
            })
        })
        .collect()
}

fn filters(world: &World, person: &Person) -> Vec<Value> {
    let sets = [
        Filter::default(),
        Filter { family: Some(Family::Jazz), ..Filter::default() },
        Filter { family: Some(Family::Alternative), genre: Some(0), decade: Some(2020), ..Filter::default() },
        Filter { score: SCORES[2], hides_owned: true, ..Filter::default() },
        Filter { kind: Some(Kind::Live), ..Filter::default() },
        Filter { genre: Some(4), decade: Some(1990), score: SCORES[0], kind: Some(Kind::Album), hides_owned: true, ..Filter::default() },
    ];
    let all: Vec<usize> = (0..world.catalog.albums.len()).collect();
    let mut found = Vec::new();
    for filter in sets {
        for (sort, name) in Sort::ALL.into_iter().zip(["listed", "bestReviewed", "bestKnown", "newest", "oldest"]) {
            let left = filter.applied(world, person, &all, sort);
            found.push(json!({
                "family": filter.family.map(Family::key), "genre": filter.genre, "decade": filter.decade, "score": filter.score,
                "kind": filter.kind.map(Kind::letter), "hidesOwned": filter.hides_owned, "sort": name,
                "count": filter.count(), "left": left.len(), "first": left.iter().take(20).map(|album| id(world, *album)).collect::<Vec<_>>(),
                "families": filter.families(world, person, &all).iter().map(|(family, count)| format!("{} {count}", family.key())).collect::<Vec<_>>(),
                "genres": filter.genres(world, person, &all).iter().map(|(genre, count)| format!("{genre} {count}")).collect::<Vec<_>>(),
                "decades": filter.decades(world, person, &all).iter().map(|(decade, count)| format!("{decade} {count}")).collect::<Vec<_>>(),
                "kinds": filter.kinds(world, person, &all).iter().map(|(kind, count)| format!("{} {count}", kind.letter())).collect::<Vec<_>>(),
            }));
        }
    }
    found
}

fn finds(world: &World) -> Vec<Value> {
    let mut asked: Vec<(String, String, i32)> = (0..world.catalog.albums.len()).step_by(37).map(|place| (world.album(place).title.clone(), world.album(place).credit.clone(), world.album(place).year())).collect();
    asked.push((format!("{} [Remastered]", world.album(5).title), world.album(5).credit.to_uppercase(), 0));
    asked.push(("\u{590f}\u{306e}\u{65e5}".into(), "Nobody".into(), 0));
    asked.push((world.album(9).title.clone(), "Somebody Else".into(), 0));
    asked
        .into_iter()
        .map(|(title, credit, year)| {
            let place = find(world, &title, &credit, year);
            json!({ "title": title, "credit": credit, "year": year, "id": place.map(|place| id(world, place)) })
        })
        .collect()
}

fn boards() -> Value {
    let mut boards = Vec::new();
    for width in [320.0, 393.0, 440.0, 699.0, 700.0, 820.0, 1_024.0, 1_099.0, 1_100.0, 1_194.0, 1_366.0, 1_499.0, 1_500.0, 1_600.0, 1_728.0, 1_800.0, 2_056.0, 2_560.0, 3_840.0] {
        for height in [500.0, 620.0, 852.0, 1_024.0, 1_440.0, 2_160.0] {
            let (front, sheet, grid) = (Front::new(width, height), Sheet::new(width, height), Grid::new(width));
            let columns: Vec<String> = sheet.columns.iter().map(|column| format!("{:.2} {}", column.width, column.sections.iter().map(|section| format!("{section:?}").to_lowercase()).collect::<Vec<_>>().join("+"))).collect();
            boards.push(json!({
                "width": width, "height": height,
                "front": format!(
                    "{:.2} {:.2} {:.2} {} {:.2} {} {:.2} {} {:.2} {:.2}",
                    front.margin, front.gap, front.today, front.lies, front.ranked, front.places, front.calendar, front.lanes, front.cover, front.stage_height()
                ),
                "sheet": format!("{:.2} {:.2} {}", sheet.margin, sheet.gap, columns.join(", ")),
                "grid": format!("{:.2} {:.2} {:.2} {} {:.2}", grid.margin, grid.gap, grid.filters, grid.columns, grid.cover),
            }));
        }
    }
    json!(boards)
}

fn describe_offers(title: &str, credit: &str, apple: u64, country: &str, pages: &[(&str, &str)]) -> Value {
    let known: Vec<StorePage> = pages.iter().map(|(store, url)| StorePage { store: (*store).into(), url: (*url).into() }).collect();
    let gives = |gives: Gives| match gives {
        Gives::Lossless => "lossless",
        Gives::Compressed => "compressed",
        Gives::Free => "free",
        Gives::Discs => "discs",
    };
    let lines: Vec<String> = offers(title, credit, apple, country, &known).iter().map(|offer| format!("{} {} {} {}", offer.store.name, gives(offer.store.gives), offer.is_exact, offer.url)).collect();
    json!({ "title": title, "credit": credit, "apple": apple, "country": country, "pages": pages, "offers": lines })
}

/// An answer for one shard as the server gives it, with fields and kinds a
/// version of tomorrow may add.
fn answer() -> Value {
    json!({
        "tomorrow": 1,
        "albums": {
            "Q46529": {
                "wikidata": "Q46529", "article": "Glass Harbour (album)",
                "critics": { "score": 88, "count": 42, "metacritic": 87, "reviews": [
                    { "by": "The Daily Record", "score": 90, "verdict": "9.0/10", "url": "https://example.com/1" },
                    { "by": "Night Desk", "verdict": "favourable" },
                ] },
                "tracks": [
                    { "disc": 1, "number": 1, "title": "Fifteen Steps to \u{201c}Shore\u{201d}", "seconds": 237, "writers": ["Ada Vale", "Tom Reyes"] },
                    { "disc": 1, "number": 2, "title": "Tide", "seconds": 242, "credit": "with Nova Lane" },
                ],
                "people": [
                    { "name": "Ada Vale", "did": "vocals, guitar", "part": "player" },
                    { "name": "Nova Lane", "did": "strings", "part": "guest" },
                    { "name": "Ivo Marsh", "did": "production", "part": "desk" },
                    { "name": "Someone", "did": "something", "part": "dreamer" },
                ],
                "charts": [{ "country": "GB", "place": 1 }],
                "certifications": [{ "country": "US", "award": "platinum", "times": 2 }],
                "honours": [{ "by": "Example Weekly", "what": "500 Greatest Albums", "year": "2020", "place": 387 }, { "by": "Mercury", "what": "Prize" }],
                "about": "Glass Harbour is the seventh album.",
                "story": [{ "kind": "background", "text": "It began." }, { "kind": "prophecy", "text": "It ends." }, { "kind": "legacy", "text": "It lasted." }],
                "labels": ["Self-released"], "producers": ["Ivo Marsh"], "studios": ["The Barn"], "recorded": "2005 to 2007", "seconds": 2559, "editions": 12,
                "stores": [{ "store": "bandcamp", "url": "https://example.com/album" }],
                "hologram": true,
            },
            "Q1": {},
        },
    })
}

fn describe_details(details: &AlbumDetails) -> Vec<String> {
    let mut lines = vec![
        format!("{} | {} | {} | {} | {} | {}", details.wikidata, details.article, details.about, details.recorded, details.seconds, details.editions),
        format!("{} | {} | {}", details.labels.join(", "), details.producers.join(", "), details.studios.join(", ")),
    ];
    if let Some(critics) = &details.critics {
        lines.push(format!("{} of {}, {}", critics.score, critics.count, critics.metacritic.map_or("none".into(), |score| score.to_string())));
        lines.extend(critics.reviews.iter().map(|review| format!("{} | {} | {} | {}", review.by, review.score.map_or("none".into(), |score| score.to_string()), review.verdict, review.url)));
    }
    lines.extend(details.tracks.iter().map(|song| format!("{}-{} | {} | {} | {} | {}", song.disc, song.number, song.title, song.seconds, song.writers.join(", "), song.credit)));
    lines.extend(details.people.iter().map(|person| format!("{} | {} | {}", person.name, person.did, format!("{:?}", person.part).to_lowercase())));
    lines.extend(details.charts.iter().map(|peak| format!("{} {}", peak.country, peak.place)));
    lines.extend(details.certifications.iter().map(|given| format!("{} {} {}", given.country, given.award, given.times)));
    lines.extend(details.honours.iter().map(|honour| format!("{} | {} | {} | {}", honour.by, honour.what, honour.year, honour.place)));
    lines.extend(details.story.iter().map(|part| format!("{} | {}", format!("{:?}", part.kind).to_lowercase(), part.text)));
    lines.extend(details.stores.iter().map(|page| format!("{} {}", page.store, page.url)));
    lines
}

fn credits() -> Vec<Value> {
    ["Simon & Garfield", "Simon & Somebody", "deadmau5 & Kaskade", "Pitbull feat. Ne-Yo", "!!!", "Earth, Wind & Fire", "\u{30c8}\u{30e0}"]
        .into_iter()
        .map(|credit| json!({ "credit": credit, "names": names(credit) }))
        .collect()
}

fn addresses(art: &str) -> Vec<Value> {
    [(art, 1), (art, 201), (art, 900), (art, 4000), ("", 200), ("Music126/dd", 200), ("Music126/dd50c790", 200)]
        .into_iter()
        .map(|(art, pixels)| json!({ "art": art, "pixels": pixels, "url": covers::address(art, pixels) }))
        .collect()
}

fn days() -> Vec<Value> {
    [("2027-01-08", "2026-12-23"), ("2024-02-28", "2024-03-01"), ("1967-05-26", "1970-01-01"), ("2026-12", "2026-12-23"), ("2026-13-01", "2026-12-23"), ("", "2026-12-23")]
        .into_iter()
        .map(|(date, day)| json!({ "date": date, "day": day, "ahead": dates::ahead(date, day) }))
        .collect()
}

fn shards() -> Vec<Value> {
    ["Q46529", "Q1", "a1109714933", "x0f3e1c2a9b2d4f7e"].into_iter().map(|id| json!({ "id": id, "shard": shard(id) })).collect()
}

fn golden() -> Value {
    let mut draw = Draw(20_810);
    let whole = catalogue(&mut draw);
    let feed = feed(&mut draw, &whole);
    let (text, newer) = (whole.encoded(), feed.encoded());
    let mut merged = Catalog::decoded(&text).expect("the catalogue reads");
    merged.merge(Catalog::decoded(&newer).expect("the feed reads"));
    let world = World::new(merged, KEYS);
    let (library, plays) = (library(&world), plays(&world));
    let wanted: Vec<String> = [14, 25, 36].map(|place| id(&world, place).to_string()).to_vec();
    let dismissed: Vec<String> = [15, 26, 37].map(|place| id(&world, place).to_string()).to_vec();
    let person = person_of(&world, &library, &plays, &wanted, &dismissed);
    let answer = answer();
    let known: Shard = serde_json::from_value(answer.clone()).expect("the answer reads");
    json!({
        "catalog": text,
        "feed": newer,
        "albums": world.catalog.albums.iter().step_by(3).map(|album| describe_album(&world, album)).collect::<Vec<_>>(),
        "library": library.iter().map(|(title, artist, year, songs)| json!({ "title": title, "artist": artist, "year": year, "songs": songs })).collect::<Vec<_>>(),
        "plays": plays.iter().map(|played| json!({ "credit": played.credit, "all": played.all, "recent": played.recent })).collect::<Vec<_>>(),
        "wanted": wanted,
        "dismissed": dismissed,
        "person": describe_person(&world, &person),
        "names": credits(),
        "pages": pages(&world, &[("known", &person), ("unknown", &Person::default())]),
        "shelves": whole_shelves(&world, &person),
        "searches": searches(&world),
        "filters": filters(&world, &person),
        "finds": finds(&world),
        "boards": boards(),
        "covers": addresses(&world.album(2).art),
        "dates": days(),
        "shards": shards(),
        "offers": [
            describe_offers("In Rainbows", "Radiohead", 1_109_714_933, "FI", &[("discogs", "https://www.discogs.com/master/21501"), ("bleep", "https://bleep.com/release/1"), ("tomorrow", "https://example.com")]),
            describe_offers("Homogenic / \u{590f}", "Bj\u{f6}rk & Co.", 0, "", &[]),
            describe_offers("Free", "Archive", 7, "us", &[("archive", "https://archive.org/details/free")]),
        ],
        "answer": answer.to_string(),
        "details": known.albums.iter().map(|(id, details)| (id.clone(), json!(describe_details(details)))).collect::<serde_json::Map<_, _>>(),
    })
}

/// Writes the cases with `FLACCY_WRITE_DISCOVER_GOLDEN=1`, and otherwise holds
/// the stored ones against what these rules say now.
#[test]
fn both_halves_replay_these() {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/discover-golden.json");
    let golden = serde_json::to_string_pretty(&golden()).expect("it writes") + "\n";
    if std::env::var_os("FLACCY_WRITE_DISCOVER_GOLDEN").is_some() {
        std::fs::write(&path, &golden).expect("the fixture is written");
    }
    let stored = std::fs::read_to_string(&path).unwrap_or_default();
    assert!(stored == golden, "discover-golden.json is out of date: FLACCY_WRITE_DISCOVER_GOLDEN=1 cargo test -p flaccy-library discover");
}
