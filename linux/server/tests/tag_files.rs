//! From a song's sound to its tags: a real library is scanned and measured, the
//! API says what was heard, `tag write` puts it into the files without changing
//! what they had or how they sound, and `tag undo` gives the same bytes back.

mod common;

use common::TempDir;
use flaccy_library::fingerprint::fingerprint;
use flaccy_server::config::Config;
use flaccy_server::loudness::{keep, measure, pending};
use flaccy_server::refresh::refresh_now;
use flaccy_server::state::AppState;
use flaccy_server::tag_files::{undo, write, SkipList};
use flaccy_shared::flac_tag;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Command;

/// Half a minute at 128 beats a minute, with a chord of A minor over it.
const SONG: &str = "0.6*(random(0)-0.5)*exp(-30*mod(t\\,0.46875))+0.01*(sin(2*PI*220*t)+sin(2*PI*261.63*t)+sin(2*PI*329.63*t))";

fn have_ffmpeg() -> bool {
    Command::new("ffmpeg").arg("-version").output().is_ok_and(|out| out.status.success())
}

fn render(path: &Path, tags: &[&str]) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    let source = format!("aevalsrc={SONG}:s=44100:d=30");
    let mut command = Command::new("ffmpeg");
    command.args(["-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", &source, "-id3v2_version", "3"]);
    for tag in tags {
        command.args(["-metadata", tag]);
    }
    assert!(command.arg(path).status().expect("ffmpeg runs").success());
}

/// The tags of a file as ffprobe, a program that knows nothing of Flaccy, reads them.
fn tags(path: &Path) -> BTreeMap<String, String> {
    let output = Command::new("ffprobe")
        .args(["-v", "error", "-show_entries", "format_tags", "-of", "json"])
        .arg(path)
        .output()
        .expect("ffprobe runs");
    let json: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap();
    let tags = json["format"]["tags"].as_object().cloned().unwrap_or_default();
    tags.into_iter().map(|(name, value)| (name.to_uppercase(), value.as_str().unwrap_or_default().to_owned())).collect()
}

fn files(root: &Path) -> BTreeMap<PathBuf, (Vec<u8>, std::time::SystemTime)> {
    let mut all = BTreeMap::new();
    let mut folders = vec![root.to_path_buf()];
    while let Some(folder) = folders.pop() {
        for entry in std::fs::read_dir(folder).unwrap().flatten() {
            let path = entry.path();
            if path.is_dir() {
                folders.push(path);
            } else {
                all.insert(path.clone(), (std::fs::read(&path).unwrap(), path.metadata().unwrap().modified().unwrap()));
            }
        }
    }
    all
}

async fn measured_library(dir: &TempDir) -> AppState {
    let music = dir.file("music");
    let said = ["title=First", "artist=Ada", "album=Songs", "track=1", "date=1999", "genre=Metal"];
    render(&music.join("Ada/Songs/1.flac"), &said);
    render(&music.join("Ada/Songs/2.mp3"), &["title=Second", "artist=Ada", "album=Songs", "track=2", "TBPM=61", "TKEY=8B"]);
    render(&music.join("Ada/Songs/3.ogg"), &["title=Third", "artist=Ada", "album=Songs", "track=3"]);
    let odd = music.join("Ada/Songs/4.flac");
    render(&odd, &["title=Fifth", "artist=Ada", "album=Songs", "track=4"]);
    let behind_id3 = [b"ID3\x03\0\0\0\0\0\x0a\0\0\0\0\0\0\0\0\0\0".as_slice(), &std::fs::read(&odd).unwrap()].concat();
    std::fs::write(&odd, behind_id3).unwrap();
    render(&music.join("Ada/Shared/1.flac"), &["title=Fourth", "artist=Ada", "album=Shared", "track=1"]);
    std::fs::write(
        dir.file("config.toml"),
        format!("music_folder = '{}'\ndata_dir = '{}'\nonline_lookups = false\n", music.display(), dir.file("data").display()),
    )
    .unwrap();
    let state = AppState::open(Config::load(&dir.file("config.toml")).unwrap()).await.unwrap();
    let worker = state.clone();
    tokio::task::spawn_blocking(move || {
        refresh_now(&worker);
        for job in pending(&worker) {
            keep(&worker, &job, &measure("ffmpeg", &job.path, job.rate, job.channels).expect("measured"));
        }
    })
    .await
    .unwrap();
    state
}

#[tokio::test(flavor = "multi_thread")]
async fn what_was_heard_goes_into_the_files_and_comes_out_again() {
    if !have_ffmpeg() {
        eprintln!("skipped: no ffmpeg");
        return;
    }
    let dir = TempDir::new("tag-files");
    let state = measured_library(&dir).await;
    let root = state.music_root().to_path_buf();
    assert!(pending(&state).is_empty(), "a measured song is not measured again");

    let catalog = state.catalog();
    let sound = |path: &str| catalog.sound(catalog.song_at_path(path).unwrap().row.id).unwrap().clone();
    let first = sound("Ada/Songs/1.flac");
    assert!((first.tempo.unwrap() - 128.0).abs() < 0.6, "{first:?}");
    assert_eq!(first.key.as_deref(), Some("Am"));
    let second = sound("Ada/Songs/2.mp3");
    assert_eq!((second.tempo, second.key.as_deref()), (Some(61.0), Some("C")), "what a file says comes first");

    let before = files(&root);
    let prints: Vec<_> = before.keys().map(|path| fingerprint(path)).collect();
    let skip = SkipList::parse("Ada/Shared\n", &root).unwrap();
    let preview = write(&state.db(), &catalog, &root, &skip, false).unwrap();
    assert_eq!(files(&root), before, "a preview changes nothing");
    let written = write(&state.db(), &catalog, &root, &skip, true).unwrap();
    assert_eq!(written, preview);
    assert_eq!((written.files, written.skipped, written.left_alone.len()), (2, 1, 2));

    let flac = tags(&root.join("Ada/Songs/1.flac"));
    assert_eq!(flac["BPM"], "128");
    assert_eq!(flac["INITIALKEY"], "Am");
    assert_eq!((flac["DATE"].as_str(), flac["GENRE"].as_str(), flac["TITLE"].as_str()), ("1999", "Metal", "First"));
    assert!(flac["REPLAYGAIN_TRACK_GAIN"].ends_with(" dB") && flac.contains_key("REPLAYGAIN_TRACK_PEAK"));
    assert!((1..=10).contains(&flac["ENERGYLEVEL"].parse::<i64>().unwrap()));
    let mp3 = tags(&root.join("Ada/Songs/2.mp3"));
    assert_eq!((mp3["TBPM"].as_str(), mp3["TKEY"].as_str(), mp3["TITLE"].as_str()), ("61", "8B", "Second"));
    assert_eq!((mp3["DATE"].as_str(), mp3["GENRE"].as_str()), ("1999", "Metal"), "the album's year and genre");
    assert!(mp3["REPLAYGAIN_TRACK_GAIN"].ends_with(" dB"));

    let after = files(&root);
    assert_eq!(after.keys().collect::<Vec<_>>(), before.keys().collect::<Vec<_>>(), "no file is left behind");
    assert_eq!(after.keys().map(|path| fingerprint(path)).collect::<Vec<_>>(), prints, "every song is still the same recording");
    for (path, (bytes, modified)) in &before {
        assert_eq!(after[path].1, *modified, "{path:?} keeps its date");
        let is_written = path.ends_with("Songs/1.flac") || path.ends_with("Songs/2.mp3");
        assert_eq!(after[path].0 != *bytes, is_written, "{path:?}");
    }
    assert_eq!(write(&state.db(), &catalog, &root, &skip, true).unwrap().files, 0, "a second run has nothing to do");
    assert!(pending(&state).is_empty(), "a song whose tags changed is not measured again");

    let undone = undo(&state.db(), &root, &SkipList::default()).unwrap();
    assert_eq!(undone.files, 2);
    for (path, (bytes, _)) in &before {
        let (now, _) = &files(&root)[path];
        assert_eq!(flac_tag::comments(now), flac_tag::comments(bytes), "{path:?}");
    }
    assert_eq!(tags(&root.join("Ada/Songs/2.mp3")).get("REPLAYGAIN_TRACK_GAIN"), None);
    assert_eq!(undo(&state.db(), &root, &SkipList::default()).unwrap().files, 0);
}
