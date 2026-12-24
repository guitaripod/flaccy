//! The songs of an album's page: what the catalogue knows of each, half a
//! minute of it when Apple has one, and whether the library has it. Mirrors the
//! lines of `DiscoverAlbumModel` of the Apple clients.

use std::collections::HashSet;

use flaccy_shared::discover::apple::{self, Sample};
use flaccy_shared::discover::copy;
use flaccy_shared::discover::details::{AlbumDetails, Song};

use crate::library::Album;
use crate::listen_history::title_key;

/// A song of the album.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub song: Song,
    /// Where half a minute of it is, empty when there is none.
    pub sample: String,
    pub is_owned: bool,
    /// What stands under its title: who guests on it, or who wrote it on an
    /// album whose songs have different writers.
    pub under: String,
}

/// The names the library knows its songs of `album` by.
pub fn own_titles(album: &Album) -> HashSet<String> {
    album.tracks.iter().map(|track| title_key(&track.title)).collect()
}

/// The songs as the album's details list them, or as Apple's store does while
/// there are no details of it.
pub fn lines(details: Option<&AlbumDetails>, samples: &[Sample], own_titles: &HashSet<String>) -> Vec<Line> {
    let listed = details.map(|details| details.tracks.clone()).filter(|songs| !songs.is_empty());
    let songs = listed.unwrap_or_else(|| apple::songs(samples));
    let places = apple::matched(samples, &songs, title_key);
    let names_writers = details.is_none_or(|details| details.songwriters().is_empty());
    songs
        .into_iter()
        .zip(places)
        .map(|(song, place)| Line {
            sample: place.map(|place| samples[place].url.clone()).unwrap_or_default(),
            is_owned: own_titles.contains(&title_key(&song.title)),
            under: copy::under(&song, names_writers),
            song,
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn song(number: u32, title: &str, writer: &str) -> Song {
        Song { number, title: title.into(), writers: vec![writer.into()], ..Song::default() }
    }

    fn sample(number: u32, title: &str) -> Sample {
        Sample { number, title: title.into(), url: format!("https://example.org/{number}.m4a"), ..Sample::default() }
    }

    #[test]
    fn a_song_has_its_half_minute_and_a_tick_when_it_is_owned() {
        let details = AlbumDetails { tracks: vec![song(1, "Dawn", "Ada"), song(2, "Dusk", "Bo")], ..AlbumDetails::default() };
        let owned = HashSet::from([title_key("Dusk (2011 Remaster)")]);
        let lines = lines(Some(&details), &[sample(1, "Dusk"), sample(2, "Something Else"), sample(3, "Another")], &owned);
        assert_eq!(lines.iter().map(|line| (line.sample.as_str(), line.is_owned, line.under.as_str())).collect::<Vec<_>>(), [
            ("", false, "Written by Ada"),
            ("https://example.org/1.m4a", true, "Written by Bo"),
        ]);
    }

    #[test]
    fn writers_every_song_shares_are_said_once_and_not_under_each() {
        let details = AlbumDetails { tracks: vec![song(1, "Dawn", "Ada"), song(2, "Dusk", "Ada")], ..AlbumDetails::default() };
        assert!(lines(Some(&details), &[], &HashSet::new()).iter().all(|line| line.under.is_empty()));
    }

    #[test]
    fn without_details_the_store_lists_the_songs() {
        let lines = lines(None, &[sample(1, "Dawn"), sample(2, "Dusk")], &HashSet::new());
        assert_eq!(lines.iter().map(|line| line.song.title.as_str()).collect::<Vec<_>>(), ["Dawn", "Dusk"]);
        assert!(lines.iter().all(|line| !line.sample.is_empty()));
    }
}
