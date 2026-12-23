use crate::double::Double;
use crate::rig::{songs, Device};
use flaccy_library::server_sync::SyncState;
use flaccy_shared::playlist_editing;
use std::collections::HashSet;

fn titles(values: &[&str]) -> Vec<String> {
    values.iter().map(|value| value.to_string()).collect()
}

#[test]
fn removed_songs_come_back_where_they_stood_on_every_device() {
    let double = Double::start();
    let library = songs(5);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let paths: Vec<String> = library.iter().map(|song| song.path.clone()).collect();
    let playlist = first.db.create_playlist_with_tracks("Mix", &paths).unwrap();
    assert_eq!(first.sync().state, SyncState::UpToDate);
    second.sync();
    let rows = first.db.playlist_tracks(playlist);
    let removed = first
        .db
        .remove_playlist_entries(playlist, &[rows[3].row_id, rows[0].row_id])
        .unwrap();
    assert_eq!(removed.iter().map(|entry| entry.index).collect::<Vec<_>>(), vec![0, 3]);
    first.sync();
    second.sync();
    assert_eq!(second.playlists()["Mix"], titles(&["Song 2", "Song 3", "Song 5"]));
    first.db.restore_playlist_entries(playlist, &removed).unwrap();
    first.sync();
    second.sync();
    let all = titles(&["Song 1", "Song 2", "Song 3", "Song 4", "Song 5"]);
    assert_eq!(first.playlists()["Mix"], all);
    assert_eq!(second.playlists()["Mix"], all);
}

#[test]
fn folders_stay_local_across_sync_and_new_server_playlists_land_in_root() {
    let double = Double::start();
    let library = songs(2);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let folder = first.db.create_playlist_folder("Road").unwrap();
    let playlist = first.db.create_playlist_in_folder("Mix", Some(folder)).unwrap();
    first.sync();
    second.sync();
    let synced = second
        .db
        .fetch_playlists()
        .into_iter()
        .find(|row| row.name == "Mix")
        .expect("the synced playlist");
    assert_eq!(synced.folder_id, None);
    assert!(second.db.playlist_folders().is_empty());

    second.db.rename_playlist(synced.id, "Mix Remote").unwrap();
    second.sync();
    first.sync();
    let kept = first.db.fetch_playlists().into_iter().find(|row| row.id == playlist).unwrap();
    assert_eq!(kept.name, "Mix Remote");
    assert_eq!(kept.folder_id, Some(folder));

    first.db.move_playlist_to_folder(playlist, None).unwrap();
    first.sync();
    second.sync();
    assert_eq!(
        first.db.fetch_playlists().into_iter().find(|row| row.id == playlist).unwrap().folder_id,
        None
    );
    assert_eq!(
        second.db.fetch_playlists().into_iter().find(|row| row.id == synced.id).unwrap().folder_id,
        None
    );
}

#[test]
fn one_dragged_row_reaches_the_other_device_in_its_new_place() {
    let double = Double::start();
    let library = songs(5);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let paths: Vec<String> = library.iter().map(|song| song.path.clone()).collect();
    let playlist = first.db.create_playlist_with_tracks("Mix", &paths).unwrap();
    first.sync();
    second.sync();
    let ids: Vec<i64> = first.db.playlist_tracks(playlist).iter().map(|row| row.row_id).collect();
    let order = playlist_editing::moved(&ids, &HashSet::from([ids[0]]), playlist_editing::insertion_index(0, 3));
    first.db.reorder_playlist(playlist, &order).unwrap();
    first.sync();
    second.sync();
    assert_eq!(second.playlists()["Mix"], titles(&["Song 2", "Song 3", "Song 4", "Song 1", "Song 5"]));
}

#[test]
fn a_playlist_filled_in_from_its_list_has_the_same_order_on_the_other_device() {
    let double = Double::start();
    let library = songs(5);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let paths: Vec<String> = library.iter().map(|song| song.path.clone()).collect();
    let playlist = first.db.create_playlist_with_tracks("Mix", &[paths[1].clone(), paths[3].clone()]).unwrap();
    first.sync();
    second.sync();
    let lacking = first.db.complete_playlist(playlist, &paths).unwrap();
    assert_eq!(lacking, Some(vec![paths[0].clone(), paths[2].clone(), paths[4].clone()]));
    first.sync();
    second.sync();
    let all = titles(&["Song 1", "Song 2", "Song 3", "Song 4", "Song 5"]);
    assert_eq!(first.playlists()["Mix"], all);
    assert_eq!(second.playlists()["Mix"], all);

    let reversed: Vec<String> = paths.iter().rev().cloned().collect();
    assert_eq!(first.db.complete_playlist(playlist, &reversed).unwrap(), None);
    assert_eq!(first.db.complete_playlist(playlist, &paths).unwrap(), Some(Vec::new()));
    first.sync();
    second.sync();
    assert_eq!(second.playlists()["Mix"], all);
}

#[test]
fn an_addition_skips_what_the_playlist_holds_and_a_copy_keeps_the_order() {
    let double = Double::start();
    let library = songs(3);
    let mut first = Device::new("a", &library);
    let mut second = Device::new("b", &library);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let path = |index: usize| library[index].path.clone();
    let playlist = first.db.create_playlist_with_tracks("Mix", &[path(2), path(2)]).unwrap();
    let addition = first
        .db
        .add_missing_tracks_to_playlist(playlist, &[path(0), path(2), path(1), path(0)])
        .unwrap();
    assert_eq!(addition.added, vec![path(0), path(1)]);
    assert_eq!(addition.already_in, vec![path(2)]);
    assert_eq!(first.db.playlists_containing(&path(1)), HashSet::from([playlist]));
    let copy = first.db.duplicate_playlist(playlist, "Mix Copy").unwrap();
    assert_ne!(copy, playlist);
    first.sync();
    second.sync();
    assert_eq!(second.playlists()["Mix"], titles(&["Song 3", "Song 1", "Song 2"]));
    assert_eq!(second.playlists()["Mix Copy"], titles(&["Song 3", "Song 1", "Song 2"]));
}
