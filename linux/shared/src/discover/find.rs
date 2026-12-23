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
    /// answer `text`. An album whose artist alone answers comes after those
    /// whose title does, the artist's best known first.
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
                Some((query.rank(&album.title, &[&album.credit, &album.also])?, std::cmp::Reverse(album.popularity), place))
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
    use crate::discover::world::sample::world;

    #[test]
    fn n1_a_title_comes_before_an_artist_and_the_better_known_first() {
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
}
