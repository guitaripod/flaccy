use crate::double::Double;
use crate::rig::{song, songs, Device, Song};
use flaccy_library::server_sync::{Backoff, Driver, SyncState, TokenStore};

const ALBUM: (&str, &str) = ("The Album", "The Artist");

/// A picture of its own for each `mark`: the first bytes of a JPEG, then the mark.
fn picture(mark: u8) -> Vec<u8> {
    let mut bytes = vec![0xFF, 0xD8, 0xFF, 0xE0];
    bytes.extend([mark; 64]);
    bytes
}

fn name((title, artist): (&str, &str)) -> (String, String) {
    (title.to_owned(), artist.to_owned())
}

fn choose(device: &Device, mark: u8) {
    device.db.set_custom_cover(&[name(ALBUM)], &picture(mark)).unwrap();
}

fn cover(device: &Device, (title, artist): (&str, &str)) -> Option<Vec<u8>> {
    device
        .raw()
        .query_row(
            "SELECT customCoverData FROM albumInfo WHERE title = ?1 AND artist = ?2",
            [title, artist],
            |row| row.get(0),
        )
        .unwrap_or_default()
}

fn settle(devices: &mut [&mut Device]) {
    for _ in 0..2 {
        for device in devices.iter_mut() {
            assert_eq!(device.sync().state, SyncState::UpToDate);
        }
    }
}

fn pair(double: &Double) -> (Device, Device) {
    let library = songs(2);
    let mut first = Device::new("cover-a", &library);
    let mut second = Device::new("cover-b", &library);
    first.connect(double, "marcus");
    second.connect(double, "marcus");
    settle(&mut [&mut first, &mut second]);
    (first, second)
}

/// Opens Flaccy again on `device`: a new driver over the same library and sign-in.
fn restart(device: &mut Device) {
    device.driver = Driver::new(TokenStore::new(device.dir.join("sync-token")), None).with_backoff(Backoff::NONE);
}

fn pending(device: &Device) -> i64 {
    device.raw().query_row("SELECT COUNT(*) FROM sync_pending", [], |row| row.get(0)).unwrap()
}

#[test]
fn a_cover_chosen_for_an_album_shows_on_the_other_device_which_can_change_it_and_take_it_away() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    choose(&first, 1);
    first.sync();
    second.sync();
    assert_eq!(cover(&second, ALBUM), Some(picture(1)));
    let changes = second.driver.take_dirty();
    assert!(changes.album_covers.contains(&name(ALBUM)), "the interface is told what to repaint");
    assert_eq!(pending(&second), 0, "a fetched cover is not sent back");

    choose(&second, 2);
    second.sync();
    first.sync();
    assert_eq!(cover(&first, ALBUM), Some(picture(2)));

    first.db.clear_custom_cover(&[name(ALBUM)]).unwrap();
    first.sync();
    second.sync();
    assert_eq!(cover(&second, ALBUM), None);
    assert_eq!(cover(&first, ALBUM), None);
}

#[test]
fn a_cover_already_here_is_not_fetched_again() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    choose(&first, 1);
    settle(&mut [&mut first, &mut second]);
    let reads = double.with(|state| state.blob_reads);
    assert_eq!(reads, 1, "only the device without the picture asks for it");
    settle(&mut [&mut first, &mut second]);
    assert_eq!(double.with(|state| state.blob_reads), reads);
}

#[test]
fn covers_chosen_before_linking_are_offered_and_the_one_already_on_the_server_wins() {
    let double = Double::start();
    let library = [songs(1), vec![Song { album: "Other".into(), path: "The Artist/Other/01.flac".into(), title: "Else".into(), ..song(1) }]].concat();
    let other = ("Other", "The Artist");
    let mut first = Device::new("cover-a", &library);
    let mut second = Device::new("cover-b", &library);
    choose(&first, 1);
    choose(&second, 2);
    second.db.set_custom_cover(&[name(other)], &picture(3)).unwrap();
    first.connect(&double, "marcus");
    first.sync();
    second.connect(&double, "marcus");
    settle(&mut [&mut second, &mut first]);
    for device in [&first, &second] {
        assert_eq!(cover(device, ALBUM), Some(picture(1)));
        assert_eq!(cover(device, other), Some(picture(3)));
    }
}

#[test]
fn covers_wait_for_a_server_that_keeps_them() {
    let double = Double::start();
    double.with(|state| state.features = vec!["sync".into(), "live".into()]);
    let (mut first, mut second) = pair(&double);
    choose(&first, 1);
    settle(&mut [&mut first, &mut second]);
    assert_eq!(cover(&second, ALBUM), None);
    assert_eq!(double.with(|state| state.blobs.len()), 0, "nothing is sent that the server would throw away");

    double.with(|state| state.features.push("album.covers".into()));
    restart(&mut first);
    restart(&mut second);
    settle(&mut [&mut first, &mut second]);
    assert_eq!(cover(&second, ALBUM), Some(picture(1)));
}

#[test]
fn a_cover_reaches_an_album_that_arrives_later_and_every_performer_on_it() {
    let double = Double::start();
    let guest = Song { title: "Guest".into(), artist: "Somebody Else".into(), path: "The Artist/The Album/09 Guest.flac".into(), ..song(9) };
    let mut first = Device::new("cover-a", &[songs(1), vec![guest.clone()]].concat());
    let mut second = Device::new("cover-b", &[]);
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    first.sync();
    let names = [name(ALBUM), name(("The Album", "Somebody Else"))];
    first.db.set_custom_cover(&names, &picture(1)).unwrap();
    settle(&mut [&mut first, &mut second]);
    assert_eq!(cover(&second, ALBUM), None);
    assert_eq!(double.with(|state| state.blob_reads), 0, "no picture is fetched for music that is not here");

    second.add_song(&song(1));
    flaccy_library::server_sync::resolve_ghosts(&second.db).unwrap();
    second.sync();
    assert_eq!(cover(&second, ALBUM), Some(picture(1)));
    second.add_song(&guest);
    let changed = flaccy_library::server_sync::resolve_ghosts(&second.db).unwrap();
    assert!(changed.album_covers.contains(&names[1]));
    assert_eq!(cover(&second, ("The Album", "Somebody Else")), Some(picture(1)));
}

#[test]
fn a_picture_the_server_will_not_take_stays_on_the_device_that_chose_it() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    let list = first.db.create_playlist("Covered").unwrap();
    settle(&mut [&mut first, &mut second]);
    double.with(|state| state.refuse_blobs = true);
    choose(&first, 1);
    first.db.set_playlist_cover(list, &picture(2)).unwrap();
    settle(&mut [&mut first, &mut second]);
    assert_eq!(cover(&first, ALBUM), Some(picture(1)));
    assert_eq!(first.db.playlist_cover(list), Some(picture(2)));
    assert_eq!(cover(&second, ALBUM), None);

    double.with(|state| state.refuse_blobs = false);
    choose(&second, 3);
    settle(&mut [&mut second, &mut first]);
    assert_eq!(cover(&first, ALBUM), Some(picture(3)), "a later choice still arrives");
}

#[test]
fn a_picture_the_server_lost_holds_up_nothing_else() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    let list = first.db.create_playlist("Covered").unwrap();
    choose(&first, 1);
    first.db.set_playlist_cover(list, &picture(2)).unwrap();
    first.sync();
    double.with(|state| {
        let kept = picture(2);
        state.blobs.retain(|_, bytes| *bytes == kept);
    });
    settle(&mut [&mut second]);
    assert_eq!(cover(&second, ALBUM), None);
    assert_eq!(second.db.playlist_cover(second.playlist_id("Covered")), Some(picture(2)));
    let reads = double.with(|state| state.blob_reads);
    second.sync();
    assert_eq!(double.with(|state| state.blob_reads), reads, "a missing picture is not asked for every round");
}

#[test]
fn a_playlists_cover_travels_both_ways_and_its_copy_keeps_it() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    let list = first.db.create_playlist("Covered").unwrap();
    first.db.set_playlist_cover(list, &picture(1)).unwrap();
    first.db.duplicate_playlist(list, "Copy").unwrap();
    settle(&mut [&mut first, &mut second]);
    let theirs = second.playlist_id("Covered");
    assert_eq!(second.db.playlist_cover(theirs), Some(picture(1)));
    assert_eq!(second.db.playlist_cover(second.playlist_id("Copy")), Some(picture(1)));
    assert!(second.driver.take_dirty().playlist_covers.contains(&second.sync_id("Covered")));

    second.db.set_playlist_cover(theirs, &picture(2)).unwrap();
    settle(&mut [&mut second, &mut first]);
    assert_eq!(first.db.playlist_cover(list), Some(picture(2)));

    first.db.clear_playlist_cover(list).unwrap();
    settle(&mut [&mut first, &mut second]);
    assert_eq!(second.db.playlist_cover(theirs), None);
}

#[test]
fn a_playlist_cover_chosen_before_linking_reaches_the_other_device() {
    let double = Double::start();
    let library = songs(1);
    let mut first = Device::new("cover-a", &library);
    let mut second = Device::new("cover-b", &library);
    let list = first.db.create_playlist("Covered").unwrap();
    first.db.set_playlist_cover(list, &picture(1)).unwrap();
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    settle(&mut [&mut first, &mut second]);
    assert_eq!(first.db.playlist_cover(list), Some(picture(1)));
    assert_eq!(second.db.playlist_cover(second.playlist_id("Covered")), Some(picture(1)));
}

#[test]
fn the_same_picture_chosen_again_after_the_server_dropped_it_is_sent_again() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    choose(&first, 1);
    settle(&mut [&mut first, &mut second]);
    first.db.clear_custom_cover(&[name(ALBUM)]).unwrap();
    settle(&mut [&mut first, &mut second]);
    double.with(|state| state.blobs.clear());
    choose(&first, 1);
    settle(&mut [&mut first, &mut second]);
    assert_eq!(cover(&second, ALBUM), Some(picture(1)));
}

#[test]
fn leaving_the_server_keeps_every_cover_and_a_restored_server_gets_them_back() {
    let double = Double::start();
    let (mut first, mut second) = pair(&double);
    let before = double.snapshot();
    choose(&first, 1);
    settle(&mut [&mut first, &mut second]);
    double.restore(before, "incarnation-2");
    double.with(|state| state.blobs.clear());
    settle(&mut [&mut first, &mut second]);
    assert_eq!(double.with(|state| state.blobs.len()), 1, "the picture is uploaded again with the choice");
    first.driver.disconnect(&first.db).unwrap();
    assert_eq!(cover(&first, ALBUM), Some(picture(1)));
}
