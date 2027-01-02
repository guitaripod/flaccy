use crate::double::Double;
use crate::rig::{songs, Device};
use flaccy_shared::song_times::SongTimes;
use flaccy_shared::smart_playlist::{SmartCondition, SmartField, SmartOperator, SmartPlaylistRules};
use flaccy_shared::track_info::{Edit, Field, Values};

fn id_of(device: &Device, title: &str) -> i64 {
    device
        .raw()
        .query_row("SELECT id FROM tracks WHERE title = ?1 OR id IN (SELECT trackId FROM trackEdits WHERE sourceTitle = ?1)", [title], |row| row.get(0))
        .unwrap()
}

fn title_of(device: &Device, id: i64) -> String {
    device
        .raw()
        .query_row("SELECT title FROM tracks WHERE id = ?1", [id], |row| row.get(0))
        .unwrap()
}

fn edit(fields: Field, title: &str, track: i64) -> Edit {
    Edit {
        fields,
        values: Values {
            title: title.into(),
            artist: "The Artist".into(),
            album_title: "The Album".into(),
            album_artist: None,
            track_number: track,
            disc_number: None,
        },
    }
}

fn loved() -> SmartPlaylistRules {
    SmartPlaylistRules {
        conditions: vec![SmartCondition::new(SmartField::Loved, SmartOperator::IsTrue)],
        seed: u64::MAX - 7,
        ..Default::default()
    }
}

#[test]
fn a_get_info_edit_follows_the_song_to_the_other_device_and_a_revert_there_undoes_it_here() {
    let double = Double::start();
    let library = songs(2);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let mine = id_of(&first, "Song 1");
    let theirs = id_of(&second, "Song 1");

    first
        .db
        .edit_track_info(&[mine], &edit(Field::TITLE.union(Field::TRACK_NUMBER), "Renamed", 7))
        .unwrap();
    first.sync();
    second.sync();
    assert_eq!(title_of(&second, theirs), "Renamed");
    let info = second.db.track_info(&[theirs]).unwrap().remove(0);
    assert_eq!(info.values.track_number, 7);
    assert_eq!(info.edited, Field::TITLE.union(Field::TRACK_NUMBER));
    let pending: i64 = second.raw().query_row("SELECT COUNT(*) FROM sync_pending", [], |row| row.get(0)).unwrap();
    assert_eq!(pending, 0, "a synced edit is not sent back");

    second.db.edit_track_info(&[theirs], &edit(Field::TITLE, "Again", 0)).unwrap();
    second.sync();
    first.sync();
    assert_eq!(title_of(&first, mine), "Again", "the edited song keeps its tags' key");
    assert_eq!(first.db.track_info(&[mine]).unwrap()[0].values.track_number, 7);

    second.db.revert_track_info(&[theirs]).unwrap();
    second.sync();
    first.sync();
    assert_eq!(title_of(&first, mine), "Song 1");
    assert_eq!(first.db.track_info(&[mine]).unwrap()[0].edited, Field::NONE);
}

#[test]
fn edits_made_before_linking_reach_the_server_and_an_albums_details_follow() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    let mine = id_of(&first, "Song 1");
    first.db.edit_track_info(&[mine], &edit(Field::TITLE, "Before", 0)).unwrap();
    first.connect(&double, "marcus");
    first.sync();
    second.connect(&double, "marcus");
    second.sync();
    assert_eq!(title_of(&second, id_of(&second, "Song 1")), "Before");

    first
        .db
        .set_album_details(&[mine], "The Album", "The Artist", Some(Some("1999")), Some(Some("Jazz")))
        .unwrap();
    first.sync();
    second.sync();
    let (year, genre): (Option<String>, Option<String>) = second
        .raw()
        .query_row(
            "SELECT year, genre FROM albumInfo WHERE title = 'The Album' AND artist = 'The Artist'",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .unwrap();
    assert_eq!(year.as_deref(), Some("1999"));
    assert_eq!(genre.as_deref(), Some("Jazz"));
}

/// A year set where nobody knows the genre leaves the genre the other device has, and a genre cleared by hand goes
/// everywhere, whatever the songs' own tags say.
#[test]
fn a_detail_travels_when_it_was_set_or_cleared_and_not_when_it_is_only_unknown() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    second.raw().execute("UPDATE tracks SET taggedYear = '2001', taggedGenre = 'Soul'", []).unwrap();
    let mine = id_of(&first, "Song 1");
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let shown = |device: &Device| {
        let library = flaccy_library::library::load(&device.db, false);
        (library.albums[0].year.clone(), library.albums[0].genre.clone())
    };
    let text = |text: &str| Some(text.to_owned());
    assert_eq!(shown(&second), (text("2001"), text("Soul")));

    first.db.set_album_details(&[mine], "The Album", "The Artist", Some(Some("1999")), None).unwrap();
    first.sync();
    second.sync();
    assert_eq!(shown(&first), (text("1999"), None));
    assert_eq!(shown(&second), (text("1999"), text("Soul")));

    first.db.set_album_details(&[mine], "The Album", "The Artist", None, Some(None)).unwrap();
    first.sync();
    second.sync();
    assert_eq!(shown(&second), (text("1999"), None));
}

/// A phone on an older version names the album's artist by their lead alone, and the edit still lands on the whole name.
#[test]
fn an_albums_details_find_it_under_the_short_name_an_older_version_sends() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    for device in [&first, &second] {
        device
            .raw()
            .execute("UPDATE tracks SET artist = 'Simon & Garfunkel', albumTitle = 'Bookends'", [])
            .unwrap();
    }
    let mine = id_of(&first, "Song 1");
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    first
        .db
        .set_album_details(&[mine], "Bookends", "Simon", Some(Some("1968")), Some(None))
        .unwrap();
    first.sync();
    second.sync();
    let year: Option<String> = second
        .raw()
        .query_row(
            "SELECT year FROM albumInfo WHERE title = 'Bookends' AND artist = 'Simon & Garfunkel'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(year.as_deref(), Some("1968"));
}

#[test]
fn smart_playlists_follow_across_devices_and_a_delete_removes_them_everywhere() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.db.create_smart_playlist("Before linking", &loved()).unwrap();
    first.connect(&double, "marcus");
    first.sync();
    let made = first.db.create_smart_playlist("Loved", &loved()).unwrap();
    first.sync();

    second.connect(&double, "marcus");
    second.sync();
    let arrived = second.db.smart_playlists().unwrap();
    let mut names: Vec<&str> = arrived.iter().map(|playlist| playlist.name.as_str()).collect();
    names.sort();
    assert_eq!(names, ["Before linking", "Loved"]);
    let theirs = arrived.iter().find(|playlist| playlist.name == "Loved").unwrap();
    assert_eq!(theirs.rules, loved(), "the seed survives the trip");
    assert_eq!(
        second.db.smart_playlist_sync_id(theirs.id).unwrap(),
        first.db.smart_playlist_sync_id(made).unwrap()
    );

    second.db.update_smart_playlist(theirs.id, "Loved songs", &loved()).unwrap();
    second.sync();
    first.sync();
    assert_eq!(first.db.smart_playlist(made).unwrap().unwrap().name, "Loved songs");

    first.db.delete_smart_playlist(made).unwrap();
    first.sync();
    second.sync();
    let left: Vec<String> = second.db.smart_playlists().unwrap().into_iter().map(|playlist| playlist.name).collect();
    assert_eq!(left, ["Before linking"]);
}

#[test]
fn a_computer_linked_before_edits_synced_sends_them_once() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    first.sync();
    let mine = id_of(&first, "Song 1");
    first
        .raw()
        .execute_batch(&format!(
            "INSERT INTO trackEdits (trackId, fields, title, sourceTitle, editedAt) VALUES ({mine}, 1, 'Old edit', 'Song 1', '2026-01-01 00:00:00');
             DELETE FROM sync_meta WHERE key = 'edits_imported';"
        ))
        .unwrap();
    first.sync();
    first.sync();
    let pending: i64 = first.raw().query_row("SELECT COUNT(*) FROM sync_pending WHERE acked = 0", [], |row| row.get(0)).unwrap_or(0);
    assert_eq!(pending, 0);

    second.connect(&double, "marcus");
    second.sync();
    assert_eq!(title_of(&second, id_of(&second, "Song 1")), "Old edit");
}

#[test]
fn a_songs_start_and_stop_follow_it_across_devices_and_through_a_rename() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    let early = SongTimes::new(5_000, None);
    first.db.set_song_times("Before", "Linking", early).unwrap();
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let times = SongTimes::new(12_000, Some(150_000));
    first.db.set_song_times("Song 1", "The Artist", times).unwrap();
    first.sync();
    second.sync();
    let key = flaccy_library::server_sync::song_key_of("Song 1", "The Artist");
    let early_key = flaccy_library::server_sync::song_key_of("Before", "Linking");
    let arrived = second.db.song_times().unwrap();
    assert_eq!(arrived.get(&key), Some(&times));
    assert_eq!(arrived.get(&early_key), Some(&early));

    let mine = id_of(&first, "Song 1");
    first.db.edit_track_info(&[mine], &edit(Field::TITLE, "Renamed", 0)).unwrap();
    first.sync();
    second.sync();
    let renamed = flaccy_library::server_sync::song_key_of("Renamed", "The Artist");
    assert_eq!(first.db.song_times().unwrap().get(&renamed), Some(&times));
    assert_eq!(second.db.song_times().unwrap().get(&renamed), Some(&times));

    second.db.set_song_times("Renamed", "The Artist", SongTimes::default()).unwrap();
    second.sync();
    first.sync();
    assert_eq!(first.db.song_times().unwrap().get(&renamed), None);
}

#[test]
fn an_albums_volume_reaches_every_device_before_and_after_linking_and_clearing_it_does_too() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.db.set_album_gain("Early", "The Artist", 15).unwrap();
    first.connect(&double, "marcus");
    first.sync();
    assert_eq!(first.db.set_album_gain("The Album", "The Artist", -400).unwrap(), -120);
    first.sync();
    second.connect(&double, "marcus");
    second.sync();
    let key = flaccy_library::db::album_gain_key("The Album", "The Artist");
    let early = flaccy_library::db::album_gain_key("Early", "The Artist");
    let expected = std::collections::HashMap::from([(key.clone(), -120), (early.clone(), 15)]);
    assert_eq!(second.db.album_gains().unwrap(), expected);

    second.db.set_album_gain("the album", "The Artist feat. Somebody", 0).unwrap();
    second.sync();
    first.sync();
    assert_eq!(first.db.album_gains().unwrap(), std::collections::HashMap::from([(early, 15)]));
}

/// A version that did not know album volumes kept them among its synced values; the next one reads them from there.
#[test]
fn an_albums_volume_pulled_by_an_older_version_is_found_after_the_update() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    first.db.set_album_gain("The Album", "The Artist", 25).unwrap();
    first.sync();
    second.sync();
    second
        .raw()
        .execute_batch("DELETE FROM albumGains; UPDATE sync_meta SET value = '2/' || substr(value, 3) WHERE key = 'tracks_signature';")
        .unwrap();
    flaccy_library::server_sync::resolve_ghosts(&second.db).unwrap();
    assert_eq!(second.db.album_gains().unwrap().values().copied().collect::<Vec<_>>(), [25]);
}

#[test]
fn a_hidden_song_is_hidden_on_every_device_before_and_after_linking_and_comes_back_on_all() {
    let double = Double::start();
    let library = songs(3);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    let early = first.db.hide_songs(&[library[0].path.clone()]).unwrap();
    first.connect(&double, "marcus");
    first.sync();
    let late = first.db.hide_songs(&[library[1].path.clone()]).unwrap();
    first.sync();
    second.connect(&double, "marcus");
    second.sync();
    let titles = |device: &Device| -> Vec<String> { device.db.fetch_shown_tracks().into_iter().map(|track| track.title).collect() };
    assert_eq!(titles(&second), ["Song 3"]);
    assert_eq!(second.db.fetch_all_tracks().len(), 3);

    assert_eq!(second.db.show_hidden_songs(&[early, late].concat()).unwrap(), 2);
    second.sync();
    first.sync();
    assert_eq!(titles(&first), ["Song 1", "Song 2", "Song 3"]);
}
