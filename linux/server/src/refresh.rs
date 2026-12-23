//! Keeping the library current: a scan and revision pass at start and again,
//! three seconds after the last change, whenever the music folder changes, its
//! drive is connected or somebody has scanned it by hand.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use flaccy_library::db::Db;
use flaccy_library::logger;
use flaccy_library::scanner::{spawn_scan_with, ScanEvent, ScanOptions};
use tokio::sync::mpsc;

use crate::folder_watch::FolderWatch;
use crate::scan_progress::ScanReporter;
use crate::setup::{counted, grouped};
use crate::state::AppState;

const SETTLE: Duration = Duration::from_secs(3);
/// How long one background scan may spend hashing the audio of files that have no MD5 of their own, before it
/// lets the next change to the music folder in.
const FINGERPRINT_SLICE: Duration = Duration::from_secs(60);
/// The `serverState` key holding when a scan last changed the songs the library lists, as RFC 3339 UTC.
pub const LIBRARY_CHANGED_AT: &str = "libraryChangedAt";
/// The pause between two slices of that hashing.
const FINGERPRINT_PAUSE: Duration = Duration::from_secs(1);
/// The `serverState` key holding when a scan outside the running server, such as `flaccy-server scan`, last found
/// something, as RFC 3339 UTC.
const SCANNED_BY_HAND_AT: &str = "scannedByHandAt";
/// How often the server looks whether the music folder is there and on the same drive.
const FOLDER_LOOK: Duration = Duration::from_secs(10);

/// What one scan and revision pass found.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ScanSummary {
    pub added: usize,
    pub removed: usize,
    pub new_versions: usize,
    pub retagged: bool,
    /// Whether a release moved to another credit, which gives its album another id.
    pub regrouped: bool,
    /// Pictures lying beside the songs that became the covers of albums without one.
    pub covers: usize,
    /// Songs whose audio still has to be fingerprinted by a later background scan.
    pub backlog: usize,
    /// Whether the music folder was not there or held no song, so the library was left as it is.
    pub is_folder_away: bool,
    /// What to say about folders that could not be read, whose songs the library keeps.
    pub unread: Option<String>,
    pub failure: Option<String>,
}

impl ScanSummary {
    /// Whether the scan changed what the library lists, its covers included, so clients holding a copy have to
    /// fetch it again.
    pub fn changed_songs(&self) -> bool {
        self.failure.is_none()
            && (self.added > 0
                || self.removed > 0
                || self.new_versions > 0
                || self.retagged
                || self.regrouped
                || self.covers > 0)
    }

    /// One line for the log and for `status`.
    pub fn describe(&self, songs: usize) -> String {
        match &self.failure {
            Some(failure) => format!("scan failed: {failure}"),
            None if self.is_folder_away => {
                format!("scan finished: no songs in the music folder, so its drive may not be connected; {} kept in the library", counted(songs, "song", "songs"))
            }
            None => format!(
                "scan finished: {} added, {} removed, {} new versions{}{}{}, {} in the library{}{}",
                self.added,
                self.removed,
                self.new_versions,
                if self.retagged { ", tags refreshed" } else { "" },
                if self.regrouped { ", albums regrouped" } else { "" },
                match self.covers {
                    0 => String::new(),
                    1 => ", 1 cover found beside its songs".to_owned(),
                    count => format!(", {count} covers found beside their songs"),
                },
                counted(songs, "song", "songs"),
                match self.backlog {
                    0 => String::new(),
                    left => format!("; {} still being fingerprinted in the background", grouped(left)),
                },
                self.unread.as_ref().map(|said| format!(". {said}")).unwrap_or_default(),
            ),
        }
    }
}

/// Scans the music folder, runs the revision pass behind it and rebuilds the
/// catalog. Blocks until all of it is done, so call it from a blocking thread.
/// A server running beside it is told when there is something new to list.
pub fn refresh_now(state: &AppState) -> ScanSummary {
    let summary = refresh_with(state, ScanOptions::default());
    if summary.changed_songs() {
        state.0.store.set_state(SCANNED_BY_HAND_AT, &now_stamp());
    }
    summary
}

/// [`refresh_now`] for the running server: the hashing of audio that has no MD5 of its own gets a minute at a
/// time, so a change to the music folder is never kept waiting for hours behind a first scan.
fn refresh_slice(state: &AppState) -> ScanSummary {
    refresh_with(
        state,
        ScanOptions { revision_budget: Some(FINGERPRINT_SLICE), backlog: Some(Arc::new(AtomicUsize::new(0))) },
    )
}

fn refresh_with(state: &AppState, options: ScanOptions) -> ScanSummary {
    let _only_one = state
        .0
        .refresh_gate
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let (sender, receiver) = async_channel::unbounded();
    let backlog = options.backlog.clone();
    spawn_scan_with(
        state.music_root().to_path_buf(),
        state.0.config.database_path(),
        sender,
        options,
    );
    let mut summary = ScanSummary::default();
    state.0.scan.begin();
    let mut reporter = ScanReporter::new(Instant::now());
    while let Ok(event) = receiver.recv_blocking() {
        match event {
            ScanEvent::Done { added, removed } => {
                summary.added = added;
                summary.removed = removed;
                reporter.finished(state);
                summary.regrouped = settle_album_credits(state);
                state.rebuild_catalog();
            }
            ScanEvent::DetailsRead(stating) => {
                if stating > 0 {
                    summary.retagged = true;
                    state.rebuild_catalog();
                }
                state.0.scan.note_details_read();
            }
            ScanEvent::Revised(paths) => summary.new_versions = paths.len(),
            ScanEvent::Retagged => summary.retagged = true,
            ScanEvent::Failed(message) => {
                summary.failure = Some(format!(
                    "{message}. Check that the music folder {} is readable and the data folder is writable, then touch a file in the music folder to scan again",
                    state.music_root().display()
                ));
            }
            ScanEvent::FolderUnreadable(message) => {
                summary.failure = Some(format!(
                    "the music folder {} can't be read: {message}. Check that the user running the server may read it, then touch a file in it to scan again",
                    state.music_root().display()
                ));
            }
            ScanEvent::FolderAway => summary.is_folder_away = true,
            ScanEvent::FoldersUnread(said) => summary.unread = Some(said),
            ScanEvent::Progress(progress) => reporter.observe(state, &progress),
            ScanEvent::CoversHoisted(_) => {}
            ScanEvent::FolderCovers(covers) => summary.covers = covers.len(),
        }
    }
    summary.backlog = backlog.map_or(0, |left| left.load(Ordering::SeqCst));
    reporter.finished(state);
    let settled_again = summary.failure.is_none() && settle_album_credits(state);
    summary.regrouped |= settled_again;
    if settled_again || summary.backlog == 0 || summary.retagged || summary.new_versions > 0 {
        state.rebuild_catalog();
    }
    if !state.db().has_unasked_songs() {
        state.0.scan.note_details_read();
    }
    let songs = state.catalog().song_count();
    let line = summary.describe(songs);
    match summary.failure {
        Some(_) => logger::error("server", &line),
        None => logger::info("server", &line),
    }
    state.0.store.set_state(
        "lastScanAt",
        &chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
    );
    state.0.store.set_state("lastScanSummary", &line);
    if summary.changed_songs() {
        mark_library_changed(state);
    }
    summary
}

/// Decides who each release is filed under, so a soundtrack by twenty composers is one album and not twenty.
/// Whether any credit moved.
///
/// Runs only behind a finished scan: a credit is read from the whole release and kept, so deciding it while half
/// a folder is indexed would file the rest under whoever came first.
fn settle_album_credits(state: &AppState) -> bool {
    Db::open(&state.0.config.database_path()).is_ok_and(|db| db.resolve_album_credits() > 0)
}

/// Moves `lastScan` in `getScanStatus`, so every client that synced before now fetches the songs again.
pub fn mark_library_changed(state: &AppState) {
    state.0.store.set_state(LIBRARY_CHANGED_AT, &now_stamp());
}

fn now_stamp() -> String {
    chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
}

async fn refresh_in_background(state: &AppState) -> ScanSummary {
    let state = state.clone();
    tokio::task::spawn_blocking(move || refresh_slice(&state)).await.unwrap_or_else(|err| {
        logger::error(
            "server",
            &format!("the scan thread stopped unexpectedly: {err}; the next change to the music folder starts a new one"),
        );
        ScanSummary::default()
    })
}

/// Waits until nothing has changed for a moment, so a song is not read while it is being copied.
async fn settle(changes: &mut mpsc::UnboundedReceiver<()>) {
    while let Ok(Some(())) = tokio::time::timeout(SETTLE, changes.recv()).await {}
}

/// Scans once at start, then again after every burst of changes to the music
/// folder, until the task is dropped, and keeps going through the hashing a big
/// first scan leaves behind. Runs the scans on blocking threads so requests are
/// never held up.
pub async fn keep_current(state: AppState) {
    keep_current_looking(state, FOLDER_LOOK).await;
}

/// The folder is also looked at every `look`, for what nobody reports: a drive
/// connected after the server has started, as when the computer comes back from a
/// power cut, one that was unplugged and is back, which took its watch with it,
/// and a `flaccy-server scan`, which reads the songs into the database and not
/// into this process.
pub(crate) async fn keep_current_looking(state: AppState, look: Duration) {
    let (sender, mut changes) = mpsc::unbounded_channel::<()>();
    let mut watch = FolderWatch::begin(&state, &sender).await;
    let mut scanned_by_hand = state.0.store.state(SCANNED_BY_HAND_AT);
    let mut last = refresh_in_background(&state).await;
    let mut scanned_at = Instant::now();
    loop {
        let patience = if last.backlog > 0 { FINGERPRINT_PAUSE } else { look };
        let has_changed = tokio::time::timeout(patience, changes.recv()).await.is_ok();
        if has_changed {
            settle(&mut changes).await;
        }
        let has_moved = !watch.holds(&state).await;
        if has_moved {
            watch = FolderWatch::begin(&state, &sender).await;
            settle(&mut changes).await;
        }
        let by_hand = state.0.store.state(SCANNED_BY_HAND_AT);
        let is_scanned_by_hand = by_hand != scanned_by_hand;
        let reasons = [
            (has_moved && watch.is_without_folder(), "the music folder is gone or empty"),
            (has_moved, "the music folder is there now"),
            (has_changed, "the music folder changed"),
            (is_scanned_by_hand, "the music folder was scanned by hand"),
            (watch.round().is_some_and(|round| scanned_at.elapsed() >= round), "it is time to look the music folder over"),
        ];
        match reasons.into_iter().find(|(is_so, _)| *is_so) {
            Some((_, reason)) => logger::info("server", &format!("{reason}; scanning")),
            None if last.backlog > 0 => {}
            None => continue,
        }
        scanned_by_hand = by_hand;
        last = refresh_in_background(&state).await;
        scanned_at = Instant::now();
        if is_scanned_by_hand {
            mark_library_changed(&state);
        }
    }
}
