use crate::db::{now_ms, Db, NewTrack};
use crate::fingerprint;
use crate::folder_covers::{self, CoverNames, Pictures};
use crate::load_progress::{LoadPhase, LoadProgress};
use crate::os;
use crate::song_details;
use lofty::file::{AudioFile, FileType, TaggedFile, TaggedFileExt};
use lofty::prelude::*;
use lofty::tag::ItemKey;
use flaccy_shared::artwork_local;
use flaccy_shared::system_folders::is_system_folder;
use flaccy_shared::track_revision::{self, Outcome};
use flaccy_shared::unread_folders::{folders_of, UnreadFolders};
use std::collections::{BTreeMap, HashSet};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant, SystemTime};

/// Held for the whole revision pass, so a scan started while the previous one
/// is still fingerprinting waits for it and then finds the rows already settled
/// instead of recognising the same re-export twice.
static REVISION_PASS: Mutex<()> = Mutex::new(());

/// The releases a scan has already taken a cover from. Every file of an album
/// repeats the same embedded picture — a soundtrack's 1,139 tracks carried
/// 570 MB of it — so only the first file of a release that has one is asked
/// for its bytes; the rest are read for their tags alone.
type TakenCovers = Arc<Mutex<HashSet<String>>>;

fn cover_key(album: &str, artist: &str) -> String {
    format!("{album}\u{0}{artist}")
}

pub const SUPPORTED_EXTENSIONS: [&str; 8] = ["flac", "mp3", "m4a", "ogg", "opus", "wav", "aiff", "aif"];

/// Whether a file of this name is a song a scan reads.
pub fn is_song(path: &Path) -> bool {
    path.extension().is_some_and(|ext| SUPPORTED_EXTENSIONS.contains(&ext.to_string_lossy().to_lowercase().as_str()))
}

#[derive(Debug)]
pub enum ScanEvent {
    Progress(LoadProgress),
    /// Albums whose embedded cover this chunk just wrote into `albumInfo`,
    /// announced so the Debut's mosaic fills during the tag pass instead of
    /// waiting for the first build.
    CoversHoisted(Vec<(String, String)>),
    /// Pictures lying beside the songs that just became covers, sent before
    /// `Done`: for each, the names it is the cover of, the release's own credit
    /// first.
    FolderCovers(Vec<CoverNames>),
    Done {
        added: usize,
        removed: usize,
    },
    /// Sent after `Done`, once every song has been asked for the year and the
    /// genres its tags state, which is when somebody else may be asked. Counts the
    /// songs known from before that turned out to state one.
    DetailsRead(usize),
    /// Sent after `DetailsRead`, once the revision pass has recognised re-exports of
    /// songs already in the library: the paths whose audio is a new version.
    Revised(Vec<String>),
    /// Sent after `DetailsRead` when the revision pass re-read tags that changed on
    /// files whose audio did not, so the views reload.
    Retagged,
    /// The library database could not be opened or written; the cause from SQLite.
    Failed(String),
    /// The music folder is there but cannot be read; the cause from the system.
    FolderUnreadable(String),
    /// The music folder is not there, or without the songs of the library, as when its drive is not connected. The library
    /// was left as it is.
    FolderAway,
    /// Comes before `Done` when some of the folders could not be read, and says so. The library keeps their songs.
    FoldersUnread(String),
}

/// What the revision pass decided about the files it had to look at.
#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct RevisionReport {
    pub baseline: usize,
    /// Files that still have to be fingerprinted because the time budget ran out.
    pub backlog: usize,
    pub retagged: usize,
    pub new_versions: Vec<String>,
}

/// How a scan differs from one that reads everything to its end.
#[derive(Clone, Default)]
pub struct ScanOptions {
    /// How long the revision pass behind the scan may spend fingerprinting files whose audio has to be read to
    /// the end; what it leaves undone is counted in `backlog` and taken up by the next scan. `None` finishes it.
    pub revision_budget: Option<Duration>,
    /// Receives how many files the budget left unfingerprinted.
    pub backlog: Option<Arc<AtomicUsize>>,
    /// Whether files written a moment ago are left for the next scan, since somebody is still copying and they may be half
    /// there.
    pub leaves_fresh_files: bool,
}

pub fn spawn_scan(root: PathBuf, db_path: PathBuf, tx: async_channel::Sender<ScanEvent>, options: ScanOptions) {
    std::thread::Builder::new()
        .name("flaccy-scan".into())
        .spawn(move || {
            match run_scan(&root, &db_path, &tx, options.leaves_fresh_files) {
                Ok(outcome) => {
                    let _ = tx.send_blocking(ScanEvent::Done {
                        added: outcome.added,
                        removed: outcome.removed,
                    });
                    let stating = open_patiently(&db_path).map_or(0, |db| song_details::ask_known_songs(&root, &db));
                    let _ = tx.send_blocking(ScanEvent::DetailsRead(stating));
                    announce_revisions(&root, &db_path, &outcome.files, &tx, &options);
                }
                Err(stop) => {
                    let _ = tx.send_blocking(stop);
                }
            }
        })
        .ok();
}

/// The library for a scan. Nobody waits for one, so it stands in line for a minute while somebody else writes rather than
/// leave a song out.
fn open_patiently(db_path: &Path) -> Result<Db, rusqlite::Error> {
    let db = Db::open(db_path)?;
    let _ = db.connection().busy_timeout(Duration::from_secs(60));
    Ok(db)
}

struct ScanOutcome {
    added: usize,
    removed: usize,
    /// The songs of the folder, without those left for the next scan.
    files: Vec<PathBuf>,
}

/// Runs the revision pass behind a finished scan and tells the main loop what
/// it found. A database that cannot be opened here already failed the scan.
fn announce_revisions(
    root: &Path,
    db_path: &Path,
    files: &[PathBuf],
    tx: &async_channel::Sender<ScanEvent>,
    options: &ScanOptions,
) {
    let Ok(db) = open_patiently(db_path) else { return };
    let deadline = options.revision_budget.map(|budget| Instant::now() + budget);
    let report = run_revision_pass_until(root, &db, files, deadline);
    if let Some(backlog) = &options.backlog {
        backlog.store(report.backlog, Ordering::SeqCst);
    }
    if report.baseline + report.retagged + report.new_versions.len() > 0 {
        crate::logger::info(
            "library",
            &format!(
                "revision pass: {} baseline, {} retagged, {} new versions",
                report.baseline,
                report.retagged,
                report.new_versions.len()
            ),
        );
    }
    let retitled = retitle_numbered_tracks(&db);
    if report.retagged > 0 || retitled > 0 {
        let _ = tx.send_blocking(ScanEvent::Retagged);
    }
    if !report.new_versions.is_empty() {
        let _ = tx.send_blocking(ScanEvent::Revised(report.new_versions));
    }
}

/// Gives every stored title the form a scan now writes, so a library indexed while tag titles still
/// carried their track number ("04 - Jesus Walks") reads "Jesus Walks" on every client without its
/// files being touched. Returns how many rows changed, which a server announces as retagged songs.
fn retitle_numbered_tracks(db: &Db) -> usize {
    match db.retitle_tracks(crate::keys::display_title) {
        Ok(0) => 0,
        Ok(count) => {
            crate::logger::info("library", &format!("titles cleaned: {count} lost a track-number prefix"));
            count
        }
        Err(err) => {
            crate::logger::error("library", &format!("title cleanup failed: {err}"));
            0
        }
    }
}

/// [`run_revision_pass_until`] with no time limit.
#[cfg(test)]
pub(crate) fn run_revision_pass(root: &Path, db: &Db, files: &[PathBuf]) -> RevisionReport {
    run_revision_pass_until(root, db, files, None)
}

/// Looks at every file that is both on disk and already indexed. A file whose
/// size and modification time match what is stored is not read; one that moved
/// is fingerprinted, and `track_revision` decides whether only its tags
/// changed (the row is refreshed in place and keeps its revision) or its audio
/// did (the row is refreshed and its revision goes up). A file that changed
/// again while it was being read, or cannot be read as audio yet, is left for
/// the next scan.
///
/// With a `deadline`, files whose audio has still to be read are left once it has passed and counted in
/// `backlog`, for the next scan to take up.
pub(crate) fn run_revision_pass_until(root: &Path, db: &Db, files: &[PathBuf], deadline: Option<Instant>) -> RevisionReport {
    let _held = REVISION_PASS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let stored = db.fetch_stored_versions();
    let mut report = RevisionReport::default();
    let mut album_moved = false;
    for path in files {
        let rel = relative_path(root, path);
        let Some(known) = stored.get(&rel) else {
            continue;
        };
        let Some(signature) = fingerprint::signature(path) else {
            continue;
        };
        if !track_revision::needs_inspection(known, &signature) {
            continue;
        }
        if deadline.is_some_and(|deadline| Instant::now() >= deadline) {
            report.backlog += 1;
            continue;
        }
        let digest = fingerprint::fingerprint(path);
        if fingerprint::signature(path) != Some(signature) {
            continue;
        }
        let outcome = track_revision::classify(known, digest.as_deref());
        let next = track_revision::applying(outcome, known, signature, digest.as_deref(), now_ms());
        if matches!(outcome, Outcome::Retagged | Outcome::NewVersion) {
            let Some(track) = read_metadata(path, &rel) else {
                crate::logger::warn("library", &format!("revision pass could not read {rel}"));
                continue;
            };
            match db.refresh_track_in_place(&track) {
                Ok(moved) => album_moved |= moved,
                Err(err) => {
                    crate::logger::error("library", &format!("refresh failed for {rel}: {err}"));
                    continue;
                }
            }
        }
        if let Err(err) = db.update_version(&rel, &next) {
            crate::logger::error("library", &format!("version write failed for {rel}: {err}"));
            continue;
        }
        match outcome {
            Outcome::Baseline => report.baseline += 1,
            Outcome::Retagged => report.retagged += 1,
            Outcome::NewVersion => report.new_versions.push(rel),
            Outcome::Unchanged => {}
        }
    }
    if album_moved {
        if let Err(err) = db.sweep_orphaned_enrichment() {
            crate::logger::error("library", &format!("orphan sweep failed: {err}"));
        }
    }
    report
}

/// Scans `root` into the database; a scan that stops short returns the event that says why.
fn run_scan(
    root: &Path,
    db_path: &Path,
    tx: &async_channel::Sender<ScanEvent>,
    leaves_fresh_files: bool,
) -> Result<ScanOutcome, ScanEvent> {
    if let Some(cause) = unreadable_folder(root) {
        return Err(ScanEvent::FolderUnreadable(cause));
    }
    let db = open_patiently(db_path).map_err(|e| ScanEvent::Failed(format!("db open failed: {e}")))?;
    let mut progress = LoadProgress::new(LoadPhase::FindingFiles);
    let _ = tx.send_blocking(ScanEvent::Progress(progress));

    let Listing { songs: mut files, pictures, mut unread, lost } = list_folder(root);
    progress.files_found = files.len();
    let _ = tx.send_blocking(ScanEvent::Progress(progress));
    let disk_paths: HashSet<String> = files.iter().map(|path| relative_path(root, path)).collect();
    let existing = db.fetch_relative_paths();
    if !lost.is_empty() {
        let known: HashSet<&str> = existing.iter().flat_map(|path| folders_of(path)).collect();
        lost.iter().filter(|(place, _)| known.contains(place.as_str())).for_each(|(place, cause)| unread.note(place, cause));
    }

    let already_indexed = existing.iter().filter(|path| disk_paths.contains(*path)).count();

    if disk_paths.is_empty() && (!existing.is_empty() || !root.is_dir()) {
        unread.describe(existing.len()).iter().for_each(|said| crate::logger::warn("library", said));
        return Err(ScanEvent::FolderAway);
    }
    if let Some(drive) = db.missing_drive_of(root).filter(|_| already_indexed * 2 < existing.len()) {
        crate::logger::warn("library", &format!(
            "{} is there without the drive mounted at {}, and has {already_indexed} of {} songs", root.display(), drive.display(), existing.len()
        ));
        return Err(ScanEvent::FolderAway);
    }

    if leaves_fresh_files {
        files.retain(|path| !was_written_just_now(path));
    }
    let to_add: Vec<&PathBuf> = files
        .iter()
        .filter(|path| !existing.contains(&relative_path(root, path)))
        .collect();

    progress.phase = LoadPhase::ReadingTags;
    progress.total = to_add.len();
    progress.completed = 0;
    progress.tracks_indexed = already_indexed;
    let _ = tx.send_blocking(ScanEvent::Progress(progress));
    let added = add_songs(root, &db, &to_add, progress, tx);

    let missing = existing.into_iter().filter(|path| !disk_paths.contains(path));
    let (kept, gone): (Vec<String>, Vec<String>) = missing.partition(|path| unread.hold(path));
    let removed = db
        .delete_missing_songs(&gone)
        .map_err(|e| ScanEvent::Failed(format!("prune failed: {e}")))?;
    if let Some(said) = unread.describe(kept.len()) {
        crate::logger::warn("library", &said);
        let _ = tx.send_blocking(ScanEvent::FoldersUnread(said));
    }
    crate::logger::info(
        "library",
        &format!(
            "scan complete: {added} added, {removed} removed, {} on disk",
            disk_paths.len()
        ),
    );
    let covers = folder_covers::adopt(root, &db, &pictures);
    if !covers.is_empty() {
        let _ = tx.send_blocking(ScanEvent::FolderCovers(covers));
    }
    db.note_music_place(root);
    release_scan_memory();
    Ok(ScanOutcome {
        added,
        removed,
        files,
    })
}

/// Whether the file changed within a few seconds of now, which one that is being copied keeps doing. A date far in the
/// future, from a computer whose clock is wrong, is no copy and must not keep the song out for good.
fn was_written_just_now(path: &Path) -> bool {
    const FRESH: Duration = Duration::from_secs(10);
    let Ok(written) = path.metadata().and_then(|facts| facts.modified()) else {
        return false;
    };
    let now = SystemTime::now();
    now.duration_since(written).or_else(|_| written.duration_since(now)).is_ok_and(|apart| apart < FRESH)
}

/// Reads the songs at `paths` into the library, telling `tx` how far it is as it goes, and returns how many are in.
fn add_songs(
    root: &Path,
    db: &Db,
    paths: &[&PathBuf],
    mut progress: LoadProgress,
    tx: &async_channel::Sender<ScanEvent>,
) -> usize {
    let already_indexed = progress.tracks_indexed;
    let mut added = 0;
    let mut hoisted: Vec<(String, String)> = Vec::new();
    let mut announced: HashSet<String> = HashSet::new();
    let taken_covers: TakenCovers = Arc::new(Mutex::new(HashSet::new()));
    let mut batch = InsertBatch::new(db);
    read_in_order(root, paths, &taken_covers, |reading| {
        let Reading::Song(index, rel, track) = reading else {
            return batch.commit_when_due();
        };
        match track {
            Some(track) => {
                let cover = track.artwork.is_some() && !track.album.is_empty();
                if let Err(err) = batch.insert(&track) {
                    crate::logger::error("library", &format!("insert failed for {rel}: {err}"));
                } else {
                    added += 1;
                    if cover && announced.insert(format!("{}|{}", track.album, track.artist)) {
                        hoisted.push((track.album.clone(), track.artist.clone()));
                    }
                }
            }
            None => {
                crate::logger::warn("library", &format!("skipped unreadable audio: {rel}"));
            }
        }
        if index % 25 == 0 || index + 1 == paths.len() {
            progress.completed = index + 1;
            progress.tracks_indexed = already_indexed + added;
            let _ = tx.send_blocking(ScanEvent::Progress(progress));
            if !hoisted.is_empty() {
                batch.commit();
                let _ = tx.send_blocking(ScanEvent::CoversHoisted(std::mem::take(&mut hoisted)));
            }
        }
    });
    batch.commit();
    added
}

/// Hands the buffers a scan churned through back to the system. The tag
/// readers free a new allocation per file, and glibc keeps those spans in its
/// arenas for the rest of the session even though the library wants none of
/// them: a 1,139-file first import sat at 895 MB with only 330 MB in use.
fn release_scan_memory() {
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    {
        extern "C" {
            fn malloc_trim(pad: usize) -> i32;
        }
        unsafe {
            malloc_trim(0);
        }
    }
}

/// How many files are read at once. A cold file on an SD card, a NAS or a
/// network share costs a round trip of its own, so reading them one by one
/// leaves the volume idle; eight in flight read a slow volume many times
/// faster and still leave a fast one to the processor.
const TAG_READERS: usize = 8;

/// How far the readers may run ahead of the file the scan is waiting for, so
/// the tracks held in memory (each may carry a cover) stay few.
const READ_AHEAD: usize = 32;

/// Lets the readers go when the scan stops waiting for them, even by panicking.
struct ReleaseReaders<'a>(&'a AtomicUsize);

impl Drop for ReleaseReaders<'_> {
    fn drop(&mut self) {
        self.0.store(usize::MAX / 2, Ordering::SeqCst);
    }
}

/// What the readers have for the scan.
enum Reading<'a> {
    /// The next file in order with its relative path, and nothing else when it cannot be read as audio.
    Song(usize, &'a str, Option<Box<NewTrack>>),
    /// The files that were ready have been handed over. Said again every [`INSERT_BATCH_TIME`] while the next one is
    /// not there yet.
    Pause,
}

/// Reads `paths` on [`TAG_READERS`] threads and hands each result to `consume`
/// in the order of `paths`, with its relative path, so rows are inserted exactly
/// as a one-by-one scan would insert them. A file that panics the reader counts
/// as unreadable.
fn read_in_order<F>(root: &Path, paths: &[&PathBuf], covers: &TakenCovers, mut consume: F)
where
    F: FnMut(Reading<'_>),
{
    if paths.is_empty() {
        return;
    }
    let claimed = AtomicUsize::new(0);
    let consumed = AtomicUsize::new(0);
    let (sender, receiver) = mpsc::channel::<(usize, Option<Box<NewTrack>>)>();
    std::thread::scope(|scope| {
        for _ in 0..TAG_READERS.min(paths.len()) {
            let sender = sender.clone();
            let (claimed, consumed) = (&claimed, &consumed);
            scope.spawn(move || loop {
                let index = claimed.fetch_add(1, Ordering::SeqCst);
                if index >= paths.len() {
                    break;
                }
                while index >= consumed.load(Ordering::SeqCst).saturating_add(READ_AHEAD) {
                    std::thread::sleep(Duration::from_millis(2));
                }
                let rel = relative_path(root, paths[index]);
                let track = catch_unwind(AssertUnwindSafe(|| read_track_deferring_audio_hash(paths[index], &rel, covers))).unwrap_or(None);
                if sender.send((index, track.map(Box::new))).is_err() {
                    break;
                }
            });
        }
        drop(sender);
        let _release = ReleaseReaders(&consumed);
        let mut waiting: BTreeMap<usize, Option<Box<NewTrack>>> = BTreeMap::new();
        let mut next = 0;
        loop {
            match receiver.recv_timeout(INSERT_BATCH_TIME) {
                Ok((index, track)) => {
                    waiting.insert(index, track);
                }
                Err(mpsc::RecvTimeoutError::Timeout) => {}
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            }
            while let Some(track) = waiting.remove(&next) {
                consume(Reading::Song(next, &relative_path(root, paths[next]), track));
                next += 1;
                consumed.store(next, Ordering::SeqCst);
            }
            consume(Reading::Pause);
        }
    });
}

const INSERT_BATCH_SIZE: usize = 200;
/// How long a batch stays open, and at most as long again when the next file is slow to come. Nobody else can write
/// meanwhile, so the window would stand still over a loved song until 200 files of a slow drive are in, and forget the
/// love when a single one takes more than five seconds.
const INSERT_BATCH_TIME: Duration = Duration::from_millis(100);

/// Groups a scan's inserts into transactions of `INSERT_BATCH_SIZE` rows, so a
/// first import of thousands of files commits dozens of times instead of once
/// per statement. A reader told about hoisted covers must find them, so the
/// scan commits before announcing a chunk.
struct InsertBatch<'a> {
    db: &'a Db,
    /// How many rows the open batch holds, and since when it is open.
    open: Option<(usize, Instant)>,
}

impl<'a> InsertBatch<'a> {
    fn new(db: &'a Db) -> Self {
        Self { db, open: None }
    }

    fn insert(&mut self, track: &NewTrack) -> Result<(), rusqlite::Error> {
        if self.open.is_none() && self.db.begin_inserts().is_ok() {
            self.open = Some((0, Instant::now()));
        }
        let result = self.db.insert_track(track);
        if let Some((rows, _)) = self.open.as_mut() {
            *rows += 1;
            if *rows >= INSERT_BATCH_SIZE {
                self.commit();
            }
        }
        result
    }

    /// Commits a batch that has been open long enough.
    fn commit_when_due(&mut self) {
        if self.open.is_some_and(|(_, since)| since.elapsed() >= INSERT_BATCH_TIME) {
            self.commit();
        }
    }

    fn commit(&mut self) {
        if self.open.take().is_some() {
            if let Err(err) = self.db.commit_inserts() {
                crate::logger::error("library", &format!("batch commit failed: {err}"));
            }
        }
    }
}

/// Why a music folder that exists cannot be listed, or `None` when it can be or is not there at all: a missing folder is
/// an unmounted drive or a first run, which is `ScanEvent::FolderAway`.
fn unreadable_folder(root: &Path) -> Option<String> {
    match std::fs::read_dir(root) {
        Ok(_) => None,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => Some(error.to_string()),
    }
}

/// Whether the music folder is there with something in it. The place a drive is mounted at is often there without the
/// drive, and empty.
pub fn holds_anything(root: &Path) -> bool {
    std::fs::read_dir(root).is_ok_and(|mut entries| entries.next().is_some())
}

/// What a walk of the music folder finds: its songs in the order of their
/// paths, and the pictures that may be the cover of the songs around them.
#[derive(Default)]
struct Listing {
    songs: Vec<PathBuf>,
    pictures: Pictures,
    /// The folders that were not read to their end.
    unread: UnreadFolders,
    /// What is there by name only, with the cause: a link to a folder on a drive that is not connected, or anything on a
    /// network drive that has stopped answering. Whether it is a folder, only the library can tell.
    lost: Vec<(String, String)>,
}

/// What the folder holds. A link to nothing that is named like a song stays
/// listed, as one on a drive that is not connected; a pipe or a device named
/// like a song is not one, and reading it may never end. What a system keeps for
/// itself, such as the recycle bin of a network drive, holds nothing to play.
fn list_folder(root: &Path) -> Listing {
    let mut listing = Listing::default();
    let mut stack = vec![root.to_path_buf()];
    let mut visited: HashSet<PathBuf> = HashSet::new();
    while let Some(dir) = stack.pop() {
        if let Ok(canonical) = std::fs::canonicalize(&dir) {
            if !visited.insert(canonical) {
                continue;
            }
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(entries) => entries,
            Err(error) => {
                listing.unread.note(&relative_path(root, &dir), &error.to_string());
                continue;
            }
        };
        for entry in entries {
            let entry = match entry {
                Ok(entry) => entry,
                Err(error) => {
                    listing.unread.note(&relative_path(root, &dir), &error.to_string());
                    break;
                }
            };
            let path = entry.path();
            let name = entry.file_name();
            if name.as_encoded_bytes().starts_with(b".") {
                continue;
            }
            let facts = path.metadata();
            if facts.as_ref().is_ok_and(std::fs::Metadata::is_dir) {
                if !name.to_str().is_some_and(is_system_folder) {
                    stack.push(path);
                }
                continue;
            }
            if facts.as_ref().is_ok_and(|facts| !facts.is_file()) {
                continue;
            }
            if is_song(&path) {
                listing.songs.push(path);
            } else if let Err(error) = facts {
                listing.lost.push((relative_path(root, &path), error.to_string()));
            } else if let Some(name) = name.to_str().filter(|name| dir != root && artwork_local::is_candidate(name)) {
                listing.pictures.entry(relative_path(root, &dir)).or_default().push(name.to_string());
            }
        }
    }
    listing.songs.sort();
    listing
}

/// Preserves the on-disk byte form of the relative path: Linux filesystems are
/// normalization-sensitive, so an NFC-normalized key (the Apple
/// canonicalSyncPath behavior) would point at a nonexistent file for
/// NFD-named libraries copied from a Mac.
pub(crate) fn relative_path(root: &Path, path: &Path) -> String {
    path.strip_prefix(root)
        .map(os::library_path)
        .unwrap_or_else(|_| {
            path.file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .to_string()
        })
}

/// A new file's tags together with the signature and fingerprint that baseline
/// it, so the first re-export is told apart from the original.
#[cfg(test)]
fn read_track(path: &Path, rel_path: &str) -> Option<NewTrack> {
    let mut track = read_metadata(path, rel_path)?;
    track.signature = fingerprint::signature(path);
    track.fingerprint = fingerprint::fingerprint(path);
    Some(track)
}

/// [`read_track`] for a scan: a file whose audio would have to be read to the end to fingerprint it is stored
/// without signature or fingerprint, which the revision pass behind the scan takes for a file never baselined and
/// fingerprints in the background, so the library lists the music after the tags alone.
fn read_track_deferring_audio_hash(path: &Path, rel_path: &str, covers: &TakenCovers) -> Option<NewTrack> {
    let mut track = read_metadata_with_covers(path, rel_path, Some(covers))?;
    if let Some(fingerprint) = fingerprint::quick_fingerprint(path) {
        track.signature = fingerprint::signature(path);
        track.fingerprint = Some(fingerprint);
    }
    Some(track)
}

/// What a file's tags and stream properties say, without reading the audio
/// bytes a second time. Also what restoring a previous mix re-reads in place.
pub fn read_metadata(path: &Path, rel_path: &str) -> Option<NewTrack> {
    read_metadata_with_covers(path, rel_path, None)
}

fn read_metadata_with_covers(path: &Path, rel_path: &str, covers: Option<&TakenCovers>) -> Option<NewTrack> {
    let tagged = lofty::probe::Probe::open(path).ok()?.read().ok()?;
    let properties = tagged.properties();
    let duration = properties.duration().as_secs_f64();
    if duration <= 0.0 {
        return None;
    }

    let tag = tagged.primary_tag().or_else(|| tagged.first_tag());
    let stem = path.file_stem().unwrap_or_default().to_string_lossy();
    let parsed = parse_filename(&stem);
    let (path_artist, path_album) = path_info(rel_path);

    let artist = tag
        .and_then(|t| t.artist().map(|s| s.trim().to_string()))
        .filter(|s| !s.is_empty())
        .or(path_artist)
        .unwrap_or_else(|| "Unknown Artist".to_string());
    let album = tag
        .and_then(|t| t.album().map(|s| s.trim().to_string()))
        .filter(|s| !s.is_empty())
        .or(path_album)
        .unwrap_or_else(|| "Unknown Album".to_string());
    let album_artist = tag.and_then(album_artist_tag);
    let tag_track = tag.and_then(|t| t.track()).unwrap_or(0) as i32;
    let track_number = if tag_track > 0 {
        tag_track
    } else {
        parsed.track_number
    };
    let title = tag
        .and_then(|t| t.title().map(|s| s.trim().to_string()))
        .filter(|s| !s.is_empty())
        .map(|raw| crate::keys::display_title(&raw, track_number))
        .unwrap_or(parsed.title);

    let artwork = tag.and_then(|t| {
        let key = cover_key(&album, &artist);
        if let Some(taken) = covers {
            if taken.lock().ok()?.contains(&key) {
                return None;
            }
        }
        let picture = crate::embedded_picture::cover(t.pictures())?;
        if let Some(taken) = covers {
            if let Ok(mut taken) = taken.lock() {
                taken.insert(key);
            }
        }
        Some(picture.data().to_vec())
    });

    Some(NewTrack {
        rel_path: rel_path.to_string(),
        title,
        artist,
        album,
        album_artist,
        track_number,
        duration,
        codec: detect_codec(&tagged, path),
        bit_depth: properties.bit_depth().map(|b| b as i32),
        sample_rate: properties.sample_rate().map(|r| r as i32),
        channels: properties.channels().map(|c| c as i32),
        artwork,
        signature: None,
        fingerprint: None,
        tagged: song_details::of(path, &tagged),
    })
}

/// The release credit under every spelling taggers write it: the key lofty
/// knows, else a comment named `Album Artist`, `ALBUM_ARTIST` or `BAND`, which
/// lofty hands over as unknown. Mirrors `AudioMetadataReader.albumArtistValue`.
fn album_artist_tag(tag: &lofty::tag::Tag) -> Option<String> {
    let known = tag.get_string(&ItemKey::AlbumArtist);
    let spelled_otherwise = tag.items().filter_map(|item| match item.key() {
        ItemKey::Unknown(name)
            if ["ALBUM ARTIST", "ALBUM_ARTIST", "BAND"].contains(&name.to_uppercase().as_str()) =>
        {
            item.value().text()
        }
        _ => None,
    });
    known
        .into_iter()
        .chain(spelled_otherwise)
        .map(str::trim)
        .find(|credit| !credit.is_empty())
        .map(str::to_string)
}

/// Resolves the badge codec from the detected stream format (mirroring
/// AudioMetadataReader.readFormat, which distinguishes ALAC from AAC inside
/// the same .m4a container), falling back to the extension map.
fn detect_codec(tagged: &TaggedFile, path: &Path) -> Option<String> {
    let codec = match tagged.file_type() {
        FileType::Flac => "FLAC",
        FileType::Mpeg => "MP3",
        FileType::Mp4 => return mp4_codec(path).or_else(|| codec_for_extension(path)),
        FileType::Vorbis => "OGG",
        FileType::Opus => "OPUS",
        FileType::Wav => "WAV",
        FileType::Aiff => "AIFF",
        FileType::Aac => "AAC",
        _ => return codec_for_extension(path),
    };
    Some(codec.to_string())
}

fn mp4_codec(path: &Path) -> Option<String> {
    let mut file = std::fs::File::open(path).ok()?;
    let mp4 = lofty::mp4::Mp4File::read_from(&mut file, lofty::config::ParseOptions::new()).ok()?;
    let codec = match mp4.properties().codec() {
        lofty::mp4::Mp4Codec::AAC => "AAC",
        lofty::mp4::Mp4Codec::ALAC => "ALAC",
        lofty::mp4::Mp4Codec::MP3 => "MP3",
        lofty::mp4::Mp4Codec::FLAC => "FLAC",
        _ => return None,
    };
    Some(codec.to_string())
}

fn codec_for_extension(path: &Path) -> Option<String> {
    let ext = path.extension()?.to_string_lossy().to_lowercase();
    let codec = match ext.as_str() {
        "flac" => "FLAC",
        "mp3" => "MP3",
        "m4a" => "AAC",
        "ogg" => "OGG",
        "opus" => "OPUS",
        "wav" => "WAV",
        "aiff" | "aif" => "AIFF",
        _ => return None,
    };
    Some(codec.to_string())
}

fn path_info(rel_path: &str) -> (Option<String>, Option<String>) {
    let components: Vec<&str> = {
        let mut parts: Vec<&str> = rel_path.split('/').collect();
        parts.pop();
        parts
    };
    match components.len() {
        0 => (None, None),
        1 => (None, Some(components[0].to_string())),
        n => (
            Some(components[n - 2].to_string()),
            Some(components[n - 1].to_string()),
        ),
    }
}

pub struct ParsedFilename {
    pub title: String,
    pub track_number: i32,
}

/// Port of FlaccyCore.FilenameParser: leading 1–3 digit track number followed
/// by a separator in `-._)]` or whitespace, then the title; underscores become
/// spaces and whitespace runs collapse.
pub fn parse_filename(filename: &str) -> ParsedFilename {
    let mut name = filename.to_string();
    let mut track_number = 0;

    let digits: String = filename
        .chars()
        .take_while(|c| c.is_ascii_digit())
        .collect();
    let digit_count = filename.chars().take_while(|c| c.is_ascii_digit()).count();
    if (1..=3).contains(&digit_count) && digit_count < filename.chars().count() {
        let rest: String = filename.chars().skip(digit_count).collect();
        let after_spaces = rest.trim_start();
        let leading_spaces = rest.len() - after_spaces.len();
        let mut chars = after_spaces.chars();
        let separator = chars.next();
        let extracted = match separator {
            Some(c) if "-._)]".contains(c) => Some(chars.as_str().trim_start().to_string()),
            Some(_) if leading_spaces > 0 => Some(after_spaces.to_string()),
            _ => None,
        };
        if let Some(title) = extracted {
            track_number = digits.parse().unwrap_or(0);
            let trimmed = title.trim();
            if !trimmed.is_empty() {
                name = trimmed.to_string();
            }
        }
    }

    let cleaned: String = name
        .replace('_', " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");

    ParsedFilename {
        title: if cleaned.is_empty() {
            filename.to_string()
        } else {
            cleaned
        },
        track_number,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn a_folder_that_cannot_be_listed_says_why_and_a_missing_one_does_not() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(format!("flaccy-unreadable-{}", std::process::id()));
        std::fs::create_dir_all(&root).unwrap();
        assert_eq!(unreadable_folder(&root), None);
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o000)).unwrap();
        let listable_anyway = std::fs::read_dir(&root).is_ok();
        let cause = unreadable_folder(&root);
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o755)).unwrap();
        std::fs::remove_dir_all(&root).unwrap();
        if !listable_anyway {
            assert!(cause.is_some_and(|cause| cause.contains("ermission")));
        }
        assert_eq!(unreadable_folder(&root), None);
    }

    #[test]
    fn the_release_credit_is_read_under_every_spelling() {
        use lofty::tag::{ItemValue, Tag, TagItem, TagType};
        let tagged = |comments: &[(&str, &str)]| {
            let mut tag = Tag::new(TagType::VorbisComments);
            for (name, value) in comments {
                let key = ItemKey::from_key(TagType::VorbisComments, name);
                tag.push_unchecked(TagItem::new(key, ItemValue::Text((*value).to_string())));
            }
            album_artist_tag(&tag)
        };
        for name in ["ALBUMARTIST", "Album Artist", "ALBUM ARTIST", "album_artist", "Band"] {
            assert_eq!(tagged(&[("ARTIST", "Suzuki"), (name, " VA ")]).as_deref(), Some("VA"), "{name}");
        }
        assert_eq!(tagged(&[("Album Artist", "Other"), ("ALBUMARTIST", "Known")]).as_deref(), Some("Known"));
        assert_eq!(tagged(&[("ALBUMARTIST", " "), ("Album Artist", "VA")]).as_deref(), Some("VA"));
        assert_eq!(tagged(&[("ARTIST", "Suzuki")]), None);
    }

    #[test]
    fn leading_track_number_with_dash() {
        let parsed = parse_filename("03 - Some Song");
        assert_eq!(parsed.track_number, 3);
        assert_eq!(parsed.title, "Some Song");
    }

    #[test]
    fn leading_track_number_with_space() {
        let parsed = parse_filename("07 Another Song");
        assert_eq!(parsed.track_number, 7);
        assert_eq!(parsed.title, "Another Song");
    }

    #[test]
    fn no_track_number() {
        let parsed = parse_filename("Just_A_Song");
        assert_eq!(parsed.track_number, 0);
        assert_eq!(parsed.title, "Just A Song");
    }

    #[test]
    fn four_digit_prefix_is_not_a_track_number() {
        let parsed = parse_filename("1234 Song");
        assert_eq!(parsed.track_number, 0);
        assert_eq!(parsed.title, "1234 Song");
    }

    #[test]
    fn tab_separator_whitespace_class() {
        let parsed = parse_filename("03\t- Some Song");
        assert_eq!(parsed.track_number, 3);
        assert_eq!(parsed.title, "Some Song");
    }

    #[test]
    fn empty_title_still_takes_track_number() {
        let parsed = parse_filename("01 - ");
        assert_eq!(parsed.track_number, 1);
        assert_eq!(parsed.title, "01 -");
    }

    #[test]
    fn dot_separator() {
        let parsed = parse_filename("12. Twelfth");
        assert_eq!(parsed.track_number, 12);
        assert_eq!(parsed.title, "Twelfth");
    }

    fn sample_track(index: usize) -> NewTrack {
        NewTrack {
            rel_path: format!("Album/{index:04}.flac"),
            title: format!("Song {index}"),
            artist: "Artist".to_string(),
            album: "Album".to_string(),
            album_artist: None,
            track_number: index as i32,
            duration: 60.0,
            codec: None,
            bit_depth: None,
            sample_rate: None,
            channels: None,
            artwork: (index == 0).then(|| vec![1, 2, 3]),
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        }
    }

    #[test]
    fn a_batched_scan_stores_every_row_and_publishes_them_on_commit() {
        let dir = std::env::temp_dir().join(format!("flaccy-batch-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let path = dir.join("library.sqlite");
        let db = Db::open(&path).expect("db opens");
        let reader = Db::open(&path).expect("reader opens");
        let mut batch = InsertBatch::new(&db);

        for index in 0..(INSERT_BATCH_SIZE * 2 + 50) {
            batch.insert(&sample_track(index)).expect("insert");
        }
        assert_eq!(reader.fetch_relative_paths().len(), INSERT_BATCH_SIZE * 2);
        assert!(reader.fetch_album_artwork("Album", "Artist").is_some());

        batch.commit();
        assert_eq!(reader.fetch_relative_paths().len(), INSERT_BATCH_SIZE * 2 + 50);
        batch.insert(&sample_track(9999)).expect("insert after commit");
        assert_eq!(reader.fetch_relative_paths().len(), INSERT_BATCH_SIZE * 2 + 50);
        std::thread::sleep(INSERT_BATCH_TIME);
        batch.commit_when_due();
        assert_eq!(reader.fetch_relative_paths().len(), INSERT_BATCH_SIZE * 2 + 51);
        batch.commit();
        assert_eq!(reader.fetch_relative_paths().len(), INSERT_BATCH_SIZE * 2 + 51);
        drop(batch);
        drop(db);
        drop(reader);
        let _ = std::fs::remove_dir_all(&dir);
    }
    mod parallel_reading {
        use super::super::*;
        use crate::fingerprint::fixtures::{info_tags, tone, wav_bytes, TempDir};

        fn library_of(count: usize) -> (TempDir, PathBuf) {
            let dir = TempDir::new("parallel-scan");
            let root = dir.path().join("music");
            for number in 0..count {
                let folder = root.join(format!("Artist {:02}", number % 7)).join(format!("Album {:02}", number % 3));
                std::fs::create_dir_all(&folder).unwrap();
                let tags = info_tags(&format!("Song {number:03}"), &format!("Artist {:02}", number % 7), &format!("Album {:02}", number % 3));
                std::fs::write(folder.join(format!("{number:03}.wav")), wav_bytes(&tone(2000 + number, 5), Some(&tags))).unwrap();
            }
            (dir, root)
        }

        fn paths_in_insertion_order(db_path: &Path) -> Vec<String> {
            let mut rows = Db::open(db_path).unwrap().fetch_all_tracks();
            rows.sort_by_key(|row| row.id);
            rows.into_iter().map(|row| row.rel_path).collect()
        }

        fn scan(root: &Path, db_path: &Path) -> (usize, Vec<usize>) {
            let (sender, receiver) = async_channel::unbounded();
            let outcome = run_scan(root, db_path, &sender, false).expect("scan");
            drop(sender);
            let mut completed = Vec::new();
            while let Ok(event) = receiver.try_recv() {
                if let ScanEvent::Progress(progress) = event {
                    completed.push(progress.completed);
                }
            }
            (outcome.added, completed)
        }

        #[test]
        fn rows_are_inserted_in_listing_order_however_the_readers_interleave() {
            let (dir, root) = library_of(90);
            let db_path = dir.path().join("data/library.sqlite");
            let (added, completed) = scan(&root, &db_path);
            assert_eq!(added, 90);
            let listed: Vec<String> = list_folder(&root).songs.iter().map(|path| relative_path(&root, path)).collect();
            assert_eq!(paths_in_insertion_order(&db_path), listed);
            assert!(completed.windows(2).all(|pair| pair[0] <= pair[1]), "{completed:?}");
            assert_eq!(completed.last(), Some(&90));
        }

        #[test]
        fn a_song_in_the_recycle_bin_of_a_drive_is_not_in_the_library() {
            let (dir, root) = library_of(3);
            for thrown_away in ["$RECYCLE.BIN/S-1-5-21", "#recycle/Album 00", "Artist 00/@eaDir"] {
                let folder = root.join(thrown_away);
                std::fs::create_dir_all(&folder).unwrap();
                std::fs::copy(&list_folder(&root).songs[0], folder.join("song.wav")).unwrap();
            }
            assert_eq!(scan(&root, &dir.path().join("data/library.sqlite")).0, 3);
        }

        #[test]
        fn an_unreadable_file_is_skipped_and_its_neighbours_still_land_in_order() {
            let (dir, root) = library_of(40);
            std::fs::write(root.join("Artist 00").join("Album 00").join("000.wav"), b"RIFF not a wave").unwrap();
            let db_path = dir.path().join("data/library.sqlite");
            let (added, _) = scan(&root, &db_path);
            assert_eq!(added, 39);
            let paths = paths_in_insertion_order(&db_path);
            let listed: Vec<String> = list_folder(&root)
                .songs
                .iter()
                .map(|path| relative_path(&root, path))
                .filter(|path| path != "Artist 00/Album 00/000.wav")
                .collect();
            assert_eq!(paths, listed);
        }

        #[test]
        fn nothing_to_read_returns_without_starting_readers() {
            let mut calls = 0;
            read_in_order(Path::new("/nonexistent"), &[], &Arc::new(Mutex::new(HashSet::new())), |_| calls += 1);
            assert_eq!(calls, 0);
        }

        #[cfg(unix)]
        #[test]
        fn a_file_the_drive_does_not_hand_over_keeps_nobody_else_from_writing() {
            use std::os::unix::ffi::OsStrExt;
            let (dir, root) = library_of(1);
            let stuck = root.join("stuck.wav");
            let pipe = std::ffi::CString::new(stuck.as_os_str().as_bytes()).unwrap();
            assert_eq!(unsafe { libc::mkfifo(pipe.as_ptr(), 0o600) }, 0);
            let db_path = dir.path().join("data/library.sqlite");
            let window = Db::open(&db_path).unwrap();
            let songs: Vec<PathBuf> = list_folder(&root).songs.into_iter().chain([stuck.clone()]).collect();
            let paths: Vec<&PathBuf> = songs.iter().collect();

            let (is_listed, could_write, added) = std::thread::scope(|scope| {
                let scan = scope.spawn(|| {
                    let (sender, _receiver) = async_channel::unbounded();
                    add_songs(&root, &Db::open(&db_path).unwrap(), &paths, LoadProgress::new(LoadPhase::ReadingTags), &sender)
                });
                let given_up = Instant::now() + Duration::from_secs(20);
                while window.fetch_relative_paths().is_empty() && Instant::now() < given_up {
                    std::thread::sleep(Duration::from_millis(5));
                }
                let is_listed = !window.fetch_relative_paths().is_empty();
                let could_write = window.begin_inserts().and_then(|()| window.commit_inserts());
                let writer = std::fs::OpenOptions::new().write(true).open(&stuck);
                std::fs::remove_file(&stuck).unwrap();
                drop(writer);
                (is_listed, could_write, scan.join().unwrap())
            });
            assert!(is_listed, "the first song waited for the second");
            could_write.expect("a write while the scan waits for its file");
            assert_eq!(added, 1);
        }
    }
    mod files_being_copied {
        use super::super::*;
        use crate::fingerprint::fixtures::{info_tags, tone, wav_bytes, TempDir};

        /// Writes the song at `path`, last changed so many seconds ago, or ahead of now when they are less than none.
        fn write(path: &Path, title: &str, seconds_ago: i64) {
            std::fs::write(path, wav_bytes(&tone(2_000, title.len() as i16), Some(&info_tags(title, "Band", "Record")))).unwrap();
            let apart = Duration::from_secs(seconds_ago.unsigned_abs());
            let changed = if seconds_ago < 0 { SystemTime::now() + apart } else { SystemTime::now() - apart };
            std::fs::OpenOptions::new().append(true).open(path).unwrap().set_modified(changed).unwrap();
        }

        #[test]
        fn wait_for_the_next_scan_while_the_others_come_in() {
            let dir = TempDir::new("being-copied");
            let (root, database) = (dir.path().join("music"), dir.path().join("library.sqlite"));
            std::fs::create_dir_all(&root).unwrap();
            let song = |name: &str| root.join(name);
            let scan = |leaves_fresh_files: bool| {
                let (sender, _receiver) = async_channel::unbounded();
                let outcome = run_scan(&root, &database, &sender, leaves_fresh_files).expect("scan");
                let db = Db::open(&database).unwrap();
                run_revision_pass(&root, &db, &outcome.files);
                let mut titles: Vec<String> = db.fetch_all_tracks().into_iter().map(|track| track.title).collect();
                titles.sort();
                (outcome.added, outcome.removed, titles.join(", "))
            };
            write(&song("1.wav"), "There", 60);
            write(&song("2.wav"), "Clock ahead", -3_600);
            write(&song("3.wav"), "Coming", 0);
            assert_eq!(scan(true), (2, 0, "Clock ahead, There".to_owned()));

            write(&song("1.wav"), "There again", 0);
            assert_eq!(scan(true), (0, 0, "Clock ahead, There".to_owned()), "one that is written over stays as it was");
            assert_eq!(scan(false), (1, 0, "Clock ahead, Coming, There again".to_owned()));
        }
    }
    #[cfg(unix)]
    mod folders_out_of_reach {
        use super::super::*;
        use crate::fingerprint::fixtures::{info_tags, tone, wav_bytes, TempDir};
        use std::os::unix::fs::{symlink, PermissionsExt};

        struct Library {
            dir: TempDir,
        }

        impl Library {
            fn of(songs: &[&str]) -> Self {
                let library = Self { dir: TempDir::new("out-of-reach") };
                std::fs::create_dir_all(library.root()).unwrap();
                for (number, song) in songs.iter().enumerate() {
                    let file = library.dir.path().join(song);
                    std::fs::create_dir_all(file.parent().unwrap()).unwrap();
                    std::fs::write(file, wav_bytes(&tone(2000 + number, 5), Some(&info_tags(song, "Band", "Record")))).unwrap();
                }
                library
            }

            fn root(&self) -> PathBuf {
                self.dir.path().join("music")
            }

            /// How many songs a scan removes, what it says about folders it could not read, and how many songs are left.
            fn scan(&self) -> (usize, Option<String>, usize) {
                let (sender, receiver) = async_channel::unbounded();
                let database = self.dir.path().join("data/library.sqlite");
                let outcome = run_scan(&self.root(), &database, &sender, false).expect("scan");
                drop(sender);
                let said = std::iter::from_fn(|| receiver.try_recv().ok()).find_map(|event| match event {
                    ScanEvent::FoldersUnread(said) => Some(said),
                    _ => None,
                });
                (outcome.removed, said, Db::open(&database).unwrap().fetch_all_tracks().len())
            }
        }

        #[test]
        fn the_songs_of_a_folder_that_cannot_be_read_stay_until_it_is_seen_to_be_gone() {
            let library = Library::of(&["music/1.wav", "music/Band/2.wav", "music/Band/Deep/3.wav", "music/Else/4.wav"]);
            assert_eq!(library.scan(), (0, None, 4));

            let band = library.root().join("Band");
            std::fs::set_permissions(&band, std::fs::Permissions::from_mode(0o000)).unwrap();
            let is_closed = std::fs::read_dir(&band).is_err();
            std::fs::remove_dir_all(library.root().join("Else")).unwrap();
            let (removed, said, left) = library.scan();
            std::fs::set_permissions(&band, std::fs::Permissions::from_mode(0o755)).unwrap();
            if is_closed {
                assert_eq!((removed, left), (1, 3), "only the folder that is gone takes its song along");
                assert_eq!(said.as_deref(), Some("Couldn't read Band: Permission denied (os error 13). The 2 songs the library has in it stay."));
            }

            std::fs::remove_dir_all(&band).unwrap();
            assert_eq!(library.scan().2, 1);
        }

        #[test]
        fn songs_behind_a_link_stay_while_the_drive_it_leads_to_is_not_connected() {
            let library = Library::of(&["music/1.wav", "drive/2.wav", "drive/Album/3.wav"]);
            let (drive, away) = (library.dir.path().join("drive"), library.dir.path().join("away"));
            symlink(&drive, library.root().join("Drive")).unwrap();
            symlink("/nowhere/cover.jpg", library.root().join("cover.jpg")).unwrap();
            assert_eq!(library.scan(), (0, None, 3));

            std::fs::rename(&drive, &away).unwrap();
            let (removed, said, left) = library.scan();
            assert_eq!((removed, left), (0, 3));
            assert_eq!(said.as_deref(), Some("Couldn't read Drive: No such file or directory (os error 2). The 2 songs the library has in it stay."));

            std::fs::remove_file(library.root().join("Drive")).unwrap();
            assert_eq!(library.scan(), (2, None, 1));
        }
    }
    mod deferred_hashing {
        use super::super::*;
        use crate::fingerprint::fixtures::{info_tags, tone, wav_bytes, TempDir};

        fn flac_header(md5: [u8; 16]) -> Vec<u8> {
            let mut bytes = b"fLaC".to_vec();
            bytes.extend_from_slice(&[0x80, 0, 0, 34]);
            let mut info = vec![0u8; 34];
            info[18..34].copy_from_slice(&md5);
            bytes.extend_from_slice(&info);
            bytes.extend_from_slice(&[0u8; 64]);
            bytes
        }

        fn scanned_wavs(count: usize) -> (TempDir, PathBuf, PathBuf) {
            let dir = TempDir::new("deferred");
            let root = dir.path().join("music");
            std::fs::create_dir_all(&root).unwrap();
            for number in 0..count {
                let tags = info_tags(&format!("Song {number}"), "Band", "Record");
                std::fs::write(root.join(format!("{number}.wav")), wav_bytes(&tone(3000 + number, 5), Some(&tags))).unwrap();
            }
            let db_path = dir.path().join("data/library.sqlite");
            let (sender, _receiver) = async_channel::unbounded();
            run_scan(&root, &db_path, &sender, false).expect("scan");
            (dir, root, db_path)
        }

        #[test]
        fn only_a_flac_with_an_md5_is_fingerprinted_without_reading_its_audio() {
            let dir = TempDir::new("quick");
            let with_md5 = dir.path().join("with.flac");
            let without_md5 = dir.path().join("without.flac");
            let wave = dir.path().join("song.wav");
            std::fs::write(&with_md5, flac_header([7u8; 16])).unwrap();
            std::fs::write(&without_md5, flac_header([0u8; 16])).unwrap();
            std::fs::write(&wave, wav_bytes(&tone(2000, 3), None)).unwrap();
            assert_eq!(fingerprint::quick_fingerprint(&with_md5).as_deref(), Some("flac:07070707070707070707070707070707"));
            assert_eq!(fingerprint::quick_fingerprint(&without_md5), None);
            assert_eq!(fingerprint::quick_fingerprint(&wave), None);
        }

        #[test]
        fn a_scan_lists_files_that_need_their_audio_hashed_and_leaves_the_hash_to_the_revision_pass() {
            let (_dir, root, db_path) = scanned_wavs(5);
            let db = Db::open(&db_path).unwrap();
            assert_eq!(db.fetch_all_tracks().len(), 5);
            assert!(db.fetch_stored_versions().values().all(|version| version.signature.is_none() && version.fingerprint.is_none()));

            let files = list_folder(&root).songs;
            let first = run_revision_pass(&root, &db, &files);
            assert_eq!((first.baseline, first.retagged, first.backlog, first.new_versions.len()), (5, 0, 0, 0));
            assert!(db.fetch_stored_versions().values().all(|version| version.signature.is_some() && version.fingerprint.is_some()));
            assert_eq!(run_revision_pass(&root, &db, &files), RevisionReport::default());
        }

        #[test]
        fn a_spent_budget_leaves_the_hashing_counted_for_the_next_scan() {
            let (_dir, root, db_path) = scanned_wavs(4);
            let db = Db::open(&db_path).unwrap();
            let files = list_folder(&root).songs;

            let none_done = run_revision_pass_until(&root, &db, &files, Some(Instant::now()));
            assert_eq!((none_done.baseline, none_done.backlog), (0, 4));
            assert!(db.fetch_stored_versions().values().all(|version| version.fingerprint.is_none()));

            let rest = run_revision_pass_until(&root, &db, &files, Some(Instant::now() + Duration::from_secs(60)));
            assert_eq!((rest.baseline, rest.backlog), (4, 0));
        }

        #[test]
        fn the_backlog_reaches_the_caller_through_the_options() {
            let (dir, root, db_path) = scanned_wavs(3);
            let backlog = Arc::new(AtomicUsize::new(99));
            let (sender, receiver) = async_channel::unbounded();
            let options = ScanOptions { revision_budget: Some(Duration::ZERO), backlog: Some(backlog.clone()), ..ScanOptions::default() };
            spawn_scan(root, db_path, sender, options);
            while receiver.recv_blocking().is_ok() {}
            assert_eq!(backlog.load(Ordering::SeqCst), 3);
            drop(dir);
        }
    }
    mod revision_pass {
        use super::super::*;
        use crate::fingerprint::fixtures::{info_tags, tone, wav_bytes, TempDir};
        use flaccy_shared::track_revision::StoredVersion;

        const REL: &str = "Imported/Rough Mix.wav";

        struct Fixture {
            _dir: TempDir,
            root: PathBuf,
            db: Db,
        }

        fn fixture() -> Fixture {
            let dir = TempDir::new("revision-pass");
            let root = dir.path().join("music");
            std::fs::create_dir_all(root.join("Imported")).unwrap();
            let db = Db::open(&dir.path().join("data/library.sqlite")).unwrap();
            Fixture { root, db, _dir: dir }
        }

        fn write(fixture: &Fixture, title: &str, album: &str, samples: usize, step: i16) {
            let tags = info_tags(title, "Drill Band", album);
            std::fs::write(
                fixture.root.join(REL),
                wav_bytes(&tone(samples, step), Some(&tags)),
            )
            .unwrap();
        }

        fn pass(fixture: &Fixture) -> RevisionReport {
            let files = list_folder(&fixture.root).songs;
            run_revision_pass(&fixture.root, &fixture.db, &files)
        }

        fn version(fixture: &Fixture) -> StoredVersion {
            fixture.db.fetch_stored_versions().remove(REL).expect("version")
        }

        fn track(fixture: &Fixture) -> crate::library::Track {
            fixture
                .db
                .fetch_all_tracks()
                .into_iter()
                .find(|track| track.rel_path == REL)
                .expect("track")
        }

        fn index(fixture: &Fixture) {
            let track = read_track(&fixture.root.join(REL), REL).expect("track");
            fixture.db.insert_track(&track).unwrap();
        }

        #[test]
        fn a_file_scanned_before_versions_existed_is_baselined_once_and_left_alone() {
            let fixture = fixture();
            write(&fixture, "Rough Mix", "Rough Cuts", 4000, 7);
            let mut legacy = read_metadata(&fixture.root.join(REL), REL).unwrap();
            legacy.signature = None;
            legacy.fingerprint = None;
            fixture.db.insert_track(&legacy).unwrap();

            let first = pass(&fixture);
            assert_eq!((first.baseline, first.retagged, first.new_versions.len()), (1, 0, 0));
            let stored = version(&fixture);
            assert_eq!((stored.revision, stored.revised_at), (1, None));
            assert!(stored.fingerprint.is_some() && stored.signature.is_some());

            assert_eq!(pass(&fixture), RevisionReport::default());
        }

        #[test]
        fn a_retag_refreshes_the_row_in_place_without_a_new_revision() {
            let fixture = fixture();
            write(&fixture, "Rough Mix", "Rough Cuts", 4000, 7);
            index(&fixture);
            let id = track(&fixture).id;

            write(&fixture, "Rough Mix (Final)", "Rough Cuts", 4000, 7);
            let report = pass(&fixture);

            assert_eq!((report.baseline, report.retagged, report.new_versions.len()), (0, 1, 0));
            let row = track(&fixture);
            assert_eq!((row.id, row.title.as_str(), row.revision), (id, "Rough Mix (Final)", 1));
            assert_eq!(row.revised_at, None);
        }

        #[test]
        fn a_tag_title_with_its_track_number_is_indexed_without_it() {
            let fixture = fixture();
            write(&fixture, "04 - Rough Mix", "Rough Cuts", 4000, 7);
            index(&fixture);
            assert_eq!(track(&fixture).title, "Rough Mix");
        }

        #[test]
        fn a_title_stored_with_its_track_number_is_cleaned_once_in_place() {
            let fixture = fixture();
            write(&fixture, "Rough Mix", "Rough Cuts", 4000, 7);
            let mut legacy = read_metadata(&fixture.root.join(REL), REL).unwrap();
            legacy.title = "04 - Rough Mix".to_string();
            fixture.db.insert_track(&legacy).unwrap();
            let before = track(&fixture);
            assert_eq!(before.title, "04 - Rough Mix");

            assert_eq!(retitle_numbered_tracks(&fixture.db), 1);
            let row = track(&fixture);
            assert_eq!((row.id, row.title.as_str(), row.revision), (before.id, "Rough Mix", before.revision));
            assert_eq!(retitle_numbered_tracks(&fixture.db), 0);
        }

        #[test]
        fn a_re_export_keeps_the_row_and_the_playlist_and_raises_the_revision() {
            let fixture = fixture();
            write(&fixture, "Rough Mix", "Rough Cuts", 4000, 7);
            index(&fixture);
            let id = track(&fixture).id;
            let playlist = fixture.db.create_playlist("Mixes").unwrap();
            fixture.db.add_track_to_playlist(playlist, REL).unwrap();
            let before = fixture.db.playlist_tracks(playlist);
            let fingerprint_before = version(&fixture).fingerprint;

            write(&fixture, "Rough Mix", "Rough Cuts", 5000, 11);
            let report = pass(&fixture);

            assert_eq!(report.new_versions, vec![REL.to_string()]);
            let row = track(&fixture);
            assert_eq!((row.id, row.revision, row.duration > 0.6), (id, 2, true));
            assert!(row.revised_at.is_some());
            let stored = version(&fixture);
            assert_ne!(stored.fingerprint, fingerprint_before);
            let after = fixture.db.playlist_tracks(playlist);
            assert_eq!(
                after.iter().map(|r| (r.row_id, r.rel_path.clone())).collect::<Vec<_>>(),
                before.iter().map(|r| (r.row_id, r.rel_path.clone())).collect::<Vec<_>>()
            );
            assert_eq!(pass(&fixture), RevisionReport::default());
        }

        #[test]
        fn a_file_that_cannot_be_read_as_audio_yet_is_tried_again_next_scan() {
            let fixture = fixture();
            write(&fixture, "Rough Mix", "Rough Cuts", 4000, 7);
            index(&fixture);
            let before = version(&fixture);

            std::fs::write(fixture.root.join(REL), b"RIFF not a wave yet").unwrap();
            let report = pass(&fixture);

            assert_eq!(report.new_versions.len() + report.retagged, 0);
            assert_eq!(version(&fixture), before);
        }
    }
}
