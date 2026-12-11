//! The lookups, against a stand-in for the internet: what they find reaches
//! every device through the calls the devices already make, and nothing is
//! asked twice.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use flaccy_library::lrclib::{Fetched, Remote, SongQuery};
use flaccy_shared::enrichment_job::Failure;
use flaccy_shared::lyrics::LyricsFailure;

use super::TestServer;
use crate::lookups::{self, AlbumAnswer, ArtistPhoto, LookupSources, SourcesHandle};

const PHOTO_URL: &str = "https://cdn-images.dzcdn.net/images/artist/abc/1000x1000-000000-80-0-0.jpg";

fn png(side: u32) -> Vec<u8> {
    let mut bytes = Vec::new();
    image::DynamicImage::ImageRgb8(image::RgbImage::new(side, side))
        .write_to(&mut std::io::Cursor::new(&mut bytes), image::ImageFormat::Png)
        .unwrap();
    bytes
}

/// Knows Rough Cuts and its band, has the words of Opening, knows Glow has
/// none and cannot be reached about anything else.
#[derive(Default)]
struct Internet {
    asked: Mutex<Vec<String>>,
}

impl Internet {
    fn asked(&self) -> Vec<String> {
        self.asked.lock().unwrap().clone()
    }

    fn count(&self, prefix: &str) -> usize {
        self.asked().iter().filter(|question| question.starts_with(prefix)).count()
    }

    fn note(&self, question: String) {
        self.asked.lock().unwrap().push(question);
    }
}

impl LookupSources for Internet {
    fn album(&self, artist: &str, title: &str, want_cover: bool) -> AlbumAnswer {
        self.note(format!("album {artist} / {title} cover={want_cover}"));
        if title != "Rough Cuts" {
            return AlbumAnswer { failures: vec![Failure::NotFound], ..AlbumAnswer::default() };
        }
        AlbumAnswer {
            year: Some("1999".into()),
            genre: Some("Shoegaze".into()),
            mbid: Some("0b5a8f1e-0000-4000-8000-000000000001".into()),
            cover: want_cover.then(|| png(6)),
            failures: Vec::new(),
        }
    }

    fn artist_photo(&self, name: &str) -> Result<Option<ArtistPhoto>, Failure> {
        self.note(format!("artist {name}"));
        Ok((name == "Drill Band").then(|| ArtistPhoto { url: PHOTO_URL.into(), data: png(5) }))
    }

    fn lyrics(&self, song: &SongQuery) -> Remote {
        self.note(format!("lyrics {}", song.title));
        match song.title {
            "Opening" => Remote::Found(Fetched {
                synced: Some("[00:01.00]First light\n[00:03.00]Second light".into()),
                plain: Some("First light\nSecond light".into()),
                lyricsfile: None,
                instrumental: false,
            }),
            "Glow" => Remote::Missing,
            _ => Remote::Failed(LyricsFailure::Unreachable),
        }
    }
}

async fn looked_up() -> (TestServer, Arc<Internet>) {
    let internet = Arc::new(Internet::default());
    let server = TestServer::with_lookups(SourcesHandle(internet.clone())).await;
    server.standard_library();
    (server, internet)
}

/// Runs the lanes until both have finished a pass over the whole library.
async fn run_lanes(server: &TestServer, internet: &Internet) -> tokio::task::JoinHandle<()> {
    let lanes = tokio::spawn(lookups::keep_looked_up(server.state.clone()));
    for _ in 0..500 {
        let snapshot = server.state.0.lookups.snapshot();
        if internet.count("album") >= 3 && internet.count("artist") >= 3 && internet.count("lyrics") >= 6 && !snapshot.working {
            return lanes;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    panic!("the lanes never finished a pass: asked {:?}, {:?}", internet.asked(), server.state.0.lookups.snapshot());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_found_cover_year_and_genre_reach_every_device_and_move_the_last_scan() {
    let (server, internet) = looked_up().await;
    let before = server.json("getScanStatus", "").await.raw["scanStatus"]["lastScan"].clone();
    tokio::time::sleep(Duration::from_millis(5)).await;
    let lanes = run_lanes(&server, &internet).await;

    let album = server.album_id("Rough Cuts").await;
    let answer = server.json("getAlbum", &format!("id={album}")).await;
    let shown = &answer.ok().raw["album"];
    assert_eq!(shown["year"], 1999, "{shown}");
    assert_eq!(shown["genre"], "Shoegaze", "{shown}");
    let cover = server.get(&format!("/rest/getCoverArt?{}&id={album}", TestServer::login())).await;
    assert_eq!(cover.body, png(6));

    let after = server.json("getScanStatus", "").await.raw["scanStatus"]["lastScan"].clone();
    assert_ne!(before, after, "devices must learn the albums changed");

    let snapshot = server.state.0.lookups.snapshot();
    assert_eq!((snapshot.albums.total, snapshot.albums.found), (3, 1), "{snapshot:?}");
    assert!(snapshot.describe().starts_with("covers for 1 of 3 albums"), "{}", snapshot.describe());
    lanes.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn an_album_that_already_had_a_cover_counts_once_when_its_year_is_looked_up() {
    let (server, internet) = looked_up().await;
    server.state.db().save_album_cover_if_missing("Second Light", "The Echo", &png(4)).unwrap();
    let lanes = run_lanes(&server, &internet).await;

    let snapshot = server.state.0.lookups.snapshot();
    assert_eq!((snapshot.albums.total, snapshot.albums.found), (3, 2), "Rough Cuts found online, Second Light kept: {snapshot:?}");
    let state = server.state.clone();
    let counted = tokio::task::spawn_blocking(move || lookups::counted(&state)).await.unwrap();
    assert_eq!(counted.albums.found, snapshot.albums.found, "status and the running lane agree");
    lanes.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn an_artist_photo_is_kept_and_served_as_the_artist_cover() {
    let (server, internet) = looked_up().await;
    let lanes = run_lanes(&server, &internet).await;

    let artist = crate::ids::artist("Drill Band");
    let photo = server.get(&format!("/rest/getCoverArt?{}&id={artist}", TestServer::login())).await;
    assert_eq!(photo.body, png(5));

    let info = server.json("getArtistInfo2", &format!("id={artist}")).await;
    let info = &info.ok().raw["artistInfo2"];
    assert_eq!(info["largeImageUrl"], PHOTO_URL);
    assert!(info["smallImageUrl"].as_str().unwrap().contains("/250x250-"), "{info}");

    let unknown = server.json("getArtistInfo2", &format!("id={}", crate::ids::artist("Zed"))).await;
    assert!(unknown.ok().raw["artistInfo2"].get("largeImageUrl").is_none());
    lanes.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn lyrics_are_looked_up_once_and_a_miss_is_not_asked_again() {
    let (server, internet) = looked_up().await;
    let lanes = run_lanes(&server, &internet).await;

    let opening = server.song_id("Opening").await;
    let answer = server.json("getLyricsBySongId", &format!("id={opening}")).await;
    let structured = &answer.ok().raw["lyricsList"]["structuredLyrics"][0];
    assert_eq!(structured["synced"], true, "{structured}");
    assert_eq!(structured["line"][0]["value"], "First light");

    let glow = crate::ids::parse(&server.song_id("Glow").await);
    let Some(crate::ids::Entity::Song(glow)) = glow else { panic!("Glow has no song id") };
    let state = server.state.clone();
    let missing = tokio::task::spawn_blocking(move || lookups::lyrics_for(&state, glow)).await.unwrap().unwrap();
    assert_eq!(missing.status, "missing");

    let asked = internet.count("lyrics Glow") + internet.count("lyrics Opening");
    server.state.rebuild_catalog();
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(internet.count("lyrics Glow") + internet.count("lyrics Opening"), asked, "asked again: {:?}", internet.asked());
    assert_eq!(internet.count("album"), 3, "albums asked again: {:?}", internet.asked());
    lanes.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn a_song_nobody_could_look_up_is_pending_and_asked_on_demand() {
    let internet = Arc::new(Internet::default());
    let server = TestServer::with_lookups(SourcesHandle(internet.clone())).await;
    server.standard_library();

    let middle = crate::ids::parse(&server.song_id("Middle").await);
    let Some(crate::ids::Entity::Song(middle)) = middle else { panic!("Middle has no song id") };
    let state = server.state.clone();
    let pending = tokio::task::spawn_blocking(move || lookups::lyrics_for(&state, middle)).await.unwrap().unwrap();
    assert_eq!(pending.status, "pending");
    assert_eq!(internet.count("lyrics Middle"), 1);

    let opening = server.song_id("Opening").await;
    let answer = server.json("getLyricsBySongId", &format!("id={opening}")).await;
    assert!(answer.ok().raw["lyricsList"]["structuredLyrics"][0]["line"].is_array(), "{}", answer.raw);
    assert_eq!(internet.count("lyrics Opening"), 1, "looked up on demand, before any pass");
}

#[tokio::test(flavor = "multi_thread")]
async fn with_lookups_off_nothing_is_asked_and_lyrics_beside_the_song_still_serve() {
    let server = TestServer::new().await;
    server.standard_library();
    std::fs::write(server.music().join("Zed/Third/01 Solo.lrc"), "[00:02.00]Alone at last\n").unwrap();
    lookups::keep_looked_up(server.state.clone()).await;
    assert!(!server.state.0.lookups.snapshot().enabled);

    let solo = server.song_id("Solo").await;
    let answer = server.json("getLyricsBySongId", &format!("id={solo}")).await;
    assert_eq!(answer.ok().raw["lyricsList"]["structuredLyrics"][0]["line"][0]["value"], "Alone at last");

    let glow = crate::ids::parse(&server.song_id("Glow").await);
    let Some(crate::ids::Entity::Song(glow)) = glow else { panic!("Glow has no song id") };
    let state = server.state.clone();
    let off = tokio::task::spawn_blocking(move || lookups::lyrics_for(&state, glow)).await.unwrap().unwrap();
    assert_eq!(off.status, "off");
}
