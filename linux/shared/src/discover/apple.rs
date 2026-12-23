//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverApple.swift`.
//!
//! What Apple's public store lookups give Discover: half a minute of every
//! song of an album, and albums the catalogue does not hold. A question names
//! the album or the words that were typed and nothing of the person.

use serde_json::Value;

use super::album::{Album, Kind};
use super::covers;
use super::details::Song;
use super::stores::encoded;

/// A song as Apple's stores list it, with half a minute of it to hear.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Sample {
    pub disc: u32,
    pub number: u32,
    pub title: String,
    pub credit: String,
    pub seconds: u32,
    /// Where the half minute is; empty for a song that has none.
    pub url: String,
}

/// Where the songs of the album `apple` are asked for in a country's store.
pub fn samples_address(apple: u64, country: &str) -> String {
    format!("https://itunes.apple.com/lookup?id={apple}&entity=song&limit=200&country={country}")
}

/// Where albums are searched for by `words`.
pub fn search_address(words: &str, country: &str) -> String {
    format!("https://itunes.apple.com/search?term={}&entity=album&limit=25&country={country}", encoded(words))
}

fn results(answer: &str) -> Vec<Value> {
    let whole: Value = serde_json::from_str(answer).unwrap_or_default();
    whole["results"].as_array().cloned().unwrap_or_default()
}

fn text(entry: &Value, key: &str) -> String {
    entry[key].as_str().unwrap_or_default().to_string()
}

fn number(entry: &Value, key: &str) -> u32 {
    entry[key].as_u64().unwrap_or(0) as u32
}

/// The songs in the answer to `samples_address`, in the album's order.
pub fn samples(answer: &str) -> Vec<Sample> {
    let mut found: Vec<Sample> = results(answer)
        .iter()
        .filter(|entry| entry["wrapperType"] == "track" && entry["kind"] == "song")
        .map(|entry| Sample {
            disc: number(entry, "discNumber"),
            number: number(entry, "trackNumber"),
            title: text(entry, "trackName"),
            credit: text(entry, "artistName"),
            seconds: (number(entry, "trackTimeMillis") + 500) / 1000,
            url: text(entry, "previewUrl"),
        })
        .collect();
    found.sort_by_key(|sample| (sample.disc, sample.number));
    found
}

/// The albums in the answer to `search_address`, in Apple's order. Singles are
/// left out: Discover is about albums.
pub fn albums(answer: &str) -> Vec<Album> {
    results(answer).iter().filter(|entry| entry["wrapperType"] == "collection").filter_map(album).collect()
}

fn album(entry: &Value) -> Option<Album> {
    let named = text(entry, "collectionName");
    if named.to_lowercase().ends_with(" - single") {
        return None;
    }
    let id = entry["collectionId"].as_u64()?;
    Some(Album {
        id: format!("a{id}"),
        kind: kind(&named),
        title: title(&named).to_string(),
        credit: text(entry, "artistName"),
        date: text(entry, "releaseDate").chars().take(10).collect(),
        songs: number(entry, "trackCount"),
        apple: id,
        art: covers::packed(&text(entry, "artworkUrl100")).unwrap_or_default(),
        ..Album::default()
    })
}

/// What sort of release the stores' own way of naming one says it is.
pub fn kind(title: &str) -> Kind {
    let title = title.to_lowercase();
    if title.ends_with(" - ep") || title.ends_with(" (ep)") {
        Kind::Ep
    } else if title.contains("soundtrack") || title.contains("original cast") || title.contains("motion picture") {
        Kind::Soundtrack
    } else {
        Kind::Album
    }
}

/// An album's title without the " - EP" the stores put behind it.
pub fn title(named: &str) -> &str {
    match named.char_indices().rev().nth(4) {
        Some((at, _)) if named[at..].eq_ignore_ascii_case(" - ep") => &named[..at],
        _ => named,
    }
}

/// Which of `samples` belongs to each of `songs`: the one of its title as
/// `key` compares titles, else the one in its place when both list as many
/// songs, since then they are the same edition under two spellings.
pub fn matched(samples: &[Sample], songs: &[Song], key: fn(&str) -> String) -> Vec<Option<usize>> {
    let titles: Vec<String> = samples.iter().map(|sample| key(&sample.title)).collect();
    let mut taken = vec![false; samples.len()];
    let mut found: Vec<Option<usize>> = songs
        .iter()
        .map(|song| {
            let wanted = key(&song.title);
            let place = titles.iter().enumerate().position(|(place, title)| !taken[place] && *title == wanted)?;
            taken[place] = true;
            Some(place)
        })
        .collect();
    if samples.len() == songs.len() {
        for place in 0..songs.len() {
            if found[place].is_none() && !taken[place] {
                found[place] = Some(place);
            }
        }
    }
    found
}

/// The songs of an album nobody but Apple's stores lists.
pub fn songs(samples: &[Sample]) -> Vec<Song> {
    samples.iter().map(|sample| Song { disc: sample.disc, number: sample.number, title: sample.title.clone(), seconds: sample.seconds, ..Song::default() }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plain(title: &str) -> String {
        title.to_lowercase()
    }

    #[test]
    fn a1_an_ep_is_named_without_its_kind() {
        assert_eq!((title("Airbag - EP"), kind("Airbag - EP")), ("Airbag", Kind::Ep));
        assert_eq!((title("Tä - ep"), title("- EP"), title("OK Computer")), ("Tä", "- EP", "OK Computer"));
    }

    #[test]
    fn a2_a_song_finds_its_half_minute_by_title_and_else_by_place() {
        let sample = |number, title: &str| Sample { disc: 1, number, title: title.into(), url: format!("s{number}"), ..Sample::default() };
        let song = |title: &str| Song { title: title.into(), ..Song::default() };
        let samples = [sample(1, "Tide"), sample(2, "Shore"), sample(3, "Gale")];
        assert_eq!(matched(&samples, &[song("Shore"), song("Tide"), song("The Gale")], plain), [Some(1), Some(0), Some(2)]);
        assert_eq!(matched(&samples, &[song("Shore"), song("The Gale")], plain), [Some(1), None]);
        assert_eq!(matched(&samples, &[song("Tide"), song("Tide")], plain), [Some(0), None]);
    }

    #[test]
    fn a3_an_answer_that_is_none_gives_nothing() {
        assert!(samples("<html>").is_empty());
        assert!(albums("{}").is_empty());
    }
}
