//! Asks Apple's public store lookup for covers and album ids, and its public
//! charts for what a country buys and plays.

use flaccy_library::catalog_match::{Agreement, Wanted};
use flaccy_shared::discover::album::Kind;
use serde_json::Value;

use crate::http::Http;
use crate::state::Result;

/// An album in Apple's stores.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Collection {
    pub id: u64,
    pub title: String,
    pub artist: String,
    /// The cover's place on Apple's picture servers, as `packed_art` writes it.
    pub art: String,
    pub released: String,
    pub genre: String,
    pub songs: u32,
}

/// How many ids or barcodes one lookup may name.
pub const LOOKUPS: usize = 150;

/// The countries whose charts are read, by their Apple storefront.
pub const COUNTRIES: &[&str] = &[
    "us", "gb", "de", "fr", "jp", "ca", "au", "it", "es", "nl", "se", "no", "dk", "fi", "pl", "at", "ch", "be", "ie", "nz", "pt", "br", "mx",
    "ar", "cl", "co", "in", "id", "my", "sg", "th", "ph", "hk", "tw", "tr", "gr", "hu", "cz", "ro", "za", "il", "ae", "kr", "ua", "vn",
];

/// The albums under `ids`, those the country's store does not have left out.
pub fn by_id(http: &mut Http, ids: &[u64], country: &str) -> Result<Vec<Collection>> {
    let ids: Vec<String> = ids.iter().map(u64::to_string).collect();
    lookup(http, &format!("id={}", ids.join(",")), country)
}

/// The albums whose barcodes are `barcodes`, in no order Apple promises.
pub fn by_barcode(http: &mut Http, barcodes: &[String], country: &str) -> Result<Vec<Collection>> {
    lookup(http, &format!("upc={}", barcodes.join(",")), country)
}

/// The first answers to a search for an album.
pub fn search(http: &mut Http, words: &str, country: &str) -> Result<Vec<Collection>> {
    let words: String = words.bytes().map(|b| if b.is_ascii_alphanumeric() { char::from(b).to_string() } else { format!("%{b:02X}") }).collect();
    let answer = http.json(&format!("https://itunes.apple.com/search?term={words}&entity=album&limit=15&country={country}"))?;
    Ok(collections(&answer))
}

fn lookup(http: &mut Http, what: &str, country: &str) -> Result<Vec<Collection>> {
    let answer = http.json(&format!("https://itunes.apple.com/lookup?{what}&entity=album&country={country}"))?;
    Ok(collections(&answer))
}

fn collections(answer: &Value) -> Vec<Collection> {
    answer["results"].as_array().into_iter().flatten().filter_map(collection).collect()
}

fn collection(entry: &Value) -> Option<Collection> {
    if entry["wrapperType"].as_str() != Some("collection") {
        return None;
    }
    let text = |key: &str| entry[key].as_str().unwrap_or_default().to_string();
    Some(Collection {
        id: entry["collectionId"].as_u64()?,
        title: text("collectionName"),
        artist: text("artistName"),
        art: packed_art(&text("artworkUrl100"))?,
        released: text("releaseDate").chars().take(10).collect(),
        genre: text("primaryGenreName"),
        songs: entry["trackCount"].as_u64().unwrap_or(0) as u32,
    })
}

/// The part of a cover's address that is its own:
/// `Music126/dd50c790-…/634904032463.png` for
/// `https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-…/634904032463.png/100x100bb.jpg`.
/// `flaccy_shared::discover::covers` writes the address out again.
pub fn packed_art(url: &str) -> Option<String> {
    let path = url.split("/image/thumb/").nth(1)?;
    let (path, _size) = path.rsplit_once('/')?;
    let parts: Vec<&str> = path.split('/').collect();
    match parts.as_slice() {
        [series, "v4", a, b, c, id, file] if id.starts_with(&format!("{a}{b}{c}")) => Some(format!("{series}/{id}/{file}")),
        _ => None,
    }
}

/// The one of `found` that is the album `title` by `artist`, the closest first
/// and of equally close ones the plainest title, so a "Deluxe" never stands in
/// for the album itself.
pub fn best<'a>(found: &'a [Collection], title: &str, artist: &str) -> Option<&'a Collection> {
    let wanted = Wanted::new(title, artist)?;
    found
        .iter()
        .filter_map(|one| wanted.agreement(&one.title, [one.artist.as_str()]).map(|agreement| (agreement, one)))
        .max_by(|(a, one), (b, other)| ranked(a, one).cmp(&ranked(b, other)))
        .map(|(_, one)| one)
}

fn ranked<'a>(agreement: &'a Agreement, one: &Collection) -> (&'a Agreement, std::cmp::Reverse<usize>, std::cmp::Reverse<u64>) {
    (agreement, std::cmp::Reverse(one.title.chars().count()), std::cmp::Reverse(one.id))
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

/// What a country buys on the iTunes Store, best seller first.
pub fn best_sellers(http: &mut Http, country: &str) -> Result<Vec<Collection>> {
    let answer = http.json(&format!("https://itunes.apple.com/{country}/rss/topalbums/limit=100/json"))?;
    let entries = match &answer["feed"]["entry"] {
        Value::Array(entries) => entries.clone(),
        Value::Object(_) => vec![answer["feed"]["entry"].clone()],
        _ => Vec::new(),
    };
    Ok(entries
        .iter()
        .filter_map(|entry| {
            let art = entry["im:image"].as_array()?.last()?["label"].as_str()?;
            Some(Collection {
                id: entry["id"]["attributes"]["im:id"].as_str()?.parse().ok()?,
                title: entry["im:name"]["label"].as_str()?.into(),
                artist: entry["im:artist"]["label"].as_str()?.into(),
                art: packed_art(art)?,
                released: entry["im:releaseDate"]["label"].as_str().unwrap_or_default().chars().take(10).collect(),
                genre: entry["category"]["attributes"]["label"].as_str().unwrap_or_default().into(),
                songs: entry["im:itemCount"]["label"].as_str().and_then(|n| n.parse().ok()).unwrap_or(0),
            })
        })
        .collect())
}

/// What a country plays most on Apple Music.
pub fn most_played(http: &mut Http, country: &str) -> Result<Vec<Collection>> {
    let answer = http.json(&format!("https://rss.marketingtools.apple.com/api/v2/{country}/music/most-played/100/albums.json"))?;
    Ok(answer["feed"]["results"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|entry| {
            Some(Collection {
                id: entry["id"].as_str()?.parse().ok()?,
                title: entry["name"].as_str()?.into(),
                artist: entry["artistName"].as_str()?.into(),
                art: packed_art(entry["artworkUrl100"].as_str()?)?,
                released: entry["releaseDate"].as_str().unwrap_or_default().into(),
                genre: entry["genres"].as_array().into_iter().flatten().filter_map(|genre| genre["name"].as_str()).find(|name| *name != "Music").unwrap_or_default().into(),
                songs: 0,
            })
        })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_covers_address_is_packed_to_what_is_its_own() {
        let url = "https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png/100x100bb.jpg";
        assert_eq!(packed_art(url).as_deref(), Some("Music126/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png"));
        assert_eq!(packed_art("https://example.com/a.jpg"), None);
    }

    #[test]
    fn the_album_itself_before_its_editions_and_never_another() {
        let one = |id, title: &str, artist: &str| Collection { id, title: title.into(), artist: artist.into(), ..Collection::default() };
        let found = [one(1, "Nevermind (Deluxe Edition)", "Nirvana"), one(2, "Nevermind", "Nirvana"), one(3, "Nevermind", "Somebody Else")];
        assert_eq!(best(&found, "Nevermind", "Nirvana").map(|c| c.id), Some(2));
        assert_eq!(best(&found[..1], "Nevermind", "Nirvana").map(|c| c.id), Some(1));
        assert_eq!(best(&found, "In Utero", "Nirvana").map(|c| c.id), None);
    }
}
