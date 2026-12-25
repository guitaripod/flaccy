//! The cases both halves of Discover replay: Rust writes them to
//! `discover-golden.json` and checks the stored copy is current, and
//! `DiscoverGoldenTests` in FlaccyCore reads the same file.
//!
//! The catalogue in it is made up, and made up the same way every time.

use std::collections::HashSet;
use std::path::PathBuf;

use serde_json::{json, Value};

use flaccy_shared::discover::album::{Album, Family, Kind};
use flaccy_shared::discover::board::{Banner, Front, Grid, Lying, Sheet, Span};
use flaccy_shared::discover::catalog::Catalog;
use flaccy_shared::discover::details::{shard, AlbumDetails, Shard, StorePage};
use flaccy_shared::discover::filter::{Filter, Sort, SCORES};
use flaccy_shared::discover::find::Finder;
use flaccy_shared::discover::front_page::{Block, FrontPage};
use flaccy_shared::discover::leaf::{self, Leaf};
use flaccy_shared::discover::person::{Person, Place};
use flaccy_shared::discover::shelves::{shelf, Card, Door, Leads, Move, Page, Shelf, ShelfKind, IN_ALL};
use flaccy_shared::discover::stores::{offers, Gives};
use flaccy_shared::discover::taste::{heard_with, lacking, others, today, Day, Pick};
use flaccy_shared::discover::world::World;
use flaccy_shared::discover::{covers, dates};

use super::names::cases;
use super::{artist_named, find, known, names, Plays, Shelved, KEYS};

mod apple;
mod made_up;

use made_up::{catalogue, feed, library, plays, Draw};

fn person_of(world: &World, library: &[(String, String, Option<String>, u32)], plays: &[Plays], wanted: &[String], held: &[String], dismissed: &[String]) -> Person {
    let albums = library.iter().map(|(title, artist, year, songs)| Shelved { title, artist, year: year.as_deref(), songs: *songs });
    let set = |ids: &[String]| ids.iter().cloned().collect::<HashSet<String>>();
    Person::new(world, &known(albums, plays, set(wanted), set(held), set(dismissed)))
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
        album.also.join(" / "),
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

fn describe_kind(world: &World, kind: ShelfKind) -> String {
    match kind {
        ShelfKind::Because(artist) => format!("because {}", world.catalog.artists[artist].id),
        ShelfKind::Critics(year) => format!("critics {year}"),
        kind => kind.key().into(),
    }
}

/// What stands on a page in windows from a phone's to a 4K display's, line by
/// line.
fn describe_front(page: &FrontPage) -> Vec<String> {
    [(393.0, 650.0), (1_194.0, 634.0), (1_440.0, 900.0), (1_920.0, 1_000.0), (2_560.0, 1_400.0), (3_560.0, 1_900.0)]
        .into_iter()
        .map(|(width, height)| {
            let front = Front::new(width, height);
            let beside: Vec<String> = page.stage(&front).iter().map(|shelf| describe_kind(page.world, shelf.kind)).collect();
            let describe = |block: &Block| match block {
                Block::Shelf(kind) => describe_kind(page.world, *kind),
                block => format!("{block:?}").to_uppercase(),
            };
            let lines: Vec<String> = page.lines(&front).iter().map(|line| line.iter().map(describe).collect::<Vec<_>>().join(" + ")).collect();
            format!("{width}: {} | {}", beside.join(", "), lines.join(" / "))
        })
        .collect()
}

fn describe_shelf(world: &World, shelf: &Shelf) -> String {
    let name = describe_kind(world, shelf.kind);
    let inside: Vec<String> = shelf.cards.iter().map(|card| describe_card(world, card)).chain(shelf.doors.iter().map(|door| describe_door(world, door))).collect();
    format!("{name} = {}", inside.join("; "))
}

fn describe_pick(world: &World, pick: Option<Pick>) -> String {
    pick.map_or("none".into(), |pick| format!("{} < {} {:.6}", id(world, pick.album), pick.because.map_or("nobody", |artist| world.catalog.artists[artist].id.as_str()), pick.score))
}

fn describe_leaf(leaf: &Leaf) -> String {
    let because = if leaf.because.is_empty() { "nobody".into() } else { format!("{} {}", leaf.because_id, leaf.because) };
    format!("{} {} | {} | {} | {} | {}/{} | {} | {} | {:06x} < {because}", leaf.day, leaf.album, leaf.title, leaf.credit, leaf.facts(), leaf.score, leaf.reviews, leaf.apple, leaf.art, leaf.colour)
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
        Place::Held => Some(format!("{} held", id(world, place))),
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
            let front = FrontPage { world, page: &page, day, is_whole: true, is_known: person.is_known(), is_old: false };
            pages.push(json!({
                "who": who, "date": date, "number": day.number, "family": family.map(Family::key),
                "today": describe_pick(world, first), "past": past, "instead": describe_pick(world, second),
                "week": first.map_or(vec![], |pick| leaf::week(world, person, &day, pick, &HashSet::new()).iter().map(describe_leaf).collect()),
                "families": page.families.iter().map(|family| family.key()).collect::<Vec<_>>(),
                "personal": page.personal(), "front": describe_front(&front),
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
    ["glass", "GLASS har", "simon", "bjorn", "\u{30c8}\u{30e0}", "tomcats", "\u{590f}", "quiet album", "!!!", "  ", "signals quiet", "newest", "zzz", "friends winter"]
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
    asked.extend(world.catalog.albums.iter().filter(|album| !album.also.is_empty()).take(6).map(|album| (album.also[1].replace("The ", ""), album.credit.clone(), 0)));
    asked
        .into_iter()
        .map(|(title, credit, year)| {
            let place = find(world, &title, &credit, year);
            json!({ "title": title, "credit": credit, "year": year, "id": place.map(|place| id(world, place)) })
        })
        .collect()
}

fn around(world: &World) -> Vec<Value> {
    let day = Day { date: "2026-12-23", number: 20_810 };
    (0..world.catalog.albums.len())
        .step_by(41)
        .map(|album| {
            let ids = |albums: Vec<usize>| albums.into_iter().map(|album| id(world, album).to_string()).collect::<Vec<_>>();
            json!({ "id": id(world, album), "others": ids(others(world, album)), "heardWith": ids(heard_with(world, &world.album(album).artists, &day, 12)) })
        })
        .collect()
}

/// What every fifth artist's page offers of theirs, and whom its name alone
/// would have found.
fn lacked(world: &World, person: &Person) -> Vec<Value> {
    let artists = &world.catalog.artists;
    (0..artists.len())
        .step_by(5)
        .map(|place| {
            let artist = &artists[place];
            assert_eq!(artist_named(world, "Nobody at All", Some(&artist.id)), Some(place));
            let named = artist_named(world, &artist.name.to_uppercase(), None).map(|found| artists[found].id.clone());
            let albums: Vec<&str> = lacking(world, person, place).into_iter().map(|album| id(world, album)).collect();
            json!({ "artist": artist.id, "name": artist.name, "named": named, "albums": albums })
        })
        .collect()
}

fn describe_spans(parts: &[Option<Span>]) -> String {
    parts.iter().map(|part| part.map_or("-".into(), |span| format!("{:.2}+{:.2}", span.start, span.width))).collect::<Vec<String>>().join(" ")
}

fn describe_banner(banner: &Banner) -> String {
    let parts = describe_spans(&[Some(banner.words), banner.story, banner.score]);
    format!("{:.2} {:.2} {:.2} {:.2} {parts}", banner.pad, banner.height, banner.cover, banner.buttons)
}

fn boards() -> Value {
    let mut boards = Vec::new();
    for width in [320.0, 393.0, 440.0, 699.0, 700.0, 820.0, 1_024.0, 1_099.0, 1_100.0, 1_194.0, 1_366.0, 1_499.0, 1_500.0, 1_600.0, 1_728.0, 1_800.0, 2_056.0, 2_499.0, 2_560.0, 2_700.0, 3_199.0, 3_200.0, 3_840.0, 4_880.0] {
        for height in [539.0, 540.0, 634.0, 852.0, 1_024.0, 1_440.0, 2_160.0] {
            let (front, sheet, grid, plain, within) = (Front::new(width, height), Sheet::new(width, height), Grid::new(width), Grid::plain(width), Grid::within(width));
            let banners = [(true, true), (true, false), (false, true)].map(|(has_story, has_score)| describe_banner(&Banner::new(width, has_story, has_score)));
            let lying = Lying::new(304.0, width - 22.0, true);
            let columns: Vec<String> = sheet.columns.iter().map(|column| format!("{:.2} {}", column.width, column.sections.iter().map(|section| format!("{section:?}").to_lowercase()).collect::<Vec<_>>().join("+"))).collect();
            boards.push(json!({
                "width": width, "height": height,
                "front": format!(
                    "{:.2} {:.2} {:.2} {} {} {:.2} {} {} {:.2} {:.2} {:.2} {:.2} {}",
                    front.margin, front.gap, front.today, front.lies, front.lists, front.list, front.places, front.lanes, front.cover, front.stage_height(),
                    front.shelf(18.0).0, front.shelf(18.0).1, front.lines
                ),
                "sheet": format!("{:.2} {:.2} {}", sheet.margin, sheet.gap, columns.join(", ")),
                "grid": format!("{:.2} {:.2} {:.2} {} {:.2}, {} {:.2}, {} {:.2}", grid.margin, grid.gap, grid.filters, grid.columns, grid.cover, plain.columns, plain.cover, within.columns, within.cover),
                "banners": banners,
                "lying": describe_spans(&[Some(lying.words), lying.aside]),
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
            "Q2": { "tracks": [{ "number": 1, "title": "One", "writers": ["Ada Vale", "Tom Reyes"] }, { "number": 2, "title": "Two", "writers": ["Tom Reyes", "Ada Vale"] }] },
        },
    })
}

fn describe_details(details: &AlbumDetails) -> Vec<String> {
    let mut lines = vec![
        format!("{} | {} | {} | {} | {} | {}", details.wikidata, details.article, details.about, details.recorded, details.seconds, details.editions),
        format!("{} | {} | {} | {}", details.labels.join(", "), details.producers.join(", "), details.studios.join(", "), details.songwriters().join(", ")),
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

/// Which titles mean one album and which names one artist.
fn meets() -> Value {
    let said = |cases: &[(&str, &str, bool)]| cases.iter().map(|(one, other, is_same)| json!({ "one": one, "other": other, "same": is_same })).collect::<Vec<_>>();
    json!({ "titles": said(cases::TITLES), "artists": said(cases::ARTISTS) })
}

fn addresses(art: &str) -> Vec<Value> {
    [(art, 1), (art, 201), (art, 900), (art, 4000), ("", 200), ("Music126/dd", 200), ("Music126/dd50c790", 200), ("Music126/dd50/a.jpg", 200), ("Music/03/c5/d4/a.jpg", 600), ("Music/y2005/m09/d19/h20/a.jpg", 200)]
        .into_iter()
        .map(|(art, pixels)| json!({ "art": art, "pixels": pixels, "url": covers::address(art, pixels), "name": covers::name(art) }))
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
    let held: Vec<String> = [0, 16, 27, 38, 49].map(|place| id(&world, place).to_string()).to_vec();
    let dismissed: Vec<String> = [15, 26, 37].map(|place| id(&world, place).to_string()).to_vec();
    let person = person_of(&world, &library, &plays, &wanted, &held, &dismissed);
    let answer = answer();
    let known: Shard = serde_json::from_value(answer.clone()).expect("the answer reads");
    json!({
        "catalog": text,
        "feed": newer,
        "albums": world.catalog.albums.iter().step_by(3).map(|album| describe_album(&world, album)).collect::<Vec<_>>(),
        "library": library.iter().map(|(title, artist, year, songs)| json!({ "title": title, "artist": artist, "year": year, "songs": songs })).collect::<Vec<_>>(),
        "plays": plays.iter().map(|played| json!({ "credit": played.credit, "all": played.all, "recent": played.recent })).collect::<Vec<_>>(),
        "wanted": wanted,
        "held": held,
        "dismissed": dismissed,
        "person": describe_person(&world, &person),
        "names": credits(),
        "meets": meets(),
        "pages": pages(&world, &[("known", &person), ("unknown", &Person::default())]),
        "shelves": whole_shelves(&world, &person),
        "searches": searches(&world),
        "filters": filters(&world, &person),
        "finds": finds(&world),
        "around": around(&world),
        "lacked": lacked(&world, &person),
        "boards": boards(),
        "covers": addresses(&world.album(2).art),
        "dates": days(),
        "shards": shards(),
        "offers": [
            describe_offers("In Rainbows", "Radiohead", 1_109_714_933, "FI", &[("discogs", "https://www.discogs.com/master/21501"), ("bleep", "https://bleep.com/release/1"), ("tomorrow", "https://example.com")]),
            describe_offers("Homogenic / \u{590f}", "Bj\u{f6}rk & Co.", 0, "", &[]),
            describe_offers("Free", "Archive", 7, "us", &[("archive", "https://archive.org/details/free")]),
        ],
        "apple": apple::cases(),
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
