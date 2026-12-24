//! Answers the way Apple's public lookups give them, about albums that do not
//! exist, and what Discover reads out of them.

use serde_json::{json, Value};

use flaccy_shared::discover::apple::{albums, matched, samples, samples_address, search_address, songs};
use flaccy_shared::discover::details::Song;

use crate::listen_history::title_key;

fn cover(id: &str) -> String {
    format!("https://is1-ssl.mzstatic.com/image/thumb/Music1/v4/{}/{}/{}/{id}/1.jpg/100x100bb.jpg", &id[..2], &id[2..4], &id[4..6])
}

fn lookup() -> Value {
    json!({ "resultCount": 5, "results": [
        { "wrapperType": "collection", "collectionId": 12, "collectionName": "Glass Harbour", "artistName": "Nova Lane" },
        { "wrapperType": "track", "kind": "song", "trackName": "Shore (Remastered 2021)", "artistName": "Nova Lane", "discNumber": 1, "trackNumber": 2, "trackTimeMillis": 241_600, "previewUrl": "https://example.com/2.m4a" },
        { "wrapperType": "track", "kind": "song", "trackName": "Tide", "artistName": "Nova Lane & Ivo Marsh", "discNumber": 1, "trackNumber": 1, "trackTimeMillis": 199_499, "previewUrl": "https://example.com/1.m4a" },
        { "wrapperType": "track", "kind": "music-video", "trackName": "Tide", "discNumber": 1, "trackNumber": 3 },
        { "wrapperType": "track", "kind": "song", "trackName": "L\u{2019}\u{e9}t\u{e9}", "artistName": "Nova Lane", "discNumber": 2, "trackNumber": 1, "trackTimeMillis": 90_000 },
    ] })
}

fn search() -> Value {
    json!({ "results": [
        { "wrapperType": "collection", "collectionId": 12, "collectionName": "Glass Harbour", "artistName": "Nova Lane", "releaseDate": "2021-05-07T07:00:00Z", "trackCount": 11, "artworkUrl100": cover("ab12cd34-0000") },
        { "wrapperType": "collection", "collectionId": 13, "collectionName": "Tide - Single", "artistName": "Nova Lane", "artworkUrl100": cover("ab12cd35-0000") },
        { "wrapperType": "collection", "collectionId": 14, "collectionName": "Salt Rivers - EP", "artistName": "Nova Lane", "releaseDate": "2019-01-02T08:00:00Z", "trackCount": 4, "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Music/y2005/m09/d19/h20/a.jpg/100x100bb.jpg" },
        { "wrapperType": "collection", "collectionId": 15, "collectionName": "The Lighthouse (Original Motion Picture Soundtrack)", "artistName": "Ivo Marsh", "artworkUrl100": "https://example.com/none.jpg" },
        { "wrapperType": "artist", "artistName": "Nova Lane" },
    ] })
}

/// The answers, with what comes out of them on both halves.
pub fn cases() -> Value {
    let (lookup, search) = (lookup().to_string(), search().to_string());
    let found = samples(&lookup);
    let lists = [vec!["Tide", "Shore", "L'ete"], vec!["Shore", "Tide (feat. Ivo Marsh)", "Summer"], vec!["Shore", "Summer"]];
    let matches: Vec<Value> = lists
        .iter()
        .map(|titles| {
            let songs: Vec<Song> = titles.iter().map(|title| Song { title: (*title).into(), ..Song::default() }).collect();
            json!({ "songs": titles, "places": matched(&found, &songs, title_key).iter().map(|place| place.map_or(-1, |place| place as i64)).collect::<Vec<_>>() })
        })
        .collect();
    json!({
        "lookup": lookup,
        "search": search,
        "lookupAddress": samples_address(1_109_714_933, "fi"),
        "searchAddress": search_address("sigur r\u{f3}s ( )", "is"),
        "samples": found.iter().map(|sample| format!("{}-{} | {} | {} | {} | {}", sample.disc, sample.number, sample.title, sample.credit, sample.seconds, sample.url)).collect::<Vec<_>>(),
        "songs": songs(&found).iter().map(|song| format!("{}-{} | {} | {}", song.disc, song.number, song.title, song.seconds)).collect::<Vec<_>>(),
        "albums": albums(&search).iter().map(|album| format!("{} | {} | {} | {} | {} | {} | {} | {}", album.id, album.title, album.credit, album.date, album.kind.letter(), album.songs, album.apple, album.art)).collect::<Vec<_>>(),
        "matches": matches,
    })
}
