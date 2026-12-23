//! Playlists other players exported: the dialog that picks them, the page each
//! becomes and what Flaccy says about it, in the words of
//! `Features/PlaylistImport/PlaylistImportCopy.swift`.

use std::io::Read;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::Duration;

use adw::prelude::*;
use flaccy_library::playlist_import::{save, PlaylistImport, Saved};
use flaccy_shared::import_plan::listed;
use flaccy_shared::{playlist_editing, playlist_file};
use gtk::{gio, glib};

use crate::db::Db;
use crate::events::AppEvent;
use crate::library::{self, TrackRow};
use crate::ui::{playlists, Ui};

pub const TITLE: &str = "Import Playlist…";
pub const ACTION: &str = "app.import-playlist";

const COPY_LIST: &str = "Copy List";
const SONGS_SHOWN: usize = 5;

/// What came of a number of files.
#[derive(Debug, Default, PartialEq, Eq)]
struct Report {
    /// The playlists their songs went into.
    saved: Vec<Saved>,
    /// What they call the songs the library does not have.
    missing: Vec<String>,
    /// The files that could not be opened.
    unopened: Vec<String>,
    /// The files that name no songs.
    unreadable: Vec<String>,
    /// The playlists the database could not take.
    unsaved: Vec<String>,
}

/// Something to read and close, with the songs it is about to take along.
#[derive(Debug, PartialEq, Eq)]
struct Notice {
    title: String,
    body: String,
    songs: Vec<String>,
}

pub fn is_playlist(path: &Path) -> bool {
    let extension = path.extension().map(|extension| extension.to_string_lossy().to_lowercase());
    extension.is_some_and(|extension| playlist_file::EXTENSIONS.contains(&extension.as_str()))
}

/// Opens the file dialog for playlists alone. A pick the desktop has no path for
/// goes on under its address, so that it is named as the file that did not open.
pub fn choose(ui: &Rc<Ui>) {
    let filter = gtk::FileFilter::new();
    filter.set_name(Some("Playlists"));
    playlist_file::EXTENSIONS.iter().for_each(|extension| filter.add_suffix(extension));
    let filters = gio::ListStore::new::<gtk::FileFilter>();
    filters.append(&filter);
    let dialog = gtk::FileDialog::builder()
        .title("Import Playlist")
        .accept_label("Import")
        .modal(true)
        .filters(&filters)
        .default_filter(&filter)
        .build();
    let ui = Rc::clone(ui);
    let window = ui.window.clone();
    dialog.open_multiple(Some(&window), None::<&gio::Cancellable>, move |result| {
        let Ok(files) = result else { return };
        let paths = files.iter::<gio::File>().flatten().map(|file| file.path().unwrap_or_else(|| file.parse_name().as_str().into()));
        run(&ui, paths.collect());
    });
}

/// Makes a playlist of each of `files`. While the songs of a library that had none are still being found, it says so and
/// waits for the last of them.
pub fn run(ui: &Rc<Ui>, files: Vec<PathBuf>) {
    let ui = Rc::clone(ui);
    glib::spawn_future_local(async move {
        if ui.core.is_finding_first_songs() {
            ui.core.toast("Looking for music…");
            until(|| !ui.core.is_finding_first_songs()).await;
        }
        show(&ui, import(&ui, files).await);
    });
}

/// Imports the playlists that were dropped together with music, once the scan
/// has listed that music. When none of it came in, the person has that to deal
/// with first, and hears of a playlist only if it found its songs all the same.
pub fn run_after_music(ui: &Rc<Ui>, files: Vec<PathBuf>, is_music_in: bool) {
    if files.is_empty() {
        return;
    }
    let ui = Rc::clone(ui);
    glib::spawn_future_local(async move {
        until(|| ui.core.has_scanned()).await;
        let report = import(&ui, files).await;
        if is_music_in || !report.saved.is_empty() {
            show(&ui, report);
        }
    });
}

async fn until(is_so: impl Fn() -> bool) {
    while !is_so() {
        glib::timeout_future(Duration::from_millis(50)).await;
    }
}

/// Reads the files, looks their songs up in the library and saves the playlists,
/// all of it off the main thread.
async fn import(ui: &Rc<Ui>, files: Vec<PathBuf>) -> Report {
    let count = files.len();
    let (root, db_path) = (ui.core.music_root(), ui.core.db_path.clone());
    let is_clean = ui.core.config.borrow().clean_library;
    let work = move || match Db::open(&db_path) {
        Ok(db) => save_all(&files, &songs_on_albums(&db, is_clean), &root, &db),
        Err(error) => {
            crate::logger::error("database", &format!("playlist import could not open the library: {error}"));
            Report { unsaved: files.iter().map(|file| name_of(file)).collect(), ..Report::default() }
        }
    };
    let report = gio::spawn_blocking(work).await.unwrap_or_default();
    crate::logger::info(
        "library",
        &format!(
            "playlist files: {count} handed over, {} playlists, {} songs added, {} not in the library",
            report.saved.len(),
            report.saved.iter().map(|playlist| playlist.added).sum::<usize>(),
            report.missing.len()
        ),
    );
    report
}

/// The songs a file may name: the ones the albums show, so a list from the days
/// of MP3 finds the better copies that Clean Library shows in their place.
fn songs_on_albums(db: &Db, is_clean: bool) -> Vec<TrackRow> {
    let albums = library::load(db, is_clean).albums;
    albums
        .into_iter()
        .flat_map(|album| if is_clean { crate::hygiene::each_song_once(&album).tracks } else { album.tracks })
        .collect()
}

fn save_all(files: &[PathBuf], songs: &[TrackRow], root: &Path, db: &Db) -> Report {
    let mut reader = PlaylistImport::new(songs, root.to_str());
    let mut report = Report::default();
    for file in files {
        let data = match contents(file) {
            Ok(data) => data,
            Err(error) => {
                crate::logger::warn("library", &format!("playlist file not opened: {error}"));
                report.unopened.push(name_of(file));
                continue;
            }
        };
        let Some(list) = reader.list(&data, &name_of(file), file.parent().and_then(Path::to_str)) else {
            report.unreadable.push(name_of(file));
            continue;
        };
        let missing = playlist_editing::addition(&report.missing, &list.missing).added;
        report.missing.extend(missing);
        match save(&list, db) {
            Ok(saved) => report.saved.extend(saved),
            Err(error) => {
                crate::logger::error("database", &format!("imported playlist not saved: {error}"));
                report.unsaved.push(list.name);
            }
        }
    }
    report
}

/// What is in `file`, cut off once it is more than any list of songs holds.
fn contents(file: &Path) -> std::io::Result<Vec<u8>> {
    let mut data = Vec::new();
    std::fs::File::open(file)?.take(playlist_file::LARGEST_FILE as u64 + 1).read_to_end(&mut data)?;
    Ok(data)
}

fn name_of(file: &Path) -> String {
    file.file_name().unwrap_or(file.as_os_str()).to_string_lossy().into_owned()
}

/// Opens the playlist a file became, or the Playlists page for several, and says
/// there what the person should know.
fn show(ui: &Rc<Ui>, report: Report) {
    if !report.saved.is_empty() {
        ui.core.hub.emit(&AppEvent::LibraryReloaded);
        crate::ui::leave_now_playing(ui);
    }
    match report.saved.as_slice() {
        [] => {}
        [playlist] => playlists::push_playlist_detail(ui, playlist.id),
        _ => ActionGroupExt::activate_action(&ui.window, "show-page", Some(&"playlists".to_variant())),
    }
    if let Some(message) = toast(&report) {
        ui.core.toast(&message);
    }
    tell(ui, notices(&report).into_iter());
}

/// Shows the notices one after the other.
fn tell(ui: &Rc<Ui>, mut notices: impl Iterator<Item = Notice> + 'static) {
    let Some(notice) = notices.next() else { return };
    let dialog = adw::AlertDialog::builder()
        .heading(&notice.title)
        .body(&notice.body)
        .close_response("ok")
        .default_response("ok")
        .build();
    if !notice.songs.is_empty() {
        dialog.add_response("copy", COPY_LIST);
    }
    dialog.add_response("ok", "OK");
    let window = ui.window.clone();
    let (ui, rest) = (Rc::clone(ui), std::cell::Cell::new(Some(notices)));
    dialog.connect_response(None, move |_, response| {
        if response == "copy" {
            ui.window.clipboard().set_text(&notice.songs.join("\n"));
        }
        if let Some(rest) = rest.take() {
            tell(&ui, rest);
        }
    });
    dialog.present(Some(&window));
}

/// What to say in passing, or `None` when a notice says it all.
fn toast(report: &Report) -> Option<String> {
    if !report.unsaved.is_empty() {
        return Some(playlists::write_failure_message("create", &listed(&report.unsaved, "and")));
    }
    if !notices(report).is_empty() {
        return None;
    }
    match report.saved.as_slice() {
        [] => None,
        [Saved { name, added: 0, .. }] => Some(format!("Already in “{name}”")),
        [Saved { name, added: 1, .. }] => Some(format!("Added to {name}")),
        [Saved { name, added, .. }] => Some(format!("Added {added} songs to {name}")),
        several => Some(format!("Imported {} playlists", several.len())),
    }
}

/// What there is to read, one after the other.
fn notices(report: &Report) -> Vec<Notice> {
    let unread = |files: &[String], body: &str| {
        (!files.is_empty()).then(|| Notice {
            title: format!("Can’t read “{}”", listed(files, "and")),
            body: body.to_owned(),
            songs: Vec::new(),
        })
    };
    let unopened = unread(
        &report.unopened,
        "Check the connection to the network share or drive, then import again.",
    );
    let unreadable = unread(
        &report.unreadable,
        "Flaccy found no songs inside. In the other app, export as M3U, M3U8 or PLS, then import again.",
    );
    [unopened, unreadable, missing(&report.missing)].into_iter().flatten().collect()
}

/// Names the first of the songs, all of them when only one would be left out.
fn missing(songs: &[String]) -> Option<Notice> {
    let shown = if songs.len() == SONGS_SHOWN + 1 { songs.len() } else { SONGS_SHOWN.min(songs.len()) };
    let mut lines = songs[..shown].to_vec();
    if songs.len() > shown {
        lines.push(format!("…and {} more", songs.len() - shown));
    }
    lines.push(String::new());
    lines.push("Add the music to Flaccy, then import again to fill in the gaps.".to_owned());
    let title = match songs.len() {
        0 => return None,
        1 => "1 song isn’t in your library".to_owned(),
        count => format!("{count} songs aren’t in your library"),
    };
    Some(Notice { title, body: lines.join("\n"), songs: songs.to_vec() })
}

/// The same cases as `Tests/flaccyTests/PlaylistImporterTests.swift`.
#[cfg(test)]
mod tests {
    use super::*;
    use crate::fingerprint::fixtures::TempDir;

    const ADVICE: &str = "Add the music to Flaccy, then import again to fill in the gaps.";

    fn song(title: &str) -> TrackRow {
        TrackRow {
            rel_path: format!("{title}.flac"),
            title: title.to_owned(),
            artist: "Corvid & Crane".to_owned(),
            album: "Night Ferry".to_owned(),
            duration: 200.0,
            ..TrackRow::default()
        }
    }

    fn saved(playlists: &[(&str, usize)]) -> Vec<Saved> {
        let numbered = playlists.iter().zip(0..);
        numbered.map(|((name, added), id)| Saved { id, name: (*name).to_owned(), added: *added }).collect()
    }

    fn names(names: &[&str]) -> Vec<String> {
        names.iter().map(|name| (*name).to_owned()).collect()
    }

    #[test]
    fn a_dropped_playlist_is_told_from_music() {
        for name in ["Road Trip.m3u8", "RAIN.M3U", "Sleep.pls"] {
            assert!(is_playlist(Path::new(name)), "{name}");
        }
        for name in ["Low Tide.flac", "Night Ferry", "m3u"] {
            assert!(!is_playlist(Path::new(name)), "{name}");
        }
    }

    #[test]
    fn a_file_becomes_a_playlist_and_one_without_songs_is_named() {
        let temp = TempDir::new("playlist-files");
        let write = |name: &str, lines: &[&str]| {
            let file = temp.path().join(name);
            std::fs::write(&file, lines.join("\r\n")).expect("a playlist file");
            file
        };
        let list = write(
            "Road Trip.m3u8",
            &[
                "#EXTM3U",
                "#EXTINF:180,Corvid & Crane - Slush",
                r"D:\Slush.mp3",
                "#EXTINF:200,Corvid & Crane - Low Tide",
                r"D:\Low Tide.mp3",
            ],
        );
        let page = write("Rain.m3u", &["<!DOCTYPE html>", "<title>Sign In</title>"]);
        let gone = temp.path().join("Gone.pls");
        let db = Db::open(&temp.path().join("library.sqlite")).expect("database");
        let songs = [song("Low Tide"), song("Harbor Lights")];
        let report = save_all(&[list, page, gone], &songs, Path::new("/lib"), &db);
        assert_eq!(report.saved.iter().map(|it| (it.name.as_str(), it.added)).collect::<Vec<_>>(), [("Road Trip", 1)]);
        assert_eq!(report.missing, ["Corvid & Crane - Slush"]);
        assert_eq!(report.unreadable, ["Rain.m3u"]);
        assert_eq!(report.unopened, ["Gone.pls"]);
        assert!(report.unsaved.is_empty());
        assert_eq!(db.fetch_playlists().len(), 1);
    }

    #[test]
    fn an_import_with_nothing_left_to_do_is_said_in_passing() {
        let said = |playlists: &[(&str, usize)]| toast(&Report { saved: saved(playlists), ..Report::default() });
        assert_eq!(said(&[("Road Trip", 24)]).as_deref(), Some("Added 24 songs to Road Trip"));
        assert_eq!(said(&[("Road Trip", 1)]).as_deref(), Some("Added to Road Trip"));
        assert_eq!(said(&[("Road Trip", 0)]).as_deref(), Some("Already in “Road Trip”"));
        assert_eq!(said(&[("Road Trip", 3), ("Rain", 0)]).as_deref(), Some("Imported 2 playlists"));
        assert_eq!(said(&[]), None);
        assert!(notices(&Report { saved: saved(&[("Road Trip", 24)]), ..Report::default() }).is_empty());
        assert_eq!(
            toast(&Report { unsaved: names(&["Rain"]), ..Report::default() }).as_deref(),
            Some("Couldn't create “Rain” — the library database couldn't be written. Check free disk space and try again.")
        );
    }

    #[test]
    fn missing_songs_are_named_in_a_notice_the_first_five_of_many() {
        let notice = |count: usize| {
            let songs: Vec<String> = (1..=count).map(|number| format!("Song {number}")).collect();
            let report = Report { saved: saved(&[("Road Trip", 3)]), missing: songs, ..Report::default() };
            assert_eq!(toast(&report), None);
            notices(&report).remove(0)
        };
        assert_eq!(notice(1).title, "1 song isn’t in your library");
        assert_eq!(notice(1).body, format!("Song 1\n\n{ADVICE}"));
        assert_eq!(notice(6).body, format!("Song 1\nSong 2\nSong 3\nSong 4\nSong 5\nSong 6\n\n{ADVICE}"));
        assert_eq!(notice(9).title, "9 songs aren’t in your library");
        assert_eq!(notice(9).body, format!("Song 1\nSong 2\nSong 3\nSong 4\nSong 5\n…and 4 more\n\n{ADVICE}"));
        assert_eq!(notice(9).songs.len(), 9);
    }

    #[test]
    fn a_file_that_could_not_be_read_is_explained_before_the_songs_another_one_lacks() {
        let report = Report {
            missing: names(&["Slush"]),
            unopened: names(&["Gone.pls"]),
            unreadable: names(&["Rain.m3u", "Sleep.pls"]),
            ..Report::default()
        };
        let notices = notices(&report);
        let titles: Vec<&str> = notices.iter().map(|notice| notice.title.as_str()).collect();
        assert_eq!(
            titles,
            ["Can’t read “Gone.pls”", "Can’t read “Rain.m3u and Sleep.pls”", "1 song isn’t in your library"]
        );
        assert!(notices[0].body.starts_with("Check the connection"));
        assert!(notices[1].body.starts_with("Flaccy found no songs inside."));
        assert!(notices[0].songs.is_empty() && notices[1].songs.is_empty());
    }
}
