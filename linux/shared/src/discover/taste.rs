//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverTaste.swift`.
//!
//! What suits a person, worked out on their own device from the catalogue and
//! what they play. An artist is drawn in by everyone the person plays who is
//! heard with them, the ones they play most pulling hardest; the album offered
//! is that artist's best by the critics and by how well known it is; and the
//! day's draw keeps the hand fresh without ever offering a poor one.

use std::collections::{HashMap, HashSet};

use super::album::Album;
use super::dates;
use super::person::{Person, Standing};
use super::world::World;
use crate::day_order;

/// The day a page is made for.
#[derive(Clone, Copy, Debug)]
pub struct Day<'a> {
    /// The person's own date, "2026-12-23".
    pub date: &'a str,
    /// The listening day, from `day_order::day_of`.
    pub number: i64,
}

/// An album picked for someone, and the artist of theirs that led to it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pick {
    pub album: usize,
    pub because: Option<usize>,
    pub score: f64,
}

/// How good an album is out of 1, by the critics and by how many know it. One
/// the critics passed over counts as a middling one.
pub fn quality(album: &Album) -> f64 {
    let critics = if album.score == 0 { 0.4 } else { ((album.standing() - 62.0) / 28.0).clamp(0.0, 1.0) };
    0.7 * critics + 0.3 * f64::from(album.popularity) / 100.0
}

/// An artist the person's own artists lead to.
struct Tie {
    artist: usize,
    strength: f64,
    because: usize,
}

/// A value's cube, multiplied out so both halves come to the same last digit.
fn cube(value: f64) -> f64 {
    value * value * value
}

/// How hard an artist pulls on those heard with them. The steep curve is what
/// lets the thirty artists somebody lives with outweigh seven hundred they
/// have a song by.
fn pull(known: &Standing) -> f64 {
    cube(known.weight)
}

/// How often a day's draw puts something ahead that is this good. As steep as
/// it is, a poor one never leads.
fn chance(quality: f64) -> f64 {
    cube(quality) * cube(quality)
}

/// Everyone heard with the person's artists, the most strongly drawn in first.
fn ties(world: &World, person: &Person) -> Vec<Tie> {
    let mut mine: Vec<(&usize, &Standing)> = person.artists.iter().collect();
    mine.sort_by_key(|(artist, _)| **artist);
    let mut found: HashMap<usize, (f64, usize, f64)> = HashMap::new();
    for (artist, known) in mine {
        for (other, how) in &world.catalog.artists[*artist].near {
            let share = pull(known) * f64::from(*how) / 99.0;
            let entry = found.entry(*other).or_insert((0.0, *artist, 0.0));
            entry.0 += share;
            if share > entry.2 {
                (entry.1, entry.2) = (*artist, share);
            }
        }
    }
    let mut ties: Vec<Tie> = found.into_iter().map(|(artist, (strength, because, _))| Tie { artist, strength, because }).collect();
    ties.sort_by(|a, b| b.strength.total_cmp(&a.strength).then(a.artist.cmp(&b.artist)));
    ties
}

/// Whether the person knows an artist well enough that offering them is not
/// news: an album of theirs in the library, a handful of songs or a score of
/// plays.
fn is_familiar(world: &World, person: &Person, artist: usize) -> bool {
    person.artists.get(&artist).is_some_and(|known| known.songs >= 5 || known.plays >= 20) || world.albums_of(artist).iter().any(|album| person.owned.contains_key(album))
}

/// The album of an artist's to offer today: one of their three best that are
/// out and not the person's already, the better ones more often.
fn choice(world: &World, person: &Person, artist: usize, day: &Day) -> Option<usize> {
    let mut best: Vec<usize> = world
        .albums_of(artist)
        .iter()
        .copied()
        .filter(|album| {
            let known = world.album(*album);
            known.kind.is_a_work() && !known.is_coming(day.date) && known.artists[0] == artist && person.may_be_offered(*album)
        })
        .collect();
    best.sort_by(|a, b| quality(world.album(*b)).total_cmp(&quality(world.album(*a))).then(a.cmp(b)));
    best.truncate(3);
    day_order::ordered(best, day.number, |album| world.album(*album).id.clone(), |album| chance(quality(world.album(*album)))).into_iter().next()
}

/// How many of the artists drawn in the hand is dealt from.
const DECK: usize = 160;
/// How often one artist of theirs may be the reason in a hand.
const SAME_REASON: usize = 3;

/// Albums by artists new to the person, one each, best first and a fresh hand
/// every day.
pub fn for_you(world: &World, person: &Person, day: &Day, most: usize) -> Vec<Pick> {
    let mut deck = Vec::new();
    let mut strongest = 0.0;
    for tie in ties(world, person) {
        if deck.len() == DECK {
            break;
        }
        if is_familiar(world, person, tie.artist) {
            continue;
        }
        let Some(album) = choice(world, person, tie.artist, day) else { continue };
        if deck.is_empty() {
            strongest = tie.strength;
        }
        let score = (tie.strength / strongest).sqrt() * (0.25 + 0.75 * quality(world.album(album)));
        deck.push(Pick { album, because: Some(tie.because), score });
    }
    let mut reasons: HashMap<Option<usize>, usize> = HashMap::new();
    let mut albums = HashSet::new();
    day_order::ordered(deck, day.number, |pick| world.album(pick.album).id.clone(), |pick| chance(pick.score))
        .into_iter()
        .filter(|pick| {
            let count = reasons.entry(pick.because).or_default();
            *count += 1;
            *count <= SAME_REASON && albums.insert(pick.album)
        })
        .take(most)
        .collect()
}

/// The fewest albums a shelf stands with.
pub const FEWEST: usize = 4;

/// Up to `shelves` artists played of late, each with albums by those heard
/// with them that are not in `shown`.
pub fn because(world: &World, person: &Person, day: &Day, shelves: usize, most: usize, shown: &HashSet<usize>) -> Vec<(usize, Vec<Pick>)> {
    let mut seeds: Vec<(usize, &Standing)> = person.artists.iter().map(|(artist, known)| (*artist, known)).filter(|(artist, _)| world.catalog.artists[*artist].near.len() >= 2 * FEWEST).collect();
    seeds.sort_by(|a, b| (b.1.recent.min(1), b.1.weight).partial_cmp(&(a.1.recent.min(1), a.1.weight)).unwrap_or(std::cmp::Ordering::Equal).then(a.0.cmp(&b.0)));
    seeds.truncate(12);
    let seeds = day_order::ordered(seeds, day.number, |(artist, _)| world.catalog.artists[*artist].id.clone(), |(_, known)| known.weight * f64::from(1 + known.recent));
    let mut shown = shown.clone();
    let mut found = Vec::new();
    for (artist, _) in seeds {
        if found.len() == shelves {
            break;
        }
        let mut picks: Vec<Pick> = world.catalog.artists[artist]
            .near
            .iter()
            .filter_map(|(other, how)| {
                let album = choice(world, person, *other, day).filter(|album| !shown.contains(album))?;
                Some(Pick { album, because: Some(artist), score: (f64::from(*how) / 99.0).sqrt() * (0.25 + 0.75 * quality(world.album(album))) })
            })
            .collect();
        picks.sort_by(|a, b| b.score.total_cmp(&a.score).then(a.album.cmp(&b.album)));
        let mut albums = HashSet::new();
        picks.retain(|pick| albums.insert(pick.album));
        picks.truncate(most);
        if picks.len() >= FEWEST {
            shown.extend(picks.iter().map(|pick| pick.album));
            found.push((artist, picks));
        }
    }
    found
}

/// The best album by each artist the person has albums of that is not among
/// them, with how many of the artist's they have and how many there are.
pub fn missing(world: &World, person: &Person, day: &Day, most: usize) -> Vec<(Pick, u32, u32)> {
    let mut found = Vec::new();
    for (artist, known) in &person.artists {
        let works: Vec<usize> = world.albums_of(*artist).iter().copied().filter(|album| world.album(*album).kind.is_a_work() && world.album(*album).artists[0] == *artist && !world.album(*album).is_coming(day.date)).collect();
        let have = works.iter().filter(|album| person.owned.contains_key(album)).count();
        if have == 0 {
            continue;
        }
        let best = works.iter().copied().filter(|album| person.may_be_offered(*album)).max_by(|a, b| quality(world.album(*a)).total_cmp(&quality(world.album(*b))).then(b.cmp(a)));
        if let Some(album) = best {
            found.push((Pick { album, because: Some(*artist), score: known.weight * quality(world.album(album)) }, have as u32, works.len() as u32));
        }
    }
    found.sort_by(|a, b| b.0.score.total_cmp(&a.0.score).then(a.0.album.cmp(&b.0.album)));
    let mut albums = HashSet::new();
    found.retain(|(pick, _, _)| albums.insert(pick.album));
    found.truncate(most);
    found
}

/// An artist's own records that are not in the person's library, the best
/// first, without those they said no to.
pub fn lacking(world: &World, person: &Person, artist: usize) -> Vec<usize> {
    let mut found: Vec<usize> = world
        .albums_of(artist)
        .iter()
        .copied()
        .filter(|album| world.album(*album).kind.is_a_work() && world.album(*album).artists[0] == artist && !person.owned.contains_key(album) && !person.dismissed.contains(album))
        .collect();
    found.sort_by(|a, b| quality(world.album(*b)).total_cmp(&quality(world.album(*a))).then(a.cmp(b)));
    found
}

/// The other albums of an album's artists, the newest first.
pub fn others(world: &World, album: usize) -> Vec<usize> {
    let mut found: Vec<usize> = world.album(album).artists.iter().flat_map(|artist| world.albums_of(*artist)).copied().filter(|other| *other != album).collect();
    found.sort_by(|a, b| world.album(*b).date.cmp(&world.album(*a).date).then(a.cmp(b)));
    found.dedup();
    found
}

/// The best album by everyone heard with `artists`, the closest and best
/// first. The same for everybody: what the person has is among them.
pub fn heard_with(world: &World, artists: &[usize], day: &Day, most: usize) -> Vec<usize> {
    let mut found: Vec<(f64, usize)> = Vec::new();
    for (other, how) in artists.iter().flat_map(|artist| &world.catalog.artists[*artist].near).filter(|(other, _)| !artists.contains(other)) {
        let works = world.albums_of(*other).iter().copied().filter(|album| world.album(*album).kind.is_a_work() && world.album(*album).artists[0] == *other && !world.album(*album).is_coming(day.date));
        let best = works.max_by(|a, b| quality(world.album(*a)).total_cmp(&quality(world.album(*b))).then(b.cmp(a)));
        if let Some(album) = best {
            found.push(((f64::from(*how) / 99.0).sqrt() * (0.25 + 0.75 * quality(world.album(album))), album));
        }
    }
    found.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)));
    let mut albums = HashSet::new();
    found.into_iter().map(|(_, album)| album).filter(|album| albums.insert(*album)).take(most).collect()
}

/// How long an album stays new.
const NEW: i64 = 120;

/// What the person's own artists have out lately, the newest first, and then
/// what they have announced, the soonest first.
pub fn from_yours(world: &World, person: &Person, day: &Day, most: usize) -> Vec<Pick> {
    let mut mine: Vec<(&usize, &Standing)> = person.artists.iter().filter(|(_, known)| known.songs > 0 || known.plays >= 3).collect();
    mine.sort_by_key(|(artist, _)| **artist);
    let mut found: Vec<(i64, Pick)> = Vec::new();
    let mut seen = HashSet::new();
    for (artist, known) in mine {
        for album in world.albums_of(*artist) {
            let Some(ahead) = dates::ahead(&world.album(*album).date, day.date) else { continue };
            if ahead >= -NEW && person.may_be_offered(*album) && seen.insert(*album) {
                found.push((ahead, Pick { album: *album, because: Some(*artist), score: known.weight }));
            }
        }
    }
    found.sort_by_key(|(ahead, pick)| (*ahead > 0, ahead.abs(), pick.album));
    found.into_iter().take(most).map(|(_, pick)| pick).collect()
}

/// How long today's album stays away once it has been shown, in days.
pub const RETURNS_AFTER: i64 = 90;

/// Today's album: the best the person's own music leads to that was not one
/// of `past`, the ids of those of the last ninety days. Without enough to go
/// by, the first of what people are reading about.
pub fn today(world: &World, person: &Person, day: &Day, past: &HashSet<String>) -> Option<Pick> {
    let fits = |album: usize| {
        let known = world.album(album);
        !past.contains(&known.id) && !known.art.is_empty() && (known.score >= 75 || known.score == 0 && known.popularity >= 60)
    };
    if person.is_known() {
        let mut pool = for_you(world, person, day, 40);
        pool.extend(missing(world, person, day, 12).into_iter().map(|(pick, _, _)| Pick { score: 0.6 * quality(world.album(pick.album)), ..pick }));
        pool.retain(|pick| fits(pick.album));
        let mut albums = HashSet::new();
        pool.retain(|pick| albums.insert(pick.album));
        let name = |pick: &Pick| format!("today {}", world.album(pick.album).id);
        if let Some(pick) = day_order::ordered(pool, day.number, name, |pick| cube(pick.score)).into_iter().next() {
            return Some(pick);
        }
    }
    let trending = world.catalog.lists.get("trending")?;
    trending
        .iter()
        .map(|placed| placed.album)
        .find(|album| fits(*album) && !world.album(*album).is_coming(day.date) && person.may_be_offered(*album))
        .map(|album| Pick { album, because: None, score: quality(world.album(album)) })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::discover::catalog::Placed;
    use crate::discover::person::sample::library;
    use crate::discover::world::sample::world;

    const DAY: Day = Day { date: "2026-12-23", number: 20_810 };

    fn ids(world: &World, picks: &[Pick]) -> Vec<String> {
        picks.iter().map(|pick| world.album(pick.album).id.clone()).collect()
    }

    #[test]
    fn s1_only_artists_new_to_them_are_for_them_and_each_has_a_reason() {
        let world = world();
        let person = Person::new(&world, &library());
        let picks = for_you(&world, &person, &DAY, 10);
        let artists: HashSet<usize> = picks.iter().map(|pick| world.album(pick.album).artists[0]).collect();
        assert_eq!(artists, HashSet::from([3, 5, 6, 7]));
        assert_eq!(picks.len(), 4);
        let finch = picks.iter().find(|pick| world.album(pick.album).artists[0] == 3).unwrap();
        assert_eq!(finch.because, Some(0));
        assert!(picks.iter().filter(|pick| pick.because == Some(4)).count() == 3);
        assert!(picks.iter().all(|pick| world.album(pick.album).kind.is_a_work()));
    }

    #[test]
    fn s2_the_hand_holds_for_a_day_and_changes_with_it() {
        let world = world();
        let person = Person::new(&world, &library());
        let hand = |number| ids(&world, &for_you(&world, &person, &Day { number, ..DAY }, 10));
        assert_eq!(hand(20_810), hand(20_810));
        assert!((20_811..20_830).any(|day| hand(day) != hand(20_810)));
    }

    #[test]
    fn s3_what_is_missing_says_how_much_is_there() {
        let world = world();
        let person = Person::new(&world, &library());
        let found: Vec<(String, u32, u32)> = missing(&world, &person, &DAY, 10).into_iter().map(|(pick, have, of)| (world.album(pick.album).id.clone(), have, of)).collect();
        assert_eq!(found, [("Q12".to_string(), 1, 2), ("Q52".to_string(), 1, 2), ("Q32".to_string(), 1, 2)]);
    }

    #[test]
    fn s4_a_no_and_a_wish_are_never_offered_again() {
        let world = world();
        let mut library = library();
        library.dismissed.insert("Q12".into());
        library.wanted.insert("Q52".into());
        let person = Person::new(&world, &library);
        assert_eq!(missing(&world, &person, &DAY, 10).len(), 1);
    }

    #[test]
    fn s5_today_is_picked_for_them_and_never_twice_in_a_season() {
        let mut catalog = world().catalog;
        catalog.albums.iter_mut().for_each(|album| album.art = "Music/aabbcc/x.jpg".into());
        let world = World::new(catalog, crate::discover::world::sample::KEYS);
        let person = Person::new(&world, &library());
        let first = today(&world, &person, &DAY, &HashSet::new()).unwrap();
        assert!(person.may_be_offered(first.album) && first.because.is_some());
        let past = HashSet::from([world.album(first.album).id.clone()]);
        assert_ne!(today(&world, &person, &DAY, &past).unwrap().album, first.album);
    }

    #[test]
    fn s6_without_music_today_is_what_people_read_about() {
        let mut catalog = world().catalog;
        catalog.albums.iter_mut().for_each(|album| album.art = "Music/aabbcc/x.jpg".into());
        let place = catalog.albums.iter().position(|album| album.id == "Q62").unwrap();
        catalog.lists.insert("trending".into(), vec![Placed { album: place, was: 0 }]);
        let world = World::new(catalog, crate::discover::world::sample::KEYS);
        let pick = today(&world, &Person::default(), &DAY, &HashSet::new()).unwrap();
        assert_eq!((pick.album, pick.because), (place, None));
        assert!(for_you(&world, &Person::default(), &DAY, 10).is_empty());
    }

    #[test]
    fn s7_new_from_theirs_is_out_first_and_then_to_come() {
        let mut catalog = world().catalog;
        let album = |id: &str, artist, date: &str| Album { id: id.into(), title: id.into(), artists: vec![artist], date: date.into(), ..Album::default() };
        catalog.albums.extend([album("N1", 0, "2026-11-01"), album("N2", 1, "2027-02-01"), album("N3", 0, "2026-12-20"), album("N4", 0, "2027-01-10"), album("N5", 7, "2026-12-20"), album("N6", 0, "2026-07-01")]);
        let world = World::new(catalog, crate::discover::world::sample::KEYS);
        let person = Person::new(&world, &library());
        assert_eq!(ids(&world, &from_yours(&world, &person, &DAY, 10)), ["N3", "N1", "N4", "N2"]);
    }
}
