//! A wall of albums, what it is a wall of, and what its filters leave of it.
//! Mirrors `DiscoverWallModel` of the Apple clients.

use std::collections::{HashMap, HashSet};

use super::album::{Family, Kind};
use super::copy;
use super::filter::{Filter, Sort};
use super::person::{Person, Place};
use super::shelves::{self, Card, Leads, Move, ShelfKind, IN_ALL};
use super::taste::Day;
use super::world::World;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Wall {
    Shelf(ShelfKind),
    /// A prize, by its place in the catalogue's list.
    Prize(usize),
    Decade(i32),
    /// Everything by an artist, by place in the catalogue.
    Artist(usize),
    Everything,
}

impl From<Leads> for Wall {
    fn from(leads: Leads) -> Self {
        match leads {
            Leads::Prize(place) => Wall::Prize(place),
            Leads::Decade(decade) => Wall::Decade(decade),
        }
    }
}

impl Wall {
    /// The shelf whose words the cards speak in.
    pub fn shelf(self) -> Option<ShelfKind> {
        match self {
            Wall::Shelf(kind) => Some(kind),
            _ => None,
        }
    }

    pub fn title(self, world: &World) -> String {
        match self {
            Wall::Shelf(kind) => copy::shelf_title(kind, world),
            Wall::Prize(place) => copy::door_title(Leads::Prize(place), world),
            Wall::Decade(decade) => copy::decade(decade),
            Wall::Artist(place) => world.catalog.artists[place].name.clone(),
            Wall::Everything => copy::BROWSE_ALL.into(),
        }
    }

    /// Every card of it, in its own order.
    pub fn cards(self, world: &World, person: &Person, day: &Day) -> Vec<Card> {
        let plain = |album| Card { album, ..Card::default() };
        match self {
            Wall::Shelf(kind) => shelves::shelf(world, person, day, kind, None, IN_ALL, &HashSet::new()).cards,
            Wall::Prize(place) => world.catalog.prizes[place].albums.iter().copied().map(plain).collect(),
            Wall::Decade(decade) => {
                shelves::of_decade(world, day, decade, None).into_iter().enumerate().map(|(at, album)| Card { rank: at as u32 + 1, ..plain(album) }).collect()
            }
            Wall::Artist(place) => world.albums_of(place).iter().copied().map(plain).collect(),
            Wall::Everything => (0..world.catalog.albums.len()).map(plain).collect(),
        }
    }

    /// How many albums there are, and of a prize how many of them the person
    /// has. `all` is the wall unfiltered, `left` how many its filters leave.
    pub fn summary(self, world: &World, person: &Person, all: &[Card], left: usize) -> String {
        match self {
            Wall::Prize(_) => copy::owned_of(all.iter().filter(|card| person.place(world, card.album) == Place::Owned).count(), all.len()),
            _ => copy::albums(left),
        }
    }
}

/// What the filters offer, each with how many albums it would leave.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Choices {
    pub families: Vec<(Family, usize)>,
    pub genres: Vec<(usize, usize)>,
    pub decades: Vec<(i32, usize)>,
    pub kinds: Vec<(Kind, usize)>,
}

/// A wall as its filters leave it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Hung {
    pub cards: Vec<Card>,
    pub choices: Choices,
}

/// The cards the filter leaves of `all`. Sorted another way or narrowed, a
/// ranking's numbers would say something untrue, so they go.
pub fn hung(all: &[Card], world: &World, person: &Person, filter: &Filter, sort: Sort) -> Hung {
    let albums: Vec<usize> = all.iter().map(|card| card.album).collect();
    let mut by_album: HashMap<usize, Card> = HashMap::with_capacity(all.len());
    for card in all {
        by_album.entry(card.album).or_insert(*card);
    }
    let is_whole = filter.count() == 0 && sort == Sort::Listed;
    let cards = filter
        .applied(world, person, &albums, sort)
        .into_iter()
        .filter_map(|album| by_album.get(&album).copied())
        .map(|card| if is_whole { card } else { Card { rank: 0, moved: Move::Unsaid, ..card } })
        .collect();
    let choices = Choices {
        families: filter.families(world, person, &albums),
        genres: filter.genres(world, person, &albums),
        decades: filter.decades(world, person, &albums),
        kinds: filter.kinds(world, person, &albums),
    };
    Hung { cards, choices }
}

#[cfg(test)]
mod tests {
    use super::super::person::sample::library;
    use super::super::world::sample::world;
    use super::*;

    const DAY: Day = Day { date: "2026-12-24", number: 20_811 };

    #[test]
    fn w1_everything_holds_the_whole_catalogue_and_says_how_many() {
        let world = world();
        let person = Person::new(&world, &library());
        let all = Wall::Everything.cards(&world, &person, &DAY);
        assert_eq!(all.len(), world.catalog.albums.len());
        let hung = hung(&all, &world, &person, &Filter::default(), Sort::Listed);
        assert_eq!(hung.cards, all);
        assert_eq!(Wall::Everything.summary(&world, &person, &all, hung.cards.len()), copy::albums(all.len()));
        assert_eq!(Wall::Everything.title(&world), "Browse All");
    }

    #[test]
    fn w2_a_ranking_narrowed_or_sorted_another_way_loses_its_numbers() {
        let world = world();
        let person = Person::new(&world, &library());
        let all: Vec<Card> = (0..3).map(|album| Card { album, rank: album as u32 + 1, moved: Move::New, ..Card::default() }).collect();
        let numbered = |filter: &Filter, sort| hung(&all, &world, &person, filter, sort).cards.iter().any(|card| card.rank > 0 || card.moved != Move::Unsaid);
        assert!(numbered(&Filter::default(), Sort::Listed));
        assert!(!numbered(&Filter::default(), Sort::Newest));
        assert!(!numbered(&Filter { hides_owned: true, ..Filter::default() }, Sort::Listed));
    }

    #[test]
    fn w3_an_artists_wall_is_named_for_them() {
        let world = world();
        assert_eq!(Wall::Artist(0).title(&world), world.catalog.artists[0].name);
        assert_eq!(Wall::from(Leads::Decade(1990)), Wall::Decade(1990));
        assert_eq!(Wall::Shelf(ShelfKind::Gems).shelf(), Some(ShelfKind::Gems));
        assert_eq!(Wall::Everything.shelf(), None);
    }
}
