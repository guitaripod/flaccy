//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverFilter.swift`.
//!
//! The one set of filters and sorts every grid of Discover shares, with how
//! many albums each choice would leave, so none leads to an empty page.

use std::collections::HashMap;

use super::album::{Family, Kind};
use super::person::{Person, Place};
use super::world::World;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Sort {
    /// As the shelf has them.
    #[default]
    Listed,
    BestReviewed,
    BestKnown,
    Newest,
    Oldest,
}

impl Sort {
    pub const ALL: [Sort; 5] = [Sort::Listed, Sort::BestReviewed, Sort::BestKnown, Sort::Newest, Sort::Oldest];
}

/// The scores the filter offers to start at.
pub const SCORES: [u32; 4] = [70, 80, 85, 90];

/// What a grid is narrowed to. An empty one leaves everything.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Filter {
    pub family: Option<Family>,
    /// A genre by its place in the catalogue.
    pub genre: Option<usize>,
    pub decade: Option<i32>,
    /// The least the critics must have given, 0 for no limit.
    pub score: u32,
    pub kind: Option<Kind>,
    pub hides_owned: bool,
}

impl Filter {
    /// How many of its parts are set, which the button says.
    pub fn count(&self) -> usize {
        [self.family.is_some() || self.genre.is_some(), self.decade.is_some(), self.score > 0, self.kind.is_some(), self.hides_owned].into_iter().filter(|is_set| *is_set).count()
    }

    pub fn takes(&self, world: &World, person: &Person, place: usize) -> bool {
        let album = world.album(place);
        world.is_in(place, self.family)
            && self.genre.is_none_or(|genre| album.genres.contains(&genre))
            && self.decade.is_none_or(|decade| album.decade() == decade)
            && (self.score == 0 || album.score >= self.score)
            && self.kind.is_none_or(|kind| album.kind == kind)
            && !(self.hides_owned && person.place(world, place) == Place::Owned)
    }

    /// The albums it leaves of `albums`, sorted.
    pub fn applied(&self, world: &World, person: &Person, albums: &[usize], sort: Sort) -> Vec<usize> {
        let mut left: Vec<usize> = albums.iter().copied().filter(|album| self.takes(world, person, *album)).collect();
        let known = |album: &usize| std::cmp::Reverse(world.album(*album).popularity);
        match sort {
            Sort::Listed => {}
            Sort::BestReviewed => left.sort_by(|a, b| world.album(*b).standing().total_cmp(&world.album(*a).standing()).then(known(a).cmp(&known(b))).then(a.cmp(b))),
            Sort::BestKnown => left.sort_by_key(|album| (known(album), *album)),
            Sort::Newest => left.sort_by(|a, b| world.album(*b).date.cmp(&world.album(*a).date).then(known(a).cmp(&known(b))).then(a.cmp(b))),
            Sort::Oldest => left.sort_by(|a, b| (world.album(*a).date.is_empty(), &world.album(*a).date).cmp(&(world.album(*b).date.is_empty(), &world.album(*b).date)).then(known(a).cmp(&known(b))).then(a.cmp(b))),
        }
        left
    }

    /// The families there are with how many albums each would leave, the
    /// largest first. The rest of the filter holds.
    pub fn families(&self, world: &World, person: &Person, albums: &[usize]) -> Vec<(Family, usize)> {
        let open = Self { family: None, genre: None, ..self.clone() };
        counted(albums.iter().filter(|album| open.takes(world, person, **album)).flat_map(|album| world.families(*album)))
    }

    /// The genres of its family there are, the largest first.
    pub fn genres(&self, world: &World, person: &Person, albums: &[usize]) -> Vec<(usize, usize)> {
        let open = Self { genre: None, ..self.clone() };
        counted(albums.iter().filter(|album| open.takes(world, person, **album)).flat_map(|album| world.album(*album).genres.clone()).filter(|genre| self.family.is_none() || world.catalog.genres[*genre].family == self.family))
    }

    /// The decades there are, the latest first.
    pub fn decades(&self, world: &World, person: &Person, albums: &[usize]) -> Vec<(i32, usize)> {
        let open = Self { decade: None, ..self.clone() };
        let mut found = counted(albums.iter().filter(|album| open.takes(world, person, **album)).map(|album| world.album(*album).decade()).filter(|decade| *decade > 0));
        found.sort_by_key(|(decade, _)| std::cmp::Reverse(*decade));
        found
    }

    pub fn kinds(&self, world: &World, person: &Person, albums: &[usize]) -> Vec<(Kind, usize)> {
        let open = Self { kind: None, ..self.clone() };
        let mut found = counted(albums.iter().filter(|album| open.takes(world, person, **album)).map(|album| world.album(*album).kind));
        found.sort_by_key(|(kind, _)| *kind);
        found
    }
}

fn counted<T: Copy + Ord + std::hash::Hash>(all: impl Iterator<Item = T>) -> Vec<(T, usize)> {
    let mut counts: HashMap<T, usize> = HashMap::new();
    all.for_each(|one| *counts.entry(one).or_default() += 1);
    let mut counts: Vec<(T, usize)> = counts.into_iter().collect();
    counts.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    counts
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::discover::person::sample::library;
    use crate::discover::world::sample::world;

    #[test]
    fn f1_a_grid_is_narrowed_and_every_choice_says_what_it_leaves() {
        let world = world();
        let person = Person::new(&world, &library());
        let all: Vec<usize> = (0..world.catalog.albums.len()).collect();
        let none = Filter::default();
        assert_eq!((none.count(), none.applied(&world, &person, &all, Sort::Listed).len()), (0, 24));
        assert_eq!(none.families(&world, &person, &all), [(Family::Rock, 12), (Family::Jazz, 12)]);
        assert_eq!(none.decades(&world, &person, &all), [(1990, 8), (1980, 8), (1970, 8)]);
        assert_eq!(none.kinds(&world, &person, &all), [(Kind::Album, 16), (Kind::Live, 8)]);
        let jazz = Filter { family: Some(Family::Jazz), decade: Some(1980), score: 90, hides_owned: true, ..Filter::default() };
        let left: Vec<&str> = jazz.applied(&world, &person, &all, Sort::BestReviewed).into_iter().map(|album| world.album(album).id.as_str()).collect();
        assert_eq!((jazz.count(), left), (4, vec!["Q82", "Q72", "Q62"]));
        assert_eq!(jazz.genres(&world, &person, &all), [(1, 3)]);
        assert_eq!(jazz.decades(&world, &person, &all), [(1990, 4), (1980, 3), (1970, 1)]);
    }

    #[test]
    fn f2_only_what_is_whole_is_hidden_as_owned() {
        let world = world();
        let person = Person::new(&world, &library());
        let all: Vec<usize> = (0..world.catalog.albums.len()).collect();
        let hidden = Filter { hides_owned: true, ..Filter::default() };
        assert_eq!(hidden.applied(&world, &person, &all, Sort::Listed).len(), 20);
    }

    #[test]
    fn f3_sorts_by_date_both_ways() {
        let world = world();
        let all: Vec<usize> = (0..world.catalog.albums.len()).collect();
        let first = |sort| world.album(Filter::default().applied(&world, &Person::default(), &all, sort)[0]).id.clone();
        assert_eq!((first(Sort::Newest).as_str(), first(Sort::Oldest).as_str(), first(Sort::BestKnown).as_str()), ("Q83", "Q11", "Q11"));
    }
}
