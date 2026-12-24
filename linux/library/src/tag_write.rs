//! Writes Get Info changes back into local FLAC files, mirroring
//! `TrackTagWriter` in `FlaccyEngine`. Remote songs and files that are not
//! FLAC are skipped; failures are collected per file so the library edit
//! still stands.

use crate::db::{TrackInfoRestore, TrackInfoSnapshot};
use flaccy_shared::flac_tag::{self, FlacTagError, FlacTagKey};
use flaccy_shared::remote::remote_path;
use flaccy_shared::track_info::{Edit, Field, Values};
use std::collections::BTreeSet;
use std::path::Path;
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

/// How long quitting waits for a drive that takes no file any more.
const PATIENCE: Duration = Duration::from_secs(120);

/// The changes on their way into the songs' files.
struct Line {
    /// Each change under its number: the first one writes, the others wait for their turn.
    waiting: BTreeSet<u64>,
    numbers_given: u64,
    files_done: u64,
}

static LINE: Mutex<Line> = Mutex::new(Line { waiting: BTreeSet::new(), numbers_given: 0, files_done: 0 });

/// Rings when a file has been written and when a change has left the line.
static BELL: Condvar = Condvar::new();

fn line() -> MutexGuard<'static, Line> {
    LINE.lock().unwrap_or_else(PoisonError::into_inner)
}

/// A change on its way into the songs' files, from the moment it is decided until this is dropped. It travels with the
/// closure that writes, so a closure that fails or never runs leaves the line as well.
pub struct Writing(u64);

impl Writing {
    pub fn begin() -> Self {
        let mut line = line();
        line.numbers_given += 1;
        let number = line.numbers_given;
        line.waiting.insert(number);
        Self(number)
    }

    /// Waits until every change decided before this one has been written. Two that reach the same song would otherwise
    /// each start from the file as it was, and the one that ends last would undo the other.
    pub fn wait_for_turn(&self) {
        let mut line = line();
        while line.waiting.first() != Some(&self.0) {
            line = BELL.wait(line).unwrap_or_else(PoisonError::into_inner);
        }
    }
}

impl Drop for Writing {
    fn drop(&mut self) {
        line().waiting.remove(&self.0);
        BELL.notify_all();
    }
}

/// Waits until no change is on its way into a file, so that quitting leaves none half done, and says whether it came to
/// that: a drive that has taken no file for two minutes would keep Flaccy from ever quitting.
pub fn wait_until_written() -> bool {
    wait_while_files_arrive(PATIENCE)
}

fn wait_while_files_arrive(patience: Duration) -> bool {
    let mut line = line();
    while !line.waiting.is_empty() {
        let files_done = line.files_done;
        let (next, waited) = BELL.wait_timeout(line, patience).unwrap_or_else(PoisonError::into_inner);
        line = next;
        if waited.timed_out() && line.files_done == files_done && !line.waiting.is_empty() {
            return false;
        }
    }
    true
}

fn note_file_done() {
    line().files_done += 1;
    BELL.notify_all();
}

/// One local file whose tags could not be rewritten.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagWriteFailure {
    pub rel_path: String,
    pub reason: String,
}

/// What writing a save or revert's tag changes came to: the files whose tags
/// could not be rewritten.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct TagWriteOutcome {
    pub failures: Vec<TagWriteFailure>,
}

impl TagWriteOutcome {
    pub fn is_ok(&self) -> bool {
        self.failures.is_empty()
    }
}

/// The Vorbis comments that bring `after`'s edited details into `before`'s
/// file, plus an album's year and genre changes for every song.
/// `Some(None)` clears the comment, `None` leaves it.
pub fn save_changes(
    before: &Values,
    after: &Values,
    year: Option<Option<&str>>,
    genre: Option<Option<&str>>,
) -> Vec<(FlacTagKey, Option<String>)> {
    let changed = Edit::between(before, after).fields;
    let mut changes = field_changes(changed, after);
    if let Some(year) = year {
        changes.push((FlacTagKey::Date, tag_text(year)));
    }
    if let Some(genre) = genre {
        changes.push((FlacTagKey::Genre, tag_text(genre)));
    }
    changes
}

/// The Vorbis comments that put a reverted song's original values back for
/// the fields Revert changed.
pub fn revert_changes(fields: Field, source: &Values) -> Vec<(FlacTagKey, Option<String>)> {
    field_changes(fields, source)
}

/// Writes a Get Info save's changes into every local FLAC file in
/// `snapshots`, skipping remote songs and files that are not FLAC. `snapshots`
/// are the songs' values before the edit; the caller applies the database
/// edit first.
pub fn apply_save(
    snapshots: &[TrackInfoSnapshot],
    edit: &Edit,
    year: Option<Option<&str>>,
    genre: Option<Option<&str>>,
    music_root: &Path,
) -> TagWriteOutcome {
    if edit.is_empty() && year.is_none() && genre.is_none() {
        return TagWriteOutcome::default();
    }
    let mut failures = Vec::new();
    for snapshot in snapshots {
        if remote_path::is_remote(&snapshot.rel_path) {
            continue;
        }
        let after = edit.applied_to(&snapshot.values);
        let changes = save_changes(&snapshot.values, &after, year, genre);
        write_track(music_root, &snapshot.rel_path, &changes, &mut failures);
    }
    TagWriteOutcome { failures }
}

/// Writes the original values of reverted songs back into their local FLAC
/// files. Remote songs and files that are not FLAC are skipped.
pub fn apply_revert(restores: &[TrackInfoRestore], music_root: &Path) -> TagWriteOutcome {
    let mut failures = Vec::new();
    for restore in restores {
        if remote_path::is_remote(&restore.rel_path) {
            continue;
        }
        let changes = revert_changes(restore.fields, &restore.source);
        write_track(music_root, &restore.rel_path, &changes, &mut failures);
    }
    TagWriteOutcome { failures }
}

fn field_changes(fields: Field, values: &Values) -> Vec<(FlacTagKey, Option<String>)> {
    let mut changes = Vec::new();
    if fields.contains(Field::TITLE) {
        changes.push((FlacTagKey::Title, tag_text(Some(&values.title))));
    }
    if fields.contains(Field::ARTIST) {
        changes.push((FlacTagKey::Artist, tag_text(Some(&values.artist))));
    }
    if fields.contains(Field::ALBUM_TITLE) {
        changes.push((FlacTagKey::Album, tag_text(Some(&values.album_title))));
    }
    if fields.contains(Field::ALBUM_ARTIST) {
        changes.push((
            FlacTagKey::AlbumArtist,
            tag_text(values.album_artist.as_deref()),
        ));
    }
    if fields.contains(Field::TRACK_NUMBER) {
        changes.push((
            FlacTagKey::TrackNumber,
            tag_number(Some(values.track_number)),
        ));
    }
    if fields.contains(Field::DISC_NUMBER) {
        changes.push((FlacTagKey::DiscNumber, tag_number(values.disc_number)));
    }
    changes
}

fn tag_text(value: Option<&str>) -> Option<String> {
    value.filter(|text| !text.is_empty()).map(str::to_owned)
}

fn tag_number(value: Option<i64>) -> Option<String> {
    match value {
        Some(number) if number > 0 => Some(number.to_string()),
        _ => None,
    }
}

fn failure_reason(error: FlacTagError) -> String {
    match error {
        FlacTagError::Malformed => "the file's tags are damaged".to_owned(),
        FlacTagError::Unreadable | FlacTagError::NotFlac => "the file couldn't be read".to_owned(),
        FlacTagError::Unwritable => "the file couldn't be written".to_owned(),
    }
}

fn write_track(
    music_root: &Path,
    rel_path: &str,
    changes: &[(FlacTagKey, Option<String>)],
    failures: &mut Vec<TagWriteFailure>,
) {
    if changes.is_empty() || remote_path::is_remote(rel_path) {
        return;
    }
    let refs: Vec<(FlacTagKey, Option<&str>)> = changes
        .iter()
        .map(|(key, value)| (*key, value.as_deref()))
        .collect();
    let written = flac_tag::write(&music_root.join(rel_path), &refs);
    note_file_done();
    match written {
        Ok(()) | Err(FlacTagError::NotFlac) => {}
        Err(error) => failures.push(TagWriteFailure {
            rel_path: rel_path.to_owned(),
            reason: failure_reason(error),
        }),
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use crate::db::{Db, NewTrack};
    use std::collections::BTreeMap;
    use std::fs;
    use std::os::unix::fs::PermissionsExt;
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::time::{SystemTime, UNIX_EPOCH};

    const AUDIO: [u8; 13] = [
        0xFF, 0xF8, 0x69, 0x18, 0x00, 0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0x80, 0x7F, 0x00,
    ];

    struct TempFixture {
        root_dir: PathBuf,
        music_root: PathBuf,
        db: Db,
    }

    impl TempFixture {
        fn new() -> Self {
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let sequence = NEXT.fetch_add(1, Ordering::Relaxed);
            let nanos = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|duration| duration.as_nanos())
                .unwrap_or(0);
            let root_dir = std::env::temp_dir().join(format!(
                ".flaccy-tag-write-tests-{}-{}-{}",
                std::process::id(),
                nanos,
                sequence
            ));
            let music_root = root_dir.join("music");
            fs::create_dir_all(&music_root).unwrap();
            let db = Db::open(&root_dir.join("library.sqlite")).expect("temp db opens");
            TempFixture {
                root_dir,
                music_root,
                db,
            }
        }

        fn write(&self, rel_path: &str, bytes: &[u8]) -> PathBuf {
            let path = self.music_root.join(rel_path);
            if let Some(parent) = path.parent() {
                fs::create_dir_all(parent).unwrap();
            }
            fs::write(&path, bytes).unwrap();
            path
        }

        fn insert(
            &self,
            rel_path: &str,
            title: &str,
            artist: &str,
            album: &str,
            album_artist: Option<&str>,
            track_number: i32,
        ) -> i64 {
            let track = NewTrack {
                rel_path: rel_path.to_owned(),
                title: title.to_owned(),
                artist: artist.to_owned(),
                album: album.to_owned(),
                album_artist: album_artist.map(str::to_owned),
                track_number,
                duration: 200.0,
                codec: Some("FLAC".to_owned()),
                bit_depth: Some(16),
                sample_rate: Some(44_100),
                channels: Some(2),
                artwork: None,
                signature: None,
                fingerprint: None,
                tagged: Default::default(),
            };
            self.db.insert_track(&track).unwrap();
            self.db
                .fetch_all_tracks()
                .into_iter()
                .find(|row| row.rel_path == rel_path)
                .map(|row| row.id)
                .expect("track")
        }
    }

    impl Drop for TempFixture {
        fn drop(&mut self) {
            unlock(&self.root_dir);
            let _ = fs::remove_dir_all(&self.root_dir);
        }
    }

    fn unlock(path: &Path) {
        let Ok(metadata) = fs::metadata(path) else {
            return;
        };
        if metadata.is_dir() {
            if let Ok(entries) = fs::read_dir(path) {
                for entry in entries.flatten() {
                    unlock(&entry.path());
                }
            }
            let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o755));
        }
    }

    fn block(kind: u8, payload: &[u8], last: bool) -> Vec<u8> {
        let mut out = vec![
            (if last { 0x80 } else { 0 }) | kind,
            ((payload.len() >> 16) & 0xFF) as u8,
            ((payload.len() >> 8) & 0xFF) as u8,
            (payload.len() & 0xFF) as u8,
        ];
        out.extend_from_slice(payload);
        out
    }

    fn vorbis_comment(vendor: &str, comments: &[&str]) -> Vec<u8> {
        let mut payload = Vec::new();
        payload.extend_from_slice(&(vendor.len() as u32).to_le_bytes());
        payload.extend_from_slice(vendor.as_bytes());
        payload.extend_from_slice(&(comments.len() as u32).to_le_bytes());
        for comment in comments {
            payload.extend_from_slice(&(comment.len() as u32).to_le_bytes());
            payload.extend_from_slice(comment.as_bytes());
        }
        payload
    }

    fn flac(comments: &[&str]) -> Vec<u8> {
        let stream_info: Vec<u8> = (0u8..34).collect();
        let mut bytes = b"fLaC".to_vec();
        bytes.extend(block(0, &stream_info, false));
        bytes.extend(block(4, &vorbis_comment("Flaccy Test", comments), false));
        bytes.extend(block(1, &[0, 0, 0, 0], true));
        bytes.extend_from_slice(&AUDIO);
        bytes
    }

    fn comment(data: &[u8], key: &str) -> Option<String> {
        flac_tag::comments(data)
            .get(key)
            .and_then(|values| values.first().cloned())
    }

    fn titles(fixture: &TempFixture, ids: &[i64]) -> Vec<String> {
        fixture
            .db
            .track_info(ids)
            .unwrap()
            .into_iter()
            .map(|snapshot| snapshot.values.title)
            .collect()
    }

    #[test]
    fn save_writes_changed_fields_and_preserves_the_rest_of_the_file() {
        let fixture = TempFixture::new();
        let path = "Album/01 Song.flac";
        let file = fixture.write(
            path,
            &flac(&[
                "TITLE=Old Title",
                "ARTIST=Old Artist",
                "ALBUM=Album",
                "TRACKNUMBER=1",
                "X-CUSTOM=Keep=Me",
            ]),
        );
        let id = fixture.insert(path, "Old Title", "Old Artist", "Album", None, 1);
        let snapshots = fixture.db.track_info(&[id]).unwrap();
        let edit = Edit {
            fields: Field::TITLE.union(Field::ARTIST).union(Field::TRACK_NUMBER),
            values: Values {
                title: "New Title".into(),
                artist: "New Artist".into(),
                album_title: "Album".into(),
                album_artist: None,
                track_number: 7,
                disc_number: None,
            },
        };
        fixture.db.edit_track_info(&[id], &edit).unwrap();
        let outcome = apply_save(&snapshots, &edit, None, None, &fixture.music_root);

        assert!(outcome.is_ok(), "{outcome:?}");
        let written = fs::read(&file).unwrap();
        assert_eq!(comment(&written, "TITLE").as_deref(), Some("New Title"));
        assert_eq!(comment(&written, "ARTIST").as_deref(), Some("New Artist"));
        assert_eq!(comment(&written, "TRACKNUMBER").as_deref(), Some("7"));
        assert_eq!(comment(&written, "ALBUM").as_deref(), Some("Album"));
        assert_eq!(comment(&written, "X-CUSTOM").as_deref(), Some("Keep=Me"));
        assert_eq!(&written[written.len() - AUDIO.len()..], &AUDIO);
    }

    #[test]
    fn save_writes_and_clears_date_and_genre_for_the_album() {
        let fixture = TempFixture::new();
        let path = "Album/01 Song.flac";
        let file = fixture.write(
            path,
            &flac(&["TITLE=Song", "DATE=2001", "GENRE=Rock", "X-CUSTOM=Keep"]),
        );
        let id = fixture.insert(path, "Song", "Artist", "Album", None, 1);
        let snapshots = fixture.db.track_info(&[id]).unwrap();
        let edit = Edit::default();

        let set = apply_save(
            &snapshots,
            &edit,
            Some(Some("1999")),
            Some(Some("Jazz")),
            &fixture.music_root,
        );
        assert!(set.is_ok(), "{set:?}");
        let written = fs::read(&file).unwrap();
        assert_eq!(comment(&written, "DATE").as_deref(), Some("1999"));
        assert_eq!(comment(&written, "GENRE").as_deref(), Some("Jazz"));
        assert_eq!(comment(&written, "TITLE").as_deref(), Some("Song"));
        assert_eq!(comment(&written, "X-CUSTOM").as_deref(), Some("Keep"));

        let clear = apply_save(
            &snapshots,
            &edit,
            Some(None),
            Some(None),
            &fixture.music_root,
        );
        assert!(clear.is_ok(), "{clear:?}");
        let cleared = fs::read(&file).unwrap();
        assert!(comment(&cleared, "DATE").is_none());
        assert!(comment(&cleared, "GENRE").is_none());
        assert_eq!(comment(&cleared, "TITLE").as_deref(), Some("Song"));
        assert_eq!(comment(&cleared, "X-CUSTOM").as_deref(), Some("Keep"));
    }

    #[test]
    fn revert_restores_the_original_tags_in_the_file() {
        let fixture = TempFixture::new();
        let path = "Album/01 Song.flac";
        let file = fixture.write(
            path,
            &flac(&[
                "TITLE=Original",
                "ARTIST=Orig Artist",
                "ALBUM=Orig Album",
                "ALBUMARTIST=Orig Credit",
                "TRACKNUMBER=3",
                "X-CUSTOM=Keep=Me",
            ]),
        );
        let id = fixture.insert(
            path,
            "Original",
            "Orig Artist",
            "Orig Album",
            Some("Orig Credit"),
            3,
        );
        let snapshots = fixture.db.track_info(&[id]).unwrap();
        let original = snapshots[0].values.clone();
        let edit = Edit {
            fields: Field::TITLE
                .union(Field::ARTIST)
                .union(Field::ALBUM_TITLE)
                .union(Field::ALBUM_ARTIST)
                .union(Field::TRACK_NUMBER),
            values: Values {
                title: "New Title".into(),
                artist: "New Artist".into(),
                album_title: "New Album".into(),
                album_artist: Some("New Credit".into()),
                track_number: 7,
                disc_number: None,
            },
        };
        fixture.db.edit_track_info(&[id], &edit).unwrap();
        let saved_outcome = apply_save(&snapshots, &edit, None, None, &fixture.music_root);
        assert!(saved_outcome.is_ok(), "{saved_outcome:?}");
        let saved = fs::read(&file).unwrap();
        assert_eq!(comment(&saved, "TITLE").as_deref(), Some("New Title"));
        assert_eq!(
            comment(&saved, "ALBUMARTIST").as_deref(),
            Some("New Credit")
        );
        assert_eq!(comment(&saved, "TRACKNUMBER").as_deref(), Some("7"));

        let restores = fixture.db.track_info_restores(&[id]).unwrap();
        assert_eq!(restores.len(), 1);
        assert_eq!(restores[0].rel_path, path);
        assert_eq!(
            restores[0].fields,
            Field::TITLE
                .union(Field::ARTIST)
                .union(Field::ALBUM_TITLE)
                .union(Field::ALBUM_ARTIST)
                .union(Field::TRACK_NUMBER)
        );
        assert_eq!(restores[0].source, original);
        let paths = fixture.db.revert_track_info(&[id]).unwrap();
        assert_eq!(paths, vec![path.to_string()]);
        assert!(fixture.db.track_info_restores(&[id]).unwrap().is_empty());
        let reverted_outcome = apply_revert(&restores, &fixture.music_root);

        assert!(reverted_outcome.is_ok(), "{reverted_outcome:?}");
        let reverted = fs::read(&file).unwrap();
        assert_eq!(comment(&reverted, "TITLE").as_deref(), Some("Original"));
        assert_eq!(comment(&reverted, "ARTIST").as_deref(), Some("Orig Artist"));
        assert_eq!(comment(&reverted, "ALBUM").as_deref(), Some("Orig Album"));
        assert_eq!(
            comment(&reverted, "ALBUMARTIST").as_deref(),
            Some("Orig Credit")
        );
        assert_eq!(comment(&reverted, "TRACKNUMBER").as_deref(), Some("3"));
        assert_eq!(comment(&reverted, "X-CUSTOM").as_deref(), Some("Keep=Me"));
        assert_eq!(&reverted[reverted.len() - AUDIO.len()..], &AUDIO);
    }

    #[test]
    fn revert_removes_tags_the_file_did_not_have() {
        let fixture = TempFixture::new();
        let path = "Album/01 Song.flac";
        let file = fixture.write(
            path,
            &flac(&["TITLE=Original", "ARTIST=Orig Artist", "X-CUSTOM=Keep"]),
        );
        let id = fixture.insert(path, "Original", "Orig Artist", "Album", None, 0);
        let snapshots = fixture.db.track_info(&[id]).unwrap();
        let edit = Edit {
            fields: Field::TRACK_NUMBER
                .union(Field::ALBUM_ARTIST)
                .union(Field::DISC_NUMBER),
            values: Values {
                title: String::new(),
                artist: String::new(),
                album_title: String::new(),
                album_artist: Some("New Credit".into()),
                track_number: 7,
                disc_number: Some(2),
            },
        };
        fixture.db.edit_track_info(&[id], &edit).unwrap();
        let saved_outcome = apply_save(&snapshots, &edit, None, None, &fixture.music_root);
        assert!(saved_outcome.is_ok(), "{saved_outcome:?}");
        let saved = fs::read(&file).unwrap();
        assert_eq!(comment(&saved, "TRACKNUMBER").as_deref(), Some("7"));
        assert_eq!(
            comment(&saved, "ALBUMARTIST").as_deref(),
            Some("New Credit")
        );
        assert_eq!(comment(&saved, "DISCNUMBER").as_deref(), Some("2"));

        let restores = fixture.db.track_info_restores(&[id]).unwrap();
        fixture.db.revert_track_info(&[id]).unwrap();
        let reverted_outcome = apply_revert(&restores, &fixture.music_root);

        assert!(reverted_outcome.is_ok(), "{reverted_outcome:?}");
        let reverted = fs::read(&file).unwrap();
        assert!(comment(&reverted, "TRACKNUMBER").is_none());
        assert!(comment(&reverted, "ALBUMARTIST").is_none());
        assert!(comment(&reverted, "DISCNUMBER").is_none());
        assert_eq!(comment(&reverted, "TITLE").as_deref(), Some("Original"));
        assert_eq!(comment(&reverted, "X-CUSTOM").as_deref(), Some("Keep"));
    }

    #[test]
    fn remote_and_non_flac_songs_are_skipped() {
        let fixture = TempFixture::new();
        let remote_id =
            fixture.insert("remote://server/song", "Remote", "Artist", "Album", None, 1);
        let wave = b"RIFF0000WAVEfmt ".to_vec();
        let mp3_path = "Album/song.mp3";
        let mp3_file = fixture.write(mp3_path, &wave);
        let mp3_id = fixture.insert(mp3_path, "Old MP3", "Artist", "Album", None, 1);
        let wav_path = "Album/song.wav";
        let wav_file = fixture.write(wav_path, &wave);
        let wav_id = fixture.insert(wav_path, "Old WAV", "Artist", "Album", None, 2);
        let ids = [remote_id, mp3_id, wav_id];
        let snapshots = fixture.db.track_info(&ids).unwrap();
        let edit = Edit {
            fields: Field::TITLE,
            values: Values {
                title: "Edited".into(),
                ..Values::default()
            },
        };
        fixture.db.edit_track_info(&ids, &edit).unwrap();
        let outcome = apply_save(&snapshots, &edit, None, None, &fixture.music_root);

        assert!(outcome.is_ok(), "{outcome:?}");
        assert_eq!(fs::read(&mp3_file).unwrap(), wave);
        assert_eq!(fs::read(&wav_file).unwrap(), wave);
        assert_eq!(
            snapshots
                .iter()
                .map(|snapshot| snapshot.values.title.as_str())
                .collect::<Vec<_>>(),
            vec!["Remote", "Old MP3", "Old WAV"]
        );
        assert_eq!(titles(&fixture, &ids), vec!["Edited", "Edited", "Edited"]);
    }

    #[test]
    fn tag_failures_are_reported_while_the_edit_stands() {
        let fixture = TempFixture::new();
        let malformed_path = "Broken/broken.flac";
        let malformed_bytes = {
            let mut bytes = b"fLaC".to_vec();
            bytes.extend_from_slice(&[0, 0, 0]);
            bytes
        };
        let malformed_file = fixture.write(malformed_path, &malformed_bytes);
        let missing_path = "Missing/missing.flac";
        let locked_path = "Locked/locked.flac";
        let locked_bytes = flac(&["TITLE=Locked"]);
        let locked_file = fixture.write(locked_path, &locked_bytes);
        let locked_dir = locked_file.parent().unwrap().to_path_buf();
        fs::set_permissions(&locked_dir, fs::Permissions::from_mode(0o555)).unwrap();
        let ids = [
            fixture.insert(malformed_path, "A", "Artist", "Album", None, 1),
            fixture.insert(missing_path, "B", "Artist", "Album", None, 1),
            fixture.insert(locked_path, "C", "Artist", "Album", None, 1),
        ];
        let snapshots = fixture.db.track_info(&ids).unwrap();
        let edit = Edit {
            fields: Field::TITLE,
            values: Values {
                title: "Edited".into(),
                ..Values::default()
            },
        };
        fixture.db.edit_track_info(&ids, &edit).unwrap();
        let outcome = apply_save(&snapshots, &edit, None, None, &fixture.music_root);

        let failures: BTreeMap<String, String> = outcome
            .failures
            .iter()
            .map(|failure| (failure.rel_path.clone(), failure.reason.clone()))
            .collect();
        assert_eq!(outcome.failures.len(), 3);
        assert_eq!(
            failures.get(malformed_path).map(String::as_str),
            Some("the file's tags are damaged")
        );
        assert_eq!(
            failures.get(missing_path).map(String::as_str),
            Some("the file couldn't be read")
        );
        assert_eq!(
            failures.get(locked_path).map(String::as_str),
            Some("the file couldn't be written")
        );
        fs::set_permissions(&locked_dir, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(fs::read(&malformed_file).unwrap(), malformed_bytes);
        assert_eq!(fs::read(&locked_file).unwrap(), locked_bytes);
        let entries: Vec<String> = fs::read_dir(&locked_dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(entries, vec!["locked.flac"]);
        assert_eq!(titles(&fixture, &ids), vec!["Edited", "Edited", "Edited"]);
    }

    #[test]
    fn changes_are_written_one_at_a_time_in_the_order_they_were_decided() {
        let order = std::sync::Arc::new(Mutex::new(Vec::new()));
        let writings: Vec<Writing> = (0..4).map(|_| Writing::begin()).collect();
        let writers: Vec<_> = writings
            .into_iter()
            .enumerate()
            .rev()
            .map(|(number, writing)| {
                let order = std::sync::Arc::clone(&order);
                let writer = std::thread::spawn(move || {
                    writing.wait_for_turn();
                    order.lock().unwrap().push((number, "begins"));
                    std::thread::sleep(Duration::from_millis(5));
                    order.lock().unwrap().push((number, "ends"));
                });
                std::thread::sleep(Duration::from_millis(5));
                writer
            })
            .collect();
        for writer in writers {
            writer.join().unwrap();
        }
        let expected: Vec<_> = (0..4).flat_map(|number| [(number, "begins"), (number, "ends")]).collect();
        assert_eq!(*order.lock().unwrap(), expected);
    }

    #[test]
    fn a_drive_that_takes_no_file_does_not_keep_flaccy_from_quitting() {
        let stuck = Writing::begin();
        assert!(!wait_while_files_arrive(Duration::from_millis(30)));
        drop(stuck);
        assert!(wait_until_written());
    }

    #[test]
    fn quitting_waits_for_the_change_under_way_and_for_no_other() {
        wait_until_written();
        let written = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
        let writing = Writing::begin();
        let writer = std::thread::spawn({
            let written = std::sync::Arc::clone(&written);
            move || {
                let _writing = writing;
                std::thread::sleep(std::time::Duration::from_millis(60));
                written.store(true, Ordering::SeqCst);
            }
        });
        wait_until_written();
        assert!(written.load(Ordering::SeqCst));
        writer.join().unwrap();
        let failed = std::thread::spawn(|| {
            let _writing = Writing::begin();
            panic!("a writer that ends early");
        });
        assert!(failed.join().is_err());
        wait_until_written();
    }
}
