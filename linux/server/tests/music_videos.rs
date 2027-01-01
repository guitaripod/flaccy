//! The music video calls over real HTTP: a linked device asks about a song, hears each step, and plays the file.

#![cfg(feature = "music-videos")]

mod common;

use std::path::Path;
use std::sync::{Arc, Mutex};

use flaccy_library::fingerprint::fixtures::{info_tags, tone, wav_bytes};
use flaccy_library::music_video::align::Alignment;
use flaccy_library::music_video::search::SearchOutcome;
use flaccy_library::music_video::{Candidate, Segment, TimeMap};
use flaccy_server::refresh::refresh_now;
use flaccy_server::security::Role;
use flaccy_server::videos::{SourceHandle, VideoSource};
use serde_json::{json, Value};

use common::http::{Device, Harness};

const HYMN: &str = "hymnhymn_01";

/// Has a video of Hymn, none of Drone, and is turned away when asked about anything else.
#[derive(Default)]
struct Tube {
    asked: Mutex<Vec<String>>,
}

impl VideoSource for Tube {
    fn search(&self, title: &str, _artist: &str) -> SearchOutcome {
        self.asked.lock().unwrap().push(format!("search {title}"));
        match title {
            "Hymn" => SearchOutcome::Found(vec![Candidate {
                title: "Choir - Hymn (Official Music Video)".into(),
                channel: "Choir".into(),
                duration: 30.0,
                ..Candidate::bare(HYMN)
            }]),
            "Drone" => SearchOutcome::Empty,
            _ => SearchOutcome::Failed("YouTube blocked the request".into()),
        }
    }

    fn fetch(&self, video_id: &str, file: &Path, _unwanted: &dyn Fn() -> bool) -> Result<(), String> {
        self.asked.lock().unwrap().push(format!("fetch {video_id}"));
        std::fs::write(file, b"0123456789").map_err(|error| error.to_string())
    }

    fn align(&self, video_id: &str, song: &Path, _scratch: &Path) -> Option<Option<Alignment>> {
        assert!(song.is_file());
        self.asked.lock().unwrap().push(format!("align {video_id}"));
        let segments = vec![Segment { start: 0.0, offset: 4.5, rate: 1.0 }, Segment { start: 20.0, offset: 9.0, rate: 1.001 }];
        Some(Some(Alignment { map: TimeMap::new(segments), confidence: 0.9 }))
    }
}

async fn library(harness: &Harness) {
    let music = harness.state.music_root().to_path_buf();
    for (step, title) in [(5, "Hymn"), (6, "Drone"), (7, "Static")] {
        let file = music.join(format!("Choir/Vespers/{title}.wav"));
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        std::fs::write(file, wav_bytes(&tone(8_000 * 30, step), Some(&info_tags(title, "Choir", "Vespers")))).unwrap();
    }
    let state = harness.state.clone();
    tokio::task::spawn_blocking(move || refresh_now(&state)).await.unwrap();
}

fn question(harness: &Harness, title: &str) -> String {
    let catalog = harness.state.catalog();
    let song = catalog.albums().iter().flat_map(|album| catalog.album_songs(album)).find(|song| song.row.title == title).unwrap();
    format!("/flaccy/v1/library/video?song={}", flaccy_server::ids::song(song.row.id))
}

/// Asks on, each time for what is newer than the last answer, until nothing more will be said.
async fn settled(harness: &Harness, device: &Device, question: &str) -> Value {
    let mut answer = harness.get(question, Some(&device.token)).await.json();
    while answer["settled"] == false {
        let next = format!("{question}&have={}", answer["revision"]);
        answer = harness.get(&next, Some(&device.token)).await.json();
    }
    answer
}

#[tokio::test(flavor = "multi_thread")]
async fn a_linked_device_gets_a_songs_video_and_how_it_lines_up() {
    let tube = Arc::new(Tube::default());
    let harness = Harness::start_with_videos(SourceHandle(tube.clone())).await;
    library(&harness).await;
    let device = harness.enroll("ada", Role::Member).await;
    let hello = harness.get("/flaccy/v1/hello", Some(&device.token)).await.json();
    assert!(hello["features"].as_array().unwrap().contains(&json!("videos")), "{hello}");

    let hymn = question(&harness, "Hymn");
    let answer = settled(&harness, &device, &hymn).await;
    assert_eq!(answer["status"], "ready", "{answer}");
    assert_eq!(answer["video"]["id"], HYMN);
    assert_eq!(answer["video"]["segments"][0], json!({"start": 0.0, "offset": 4.5, "rate": 1.0}));
    assert_eq!(answer["video"]["segments"][1], json!({"start": 20.0, "offset": 9.0, "rate": 1.001}));

    let again = settled(&harness, &device, &hymn).await;
    assert_eq!(again["video"], answer["video"]);
    assert!(again["revision"].as_u64() > answer["revision"].as_u64(), "a later answer is never mistaken for an old one");
    assert_eq!(tube.asked.lock().unwrap().as_slice(), ["search Hymn", "fetch hymnhymn_01", "align hymnhymn_01"]);

    let drone = settled(&harness, &device, &question(&harness, "Drone")).await;
    assert_eq!(drone["status"], "none");
    let blocked = settled(&harness, &device, &question(&harness, "Static")).await;
    assert_eq!(blocked["status"], "failed");
    assert_eq!(harness.get(&hymn, None).await.status, 401);
    assert_eq!(harness.get("/flaccy/v1/library/video?song=s999999", Some(&device.token)).await.status, 404);
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_video_is_served_in_ranges_and_never_compressed() {
    let harness = Harness::start_with_videos(SourceHandle(Arc::new(Tube::default()))).await;
    library(&harness).await;
    let device = harness.enroll("ada", Role::Member).await;
    let file = format!("/flaccy/v1/library/videos/{HYMN}");
    assert_eq!(harness.get(&file, Some(&device.token)).await.status, 404);
    settled(&harness, &device, &question(&harness, "Hymn")).await;

    let asked = [("range", "bytes=2-5"), ("accept-encoding", "gzip, br")];
    let part = harness.call("GET", &file, Some(&device.token), &asked, b"").await;
    assert_eq!(part.status, 206);
    assert_eq!(part.body, b"2345");
    assert_eq!(part.header("content-range"), Some("bytes 2-5/10"));
    assert_eq!(part.header("content-type"), Some("video/mp4"));
    assert_eq!(part.header("content-encoding"), None);
    assert_eq!(part.header("flaccy-protocol"), Some("1"));
    assert_eq!(harness.get(&file, None).await.status, 401);
    for wrong in ["..%2F..%2Fstate", "short", "hymnhymn_012"] {
        let reply = harness.get(&format!("/flaccy/v1/library/videos/{wrong}"), Some(&device.token)).await;
        assert_eq!(reply.status, 404, "{wrong}");
    }
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_next_song_is_made_ready_without_waiting() {
    let tube = Arc::new(Tube::default());
    let harness = Harness::start_with_videos(SourceHandle(tube.clone())).await;
    library(&harness).await;
    let device = harness.enroll("ada", Role::Member).await;
    let hymn = question(&harness, "Hymn");
    let ahead = harness.get(&format!("{hymn}&ahead=true"), Some(&device.token)).await;
    assert_eq!(ahead.status, 200);
    let answer = settled(&harness, &device, &hymn).await;
    assert_eq!(answer["status"], "ready");
    assert_eq!(tube.asked.lock().unwrap().iter().filter(|asked| asked.starts_with("fetch")).count(), 1);
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_server_without_music_videos_says_so() {
    let harness = Harness::start().await;
    library(&harness).await;
    let device = harness.enroll("ada", Role::Member).await;
    let hello = harness.get("/flaccy/v1/hello", Some(&device.token)).await.json();
    assert!(!hello["features"].as_array().unwrap().contains(&json!("videos")), "{hello}");
    assert_eq!(harness.get(&question(&harness, "Hymn"), Some(&device.token)).await.status, 404);
    harness.stop().await;
}
