//! Lists: album lists, random songs, search and the starred collection.

use std::cmp::Reverse;
use std::collections::BTreeMap;

use flaccy_shared::library_search::{Query, Rank};
use rand::seq::{IndexedRandom, SliceRandom};
use serde_json::{json, Value};

use super::model::{album_is_starred, album_last_played, album_play_count, album_value, song_value};
use super::userview::UserView;
use super::{one, Call, Fields};
use crate::catalog::{Album, Catalog, Song, WantedGenre};
use crate::error::ApiError;

const MAX_PAGE: usize = 500;
const DEFAULT_ALBUM_PAGE: usize = 10;
const DEFAULT_SEARCH_PAGE: usize = 20;
const DEFAULT_GENRE_PAGE: usize = 10;

fn page_size(call: &Call<'_>, name: &str, default: usize) -> usize {
    call.params
        .int(name)
        .map(|size| size.clamp(0, MAX_PAGE as i64) as usize)
        .unwrap_or(default)
}

fn offset_of(call: &Call<'_>, name: &str) -> usize {
    call.params.int(name).map(|offset| offset.max(0) as usize).unwrap_or(0)
}

fn paged<T>(items: Vec<T>, offset: usize, size: usize) -> Vec<T> {
    items.into_iter().skip(offset).take(size).collect()
}

/// `getAlbumList2`: albums of one `type`, paged by `size` (at most 500) and `offset`.
pub(super) fn album_list(call: &Call<'_>) -> Result<Fields, ApiError> {
    let kind = call.require("type")?;
    let size = page_size(call, "size", DEFAULT_ALBUM_PAGE);
    let offset = offset_of(call, "offset");
    let catalog = call.state.catalog();
    let mut albums: Vec<&Album> = catalog.albums().iter().collect();
    match kind {
        "random" => albums.shuffle(&mut rand::rng()),
        "newest" => albums.sort_by_key(|album| Reverse(album.created)),
        "frequent" => {
            albums.retain(|album| album_play_count(&catalog, &call.view, album) > 0);
            albums.sort_by_key(|album| Reverse(album_play_count(&catalog, &call.view, album)));
        }
        "recent" => {
            albums.retain(|album| album_last_played(&catalog, &call.view, album).is_some());
            albums.sort_by_key(|album| Reverse(album_last_played(&catalog, &call.view, album)));
        }
        "alphabeticalByName" => albums.sort_by_key(|album| album.title.to_lowercase()),
        "alphabeticalByArtist" => {
            albums.sort_by_key(|album| (album.artist.to_lowercase(), album.title.to_lowercase()))
        }
        "starred" => albums.retain(|album| album_is_starred(&catalog, &call.view, album)),
        "byYear" => by_year(call, &mut albums)?,
        "byGenre" => {
            let genre = WantedGenre::new(call.require("genre")?);
            albums.retain(|album| genre.is_of(album));
        }
        other => {
            return Err(ApiError::bad_parameter(
                call.method,
                "type",
                other,
                "use random, newest, frequent, recent, alphabeticalByName, alphabeticalByArtist, starred, byYear or byGenre",
            ))
        }
    }
    let listed: Vec<Value> = paged(albums, offset, size)
        .into_iter()
        .map(|album| album_value(&catalog, &call.view, album))
        .collect();
    Ok(one("albumList2", albums_object(listed)))
}

fn albums_object(listed: Vec<Value>) -> Value {
    if listed.is_empty() {
        json!({})
    } else {
        json!({"album": listed})
    }
}

fn by_year(call: &Call<'_>, albums: &mut Vec<&Album>) -> Result<(), ApiError> {
    let from = call
        .params
        .int("fromYear")
        .ok_or_else(|| ApiError::missing_parameter(call.method, "fromYear"))?;
    let to = call
        .params
        .int("toYear")
        .ok_or_else(|| ApiError::missing_parameter(call.method, "toYear"))?;
    let (low, high) = (from.min(to), from.max(to));
    albums.retain(|album| album.year.is_some_and(|year| (low..=high).contains(&year)));
    albums.sort_by_key(|album| (album.year, album.title.to_lowercase()));
    if from > to {
        albums.reverse();
    }
    Ok(())
}

/// `getRandomSongs`: up to `size` (at most 500) songs, optionally of one genre and year range.
pub(super) fn random_songs(call: &Call<'_>) -> Fields {
    let size = page_size(call, "size", DEFAULT_ALBUM_PAGE);
    let genre = call.params.get("genre").filter(|genre| !genre.is_empty()).map(WantedGenre::new);
    let from = call.params.int("fromYear");
    let to = call.params.int("toYear");
    let catalog = call.state.catalog();
    let candidates: Vec<&Song> = catalog
        .songs_in_order()
        .filter(|song| {
            let album = catalog.album(&song.album_id);
            let genre_ok = genre.as_ref().is_none_or(|wanted| album.is_some_and(|album| wanted.is_of(album)));
            let year = album.and_then(|album| album.year);
            let from_ok = from.is_none_or(|from| year.is_some_and(|year| year >= from));
            let to_ok = to.is_none_or(|to| year.is_some_and(|year| year <= to));
            genre_ok && from_ok && to_ok
        })
        .collect();
    let chosen: Vec<Value> = candidates
        .choose_multiple(&mut rand::rng(), size)
        .map(|song| song_value(&catalog, &call.view, song))
        .collect();
    one("randomSongs", songs_object(chosen))
}

/// `getGenres`: every genre of the library by name, with how many songs and albums carry it.
pub(super) fn genres(call: &Call<'_>) -> Fields {
    let catalog = call.state.catalog();
    let mut counted: BTreeMap<&str, (&str, usize, usize)> = BTreeMap::new();
    for album in catalog.albums() {
        for genre in &album.genres {
            let (_, songs, albums) = counted.entry(&genre.key).or_insert((&genre.name, 0, 0));
            *songs += album.songs.len();
            *albums += 1;
        }
    }
    let listed: Vec<Value> = counted
        .into_values()
        .map(|(name, songs, albums)| json!({"value": name, "songCount": songs, "albumCount": albums}))
        .collect();
    one("genres", if listed.is_empty() { json!({}) } else { json!({"genre": listed}) })
}

/// `getSongsByGenre`: the songs of one `genre` in album order, paged by `count` (at most 500) and `offset`.
pub(super) fn songs_by_genre(call: &Call<'_>) -> Result<Fields, ApiError> {
    let genre = WantedGenre::new(call.require("genre")?);
    let catalog = call.state.catalog();
    let listed: Vec<Value> = catalog
        .albums()
        .iter()
        .filter(|album| genre.is_of(album))
        .flat_map(|album| catalog.album_songs(album))
        .skip(offset_of(call, "offset"))
        .take(page_size(call, "count", DEFAULT_GENRE_PAGE))
        .map(|song| song_value(&catalog, &call.view, song))
        .collect();
    Ok(one("songsByGenre", songs_object(listed)))
}

fn songs_object(listed: Vec<Value>) -> Value {
    if listed.is_empty() {
        json!({})
    } else {
        json!({"song": listed})
    }
}

/// What a client asks for, by the rules Flaccy's own search follows. Some put
/// the words in quotes or end them in a wildcard, which ask for nothing.
fn asked(query: &str) -> Query {
    Query::new(&query.replace(['"', '*'], ""))
}

/// The rows `query` finds, the best answers first and equally good ones in the
/// catalog's order. An empty query lists every row.
fn found<'a, T>(
    rows: impl Iterator<Item = &'a T>,
    query: &Query,
    rank: impl Fn(&T) -> Option<Rank>,
) -> Vec<&'a T> {
    if query.is_empty() {
        return rows.collect();
    }
    let mut found: Vec<(Rank, &T)> = rows.filter_map(|row| rank(row).map(|rank| (rank, row))).collect();
    found.sort_by_key(|(rank, _)| *rank);
    found.into_iter().map(|(_, row)| row).collect()
}

/// `search3`: artists, albums and songs matching `query`; an empty query lists
/// everything. Each kind is paged by its own count and offset.
pub(super) fn search(call: &Call<'_>) -> Fields {
    let query = asked(call.params.get("query").unwrap_or(""));
    let artist_page = (offset_of(call, "artistOffset"), page_size(call, "artistCount", DEFAULT_SEARCH_PAGE));
    let album_page = (offset_of(call, "albumOffset"), page_size(call, "albumCount", DEFAULT_SEARCH_PAGE));
    let song_page = (offset_of(call, "songOffset"), page_size(call, "songCount", DEFAULT_SEARCH_PAGE));
    let catalog = call.state.catalog();

    let artists: Vec<Value> = paged(
        found(catalog.artists().iter(), &query, |artist| query.rank(&artist.name, &[])),
        artist_page.0,
        artist_page.1,
    )
    .into_iter()
    .map(super::model::artist_entry_value)
    .collect();
    let albums: Vec<Value> = paged(
        found(catalog.albums().iter(), &query, |album| query.rank(&album.title, &[&album.artist])),
        album_page.0,
        album_page.1,
    )
    .into_iter()
    .map(|album| album_value(&catalog, &call.view, album))
    .collect();
    let songs: Vec<Value> = paged(
        found(catalog.songs_in_order(), &query, |song| {
            query.rank(&song.row.title, &[&song.row.artist, &song.row.album])
        }),
        song_page.0,
        song_page.1,
    )
    .into_iter()
    .map(|song| song_value(&catalog, &call.view, song))
    .collect();

    let mut result = serde_json::Map::new();
    if !artists.is_empty() {
        result.insert("artist".into(), Value::Array(artists));
    }
    if !albums.is_empty() {
        result.insert("album".into(), Value::Array(albums));
    }
    if !songs.is_empty() {
        result.insert("song".into(), Value::Array(songs));
    }
    one("searchResult3", Value::Object(result))
}

fn starred_songs(catalog: &Catalog, view: &UserView) -> Vec<Value> {
    catalog
        .songs_in_order()
        .filter(|song| view.starred_at(&song.song_key).is_some())
        .map(|song| song_value(catalog, view, song))
        .collect()
}

/// `getStarred2`: loved songs, and albums whose every song is loved.
pub(super) fn starred(call: &Call<'_>) -> Fields {
    let catalog = call.state.catalog();
    let mut result = serde_json::Map::new();
    let albums: Vec<Value> = catalog
        .albums()
        .iter()
        .filter(|album| album_is_starred(&catalog, &call.view, album))
        .map(|album| album_value(&catalog, &call.view, album))
        .collect();
    if !albums.is_empty() {
        result.insert("album".into(), Value::Array(albums));
    }
    let songs = starred_songs(&catalog, &call.view);
    if !songs.is_empty() {
        result.insert("song".into(), Value::Array(songs));
    }
    one("starred2", Value::Object(result))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quotes_and_wildcards_ask_for_nothing() {
        assert_eq!(asked("\"Drill Band\"*"), asked("drill band"));
        for nothing in ["", "   ", "\"\"", "*", "\"*\""] {
            assert!(asked(nothing).is_empty(), "{nothing:?}");
        }
    }

    #[test]
    fn the_best_answers_come_first_and_the_rest_keep_their_order() {
        let titles = ["Someone", "One More Time", "Stone", "One", "Zero"];
        let query = asked("one");
        let answers = found(titles.iter(), &query, |title| query.rank(title, &[]));
        assert_eq!(answers, [&"One", &"One More Time", &"Someone", &"Stone"]);
        let everything = asked("");
        assert_eq!(found(titles.iter(), &everything, |title| everything.rank(title, &[])).len(), titles.len());
    }

    #[test]
    fn paging_skips_then_takes() {
        assert_eq!(paged(vec![1, 2, 3, 4, 5], 1, 2), vec![2, 3]);
        assert_eq!(paged(vec![1, 2], 5, 2), Vec::<i32>::new());
    }
}
