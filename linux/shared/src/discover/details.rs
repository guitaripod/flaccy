//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverDetails.swift`.
//!
//! Everything an album's page shows beyond its card, as the builder writes it
//! and `albums/<shard>` holds it: the critics publication by
//! publication, the songs, the people, the charts, the honours, the story and
//! the places that sell the album. Every field may be missing, and a field
//! this version does not know is passed over.

use std::collections::BTreeMap;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::Value;

use super::stores::encoded;

fn is_zero(value: &u32) -> bool {
    *value == 0
}

/// Reads what it can of a list and passes over the rest, so one thing a later
/// builder words another way does not lose the page.
fn readable<'de, D: Deserializer<'de>, T: DeserializeOwned>(from: D) -> Result<Vec<T>, D::Error> {
    Ok(Vec::<Value>::deserialize(from)?.into_iter().filter_map(|one| serde_json::from_value(one).ok()).collect())
}

/// What the page of one album adds to its card.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AlbumDetails {
    /// The album's Wikidata item, which leads to its article in any language.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub wikidata: String,
    /// The title of its English Wikipedia article.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub article: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub critics: Option<Critics>,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub tracks: Vec<Song>,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub people: Vec<Person>,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub charts: Vec<Peak>,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub certifications: Vec<Certification>,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub honours: Vec<Honour>,
    /// What the album is, in a paragraph or two.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub about: String,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub story: Vec<StoryPart>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub labels: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub producers: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub studios: Vec<String>,
    /// When it was recorded, as the article words it: "May 2025 \u{2013} January 2026".
    #[serde(skip_serializing_if = "String::is_empty")]
    pub recorded: String,
    #[serde(skip_serializing_if = "is_zero")]
    pub seconds: u32,
    /// How many editions of it MusicBrainz lists.
    #[serde(skip_serializing_if = "is_zero")]
    pub editions: u32,
    /// The pages that sell or give this very album.
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub stores: Vec<StorePage>,
}

impl AlbumDetails {
    /// Where its article is on the English Wikipedia, nothing for an album
    /// without one.
    pub fn address(&self) -> Option<String> {
        (!self.article.is_empty()).then(|| format!("https://en.wikipedia.org/wiki/{}", encoded(&self.article.replace(' ', "_"))))
    }

    /// Where the story is read on, as the words of the link and its address:
    /// `grokipedia`'s page when it has the album, else the article the story's
    /// words come from.
    pub fn onward(&self, grokipedia: Option<&str>) -> Option<(&'static str, String)> {
        match grokipedia {
            Some(page) => Some(("Read on Grokipedia", page.to_string())),
            None => self.address().map(|article| ("Read on Wikipedia", article)),
        }
    }

    /// Who wrote every song of the album, empty when its songs have different
    /// writers or one of them names nobody.
    pub fn songwriters(&self) -> &[String] {
        let Some(first) = self.tracks.first() else { return &[] };
        let is_same = |song: &Song| song.writers.len() == first.writers.len() && song.writers.iter().all(|writer| first.writers.contains(writer));
        if self.tracks.iter().all(is_same) { &first.writers } else { &[] }
    }
}

/// What the critics made of it: a score out of 100 with how many reviews it
/// stands on, and the reviews themselves.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Critics {
    pub score: u32,
    pub count: u32,
    /// Metacritic's own score, when the article gives one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub metacritic: Option<u32>,
    #[serde(deserialize_with = "readable", skip_serializing_if = "Vec::is_empty")]
    pub reviews: Vec<Review>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Review {
    pub by: String,
    /// Out of 100; missing for a review that gives words and no score.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub score: Option<u32>,
    /// The verdict as the publication gives it: "4/5", "9.0/10", "A\u{2212}".
    pub verdict: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub url: String,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Song {
    #[serde(skip_serializing_if = "is_zero")]
    pub disc: u32,
    pub number: u32,
    pub title: String,
    #[serde(skip_serializing_if = "is_zero")]
    pub seconds: u32,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub writers: Vec<String>,
    /// Who it is by when that is not the album's artist, or who guests on it.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub credit: String,
}

/// Which part of the work a person did; a part this version does not know is a
/// player's.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Part {
    Guest,
    Desk,
    #[default]
    #[serde(other)]
    Player,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Person {
    pub name: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub did: String,
    pub part: Part,
}

/// The highest an album stood in one country, by its ISO 3166 code.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Peak {
    pub country: String,
    pub place: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Certification {
    pub country: String,
    /// "gold", "platinum", "diamond" or "silver".
    pub award: String,
    pub times: u32,
}

/// A list it is on or a prize it won.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Honour {
    pub by: String,
    pub what: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub year: String,
    /// Its place on the list, 0 for a prize or a list without places.
    #[serde(skip_serializing_if = "is_zero")]
    pub place: u32,
}

/// What a part of the story is about. The order here is the order of the page.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum StoryKind {
    Background,
    Recording,
    Music,
    Artwork,
    Reception,
    Legacy,
}

impl StoryKind {
    pub const ALL: [StoryKind; 6] = [
        StoryKind::Background,
        StoryKind::Recording,
        StoryKind::Music,
        StoryKind::Artwork,
        StoryKind::Reception,
        StoryKind::Legacy,
    ];
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StoryPart {
    pub kind: StoryKind,
    pub text: String,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct StorePage {
    /// The store's key in `stores::Store`.
    pub store: String,
    pub url: String,
}

/// How many files the details are spread over.
pub const SHARDS: u32 = 1024;

/// The shard an album's details are in, as the three hex digits the route
/// takes: FNV-1a of the album's id, so every client and the builder agree.
pub fn shard(id: &str) -> String {
    format!("{:03x}", fnv1a(id.as_bytes()) % SHARDS)
}

fn fnv1a(bytes: &[u8]) -> u32 {
    bytes.iter().fold(0x811c_9dc5, |hash, byte| (hash ^ u32::from(*byte)).wrapping_mul(0x0100_0193))
}

/// One shard: the details of its albums by id.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Shard {
    pub albums: BTreeMap<String, AlbumDetails>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shards_match_the_shared_vectors() {
        assert_eq!(shard("bjNYh2C6OPCVr_rnd0M2vw"), "1b6");
        assert_eq!(shard("Q130000000"), "3b4");
        assert_eq!(shard(""), "1c5");
    }

    #[test]
    fn an_album_with_nothing_but_a_field_from_the_future_still_reads() {
        let shard: Shard = serde_json::from_str(r#"{"albums":{"a":{"hologram":true,"tracks":[{"number":1,"title":"One"}]}}}"#).unwrap();
        assert_eq!(shard.albums["a"].tracks[0], Song { number: 1, title: "One".into(), ..Default::default() });
        assert_eq!(serde_json::to_string(&AlbumDetails::default()).unwrap(), "{}");
    }

    #[test]
    fn an_article_is_found_whatever_its_title_is_made_of() {
        let address = |article: &str| AlbumDetails { article: article.into(), ..Default::default() }.address();
        assert_eq!(address("OK Computer").as_deref(), Some("https://en.wikipedia.org/wiki/OK_Computer"));
        assert_eq!(address("Ágætis byrjun").as_deref(), Some("https://en.wikipedia.org/wiki/%C3%81g%C3%A6tis_byrjun"));
        assert_eq!(address("Is This It?").as_deref(), Some("https://en.wikipedia.org/wiki/Is_This_It%3F"));
        assert_eq!(address("AC/DC Live").as_deref(), Some("https://en.wikipedia.org/wiki/AC%2FDC_Live"));
        assert_eq!(address(""), None);
    }

    #[test]
    fn a_story_is_read_on_grokipedia_and_on_wikipedia_only_without_it() {
        let album = AlbumDetails { article: "Kid A".into(), ..Default::default() };
        let page = "https://grokipedia.com/page/Kid_A";
        assert_eq!(album.onward(Some(page)), Some(("Read on Grokipedia", page.into())));
        assert_eq!(album.onward(None), Some(("Read on Wikipedia", "https://en.wikipedia.org/wiki/Kid_A".into())));
        assert_eq!(AlbumDetails::default().onward(None), None);
    }

    #[test]
    fn a_kind_from_the_future_loses_only_itself() {
        let text = r#"{"people":[{"name":"Ada","part":"dreamer"},{"name":"Ivo","part":"desk"},"odd"],"story":[{"kind":"prophecy","text":"It ends."},{"kind":"legacy","text":"It lasted."}]}"#;
        let details: AlbumDetails = serde_json::from_str(text).unwrap();
        assert_eq!(details.people.iter().map(|person| person.part).collect::<Vec<_>>(), [Part::Player, Part::Desk]);
        assert_eq!(details.story, [StoryPart { kind: StoryKind::Legacy, text: "It lasted.".into() }]);
        assert_eq!(serde_json::to_string(&details.people[0]).unwrap(), r#"{"name":"Ada","part":"player"}"#);
    }
}
