//! Puts out what changes every day: the feed laid over the catalogue, the
//! charts of every country and the details of every album.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::Path;

use flaccy_library::discover::KEYS;
use flaccy_shared::discover::album::{Artist, Genre};
use flaccy_shared::discover::catalog::{Catalog, Placed};
use flaccy_shared::discover::details::{shard, AlbumDetails, Shard};
use flaccy_shared::discover::world::World;

use crate::catalogue::{fame, row, usual_genres};
use crate::charts::{self, cut};
use crate::gather::say;
use crate::readers::{worth, Readers, Week};
use crate::state::{Result, State};
use crate::whole::Whole;
use crate::{genres, inspect, news, out};

/// How many albums the ranking of what people read about holds.
const TRENDING: usize = 100;
/// How many times as many as read about its artist may read about an album:
/// more than this and something other than the album is being read about.
const ABOVE_ARTIST: f64 = 1.5;

/// An album the day has to do with: the id it goes by, its readers' page and
/// its artist's.
struct Watched {
    id: String,
    page: String,
    artist_page: String,
}

impl Watched {
    /// `None` for an album that has only a section of an article: a film in
    /// the news does not make its soundtrack the talk of the week.
    fn new(id: String, album: &Whole) -> Option<Self> {
        (!album.page.is_empty() && !album.is_a_part).then(|| Self { id, page: album.page.clone(), artist_page: album.artist_page.clone() })
    }
}

/// Writes the feed, the charts and the details into `folder` for the catalogue
/// that is in it.
pub fn write(state: &State, folder: &Path, date: &str) -> Result<()> {
    let catalogue = read_catalogue(folder)?;
    let colours = crate::gather::colours(state)?;
    let readers = Readers::stored(state)?;
    let places: HashMap<String, usize> = catalogue.places().into_iter().map(|(id, place)| (id.to_string(), place)).collect();
    let all: Vec<Whole> = inspect::stored(state, usize::MAX)?.into_iter().filter(|album| places.contains_key(&format!("Q{}", album.item))).collect();
    let news = news::wholes(state, date)?;
    say(&format!("{} albums of the catalogue and {} that are news", all.len(), news.len()));

    let mut fames: Vec<f64> = all.iter().map(|album| fame(album, &readers)).collect();
    fames.sort_by(|a, b| b.total_cmp(a));
    let mut world = catalogue.clone();
    world.date = date.into();
    world.lists.clear();
    world.merge(rows(&catalogue, &news, &readers, &fames, &colours));

    let watched = all
        .iter()
        .filter_map(|album| Watched::new(format!("Q{}", album.item), album))
        .chain(news.iter().filter_map(|(id, album)| Watched::new(id.clone(), album)))
        .collect::<Vec<_>>();
    let trending = trending(&world, &watched, &readers);
    let mut used: Vec<usize> = trending.iter().map(|placed| placed.album).collect();
    let known = world.places();
    used.extend(news.iter().filter_map(|(id, _)| known.get(id.as_str()).copied()));
    world.lists.insert("trending".into(), trending);
    let feed = out::write(folder, out::FEED, &cut(&world, &used).encoded())?;

    world.lists.clear();
    let world = World::new(world, KEYS);
    let charts: Vec<(String, String)> = charts::built(state, &world, &colours)?.into_iter().map(|(country, catalog)| (country.to_string(), catalog.encoded())).collect();
    let (countries, charts) = (charts.len(), out::write_all(folder, out::CHARTS, &charts)?);

    let mut details: HashMap<String, AlbumDetails> = all.into_iter().map(|album| (format!("Q{}", album.item), album.details)).collect();
    details.extend(news.into_iter().map(|(id, album)| (id, album.details)));
    let albums = details.len();
    let details = out::write_all(folder, out::ALBUMS, &shards(details)?)?;
    say(&format!("a feed of {feed} bytes, {countries} countries in {charts} bytes, the details of {albums} albums in {details} bytes"));
    Ok(())
}

pub fn read_catalogue(folder: &Path) -> Result<Catalog> {
    Catalog::decoded(&out::read(folder, out::CATALOG)?).ok_or("the catalogue does not read".into())
}

/// The lines of the albums that are news, filed under the catalogue's genres
/// and known as well as its albums of the same fame are.
fn rows(catalogue: &Catalog, news: &[(String, Whole)], readers: &Readers, fames: &[f64], colours: &HashMap<String, u32>) -> Catalog {
    let mut common: HashMap<String, usize> = HashMap::new();
    catalogue.albums.iter().flat_map(|album| &album.genres).for_each(|genre| *common.entry(catalogue.genres[*genre].name.clone()).or_default() += 1);
    common.values_mut().for_each(|count| *count = (*count).max(genres::FEWEST));
    let usual = usual_names(catalogue);
    let known: HashMap<&str, &Artist> = catalogue.artists.iter().map(|artist| (artist.id.as_str(), artist)).collect();
    let mut part = Catalog::default();
    let mut filed: HashMap<String, usize> = HashMap::new();
    let mut artists: HashMap<String, usize> = HashMap::new();
    for (id, album) in news {
        let named = Some(genres::chosen(&album.genres, &common, 4)).filter(|names| !names.is_empty());
        let genres = named
            .or_else(|| album.artists.first().and_then(|artist| usual.get(artist.id.as_str())).cloned())
            .unwrap_or_default()
            .into_iter()
            .map(|name| {
                *filed.entry(name.clone()).or_insert_with(|| {
                    part.genres.push(Genre { family: genres::family(&name), name });
                    part.genres.len() - 1
                })
            })
            .collect();
        let mine = album
            .artists
            .iter()
            .map(|artist| {
                *artists.entry(artist.id.clone()).or_insert_with(|| {
                    part.artists.push(match known.get(artist.id.as_str()) {
                        Some(known) => Artist { near: Vec::new(), ..(*known).clone() },
                        None => Artist { id: artist.id.clone(), name: artist.name.clone(), ..Artist::default() },
                    });
                    part.artists.len() - 1
                })
            })
            .collect();
        let worth = fame(album, readers);
        let above = fames.partition_point(|fame| *fame > worth);
        let popularity = 100 - (100 * above / fames.len().max(1)).min(99) as u32;
        let row = row(album, mine, &part.artists, genres, popularity, colours);
        part.albums.push(flaccy_shared::discover::album::Album { id: id.clone(), ..row });
    }
    part
}

/// What each artist of the catalogue mostly makes, by their MusicBrainz id.
fn usual_names(catalogue: &Catalog) -> HashMap<&str, Vec<String>> {
    let named = |genres: Vec<usize>| genres.into_iter().map(|genre| catalogue.genres[genre].name.clone()).collect();
    usual_genres(catalogue).into_iter().map(|(artist, genres)| (catalogue.artists[artist].id.as_str(), named(genres))).collect()
}

/// The albums most read about in the last seven days, the first of each
/// artist's and each with the place it had a week before.
fn trending(world: &Catalog, watched: &[Watched], readers: &Readers) -> Vec<Placed> {
    let Some(latest) = readers.latest() else { return Vec::new() };
    let places = world.places();
    let ranked = |last: i64| -> Vec<usize> {
        let mut seen = HashSet::new();
        let mut found: Vec<(f64, usize)> = watched
            .iter()
            .filter_map(|album| {
                let place = *places.get(album.id.as_str())?;
                let has_cover = !world.albums[place].art.is_empty();
                let week = believable(readers.week(&album.page, last), readers.week(&album.artist_page, last));
                (has_cover && week.now >= 200.0 && seen.insert(place)).then(|| (worth(week), place))
            })
            .collect();
        found.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)));
        first_of_each(world, found.into_iter().map(|(_, place)| place))
    };
    let before: HashMap<usize, u32> = ranked(latest - 7).into_iter().take(2 * TRENDING).enumerate().map(|(place, album)| (album, place as u32 + 1)).collect();
    ranked(latest).into_iter().take(TRENDING).map(|album| Placed { album, was: before.get(&album).copied().unwrap_or(0) }).collect()
}

/// The albums whose artist has none before them, so one artist in the news
/// does not fill a list.
fn first_of_each(world: &Catalog, albums: impl Iterator<Item = usize>) -> Vec<usize> {
    let mut seen = HashSet::new();
    albums.filter(|place| world.albums[*place].artists.first().is_none_or(|artist| seen.insert(*artist))).collect()
}

/// An album's readers, no more of them than read about its artist and half as
/// many again. An artist nobody counted says nothing.
fn believable(album: Week, artist: Week) -> Week {
    if artist.now == 0.0 { album } else { Week { now: album.now.min(ABOVE_ARTIST * artist.now), ..album } }
}

fn shards(details: HashMap<String, AlbumDetails>) -> Result<Vec<(String, String)>> {
    let mut shards: BTreeMap<String, Shard> = BTreeMap::new();
    for (id, details) in details {
        shards.entry(shard(&id)).or_default().albums.insert(id, details);
    }
    shards.into_iter().map(|(name, shard)| Ok((name, serde_json::to_string(&shard).map_err(|e| e.to_string())?))).collect()
}

#[cfg(test)]
mod tests {
    use flaccy_shared::discover::album::Album;

    use super::*;

    #[test]
    fn an_album_is_not_read_about_more_than_its_artist_allows() {
        let week = |now| Week { now, usual: 70.0 };
        assert_eq!(believable(week(9_000.0), week(1_000.0)).now, 1_500.0);
        assert_eq!(believable(week(900.0), week(1_000.0)).now, 900.0);
        assert_eq!(believable(week(9_000.0), week(0.0)).now, 9_000.0);
    }

    #[test]
    fn an_artist_in_the_news_has_one_place() {
        let by = |artists: Vec<usize>| Album { artists, ..Album::default() };
        let world = Catalog { albums: vec![by(vec![4]), by(vec![4, 2]), by(vec![2]), by(vec![]), by(vec![])], ..Catalog::default() };
        assert_eq!(first_of_each(&world, [1, 0, 2, 3, 4].into_iter()), [1, 2, 3, 4]);
    }

    #[test]
    fn details_are_spread_by_their_id() {
        let details = HashMap::from([("Q130000000".to_string(), AlbumDetails { about: "It.".into(), ..AlbumDetails::default() })]);
        assert_eq!(shards(details).unwrap(), [("3b4".to_string(), r#"{"albums":{"Q130000000":{"about":"It."}}}"#.to_string())]);
    }
}
