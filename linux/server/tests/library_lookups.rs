//! The native library routes over real HTTP: a linked device learns the server
//! looks things up, asks it for a song's lyrics and sees how far it has got.

mod common;

use std::sync::{Arc, Mutex};

use flaccy_library::fingerprint::fixtures::{info_tags, tone, wav_bytes};
use flaccy_library::lrclib::{Fetched, Remote, SongQuery};
use flaccy_server::lookups::{AlbumAnswer, ArtistPhoto, LookupSources, SourcesHandle};
use flaccy_server::refresh::refresh_now;
use flaccy_server::security::Role;
use flaccy_shared::enrichment_job::Failure;
use flaccy_shared::lyrics::LyricsFailure;
use serde_json::json;

use common::http::Harness;

/// Has the words of Hymn, knows Drone is instrumental and cannot be reached
/// about anything else.
#[derive(Default)]
struct Internet {
    lyrics_asked: Mutex<Vec<String>>,
}

impl LookupSources for Internet {
    fn album(&self, _artist: &str, _title: &str, _want_cover: bool) -> AlbumAnswer {
        AlbumAnswer::default()
    }

    fn artist_photo(&self, _name: &str) -> Result<Option<ArtistPhoto>, Failure> {
        Ok(None)
    }

    fn lyrics(&self, song: &SongQuery) -> Remote {
        self.lyrics_asked.lock().unwrap().push(song.title.to_owned());
        match song.title {
            "Hymn" => Remote::Found(Fetched {
                synced: Some("[00:01.00]Rise".into()),
                plain: Some("Rise".into()),
                lyricsfile: Some("version: 1.0\n".into()),
                instrumental: false,
            }),
            "Drone" => Remote::Found(Fetched { synced: None, plain: None, lyricsfile: None, instrumental: true }),
            _ => Remote::Failed(LyricsFailure::Unreachable),
        }
    }
}

async fn library(harness: &Harness) -> Vec<(String, String)> {
    let music = harness.state.music_root().to_path_buf();
    for (step, title) in [(5, "Hymn"), (6, "Drone"), (7, "Static")] {
        let file = music.join(format!("Choir/Vespers/{title}.wav"));
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        std::fs::write(file, wav_bytes(&tone(8000, step), Some(&info_tags(title, "Choir", "Vespers")))).unwrap();
    }
    let state = harness.state.clone();
    tokio::task::spawn_blocking(move || refresh_now(&state)).await.unwrap();
    let catalog = harness.state.catalog();
    let album = &catalog.albums()[0];
    catalog
        .album_songs(album)
        .map(|song| (song.row.title.clone(), flaccy_server::ids::song(song.row.id)))
        .collect()
}

fn id_of<'a>(songs: &'a [(String, String)], title: &str) -> &'a str {
    &songs.iter().find(|(name, _)| name == title).unwrap().1
}

#[tokio::test(flavor = "multi_thread")]
async fn a_linked_device_gets_lyrics_from_the_server_in_full() {
    let internet = Arc::new(Internet::default());
    let harness = Harness::start_looking_up(SourcesHandle(internet.clone())).await;
    let songs = library(&harness).await;
    let device = harness.enroll("ada", Role::Member).await;

    let hello = harness.get("/flaccy/v1/hello", Some(&device.token)).await.json();
    assert!(hello["features"].as_array().unwrap().contains(&json!("lookups")), "{hello}");

    let path = format!("/flaccy/v1/library/lyrics?song={}", id_of(&songs, "Hymn"));
    let found = harness.get(&path, Some(&device.token)).await;
    assert_eq!(found.status, 200);
    assert_eq!(
        found.json(),
        json!({"status": "found", "synced": "[00:01.00]Rise", "plain": "Rise", "lyricsfile": "version: 1.0\n", "instrumental": false})
    );
    harness.get(&path, Some(&device.token)).await;
    assert_eq!(internet.lyrics_asked.lock().unwrap().as_slice(), ["Hymn"], "the second ask is served from the library");

    let drone = harness.get(&format!("/flaccy/v1/library/lyrics?song={}", id_of(&songs, "Drone")), Some(&device.token)).await;
    assert_eq!(drone.json(), json!({"status": "found", "instrumental": true}));

    let unreachable = harness.get(&format!("/flaccy/v1/library/lyrics?song={}", id_of(&songs, "Static")), Some(&device.token)).await;
    assert_eq!(unreachable.json()["status"], "pending");

    let unknown = harness.get("/flaccy/v1/library/lyrics?song=s999999", Some(&device.token)).await;
    assert_eq!(unknown.status, 404);
    assert_eq!(unknown.code(), "not_found");

    let anonymous = harness.get(&path, None).await;
    assert_eq!(anonymous.status, 401);

    let lookups = harness.get("/flaccy/v1/library/lookups", Some(&device.token)).await.json();
    assert_eq!(lookups["enabled"], true);
    assert_eq!(lookups["lyrics"]["total"], 0, "no pass has run yet: {lookups}");
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_server_that_looks_nothing_up_says_so() {
    let harness = Harness::start().await;
    let songs = library(&harness).await;
    let device = harness.enroll("ada", Role::Member).await;

    let hello = harness.get("/flaccy/v1/hello", Some(&device.token)).await.json();
    assert!(!hello["features"].as_array().unwrap().contains(&json!("lookups")), "{hello}");

    let lyrics = harness.get(&format!("/flaccy/v1/library/lyrics?song={}", id_of(&songs, "Hymn")), Some(&device.token)).await;
    assert_eq!(lyrics.json(), json!({"status": "off", "instrumental": false}));
    let lookups = harness.get("/flaccy/v1/library/lookups", Some(&device.token)).await.json();
    assert_eq!(lookups["enabled"], false);
    harness.stop().await;
}
