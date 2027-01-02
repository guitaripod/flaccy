use crate::rig::{padded_songs, png, songs, Device, Song};
use flaccy_library::server_sync::{SyncState, Transport};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const BIG_SONGS: u32 = 5_000;
const ALBUM_PADDING: usize = 450;

/// The server this workspace built with this test's profile, or its debug build.
/// Cargo keeps a test two folders below its profile's, and four since 1.103, so
/// every folder above the test is looked at, the nearest first.
fn binary() -> PathBuf {
    if let Ok(path) = std::env::var("FLACCY_SERVER_BIN") {
        return PathBuf::from(path);
    }
    let program = format!("flaccy-server{}", std::env::consts::EXE_SUFFIX);
    let exe = std::env::current_exe().unwrap();
    exe.ancestors()
        .skip(1)
        .flat_map(|folder| [folder.join(&program), folder.join("debug").join(&program)])
        .find(|path| path.is_file())
        .unwrap_or_else(|| exe.with_file_name(&program))
}

struct RealServer {
    dir: PathBuf,
    config: PathBuf,
    port: u16,
    child: Option<Child>,
}

impl RealServer {
    fn new(label: &str) -> RealServer {
        let dir = std::env::temp_dir().join(format!("flaccy-real-{label}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("music")).unwrap();
        let port = std::net::TcpListener::bind("127.0.0.1:0")
            .unwrap()
            .local_addr()
            .unwrap()
            .port();
        let config = dir.join("config.toml");
        let text = format!(
            "music_folder = \"{}\"\ndata_dir = \"{}\"\nport = {port}\n",
            dir.join("music").display(),
            dir.join("data").display()
        );
        std::fs::write(&config, text).unwrap();
        RealServer {
            dir,
            config,
            port,
            child: None,
        }
    }

    fn url(&self) -> String {
        format!("http://127.0.0.1:{}", self.port)
    }

    fn cli(&self, args: &[&str]) -> String {
        let output = Command::new(binary())
            .arg("--config")
            .arg(&self.config)
            .args(args)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8_lossy(&output.stdout).into_owned()
    }

    fn start(&mut self) {
        let child = Command::new(binary())
            .arg("--config")
            .arg(&self.config)
            .arg("serve")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap_or_else(|error| {
                panic!(
                    "{} did not start ({error}); build it with `cargo build -p flaccy-server`",
                    binary().display()
                )
            });
        self.child = Some(child);
        let transport = Transport::new(&self.url());
        let started = Instant::now();
        while transport.hello().is_err() {
            assert!(
                started.elapsed() < Duration::from_secs(30),
                "the server did not come up"
            );
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    fn stop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }

    fn link(&self, user: &str) -> String {
        let made: Value = serde_json::from_str(&self.cli(&[
            "enroll",
            "--user",
            user,
            "--json",
            "--url",
            &self.url(),
        ]))
        .unwrap();
        made["link"].as_str().unwrap().to_owned()
    }

    fn state(&self) -> rusqlite::Connection {
        rusqlite::Connection::open(self.dir.join("data").join("state.sqlite")).unwrap()
    }

    fn backup(&self) -> PathBuf {
        let folder = self.dir.join("backups");
        self.cli(&["backup", "--to", folder.to_str().unwrap()]);
        let mut files: Vec<PathBuf> = std::fs::read_dir(&folder)
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .filter(|path| {
                path.file_name()
                    .unwrap()
                    .to_string_lossy()
                    .starts_with("state-")
            })
            .collect();
        files.sort();
        files.pop().unwrap()
    }

    fn restore(&mut self, backup: &std::path::Path) {
        self.stop();
        self.cli(&["restore", backup.to_str().unwrap()]);
        self.start();
    }
}

impl Drop for RealServer {
    fn drop(&mut self) {
        self.stop();
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

fn scalar(connection: &rusqlite::Connection, sql: &str) -> i64 {
    connection.query_row(sql, [], |row| row.get(0)).unwrap()
}

#[test]
#[ignore]
fn server_sync_real_server_takes_a_restore_reseed_of_5000_entities_in_chunks() {
    let mut server = RealServer::new("big");
    server.start();
    let library: Vec<Song> = padded_songs(BIG_SONGS, ALBUM_PADDING);
    let mut first = Device::new("real-a", &library);
    first.connect_link(&server.link("marcus"));
    let backup = server.backup();
    let playlist = first.db.create_playlist("Big").unwrap();
    let paths: Vec<String> = library.iter().map(|entry| entry.path.clone()).collect();
    first.db.add_tracks_to_playlist(playlist, &paths).unwrap();
    assert_eq!(first.sync().state, SyncState::UpToDate);
    assert_eq!(
        scalar(&server.state(), "SELECT COUNT(*) FROM playlist_entries"),
        BIG_SONGS as i64
    );
    server.restore(&backup);
    assert_eq!(
        scalar(&server.state(), "SELECT COUNT(*) FROM playlist_entries"),
        0
    );
    let started = Instant::now();
    let status = first.sync();
    flaccy_library::logger::info(
        "server_sync",
        &format!(
            "real server reseed of {BIG_SONGS} entities: {:.2}s, {:?}",
            started.elapsed().as_secs_f64(),
            status.state
        ),
    );
    assert_eq!(status.state, SyncState::UpToDate);
    assert_eq!(
        scalar(
            &server.state(),
            "SELECT COUNT(*) FROM playlist_entries WHERE alive = 1"
        ),
        BIG_SONGS as i64
    );
    let mut second = Device::new("real-b", &library);
    second.connect_link(&server.link("marcus"));
    assert_eq!(second.sync().state, SyncState::UpToDate);
    assert_eq!(second.playlists()["Big"].len(), BIG_SONGS as usize);
    assert_eq!(first.playlists()["Big"].len(), BIG_SONGS as usize);
}

#[test]
#[ignore]
fn server_sync_real_server_takes_a_reseeded_cover_after_the_blob_is_uploaded_again() {
    let mut server = RealServer::new("cover");
    server.start();
    let mut device = Device::new("real-cover", &songs(2));
    device.connect_link(&server.link("marcus"));
    let backup = server.backup();
    let local = device.db.create_playlist("Covered").unwrap();
    assert_eq!(device.sync().state, SyncState::UpToDate);
    let bytes = png();
    let hash = hex::encode(Sha256::digest(&bytes));
    device.db.set_playlist_cover(local, &bytes).unwrap();
    assert_eq!(device.sync().state, SyncState::UpToDate);
    assert_eq!(
        scalar(
            &server.state(),
            &format!("SELECT COUNT(*) FROM playlists WHERE cover_blob = '{hash}'")
        ),
        1
    );
    server.restore(&backup);
    assert_eq!(scalar(&server.state(), "SELECT COUNT(*) FROM playlists"), 0);
    assert_eq!(device.sync().state, SyncState::UpToDate);
    assert_eq!(
        scalar(
            &server.state(),
            &format!("SELECT COUNT(*) FROM playlists WHERE cover_blob = '{hash}'")
        ),
        1
    );
    assert_eq!(
        scalar(
            &server.state(),
            &format!("SELECT COUNT(*) FROM blobs WHERE hash = '{hash}'")
        ),
        1
    );
}

#[test]
#[ignore]
fn server_sync_real_server_carries_chosen_covers_and_gives_a_restored_server_its_pictures_back() {
    let mut server = RealServer::new("covers");
    server.start();
    let library = songs(2);
    let mut first = Device::new("real-covers-a", &library);
    let mut second = Device::new("real-covers-b", &library);
    let album = [("The Album".to_owned(), "The Artist".to_owned())];
    let bytes = png();
    let list = first.db.create_playlist("Covered").unwrap();
    first.db.set_playlist_cover(list, &bytes).unwrap();
    first.connect_link(&server.link("marcus"));
    second.connect_link(&server.link("marcus"));
    let backup = server.backup();
    second.db.set_custom_cover(&album, &bytes).unwrap();
    assert_eq!(second.sync().state, SyncState::UpToDate);
    assert_eq!(first.sync().state, SyncState::UpToDate);
    assert_eq!(second.sync().state, SyncState::UpToDate);
    assert!(first.db.has_custom_cover(&album));
    assert_eq!(second.db.playlist_cover(second.playlist_id("Covered")), Some(bytes));

    server.restore(&backup);
    for device in [&mut first, &mut second] {
        assert_eq!(device.sync().state, SyncState::UpToDate);
    }
    assert!(first.db.has_custom_cover(&album) && second.db.has_custom_cover(&album));
    let named = "SELECT COUNT(*) FROM scalars WHERE key LIKE 'pref/cover/%' AND deleted = 0";
    assert_eq!(scalar(&server.state(), named), 1);
    assert_eq!(scalar(&server.state(), "SELECT COUNT(*) FROM blobs"), 1);

    first.db.clear_custom_cover(&album).unwrap();
    for device in [&mut first, &mut second] {
        assert_eq!(device.sync().state, SyncState::UpToDate);
    }
    assert!(!second.db.has_custom_cover(&album));
}

#[test]
#[ignore]
fn server_sync_real_server_carries_a_song_volume_to_the_other_device() {
    let mut server = RealServer::new("gain");
    server.start();
    let library = songs(2);
    let mut first = Device::new("real-gain-a", &library);
    let mut second = Device::new("real-gain-b", &library);
    first.connect_link(&server.link("marcus"));
    second.connect_link(&server.link("marcus"));
    assert_eq!(first.db.set_song_gain("Song 1", "The Artist", 35).unwrap(), 35);
    assert_eq!(first.sync().state, SyncState::UpToDate);
    assert_eq!(
        scalar(
            &server.state(),
            "SELECT COUNT(*) FROM scalars WHERE key LIKE 'gain/%'"
        ),
        1
    );
    assert_eq!(second.sync().state, SyncState::UpToDate);
    assert_eq!(second.db.song_gain("Song 1", "The Artist").unwrap(), 35);

    second.db.set_song_gain("Song 1", "The Artist", 0).unwrap();
    assert_eq!(second.sync().state, SyncState::UpToDate);
    assert_eq!(first.sync().state, SyncState::UpToDate);
    assert_eq!(first.db.song_gain("Song 1", "The Artist").unwrap(), 0);
}

#[test]
#[ignore]
fn server_sync_real_server_enrolls_its_own_computer_and_carries_a_playhead() {
    let mut server = RealServer::new("local");
    server.start();
    let _ = server.link("marcus");
    let key = std::fs::read_to_string(server.dir.join("data").join("local-key"))
        .expect("the server made a local key");
    let library = songs(3);
    let mut first = Device::new("real-local-a", &library);
    first
        .driver
        .enroll_local(&first.db, &server.url(), key.trim(), "arch")
        .expect("the computer enrolls without a code");
    let playlist = first.db.create_playlist("Mix").unwrap();
    let paths: Vec<String> = library.iter().map(|entry| entry.path.clone()).collect();
    first.db.add_tracks_to_playlist(playlist, &paths).unwrap();
    let head = first
        .db
        .record_playlist_playhead(playlist, &paths[1], 42.5, true, "arch")
        .unwrap()
        .expect("a playhead");
    assert_eq!(first.sync().state, SyncState::UpToDate);
    assert_eq!(
        scalar(&server.state(), "SELECT COUNT(*) FROM scalars WHERE key LIKE 'pref/playlist/%'"),
        1
    );

    let mut second = Device::new("real-local-b", &library);
    second.connect_link(&server.link("marcus"));
    assert_eq!(second.sync().state, SyncState::UpToDate);
    let pulled = second
        .db
        .playlist_playhead(second.playlist_id("Mix"))
        .expect("the playhead reached the second device");
    assert_eq!(pulled.song_key, head.song_key);
    assert_eq!(pulled.index, 1);
    assert_eq!(pulled.offset_ms, 42_500);
    assert_eq!(pulled.device, "arch");
    assert_eq!(pulled.state, flaccy_shared::playlist_playhead::PlayheadState::Playing);
}

#[test]
#[ignore]
fn server_sync_real_server_shares_a_household_playlist_with_another_account() {
    let mut server = RealServer::new("household");
    server.start();
    let library = songs(3);
    let paths: Vec<String> = library.iter().map(|entry| entry.path.clone()).collect();
    let mut alice = Device::new("hh-a", &library);
    alice.connect_link(&server.link("alice"));
    let playlist = alice.db.create_playlist("Mix").unwrap();
    alice.db.add_tracks_to_playlist(playlist, &paths).unwrap();
    assert_eq!(alice.sync().state, SyncState::UpToDate);

    server.cli(&["user", "add", "bob"]);
    let mut bob = Device::new("hh-b", &library);
    bob.connect_link(&server.link("bob"));
    assert_eq!(bob.sync().state, SyncState::UpToDate);
    assert!(bob.playlists().get("Mix").is_none(), "a private playlist stays with its owner");

    alice.db.set_playlist_visibility(playlist, "household").unwrap();
    assert_eq!(alice.sync().state, SyncState::UpToDate);
    assert_eq!(bob.sync().state, SyncState::UpToDate);
    assert_eq!(bob.playlists()["Mix"], ["Song 1", "Song 2", "Song 3"]);
    assert_eq!(bob.db.playlist_visibility(bob.playlist_id("Mix")), "household");

    alice.db.set_playlist_visibility(playlist, "private").unwrap();
    assert_eq!(alice.sync().state, SyncState::UpToDate);
    assert_eq!(bob.sync().state, SyncState::UpToDate);
    assert!(!bob.playlists().contains_key("Mix"), "taking it back hides it again");
}

#[test]
#[ignore]
fn server_sync_real_server_hides_a_song_for_one_account_alone() {
    let mut server = RealServer::new("hidden");
    server.start();
    let library = songs(2);
    let mut alice = Device::new("hidden-a", &library);
    let mut tablet = Device::new("hidden-b", &library);
    alice.connect_link(&server.link("alice"));
    tablet.connect_link(&server.link("alice"));
    server.cli(&["user", "add", "bob"]);
    let mut bob = Device::new("hidden-c", &library);
    bob.connect_link(&server.link("bob"));

    alice.db.hide_songs(&[library[0].path.clone()]).unwrap();
    for device in [&mut alice, &mut tablet, &mut bob] {
        assert_eq!(device.sync().state, SyncState::UpToDate);
    }
    let shown = |device: &Device| device.db.fetch_shown_tracks().len();
    assert_eq!((shown(&alice), shown(&tablet), shown(&bob)), (1, 1, 2));
}
