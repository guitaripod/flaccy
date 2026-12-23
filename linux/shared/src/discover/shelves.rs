//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverShelves.swift`.
//!
//! The page: which shelves it has for a person on a day, what stands in each
//! and in what order. A chip narrows every shelf to one family of music.

use std::collections::HashSet;

use super::album::{Album, Family, Kind};
use super::catalog::Placed;
use super::dates;
use super::person::Person;
use super::taste::{self, Day, Pick, FEWEST};
use super::world::World;
use crate::day_order;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ShelfKind {
    ForYou,
    /// New albums by artists in the library.
    FromYours,
    Trending,
    /// New and well received.
    Notable,
    /// Heard with one artist, by place in the catalogue.
    Because(usize),
    /// The best reviewed of a year.
    Critics(i32),
    Soon,
    Missing,
    BestSellers,
    MostPlayed,
    Prizes,
    OnThisDay,
    Gems,
    Decades,
}

impl ShelfKind {
    /// Whether it is made from the person's own music.
    pub fn is_personal(self) -> bool {
        matches!(self, ShelfKind::ForYou | ShelfKind::FromYours | ShelfKind::Because(_) | ShelfKind::Missing)
    }

    /// What it is called where a name is kept: in signals, routes and lists.
    pub fn key(self) -> &'static str {
        match self {
            ShelfKind::ForYou => "foryou",
            ShelfKind::FromYours => "fromyours",
            ShelfKind::Trending => "trending",
            ShelfKind::Notable => "notable",
            ShelfKind::Because(_) => "because",
            ShelfKind::Critics(_) => "critics",
            ShelfKind::Soon => "soon",
            ShelfKind::Missing => "missing",
            ShelfKind::BestSellers => "bestsellers",
            ShelfKind::MostPlayed => "mostplayed",
            ShelfKind::Prizes => "prizes",
            ShelfKind::OnThisDay => "onthisday",
            ShelfKind::Gems => "gems",
            ShelfKind::Decades => "decades",
        }
    }
}

/// How an album moved in a ranking since the time before.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Move {
    /// Nothing is said, as in a ranking narrowed by a chip.
    #[default]
    Unsaid,
    New,
    Same,
    Up(u32),
    Down(u32),
}

/// An album on a shelf, with what the shelf says of it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct Card {
    pub album: usize,
    /// Its place in a ranking, 0 on a shelf that ranks nothing.
    pub rank: u32,
    pub moved: Move,
    /// The artist of theirs that led to it.
    pub because: Option<usize>,
    /// "You own 4 of 9": how many of the artist's albums they have, of how many.
    pub shelf: Option<(u32, u32)>,
    /// How many years ago today or this week it came out.
    pub years: Option<u32>,
}

/// A door to many albums: a prize or a decade.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Door {
    pub leads: Leads,
    pub albums: u32,
    pub owned: u32,
    /// Four of its albums for its picture.
    pub covers: Vec<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Leads {
    /// A prize, by its place in the catalogue's list.
    Prize(usize),
    /// A decade by its first year.
    Decade(i32),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Shelf {
    pub kind: ShelfKind,
    pub cards: Vec<Card>,
    /// What stands in it in place of albums on the shelves of prizes and of
    /// decades.
    pub doors: Vec<Door>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Page {
    pub today: Option<Pick>,
    /// The chips, the person's own families first.
    pub families: Vec<Family>,
    pub shelves: Vec<Shelf>,
}

/// How many albums a shelf shows before See All.
pub const ON_SHELF: usize = 30;
/// How many See All shows.
pub const IN_ALL: usize = 300;

impl Page {
    /// The page for `person` on `day`, narrowed to `family` when there is one.
    /// `today` is the album already picked for the day, which stays for the
    /// whole of it.
    pub fn new(world: &World, person: &Person, day: &Day, family: Option<Family>, today: Option<Pick>) -> Self {
        let mut shown: HashSet<usize> = today.iter().map(|pick| pick.album).collect();
        let mut kinds = vec![ShelfKind::ForYou, ShelfKind::FromYours, ShelfKind::Trending, ShelfKind::Notable];
        let because = kinds.len();
        kinds.extend([
            ShelfKind::Critics(critics_year(world, day)),
            ShelfKind::Soon,
            ShelfKind::Missing,
            ShelfKind::BestSellers,
            ShelfKind::MostPlayed,
            ShelfKind::Prizes,
            ShelfKind::OnThisDay,
            ShelfKind::Gems,
            ShelfKind::Decades,
        ]);
        let mut shelves: Vec<Shelf> = Vec::new();
        for (place, kind) in kinds.into_iter().enumerate() {
            if place == because && person.is_known() {
                for (artist, picks) in taste::because(world, person, day, 2, ON_SHELF, &shown) {
                    let cards: Vec<Card> = picks.iter().filter(|pick| world.is_in(pick.album, family)).map(card).collect();
                    shelves.extend(standing(Shelf { kind: ShelfKind::Because(artist), cards, doors: Vec::new() }));
                }
            }
            let shelf = shelf(world, person, day, kind, family, ON_SHELF, &shown);
            if kind == ShelfKind::ForYou {
                shown.extend(shelf.cards.iter().map(|card| card.album));
            }
            shelves.extend(standing(shelf));
        }
        Self { today, families: families(world, person), shelves }
    }

    /// How many albums the personal shelves hold, which is what the card in
    /// their place says is waiting.
    pub fn personal(&self) -> usize {
        self.shelves.iter().filter(|shelf| shelf.kind.is_personal()).map(|shelf| shelf.cards.len()).sum()
    }
}

/// The shelf when it holds enough to stand.
fn standing(shelf: Shelf) -> Option<Shelf> {
    (shelf.cards.len().max(shelf.doors.len()) >= FEWEST).then_some(shelf)
}

/// The chips: the families of the person's own music and then the rest.
fn families(world: &World, person: &Person) -> Vec<Family> {
    let there: HashSet<Family> = world.catalog.genres.iter().filter_map(|genre| genre.family).collect();
    let mut families = person.families.clone();
    families.extend(Family::ALL.into_iter().filter(|family| !person.families.contains(family)));
    families.retain(|family| there.contains(family));
    families
}

fn card(pick: &Pick) -> Card {
    Card { album: pick.album, because: pick.because, ..Card::default() }
}

/// One shelf with up to `most` albums, none of `shown` on the personal ones.
/// The world's rankings keep what the person owns, because a chart with holes
/// is not a chart.
pub fn shelf(world: &World, person: &Person, day: &Day, kind: ShelfKind, family: Option<Family>, most: usize, shown: &HashSet<usize>) -> Shelf {
    let inside = |album: &usize| world.is_in(*album, family);
    let mut cards: Vec<Card> = Vec::new();
    let mut doors: Vec<Door> = Vec::new();
    match kind {
        ShelfKind::ForYou if person.is_known() => {
            let hand = taste::for_you(world, person, day, if family.is_some() { usize::MAX } else { most + shown.len() });
            cards = hand.iter().filter(|pick| inside(&pick.album) && !shown.contains(&pick.album)).take(most).map(card).collect();
        }
        ShelfKind::FromYours => cards = taste::from_yours(world, person, day, usize::MAX).iter().filter(|pick| inside(&pick.album)).take(most).map(card).collect(),
        ShelfKind::Because(artist) => {
            let found = taste::because(world, person, day, usize::MAX, most, shown);
            cards = found.into_iter().find(|(seed, _)| *seed == artist).map(|(_, picks)| picks.iter().filter(|pick| inside(&pick.album)).map(card).collect()).unwrap_or_default();
        }
        ShelfKind::Missing if person.is_known() => {
            let found = taste::missing(world, person, day, usize::MAX);
            cards = found.iter().filter(|(pick, _, _)| inside(&pick.album)).take(most).map(|(pick, have, of)| Card { shelf: Some((*have, *of)), ..card(pick) }).collect();
        }
        ShelfKind::ForYou | ShelfKind::Missing => {}
        ShelfKind::Trending | ShelfKind::BestSellers | ShelfKind::MostPlayed => {
            let list = world.catalog.lists.get(kind.key()).map_or(&[][..], Vec::as_slice);
            cards = ranking(world, list, family).into_iter().take(most).collect();
        }
        ShelfKind::Notable => {
            let new = |album: &Album| dates::ahead(&album.date, day.date).is_some_and(|ahead| (-60..=0).contains(&ahead)) && album.kind != Kind::Compilation;
            cards = plain(best(world, family, new, taste::quality), most);
        }
        ShelfKind::Critics(year) => {
            let reviewed = |album: &Album| album.year() == year && is_judged(album, day);
            cards = plain(best(world, family, reviewed, Album::standing), most);
            cards.iter_mut().enumerate().for_each(|(at, card)| card.rank = at as u32 + 1);
        }
        ShelfKind::Soon => cards = plain(coming(world, day, family), most),
        ShelfKind::OnThisDay => cards = anniversaries(world, day, family).into_iter().take(most).collect(),
        ShelfKind::Gems => cards = plain(gems(world, person, day, family), most),
        ShelfKind::Prizes => doors = prizes(world, person, family),
        ShelfKind::Decades => doors = decades(world, person, day, family),
    }
    Shelf { kind, cards, doors }
}

fn plain(albums: Vec<usize>, most: usize) -> Vec<Card> {
    albums.into_iter().take(most).map(|album| Card { album, ..Card::default() }).collect()
}

/// Every album in `family` that `wants` takes, the highest by `worth` first.
fn best(world: &World, family: Option<Family>, wants: impl Fn(&Album) -> bool, worth: impl Fn(&Album) -> f64) -> Vec<usize> {
    let mut found: Vec<(usize, f64)> = world.catalog.albums.iter().enumerate().filter(|(place, album)| wants(album) && world.is_in(*place, family)).map(|(place, album)| (place, worth(album))).collect();
    found.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| world.album(b.0).popularity.cmp(&world.album(a.0).popularity)).then(a.0.cmp(&b.0)));
    found.into_iter().map(|(place, _)| place).collect()
}

/// Whether enough critics wrote about an album that is out to rank it by them.
fn is_judged(album: &Album, day: &Day) -> bool {
    album.score > 0 && album.reviews >= 4 && !album.is_coming(day.date)
}

/// The year Critics' Choice is of: this one, or the last while this one is
/// too young to have been judged.
pub fn critics_year(world: &World, day: &Day) -> i32 {
    let year = day.date.get(..4).and_then(|year| year.parse().ok()).unwrap_or(0);
    let judged = world.catalog.albums.iter().filter(|album| album.year() == year && is_judged(album, day)).count();
    if judged < 20 { year - 1 } else { year }
}

/// A list the feed ranks. Narrowed by a chip it is numbered anew, and how an
/// album moved is not said, since that was in the whole.
fn ranking(world: &World, list: &[Placed], family: Option<Family>) -> Vec<Card> {
    list.iter()
        .enumerate()
        .filter(|(_, placed)| world.is_in(placed.album, family))
        .enumerate()
        .map(|(rank, (place, placed))| {
            let now = place as u32 + 1;
            let moved = match (family, placed.was) {
                (Some(_), _) => Move::Unsaid,
                (None, 0) => Move::New,
                (None, was) if was > now => Move::Up(was - now),
                (None, was) if was < now => Move::Down(now - was),
                _ => Move::Same,
            };
            Card { album: placed.album, rank: rank as u32 + 1, moved, ..Card::default() }
        })
        .collect()
}

/// What is announced for the year ahead, the soonest first; one that has only
/// a month stands after those with a day in it.
pub fn coming(world: &World, day: &Day, family: Option<Family>) -> Vec<usize> {
    let mut found: Vec<usize> = (0..world.catalog.albums.len()).filter(|album| world.album(*album).is_coming(day.date) && world.album(*album).date.len() >= 7 && world.is_in(*album, family)).collect();
    let when = |album: &usize| {
        let date = &world.album(*album).date;
        if date.len() == 10 { date.clone() } else { format!("{date}-99") }
    };
    found.sort_by(|a, b| when(a).cmp(&when(b)).then_with(|| world.album(*b).popularity.cmp(&world.album(*a).popularity)).then(a.cmp(b)));
    found
}

/// Albums with a round birthday within three days, the best known first.
fn anniversaries(world: &World, day: &Day, family: Option<Family>) -> Vec<Card> {
    let year: i32 = day.date.get(..4).and_then(|year| year.parse().ok()).unwrap_or(0);
    let mut found: Vec<Card> = Vec::new();
    for (place, album) in world.catalog.albums.iter().enumerate() {
        if album.date.len() != 10 || !matches!(album.kind, Kind::Album | Kind::Live) || !world.is_in(place, family) {
            continue;
        }
        let near = (year - 1..=year + 1).find(|year| dates::ahead(&format!("{year}{}", &album.date[4..]), day.date).is_some_and(|ahead| ahead.abs() <= 3));
        if let Some(years) = near.map(|year| year - album.year()).filter(|years| *years >= 5 && years % 5 == 0) {
            found.push(Card { album: place, years: Some(years as u32), ..Card::default() });
        }
    }
    found.sort_by_key(|card| (std::cmp::Reverse(world.album(card.album).popularity), card.album));
    found
}

/// Albums the critics loved and few know, the person's own families more
/// often, a fresh hand every day.
fn gems(world: &World, person: &Person, day: &Day, family: Option<Family>) -> Vec<usize> {
    let gem = |album: &Album| album.standing() >= 82.0 && album.popularity <= 45 && album.kind.is_a_work() && !album.is_coming(day.date);
    let found: Vec<usize> = best(world, family, gem, Album::standing).into_iter().filter(|album| person.may_be_offered(*album)).collect();
    let mine = &person.families[..person.families.len().min(3)];
    let weight = |album: &usize| {
        let near = world.families(*album).iter().any(|family| mine.contains(family));
        (world.album(*album).standing() - 80.0) * if near { 4.0 } else { 1.0 }
    };
    day_order::ordered(found, day.number, |album| world.album(*album).id.clone(), weight)
}

/// The prizes with how many of their albums the person has. A chip leaves the
/// ones given in its music, and of the others those with enough of it.
fn prizes(world: &World, person: &Person, family: Option<Family>) -> Vec<Door> {
    let mut doors = Vec::new();
    for (place, prize) in world.catalog.prizes.iter().enumerate() {
        let albums: Vec<usize> = prize.albums.iter().copied().filter(|album| prize.family.is_some() && prize.family == family || world.is_in(*album, family)).collect();
        if albums.len() >= FEWEST && (prize.family.is_none() || family.is_none() || prize.family == family) {
            doors.push(door(world, person, Leads::Prize(place), &albums));
        }
    }
    doors
}

fn decades(world: &World, person: &Person, day: &Day, family: Option<Family>) -> Vec<Door> {
    let last = day.date.get(..3).and_then(|decade| decade.parse::<i32>().ok()).unwrap_or(0) * 10;
    (0..)
        .map(|back| last - 10 * back)
        .take_while(|decade| *decade >= 1950)
        .filter_map(|decade| {
            let albums = of_decade(world, day, decade, family);
            (albums.len() >= FEWEST).then(|| door(world, person, Leads::Decade(decade), &albums))
        })
        .collect()
}

/// The best reviewed albums of a decade, first.
pub fn of_decade(world: &World, day: &Day, decade: i32, family: Option<Family>) -> Vec<usize> {
    let mut found = best(world, family, |album| album.decade() == decade && album.kind.is_a_work() && album.score > 0 && !album.is_coming(day.date), Album::standing);
    found.truncate(IN_ALL);
    found
}

fn door(world: &World, person: &Person, leads: Leads, albums: &[usize]) -> Door {
    let mut covers: Vec<usize> = albums.iter().copied().filter(|album| !world.album(*album).art.is_empty()).collect();
    covers.sort_by_key(|album| (std::cmp::Reverse(world.album(*album).popularity), *album));
    covers.truncate(4);
    Door { leads, albums: albums.len() as u32, owned: albums.iter().filter(|album| person.owned.contains_key(album)).count() as u32, covers }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::discover::person::sample::library;
    use crate::discover::world::sample;

    const DAY: Day = Day { date: "2026-12-23", number: 20_810 };

    /// The sample catalogue with a year of new albums, some to come, a ranking
    /// and a birthday.
    fn world() -> World {
        let mut catalog = sample::world().catalog;
        let album = |id: &str, date: String, score, popularity| Album { id: id.into(), title: id.into(), credit: "Yew".into(), artists: vec![7], genres: vec![1], date, score, reviews: 9, popularity, ..Album::default() };
        for month in 1..=12 {
            catalog.albums.extend((1..=2).map(|half| album(&format!("N{month}-{half}"), format!("2026-{month:02}-{:02}", half * 9), 60 + month * 2 + half, 20 + month)));
        }
        catalog.albums.push(album("S1", "2027-01".into(), 0, 5));
        catalog.albums.push(album("S2", "2027-01-15".into(), 0, 5));
        catalog.albums.push(album("S3", "2026-12-30".into(), 0, 5));
        catalog.albums.push(album("B1", "1976-12-21".into(), 90, 80));
        catalog.albums.push(album("B2", "1977-12-21".into(), 90, 80));
        let place = |id: &str| catalog.albums.iter().position(|album| album.id == id).unwrap();
        let list = vec![Placed { album: place("N12-1"), was: 3 }, Placed { album: place("Q11"), was: 0 }, Placed { album: place("N11-1"), was: 3 }, Placed { album: place("N1-1"), was: 1 }];
        catalog.lists.insert("trending".into(), list);
        World::new(catalog, sample::KEYS)
    }

    fn ids(world: &World, shelf: &Shelf) -> Vec<String> {
        shelf.cards.iter().map(|card| world.album(card.album).id.clone()).collect()
    }

    fn one(world: &World, person: &Person, kind: ShelfKind, family: Option<Family>) -> Shelf {
        shelf(world, person, &DAY, kind, family, ON_SHELF, &HashSet::new())
    }

    #[test]
    fn h1_a_ranking_says_who_moved_and_a_chip_numbers_it_anew() {
        let world = world();
        let person = Person::new(&world, &library());
        let all = one(&world, &person, ShelfKind::Trending, None);
        assert_eq!(ids(&world, &all), ["N12-1", "Q11", "N11-1", "N1-1"]);
        assert_eq!(all.cards.iter().map(|card| (card.rank, card.moved)).collect::<Vec<_>>(), [(1, Move::Up(2)), (2, Move::New), (3, Move::Same), (4, Move::Down(3))]);
        let jazz = one(&world, &person, ShelfKind::Trending, Some(Family::Jazz));
        assert_eq!(jazz.cards.iter().map(|card| (card.rank, card.moved)).collect::<Vec<_>>(), [(1, Move::Unsaid), (2, Move::Unsaid), (3, Move::Unsaid)]);
    }

    #[test]
    fn h2_the_critics_rank_the_year_and_the_new_ones_are_sixty_days_young() {
        let world = world();
        let person = Person::default();
        assert_eq!(critics_year(&world, &DAY), 2026);
        let critics = one(&world, &person, ShelfKind::Critics(2026), None);
        assert_eq!((critics.cards.len(), ids(&world, &critics)[0].as_str(), critics.cards[0].rank), (24, "N12-2", 1));
        assert_eq!(ids(&world, &one(&world, &person, ShelfKind::Notable, None)), ["N12-2", "N12-1", "N11-2", "N11-1"]);
        assert_eq!(critics_year(&world, &Day { date: "2027-01-05", ..DAY }), 2026);
    }

    #[test]
    fn h3_what_is_coming_stands_by_its_day_and_a_bare_month_after_them() {
        let world = world();
        assert_eq!(ids(&world, &one(&world, &Person::default(), ShelfKind::Soon, None)), ["S3", "S2", "S1"]);
        assert!(one(&world, &Person::default(), ShelfKind::Soon, Some(Family::Rock)).cards.is_empty());
    }

    #[test]
    fn h4_round_birthdays_only() {
        let world = world();
        let found = one(&world, &Person::default(), ShelfKind::OnThisDay, None);
        assert_eq!((ids(&world, &found), found.cards[0].years), (vec!["B1".to_string()], Some(50)));
    }

    #[test]
    fn h5_prizes_and_decades_say_how_much_is_owned() {
        let world = world();
        let person = Person::new(&world, &library());
        assert!(one(&world, &person, ShelfKind::Prizes, None).doors.is_empty());
        let decades = one(&world, &person, ShelfKind::Decades, None).doors;
        assert_eq!(decades.iter().map(|door| (door.leads, door.albums, door.owned)).collect::<Vec<_>>(), [(Leads::Decade(2020), 24, 0), (Leads::Decade(1980), 8, 1), (Leads::Decade(1970), 10, 4)]);
    }

    #[test]
    fn h6_the_page_has_its_shelves_in_order_and_leaves_out_the_thin_ones() {
        let world = world();
        let person = Person::new(&world, &library());
        let page = Page::new(&world, &person, &DAY, None, None);
        assert_eq!(page.shelves.iter().map(|shelf| shelf.kind.key()).collect::<Vec<_>>(), ["foryou", "trending", "notable", "critics"]);
        assert_eq!((page.families.as_slice(), page.personal()), (&[Family::Rock, Family::Jazz][..], 4));
        let nobody = Page::new(&world, &Person::default(), &DAY, Some(Family::Jazz), None);
        assert_eq!(nobody.shelves.iter().map(|shelf| shelf.kind.key()).collect::<Vec<_>>(), ["notable", "critics"]);
    }
}
