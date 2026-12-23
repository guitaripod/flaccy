//! A music folder on a drive that comes and goes, and what the system does not tell the server about it.

use std::fs;
use std::time::Duration;

use super::TestServer;
use flaccy_library::folder_watch::Pace;

use crate::refresh::{keep_current_at, FOLDER_AWAY, LIBRARY_CHANGED_AT};
#[cfg(unix)]
use crate::{refresh::refresh_now, state::AppState};
#[cfg(target_os = "linux")]
use flaccy_library::medium::file_system_of;

/// The server's own pace, but for a look twenty times a second.
fn attentive() -> Pace {
    Pace { look: Duration::from_millis(50), ..Pace::default() }
}

/// The place a drive is mounted at is there without it, and empty. `connect` and `disconnect` put the drive in its place.
struct Drive<'a>(&'a TestServer);

impl Drive<'_> {
    fn elsewhere(&self) -> std::path::PathBuf {
        self.0.dir.path().join("drive")
    }

    fn disconnect(&self) {
        fs::rename(self.0.music(), self.elsewhere()).unwrap();
        fs::create_dir(self.0.music()).unwrap();
    }

    fn connect(&self) {
        fs::remove_dir(self.0.music()).unwrap();
        fs::rename(self.elsewhere(), self.0.music()).unwrap();
    }
}

async fn holds(server: &TestServer, songs: usize) {
    for _ in 0..400 {
        if server.state.catalog().song_count() == songs {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("{} songs, not {songs}", server.state.catalog().song_count());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_drive_connected_after_the_start_is_read_and_its_songs_outlive_it() {
    let server = TestServer::new().await;
    let drive = Drive(&server);
    server.write_song("Zed/Third/1.wav", "One", "Zed", "Third", 4_000, 7);
    drive.disconnect();

    let keeper = tokio::spawn(keep_current_at(server.state.clone(), attentive()));
    tokio::time::sleep(Duration::from_millis(300)).await;
    holds(&server, 0).await;
    drive.connect();
    holds(&server, 1).await;

    drive.disconnect();
    let away = server.scan();
    assert!(away.is_folder_away && !away.changed_songs(), "{away:?}");
    assert!(away.describe(1).ends_with("; 1 song kept in the library"), "{}", away.describe(1));
    assert_eq!(server.state.0.store.state(FOLDER_AWAY).as_deref(), Some("1"));
    let changed_at = server.state.0.store.state(LIBRARY_CHANGED_AT);
    tokio::time::sleep(Duration::from_secs(4)).await;
    assert_eq!(server.state.0.store.state(LIBRARY_CHANGED_AT), changed_at);
    holds(&server, 1).await;

    drive.connect();
    server.write_song("Zed/Third/2.wav", "Two", "Zed", "Third", 4_000, 9);
    holds(&server, 2).await;
    keeper.abort();
    server.scan();
    assert_eq!(server.state.0.store.state(FOLDER_AWAY).as_deref(), Some(""));
}

/// Makes the music folder a link to `place`, a new folder with `songs` songs in it. The server watches the folder a link led
/// to when it looked, so nobody tells it of a link that leads elsewhere, nor of songs that appear there.
#[cfg(unix)]
fn lead_music_to(server: &TestServer, place: &std::path::Path, songs: usize) {
    let music = server.music();
    fs::create_dir_all(place).unwrap();
    let link = server.dir.path().join("link");
    std::os::unix::fs::symlink(place, &link).unwrap();
    for number in 0..songs {
        server.write_song(&format!("../link/Zed/{number}.wav"), &format!("Song {number}"), "Zed", "Third", 4_000, number as i16 + 3);
    }
    let _ = fs::remove_dir(&music);
    fs::rename(&link, &music).unwrap();
}

#[cfg(unix)]
#[tokio::test(flavor = "multi_thread")]
async fn a_scan_by_hand_reaches_the_running_server_and_its_devices() {
    let server = TestServer::new().await;
    lead_music_to(&server, &server.dir.path().join("first"), 1);
    let keeper = tokio::spawn(keep_current_at(server.state.clone(), attentive()));
    holds(&server, 1).await;
    lead_music_to(&server, &server.dir.path().join("second"), 3);

    let by_hand = AppState::open(server.state.0.config.clone()).await.unwrap();
    assert_eq!(tokio::task::spawn_blocking(move || refresh_now(&by_hand)).await.unwrap().added, 2);
    let told = server.state.0.store.state(LIBRARY_CHANGED_AT);
    holds(&server, 3).await;
    for _ in 0..100 {
        if server.state.0.store.state(LIBRARY_CHANGED_AT) != told {
            return keeper.abort();
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("a device that asked between the two scans keeps the old songs");
}

/// Every ext4 drive has a `lost+found` only the system may look into.
#[cfg(unix)]
#[tokio::test(flavor = "multi_thread")]
async fn a_folder_nobody_may_look_into_does_not_keep_the_rest_from_being_watched() {
    use std::os::unix::fs::PermissionsExt;

    let server = TestServer::new().await;
    server.write_song("Zed/Third/1.wav", "One", "Zed", "Third", 4_000, 7);
    let closed = ["lost+found", "Closed"].map(|name| server.music().join(name));
    for closed in &closed {
        fs::create_dir(closed).unwrap();
        fs::set_permissions(closed, fs::Permissions::from_mode(0o000)).unwrap();
    }
    let keeper = tokio::spawn(keep_current_at(server.state.clone(), attentive()));
    holds(&server, 1).await;
    server.write_song("Zed/Fourth/2.wav", "Two", "Zed", "Fourth", 4_000, 9);
    holds(&server, 2).await;
    keeper.abort();
    for closed in &closed {
        fs::set_permissions(closed, fs::Permissions::from_mode(0o755)).unwrap();
    }
}

#[cfg(target_os = "linux")]
#[tokio::test(flavor = "multi_thread")]
async fn another_drive_in_the_place_of_the_first_is_noticed_and_watched() {
    let server = TestServer::new().await;
    let other_drive = std::path::PathBuf::from(format!("/dev/shm/flaccy-server-test-{}", std::process::id()));
    if file_system_of(other_drive.parent().unwrap()) == file_system_of(server.dir.path()) {
        return;
    }
    lead_music_to(&server, &server.dir.path().join("first"), 1);
    let keeper = tokio::spawn(keep_current_at(server.state.clone(), attentive()));
    holds(&server, 1).await;
    lead_music_to(&server, &other_drive, 2);
    holds(&server, 2).await;
    server.write_song("Zed/late.wav", "Late", "Zed", "Third", 4_000, 11);
    holds(&server, 3).await;
    keeper.abort();
    fs::remove_dir_all(other_drive).unwrap();
}
