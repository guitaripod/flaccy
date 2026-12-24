//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverFind.swift`.
//!
//! Search over the catalogue on the device: albums and artists by the rules
//! the library is searched by, how well a name answers first and how well known
//! it is after that.

use super::world::World;
use crate::library_search::{haystack, Query, Rank};

/// What the catalogue is searched in, folded once.
pub struct Finder {
    albums: Vec<String>,
    artists: Vec<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Found {
    pub artists: Vec<usize>,
    pub albums: Vec<usize>,
}

impl Finder {
    pub fn new(world: &World) -> Self {
        Self {
            albums: world.catalog.albums.iter().map(|album| haystack(&[&album.title, &album.credit, &album.also])).collect(),
            artists: world.catalog.artists.iter().map(|artist| haystack(&[&artist.name, &artist.also])).collect(),
        }
    }

    /// Up to `artists` artists who have albums here and `albums` albums that
    /// answer `text`. An album answers as well as its title or its artist
    /// does, whichever answers better, and the better known comes first: an
    /// artist's name finds their best known albums before a box set that
    /// carries the name.
    pub fn found(&self, world: &World, text: &str, artists: usize, albums: usize) -> Found {
        let query = Query::new(text);
        if query.is_empty() {
            return Found::default();
        }
        let mut named: Vec<(Rank, std::cmp::Reverse<u32>, usize)> = matching(&self.artists, &query)
            .filter(|place| !world.albums_of(*place).is_empty())
            .filter_map(|place| {
                let artist = &world.catalog.artists[place];
                Some((query.rank(&artist.name, &[&artist.also])?, std::cmp::Reverse(world.popularity(place)), place))
            })
            .collect();
        named.sort_unstable();
        let mut titled: Vec<(Rank, std::cmp::Reverse<u32>, usize)> = matching(&self.albums, &query)
            .filter_map(|place| {
                let album = world.album(place);
                let ranks = [query.rank(&album.title, &[&album.credit, &album.also]), query.rank(&album.credit, &[])];
                Some((ranks.into_iter().flatten().min()?, std::cmp::Reverse(album.popularity), place))
            })
            .collect();
        titled.sort_unstable();
        Found { artists: named.into_iter().take(artists).map(|(_, _, place)| place).collect(), albums: titled.into_iter().take(albums).map(|(_, _, place)| place).collect() }
    }
}

fn matching<'a>(rows: &'a [String], query: &'a Query) -> impl Iterator<Item = usize> + 'a {
    rows.iter().enumerate().filter(|(_, row)| query.matches_haystack(row)).map(|(place, _)| place)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::discover::album::Album;
    use crate::discover::world::sample::{world, KEYS};

    #[test]
    fn n1_the_better_answer_comes_first_and_then_the_better_known() {
        let world = world();
        let finder = Finder::new(&world);
        let ids = |text: &str| finder.found(&world, text, 5, 4).albums.into_iter().map(|place| world.album(place).id.clone()).collect::<Vec<_>>();
        assert_eq!(ids("second"), ["Q12", "Q22", "Q32", "Q42"]);
        assert_eq!(ids("rook third"), ["Q13"]);
        assert_eq!(ids("  "), Vec::<String>::new());
        assert_eq!(ids("nothing"), Vec::<String>::new());
        assert_eq!(finder.found(&world, "e", 9, 0).artists, [5, 1, 2, 7]);
        assert_eq!(finder.found(&world, "ye", 9, 0).artists, [7]);
    }

    #[test]
    fn n2_an_artists_name_finds_their_best_known_albums_before_a_box_set_that_carries_it() {
        let mut catalog = world().catalog;
        for album in catalog.albums.iter_mut().filter(|album| album.credit == "Rook") {
            album.title = album.title.replace(" Rook", "");
        }
        catalog.albums.push(Album { id: "box".into(), title: "Rook: The Box".into(), credit: "Rook".into(), artists: vec![0], popularity: 5, ..Album::default() });
        let world = World::new(catalog, KEYS);
        let found = Finder::new(&world).found(&world, "rook", 5, 9).albums;
        assert_eq!(found.iter().map(|place| world.album(*place).id.as_str()).collect::<Vec<_>>(), ["Q11", "Q12", "Q13", "box"]);
    }
}
