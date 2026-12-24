use super::*;
use crate::remote::downloads::Standing;
use crate::remote::testing::{child_json, song_bytes, wait_until, FixtureServer};
use flaccy_shared::remote::download_ledger::DownloadProgress;

struct Rig {
    base: PathBuf,
    remote: Arc<Remote>,
    fixture: FixtureServer,
    events: Arc<Mutex<Vec<RemoteEvent>>>,
}

impl Drop for Rig {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.base);
    }
}

fn rig(name: &str) -> Rig {
    let base = std::env::temp_dir().join(format!("flaccy-service-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&base);
    let paths = Paths {
        config_dir: base.join("config"),
        cache_dir: base.join("cache"),
        data_dir: base.join("data"),
        db_path: base.join("data/library.sqlite"),
    };
    std::fs::create_dir_all(base.join("data")).unwrap();
    let remote = Remote::start(paths, u64::MAX).unwrap();
    let events = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::clone(&events);
    remote.set_listener(Arc::new(move |event| sink.lock().unwrap().push(event)));
    Rig {
        base,
        remote,
        fixture: FixtureServer::start(),
        events,
    }
}

fn add_fixture_server(rig: &Rig) -> String {
    let server = Server::new("Fixture", &rig.fixture.address(), "ana", "pw", false);
    let id = server.id.clone();
    rig.remote.add_server(server).unwrap();
    id
}

#[test]
fn a_server_is_connected_where_it_is_found_and_saved_once() {
    let rig = rig("connect");
    let page = format!("{}/app/#/album/all", rig.fixture.address().replace("http://", ""));
    let typed = Server::new("Fixture", &page, "ana", "pw", false);

    let (server, info) = Remote::connect(typed).unwrap();
    assert_eq!(server.address, rig.fixture.address());
    assert_eq!(info.summary(), "Navidrome 0.64.2");

    rig.remote.add_server(server.clone()).unwrap();
    rig.remote.add_server(Server::new("Renamed", &format!("{}/", rig.fixture.address()), "ana", "new", false)).unwrap();
    let saved = rig.remote.servers();
    assert_eq!(saved.len(), 1);
    assert_eq!((saved[0].id.as_str(), saved[0].name.as_str(), saved[0].password.as_deref()), (server.id.as_str(), "Renamed", Some("new")));

    rig.remote.add_server(Server::new("Other", &rig.fixture.address(), "bob", "pw", false)).unwrap();
    assert_eq!(rig.remote.servers().len(), 2);
}

#[test]
fn a_website_found_where_no_music_server_is_gets_no_sign_in() {
    let rig = rig("website");
    rig.fixture.act_as_website();
    let bare = rig.fixture.address().replace("http://", "");
    let refused = Remote::connect(Server::new("Nas", &bare, "ana", "hunter2", false)).err().unwrap();
    assert!(matches!(refused, RemoteError::NotOpenSubsonic { .. }), "{refused:?}");
    assert!(rig.fixture.requests().iter().all(|target| !target.contains("u=ana")));
}

#[test]
fn a_jellyfin_without_its_plugin_is_refused_with_the_way_to_add_it() {
    let rig = rig("jellyfin");
    rig.fixture.act_as_jellyfin();
    let error = Remote::connect(Server::new("Fixture", &rig.fixture.address(), "ana", "pw", false)).unwrap_err();
    assert_eq!(error, RemoteError::JellyfinWithoutSubfin { host: "127.0.0.1".to_string() });
    assert!(error.help().is_some());
}

fn seed_songs(rig: &Rig, count: usize) {
    for index in 0..count {
        let id = format!("song-{index}");
        rig.fixture.put(&id, song_bytes(1_200_000 + index, index as u8));
        rig.fixture.add_child(child_json(&id, &format!("Title {index}"), "Album", index as i64 + 1, 1_200_000 + index));
    }
}

#[test]
fn adding_a_server_saves_it_privately_and_removing_it_clears_everything() {
    let rig = rig("lifecycle");
    seed_songs(&rig, 2);
    let id = add_fixture_server(&rig);
    let file = rig.base.join("config/servers.toml");
    let facts = std::fs::metadata(&file).unwrap();
    #[cfg(unix)]
    assert_eq!(std::os::unix::fs::PermissionsExt::mode(&facts.permissions()) & 0o777, 0o600);
    assert!(facts.is_file());

    let report = rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(report.applied.inserted, 2);
    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    assert_eq!(db.fetch_all_tracks().len(), 2);
    let url = rig.remote.proxy_url(&format!("remote://{id}/song-0")).unwrap();
    assert!(url.starts_with(&format!("http://127.0.0.1:{}/", rig.remote.proxy_port())));
    let reply = crate::remote::testing::http_request(rig.remote.proxy_port(), "GET", &format!("/{id}/song-0"), None);
    assert_eq!(reply.status, 200);
    assert!(rig.remote.manager().is_complete(&format!("remote://{id}/song-0")));

    let removed = rig.remote.remove_server(&id).unwrap();
    assert_eq!(removed, 2);
    assert!(db.fetch_all_tracks().is_empty());
    assert!(rig.remote.servers().is_empty());
    assert!(!rig.base.join("cache/remote").join(&id).exists());
    assert!(!rig.remote.manager().is_complete(&format!("remote://{id}/song-0")));
}

#[test]
fn renaming_keeps_the_id_and_therefore_the_songs() {
    let rig = rig("rename");
    seed_songs(&rig, 1);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    rig.remote.rename_server(&id, "Home Server").unwrap();
    assert_eq!(rig.remote.server_name(&id), "Home Server");
    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    assert_eq!(db.fetch_all_tracks()[0].rel_path, format!("remote://{id}/song-0"));
}

#[test]
fn a_flaccy_server_that_looks_up_takes_its_albums_and_answers_for_its_lyrics() {
    let rig = rig("lookups");
    seed_songs(&rig, 2);
    rig.fixture.act_as_flaccy_server(true);
    rig.fixture.set_server_lyrics("song-0", serde_json::json!({"status": "found", "synced": "[00:01.00]Rise", "instrumental": false}));
    rig.fixture.set_server_lyrics("song-1", serde_json::json!({"status": "missing", "instrumental": false}));
    let server = Server::flaccy_library("Home", &rig.fixture.address(), "device-token", None);
    let id = server.id.clone();
    rig.remote.add_server(server).unwrap();
    rig.remote.sync(&id, &|_| {}).unwrap();

    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    assert!(db.server_looks_up(&id));
    let due = db.due_album_keys(flaccy_shared::enrichment_job::Scope::Album.current_version(), chrono::Utc::now(), 10);
    assert!(due.is_empty(), "the server's albums are its own to look up: {due:?}");

    let found = rig.remote.server_lyrics(&format!("remote://{id}/song-0")).expect("the server has them");
    assert_eq!(found.synced.as_deref(), Some("[00:01.00]Rise"));
    assert_eq!(rig.remote.server_lyrics(&format!("remote://{id}/song-1")).unwrap().status, "missing");
    assert!(rig.remote.server_lyrics(&format!("remote://{id}/song-9")).is_none(), "pending is asked elsewhere");
    assert!(rig.fixture.bearers().iter().all(|bearer| bearer == "Bearer device-token"));

    let lookups = rig.remote.client_for(&id).unwrap().lookups().unwrap();
    assert_eq!((lookups.albums.found, lookups.lyrics.found, lookups.waiting()), (11, 120, 0));

    rig.fixture.act_as_flaccy_server(false);
    rig.remote.sync(&id, &|_| {}).unwrap();
    assert!(!db.server_looks_up(&id));
    assert_eq!(db.due_album_keys(flaccy_shared::enrichment_job::Scope::Album.current_version(), chrono::Utc::now(), 10).len(), 1);
}

#[test]
fn the_year_and_genre_a_server_gives_fill_only_what_the_album_lacks() {
    let rig = rig("details");
    seed_songs(&rig, 1);
    rig.fixture.clear_catalog();
    let mut child = child_json("song-0", "Title 0", "Album", 1, 1_200_000);
    child["year"] = serde_json::json!(1999);
    child["genre"] = serde_json::json!("Shoegaze");
    rig.fixture.add_child(child);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    let artist = db.fetch_all_tracks()[0].artist.clone();
    let info = db.album_info_status("Album", &artist).expect("the album has details");
    assert_eq!((info.year.as_deref(), info.genre.as_deref()), (Some("1999"), Some("Shoegaze")));

    rusqlite::Connection::open(rig.base.join("data/library.sqlite"))
        .unwrap()
        .execute("UPDATE albumInfo SET genre = 'Dream Pop' WHERE title = 'Album'", [])
        .unwrap();
    rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(db.album_info_status("Album", &artist).unwrap().genre.as_deref(), Some("Dream Pop"));
}

#[test]
fn lyrics_are_never_asked_of_a_server_that_is_not_a_flaccy_server() {
    let rig = rig("lookups-plain");
    seed_songs(&rig, 1);
    rig.fixture.act_as_flaccy_server(true);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    assert!(rig.remote.server_lyrics(&format!("remote://{id}/song-0")).is_none());
    assert!(rig.fixture.bearers().is_empty());
    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    assert!(!db.server_looks_up(&id));
}

#[test]
fn a_sync_stores_the_album_cover_once() {
    let rig = rig("covers");
    seed_songs(&rig, 3);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(rig.fixture.cover_requests(), 1);
    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    assert!(db.fetch_album_artwork("Album", "Fixture Band").is_some());
    assert!(rig.events.lock().unwrap().iter().any(|event| matches!(event, RemoteEvent::CoversReady(_))));
    rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(rig.fixture.cover_requests(), 1);
}

#[test]
fn a_release_the_server_files_under_one_credit_takes_the_cover_the_server_shows_for_it() {
    let rig = rig("refiled-covers");
    let list = |credit: Option<&str>| {
        rig.fixture.clear_catalog();
        for (index, performer) in ["Uematsu", "Hamauzu"].into_iter().enumerate() {
            let id = format!("song-{index}");
            rig.fixture.put(&id, song_bytes(1_200_000, index as u8));
            let mut child = child_json(&id, &format!("Title {index}"), "Score", index as i64 + 1, 1_200_000);
            child["artist"] = serde_json::json!(performer);
            child["albumId"] = serde_json::json!(format!("al-{}", credit.unwrap_or(performer)));
            child["displayAlbumArtist"] = serde_json::json!(credit.unwrap_or(performer));
            rig.fixture.add_child(child);
        }
    };
    list(None);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let db = Db::open(&rig.base.join("data/library.sqlite")).unwrap();
    db.replace_album_cover("Score", "Various Artists", b"another album's cover").unwrap();
    let asked = rig.fixture.cover_requests();

    list(Some("Various Artists"));
    let report = rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(report.refiled_covers.len(), 1);
    assert_eq!(rig.fixture.cover_requests(), asked + 1);
    let kept = db.fetch_album_artwork("Score", "Various Artists").unwrap();
    assert_eq!(kept, db.fetch_album_artwork("Score", "Uematsu").unwrap());

    assert!(rig.remote.sync(&id, &|_| {}).unwrap().refiled_covers.is_empty());
    assert_eq!(rig.fixture.cover_requests(), asked + 1);
}

#[test]
fn a_new_version_drops_the_cached_bytes_and_reports_the_song() {
    let rig = rig("newversion");
    seed_songs(&rig, 1);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let path = format!("remote://{id}/song-0");
    crate::remote::testing::http_request(rig.remote.proxy_port(), "GET", &format!("/{id}/song-0"), None);
    assert!(rig.remote.manager().is_complete(&path));
    rig.fixture.put("song-0", song_bytes(1_500_000, 99));
    rig.fixture.clear_catalog();
    rig.fixture.add_child(child_json("song-0", "Title 0", "Album", 1, 1_500_000));
    let report = rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(report.applied.new_versions, vec!["song-0".to_string()]);
    assert!(!rig.remote.manager().is_complete(&path));
    assert!(rig.events.lock().unwrap().contains(&RemoteEvent::NewVersions(vec![path])));
}

#[test]
fn a_kept_song_that_changes_on_the_server_is_downloaded_again_and_stays_kept() {
    let rig = rig("kept-new-version");
    seed_songs(&rig, 1);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let path = format!("remote://{id}/song-0");
    rig.remote.pin(std::slice::from_ref(&path));
    wait_until(|| rig.remote.is_downloaded(&path));
    let changed = song_bytes(1_500_000, 99);
    rig.fixture.put("song-0", changed.clone());
    rig.fixture.clear_catalog();
    rig.fixture.add_child(child_json("song-0", "Title 0", "Album", 1, 1_500_000));
    let report = rig.remote.sync(&id, &|_| {}).unwrap();
    assert_eq!(report.applied.new_versions, vec!["song-0".to_string()]);
    wait_until(|| rig.remote.is_downloaded(&path));
    assert!(rig.remote.is_pinned(&path));
    let kept = rig.base.join("data/remote").join(&id).join("song-0.flac");
    assert_eq!(std::fs::read(kept).unwrap(), changed);
}

#[test]
fn an_offline_server_dims_songs_that_are_not_on_this_computer() {
    let rig = rig("offline");
    seed_songs(&rig, 2);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let cached = format!("remote://{id}/song-0");
    let absent = format!("remote://{id}/song-1");
    crate::remote::testing::http_request(rig.remote.proxy_port(), "GET", &format!("/{id}/song-0"), None);
    assert_eq!(rig.remote.availability(&absent), Availability::Online);
    rig.fixture.go_offline();
    rig.remote.manager().set_reachable(&id, false);
    assert_eq!(rig.remote.availability(&cached), Availability::Cached);
    assert_eq!(rig.remote.availability(&absent), Availability::Offline);
    let message = rig.remote.unplayable_message(&absent, "Title 1").unwrap();
    assert_eq!(
        message,
        "“Title 1” isn't downloaded and Fixture can't be reached. Connect to the network or Tailscale and try again."
    );
    assert_eq!(rig.remote.unplayable_message(&cached, "Title 0"), None);
}

#[test]
fn keeping_songs_downloads_them_into_the_data_folder() {
    let rig = rig("keep");
    seed_songs(&rig, 2);
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let paths: Vec<String> = (0..2).map(|index| format!("remote://{id}/song-{index}")).collect();
    rig.remote.pin(&paths);
    wait_until(|| paths.iter().all(|path| rig.remote.is_downloaded(path)));
    for index in 0..2 {
        let kept = rig.base.join("data/remote").join(&id).join(format!("song-{index}.flac"));
        assert_eq!(std::fs::read(kept).unwrap(), song_bytes(1_200_000 + index, index as u8));
    }
    rig.remote.unpin(&paths[..1]);
    assert!(!rig.remote.is_pinned(&paths[0]));
    assert!(rig.remote.is_downloaded(&paths[1]));
}

fn synced_songs(rig: &Rig, count: usize) -> (String, Vec<String>) {
    seed_songs(rig, count);
    let id = add_fixture_server(rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let paths = (0..count).map(|index| format!("remote://{id}/song-{index}")).collect();
    (id, paths)
}

fn toasts(rig: &Rig) -> Vec<String> {
    let events = rig.events.lock().unwrap();
    events.iter().filter_map(|event| if let RemoteEvent::Toast(words) = event { Some(words.clone()) } else { None }).collect()
}

/// The library as the next launch of the app finds it.
fn relaunch(rig: &Rig) -> Arc<Remote> {
    let paths = Paths {
        config_dir: rig.base.join("config"),
        cache_dir: rig.base.join("cache"),
        data_dir: rig.base.join("data"),
        db_path: rig.base.join("data/library.sqlite"),
    };
    Remote::start(paths, u64::MAX).unwrap()
}

#[test]
fn downloads_wait_for_a_server_that_went_away_and_go_on_when_it_answers() {
    let rig = rig("queue-away");
    let (id, paths) = synced_songs(&rig, 5);
    rig.fixture.go_offline();
    rig.remote.pin(&paths);
    let manager = rig.remote.manager();
    wait_until(|| manager.downloads_standing() == Standing::WaitingForConnection);
    assert_eq!(manager.download_progress(&paths), DownloadProgress::Running { done: 0, total: 5 });
    rig.fixture.come_back();
    manager.set_reachable(&id, true);
    wait_until(|| manager.downloads_standing() == Standing::Idle);
    assert_eq!(manager.download_progress(&paths), DownloadProgress::Complete { total: 5 });
    assert_eq!(toasts(&rig).last().unwrap(), "Downloaded 5 songs. They stay on this computer until you remove the download.");
}

#[test]
fn downloads_go_on_after_the_app_was_closed_and_a_pause_outlives_it_too() {
    let rig = rig("queue-relaunch");
    let (_, paths) = synced_songs(&rig, 4);
    rig.fixture.go_offline();
    rig.remote.pin(&paths);
    wait_until(|| rig.remote.manager().downloads_standing() == Standing::WaitingForConnection);
    rig.remote.manager().pause_downloads();
    rig.fixture.come_back();

    let paused = relaunch(&rig);
    paused.manager().resume_pins();
    assert_eq!(paused.manager().downloads_standing(), Standing::Paused);
    assert!(paths.iter().all(|path| paused.manager().is_queued(path)));
    paused.manager().resume_downloads();
    wait_until(|| paused.manager().downloads_standing() == Standing::Idle);
    assert!(paths.iter().all(|path| paused.is_downloaded(path)));

    let after = relaunch(&rig);
    assert_eq!(after.manager().downloads_standing(), Standing::Idle);
}

#[test]
fn a_song_the_server_cannot_send_is_given_up_and_the_rest_arrives() {
    let rig = rig("queue-broken");
    let (_, paths) = synced_songs(&rig, 4);
    rig.fixture.lose("song-1");
    rig.remote.pin(&paths);
    wait_until(|| rig.remote.manager().downloads_standing() == Standing::Idle);
    let here: Vec<bool> = paths.iter().map(|path| rig.remote.is_downloaded(path)).collect();
    assert_eq!(here, [true, false, true, true]);
    assert!(!rig.remote.is_pinned(&paths[1]));
    wait_until(|| toasts(&rig).last().is_some_and(|words| words.starts_with("Couldn’t download “Title 1” — ")));
}

#[test]
fn a_refused_sign_in_holds_the_songs_until_it_is_put_right() {
    let rig = rig("queue-refused");
    let (_, paths) = synced_songs(&rig, 3);
    rig.fixture.reject_logins();
    rig.remote.pin(&paths);
    let manager = rig.remote.manager();
    wait_until(|| matches!(manager.downloads_standing(), Standing::Stuck(_)));
    assert_eq!(toasts(&rig).iter().filter(|words| words.starts_with("Downloads stopped — ")).count(), 1);
    rig.fixture.accept_logins();
    rig.remote.add_server(Server::new("Fixture", &rig.fixture.address(), "ana", "pw", false)).unwrap();
    wait_until(|| paths.iter().all(|path| rig.remote.is_downloaded(path)));
}

#[test]
fn songs_taken_back_while_they_are_on_their_way_do_not_arrive() {
    let rig = rig("queue-stop");
    let (_, paths) = synced_songs(&rig, 6);
    rig.remote.pin(&paths);
    rig.remote.unpin(&paths);
    let manager = rig.remote.manager();
    assert_eq!(manager.downloads_standing(), Standing::Idle);
    wait_until(|| paths.iter().all(|path| !rig.remote.is_pinned(path)));
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(manager.download_progress(&paths), DownloadProgress::Available { missing: 6 });
    assert_eq!(toasts(&rig).len(), 1, "stopping says nothing about songs that did not come");
}

#[test]
fn a_download_in_aac_keeps_the_servers_conversion_and_the_original_quality_keeps_the_file() {
    let rig = rig("keep-aac");
    seed_songs(&rig, 2);
    rig.fixture.convert_to_aac();
    let id = add_fixture_server(&rig);
    rig.remote.sync(&id, &|_| {}).unwrap();
    let converted = format!("remote://{id}/song-0");
    let original = format!("remote://{id}/song-1");
    crate::remote::testing::http_request(rig.remote.proxy_port(), "GET", &format!("/{id}/song-0"), None);
    rig.remote.set_download_quality(flaccy_shared::remote::download_quality::DownloadQuality::Aac256);
    rig.remote.pin(std::slice::from_ref(&converted));
    wait_until(|| rig.remote.is_downloaded(&converted));
    let folder = rig.base.join("data/remote").join(&id);
    assert_eq!(std::fs::read(folder.join("song-0.aac")).unwrap(), b"aac:song-0");
    let sidecar = crate::remote::cache::Store::read_sidecar(&folder.join("song-0.aac")).unwrap();
    assert_eq!(sidecar.conversion.as_deref(), Some("aac256"));
    assert!(!rig.base.join("cache/remote").join(&id).join("song-0.flac").exists(), "the cached original went");
    let served = crate::remote::testing::http_request(rig.remote.proxy_port(), "GET", &format!("/{id}/song-0"), None);
    assert_eq!(served.body, b"aac:song-0");

    rig.remote.set_download_quality(flaccy_shared::remote::download_quality::DownloadQuality::Original);
    rig.remote.pin(std::slice::from_ref(&original));
    wait_until(|| rig.remote.is_downloaded(&original));
    assert_eq!(std::fs::read(folder.join("song-1.flac")).unwrap(), song_bytes(1_200_001, 1));
}

#[test]
fn scrobbles_and_stars_reach_the_server() {
    let rig = rig("state");
    seed_songs(&rig, 1);
    let id = add_fixture_server(&rig);
    let path = format!("remote://{id}/song-0");
    rig.remote.scrobble(&path, false);
    rig.remote.scrobble(&path, true);
    rig.remote.set_starred(&path, true);
    rig.remote.set_starred(&path, false);
    wait_until(|| rig.fixture.scrobbles().len() == 2 && rig.fixture.stars().len() == 2);
    let mut scrobbles = rig.fixture.scrobbles();
    scrobbles.sort();
    assert_eq!(scrobbles, vec![("song-0".to_string(), false), ("song-0".to_string(), true)]);
    let mut stars = rig.fixture.stars();
    stars.sort();
    assert_eq!(stars, vec![("song-0".to_string(), false), ("song-0".to_string(), true)]);
}

#[test]
fn a_second_sync_while_one_runs_is_refused() {
    let rig = rig("busy");
    seed_songs(&rig, 1);
    let id = add_fixture_server(&rig);
    rig.remote.syncing.lock().unwrap().insert(id.clone());
    assert_eq!(rig.remote.sync(&id, &|_| {}).unwrap_err(), SyncFailure::Busy);
}

#[test]
fn the_image_check_recognises_the_formats_covers_come_in() {
    assert!(looks_like_image(&[0xff, 0xd8, 0xff]));
    assert!(looks_like_image(&[0x89, b'P', b'N', b'G', 1]));
    assert!(!looks_like_image(b"<html>"));
}

#[test]
fn the_flaccy_servers_music_joins_as_one_marked_entry_and_leaves_with_its_songs() {
    use crate::server_sync::library;
    let rig = rig("flaccy-library");
    seed_songs(&rig, 2);
    let address = rig.fixture.address();
    assert!(library::attach(&rig.remote, "arch", &address, "tok", None).unwrap());
    assert!(!library::attach(&rig.remote, "arch", &address, "tok", None).unwrap());
    assert_eq!(rig.remote.servers().len(), 1);
    let server = library::find(&rig.remote).unwrap();
    assert!(server.flaccy_server && server.uses_api_key());
    rig.remote.sync(&server.id, &|_| {}).unwrap();
    let saved = std::fs::read_to_string(rig.base.join("config/servers.toml")).unwrap();
    assert!(saved.contains("flaccy_server = true"));
    assert_eq!(library::detach(&rig.remote).unwrap(), 2);
    assert!(library::find(&rig.remote).is_none());
    assert_eq!(library::detach(&rig.remote).unwrap(), 0);
}

#[test]
fn another_token_replaces_the_entry_and_another_name_only_renames_it() {
    use crate::server_sync::library;
    let rig = rig("flaccy-library-replace");
    let address = rig.fixture.address();
    library::attach(&rig.remote, "arch", &address, "tok", None).unwrap();
    let first = library::find(&rig.remote).unwrap().id;
    assert!(!library::attach(&rig.remote, "Arch Box", &address, "tok", None).unwrap());
    let renamed = library::find(&rig.remote).unwrap();
    assert_eq!((renamed.id.as_str(), renamed.name.as_str()), (first.as_str(), "Arch Box"));
    assert!(library::attach(&rig.remote, "Arch Box", &address, "other", None).unwrap());
    assert_ne!(library::find(&rig.remote).unwrap().id, first);
    assert_eq!(rig.remote.servers().len(), 1);
}

#[test]
fn plays_and_loves_of_the_flaccy_servers_music_are_left_to_the_sync() {
    use crate::server_sync::library;
    let rig = rig("flaccy-library-quiet");
    seed_songs(&rig, 2);
    library::attach(&rig.remote, "arch", &rig.fixture.address(), "tok", None).unwrap();
    let flaccy = library::find(&rig.remote).unwrap().id;
    let regular = add_fixture_server(&rig);
    rig.remote.scrobble(&format!("remote://{flaccy}/song-0"), true);
    rig.remote.set_starred(&format!("remote://{flaccy}/song-0"), true);
    rig.remote.scrobble(&format!("remote://{regular}/song-1"), true);
    rig.remote.set_starred(&format!("remote://{regular}/song-1"), true);
    wait_until(|| !rig.fixture.scrobbles().is_empty() && !rig.fixture.stars().is_empty());
    let scrobbled: Vec<String> = rig.fixture.scrobbles().into_iter().map(|(song, _)| song).collect();
    let starred: Vec<String> = rig.fixture.stars().into_iter().map(|(song, _)| song).collect();
    assert_eq!((scrobbled, starred), (vec!["song-1".to_string()], vec!["song-1".to_string()]));
}

#[test]
fn a_server_that_refuses_the_key_is_unreachable_and_asked_again_only_now_and_then() {
    use crate::server_sync::library;
    let rig = rig("flaccy-library-refused");
    let address = rig.fixture.address();
    library::attach(&rig.remote, "arch", &address, "revoked", None).unwrap();
    let id = library::find(&rig.remote).unwrap().id;
    rig.fixture.reject_logins();
    rig.remote.ping_all(0);
    assert!(!rig.remote.manager().is_reachable(&id));
    assert!(rig.remote.is_refused(&id));
    rig.remote.manager().set_reachable(&id, true);
    rig.remote.ping_all(1);
    assert!(rig.remote.manager().is_reachable(&id));
    rig.remote.ping_all(REFUSED_PING_EVERY);
    assert!(!rig.remote.manager().is_reachable(&id));
}

#[test]
fn the_change_probe_names_a_server_only_after_songs_arrive_there() {
    let rig = rig("change-probe");
    seed_songs(&rig, 2);
    let id = add_fixture_server(&rig);
    assert_eq!(rig.remote.changed_servers().len(), 1, "a server never synced in this run counts as changed");

    rig.remote.sync(&id, &|_| {}).unwrap();
    assert!(rig.remote.changed_servers().is_empty(), "nothing moved since the sync");

    rig.fixture.put("song-new", song_bytes(1_300_000, 9));
    rig.fixture.add_child(child_json("song-new", "Arrived Later", "Album", 3, 1_300_000));
    let changed = rig.remote.changed_servers();
    assert_eq!(changed.iter().map(|server| server.id.as_str()).collect::<Vec<_>>(), vec![id.as_str()]);

    assert_eq!(rig.remote.sync(&id, &|_| {}).unwrap().applied.inserted, 1);
    assert!(rig.remote.changed_servers().is_empty());
    rig.fixture.go_offline();
    assert!(rig.remote.changed_servers().is_empty(), "a server that does not answer is left to the periodic sync");
}
