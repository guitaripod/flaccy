//! Reads the year and the genres a song's own file states. What the words in a
//! tag mean is decided in `flaccy_shared::song_details`, for every client alike.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::panic::catch_unwind;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Mutex, PoisonError};

use crate::db::Db;
use crate::os;
use flaccy_shared::id3_details;
use flaccy_shared::song_details::{self, SongDetails};
use lofty::config::ParseOptions;
use lofty::file::{TaggedFile, TaggedFileExt};
use lofty::probe::Probe;
use lofty::tag::{ItemKey, TagItem};

/// What the file at `path` states, given its tags as lofty read them.
pub fn of(path: &Path, tagged: &TaggedFile) -> SongDetails {
    if let Some(details) = id3_details(path) {
        return details;
    }
    let Some(tag) = tagged.primary_tag().or_else(|| tagged.first_tag()) else {
        return SongDetails::default();
    };
    song_details::stated(tag.items().filter_map(field))
}

/// [`of`] for a song that is already in the library: its tags are read without
/// its pictures and without measuring its audio. `None` when the file cannot be
/// read as a song.
pub fn read(path: &Path) -> Option<SongDetails> {
    if let Some(details) = id3_details(path) {
        return Some(details);
    }
    let options = ParseOptions::new().read_properties(false).read_cover_art(false);
    let tagged = Probe::open(path).ok()?.options(options).read().ok()?;
    Some(of(path, &tagged))
}

/// How many files are read at once, as in a scan: a slow volume answers eight
/// questions in little more time than one.
const READERS: usize = 8;

/// How many songs are read before their details are written, so a pass that is
/// cut short goes on where it stopped.
const BATCH: usize = 200;

/// Held for a whole pass, so a scan started meanwhile finds the songs asked.
static PASS: Mutex<()> = Mutex::new(());

/// Asks the songs that came into the library before their year and genres were
/// kept, each once. A file that is gone, or that would have to be downloaded
/// first, is asked by a later pass. Answers how many state something.
pub(crate) fn ask_known_songs(root: &Path, db: &Db) -> usize {
    let _held = PASS.lock().unwrap_or_else(PoisonError::into_inner);
    let paths = db.paths_without_details().unwrap_or_else(|err| {
        crate::logger::error("library", &format!("listing the songs whose year and genres are not read failed: {err}"));
        Vec::new()
    });
    let (mut asked, mut stating) = (0, 0);
    for batch in paths.chunks(BATCH) {
        let songs = ask_batch(root, batch);
        if let Err(err) = db.keep_song_details(&songs) {
            crate::logger::error("library", &format!("keeping the year and genres of songs failed: {err}"));
            break;
        }
        asked += songs.len();
        stating += songs.iter().filter(|(_, details)| *details != SongDetails::default()).count();
    }
    if asked > 0 {
        crate::logger::info("library", &format!("read the tags of {asked} known songs for their year and genres: {stating} state one"));
    }
    stating
}

fn ask_batch(root: &Path, paths: &[String]) -> Vec<(String, SongDetails)> {
    let claimed = AtomicUsize::new(0);
    let songs = Mutex::new(Vec::with_capacity(paths.len()));
    std::thread::scope(|scope| {
        for _ in 0..READERS.min(paths.len()) {
            scope.spawn(|| {
                while let Some(path) = paths.get(claimed.fetch_add(1, Ordering::Relaxed)) {
                    let file = root.join(path);
                    let details = catch_unwind(|| ask(&file)).unwrap_or_else(|_| Some(SongDetails::default()));
                    if let Some(details) = details {
                        songs.lock().unwrap_or_else(PoisonError::into_inner).push((path.clone(), details));
                    }
                }
            });
        }
    });
    songs.into_inner().unwrap_or_else(PoisonError::into_inner)
}

/// What the file at `path` states, nothing when it is no song any more, or
/// `None` when it cannot be asked now.
fn ask(path: &Path) -> Option<SongDetails> {
    let is_here = || std::fs::metadata(path).is_ok_and(|file| file.is_file() && !os::is_only_in_cloud(&file));
    if !is_here() {
        return None;
    }
    read(path).or_else(|| is_here().then(SongDetails::default))
}

/// The dates and genres in the ID3 tag of an MP3 or a bare AAC file, which lofty
/// changes on the way.
fn id3_details(path: &Path) -> Option<SongDetails> {
    let extension = path.extension()?;
    if !["mp3", "aac"].iter().any(|known| extension.eq_ignore_ascii_case(known)) {
        return None;
    }
    let mut file = File::open(path).ok()?;
    id3_details::read(&mut |offset, length| {
        let mut bytes = Vec::with_capacity(length);
        let read = file.seek(SeekFrom::Start(offset)).and_then(|_| (&mut file).take(length as u64).read_to_end(&mut bytes));
        if read.is_err() {
            bytes.clear();
        }
        bytes
    })
}

/// The name and text of a field the shared rules know. An M4A files what has no
/// place of its own under the name of the app that thought of it.
fn field(item: &TagItem) -> Option<(&str, &str)> {
    let name = match item.key() {
        ItemKey::Genre => "GENRE",
        ItemKey::RecordingDate => "DATE",
        ItemKey::Year => "YEAR",
        ItemKey::OriginalReleaseDate => "ORIGINALDATE",
        ItemKey::ReleaseDate => "RELEASEDATE",
        ItemKey::Unknown(name) => name.rsplit(':').next()?,
        _ => return None,
    };
    Some((name, item.value().text()?))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fingerprint::fixtures::TempDir;
    use crate::scanner::{spawn_scan, ScanEvent, ScanOptions};

    /// The songs FlaccyCore's `SongDetailsReaderTests` reads as well, with what both must find.
    const SONGS: [(&str, Option<&str>, Option<&str>); 10] = [
        ("two-genres.flac", Some("1973"), Some("Rock; Pop")),
        ("small-letters.flac", Some("1959"), Some("Jazz")),
        ("video.flac", None, None),
        ("song-details.opus", Some("1999"), Some("Rock; Pop")),
        ("number-genre.m4a", Some("1992"), Some("Rock")),
        ("original-date.m4a", Some("1971"), Some("Soul")),
        ("id3-list.mp3", Some("1987"), Some("Rock; Pop")),
        ("id3-video.mp3", None, None),
        ("id3v1-only.mp3", Some("1991"), Some("Rock")),
        ("id3.wav", Some("1999"), Some("Rock; Pop")),
    ];

    fn fixture(name: &str) -> std::path::PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/SongDetails").join(name)
    }

    #[test]
    fn every_format_gives_up_its_year_and_genres() {
        for (name, year, genre) in SONGS {
            let details = read(&fixture(name)).unwrap_or_else(|| panic!("{name} was not read"));
            assert_eq!((details.year.as_deref(), details.genre.as_deref()), (year, genre), "{name}");
            let tagged = Probe::open(fixture(name)).and_then(Probe::read).expect(name);
            assert_eq!(of(&fixture(name), &tagged), details, "{name}");
        }
    }

    /// A music folder holding `songs`, each a fixture under a name of its own,
    /// and the path its library is kept at.
    fn folder(songs: &[(&str, &str)]) -> (TempDir, std::path::PathBuf, std::path::PathBuf) {
        let dir = TempDir::new("song-details");
        let root = dir.path().join("music");
        std::fs::create_dir_all(root.join("Band/Tide")).expect("folder");
        for (name, song) in songs {
            std::fs::copy(fixture(song), root.join(name)).expect(song);
        }
        let database = dir.path().join("library.sqlite");
        (dir, root, database)
    }

    /// Scans the folder and answers what the scan said once its songs were in.
    fn scanned(root: &Path, database: &Path) -> Vec<String> {
        let (sender, receiver) = async_channel::unbounded();
        spawn_scan(root.to_path_buf(), database.to_path_buf(), sender, ScanOptions::default());
        let events = std::iter::from_fn(|| receiver.recv_blocking().ok());
        events
            .filter(|event| {
                matches!(event, ScanEvent::Done { .. } | ScanEvent::DetailsRead(_) | ScanEvent::FolderAway | ScanEvent::Failed(_))
            })
            .map(|event| format!("{event:?}"))
            .collect()
    }

    #[test]
    fn a_scan_asks_the_songs_it_adds_and_then_the_ones_from_before() {
        let (_dir, root, database) = folder(&[("Band/Tide/1.flac", "two-genres.flac"), ("Band/Tide/2.flac", "video.flac")]);
        assert_eq!(scanned(&root, &database), ["Done { added: 2, removed: 0 }", "DetailsRead(0)"]);
        let stated = || -> Vec<Option<String>> {
            let mut songs = Db::open(&database).expect("library").fetch_all_tracks();
            songs.sort_by(|a, b| a.rel_path.cmp(&b.rel_path));
            songs.into_iter().map(|song| song.tagged.genre).collect()
        };
        assert_eq!(stated(), [Some("Rock; Pop".to_string()), None]);

        let forget = || rusqlite::Connection::open(&database).and_then(|db| db.execute("UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL", []));
        forget().expect("a library from before");
        assert_eq!(stated(), [None, None]);
        assert_eq!(scanned(&root, &database), ["Done { added: 0, removed: 0 }", "DetailsRead(1)"]);
        assert_eq!(stated(), [Some("Rock; Pop".to_string()), None]);
        assert_eq!(scanned(&root, &database), ["Done { added: 0, removed: 0 }", "DetailsRead(0)"]);
    }

    #[test]
    fn the_library_is_kept_and_nothing_is_asked_while_the_folder_is_away() {
        let (dir, root, database) = folder(&[("Band/Tide/1.flac", "two-genres.flac")]);
        assert_eq!(scanned(&dir.path().join("no such folder"), &database), ["FolderAway"]);
        scanned(&root, &database);
        rusqlite::Connection::open(&database)
            .and_then(|db| db.execute("UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL", []))
            .expect("a library from before");
        let drive = dir.path().join("the drive");
        std::fs::rename(&root, &drive).expect("unplugged");
        assert_eq!(scanned(&root, &database), ["FolderAway"]);
        std::fs::create_dir(&root).expect("the place it is mounted at");
        assert_eq!(scanned(&root, &database), ["FolderAway"]);
        assert!(!crate::scanner::holds_anything(&root));
        assert_eq!(Db::open(&database).expect("library").fetch_relative_paths().len(), 1);

        std::fs::rename(&drive, &root).expect("plugged in");
        assert!(crate::scanner::holds_anything(&root));
        assert_eq!(scanned(&root, &database), ["Done { added: 0, removed: 0 }", "DetailsRead(1)"]);
    }

    /// Windows takes a folder away together with its drive, so nothing can lie
    /// in its place there.
    #[cfg(unix)]
    #[test]
    fn a_song_put_into_the_place_of_the_drive_does_not_empty_the_library() {
        let (dir, root, database) = folder(&[("Band/Tide/1.flac", "two-genres.flac"), ("Band/Tide/2.flac", "small-letters.flac")]);
        scanned(&root, &database);
        let library = || Db::open(&database).expect("library");
        library().keep_music_place(&root, &root);
        let drive = dir.path().join("the drive");
        std::fs::rename(&root, &drive).expect("unplugged");
        std::fs::create_dir_all(root.join("Band/Tide")).expect("the place it is mounted at");
        std::fs::copy(fixture("video.flac"), root.join("Band/Tide/3.flac")).expect("a song some program put there");
        assert_eq!(scanned(&root, &database), ["FolderAway"]);
        assert_eq!(library().fetch_relative_paths().len(), 2);

        for song in ["Band/Tide/1.flac", "Band/Tide/2.flac"] {
            std::fs::copy(drive.join(song), root.join(song)).expect("moved to this computer");
        }
        assert_eq!(scanned(&root, &database), ["Done { added: 1, removed: 0 }", "DetailsRead(0)"]);
        assert_eq!(library().missing_drive_of(&root), None, "this is its place from now on");
    }

    #[test]
    fn a_folder_that_was_chosen_again_is_taken_as_it_is() {
        let (_dir, root, database) = folder(&[("Band/Tide/1.flac", "two-genres.flac"), ("Band/Tide/2.flac", "small-letters.flac")]);
        scanned(&root, &database);
        let library = Db::open(&database).expect("library");
        library.keep_music_place(&root, &root);
        for song in ["Band/Tide/1.flac", "Band/Tide/2.flac"] {
            std::fs::remove_file(root.join(song)).expect("deleted");
        }
        std::fs::copy(fixture("video.flac"), root.join("Band/Tide/3.flac")).expect("a new one");
        library.forget_music_place();
        assert_eq!(scanned(&root, &database), ["Done { added: 1, removed: 2 }", "DetailsRead(0)"]);
    }

    #[test]
    fn a_song_that_is_gone_is_asked_when_it_is_back_and_one_that_cannot_be_read_only_once() {
        let songs = [("Band/Tide/1.flac", "two-genres.flac"), ("Band/Tide/2.flac", "small-letters.flac")];
        let (_dir, root, database) = folder(&songs);
        scanned(&root, &database);
        let db = Db::open(&database).expect("library");
        rusqlite::Connection::open(&database)
            .and_then(|db| db.execute("UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL", []))
            .expect("a library from before");
        std::fs::remove_file(root.join("Band/Tide/1.flac")).expect("gone");
        std::fs::write(root.join("Band/Tide/2.flac"), b"no song any more").expect("broken");
        assert_eq!(ask_known_songs(&root, &db), 0);
        assert_eq!(db.paths_without_details().expect("paths"), ["Band/Tide/1.flac"]);

        std::fs::copy(fixture("two-genres.flac"), root.join("Band/Tide/1.flac")).expect("back");
        assert_eq!(ask_known_songs(&root, &db), 1);
        assert_eq!(db.paths_without_details().expect("paths"), Vec::<String>::new());
    }

    #[test]
    fn a_file_that_is_no_song_states_nothing() {
        assert_eq!(read(&fixture("no-such-song.flac")), None);
        assert_eq!(read(Path::new(env!("CARGO_MANIFEST_DIR")).join("Cargo.toml").as_path()), None);
    }
}
