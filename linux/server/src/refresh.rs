//! Keeping the library current: a scan and revision pass at start and again,
//! seconds after the last change, whenever the music folder changes, its drive
//! is connected or somebody has scanned it by hand.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use flaccy_library::db::Db;
use flaccy_library::folder_watch::{self, Due, Pace, Reports};
use flaccy_library::logger;
use flaccy_library::scanner::{spawn_scan, ScanEvent, ScanOptions};
use flaccy_shared::load_progress::group_digits;

use crate::scan_progress::ScanReporter;
use crate::setup::counted;
use crate::state::AppState;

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
/// The `serverState` key holding why the system would not report changes to the folder, empty while it does.
pub const WATCH_REFUSED: &str = "folderWatchRefused";
/// The `serverState` key that is not empty while the music folder is without the library's songs.
pub const FOLDER_AWAY: &str = "musicFolderAway";
/// How often a folder is scanned whose changes are not all reported.
const ROUND: Duration = Duration::from_secs(60 * 60);
/// How often any other is, should its watch have gone without a word all the same.
const LONG_ROUND: Duration = Duration::from_secs(24 * 60 * 60);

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
    /// Whether the music folder was not there or was without the library's songs, so the library was left as it is.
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
                format!("scan finished: the music folder is without its songs, so its drive may not be connected; {} kept in the library", counted(songs, "song", "songs"))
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
                    left => format!("; {} still being fingerprinted in the background", group_digits(left)),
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
/// time, so a change to the music folder is never kept waiting for hours behind a first scan. `is_changing` leaves the
/// files that somebody may still be copying.
fn refresh_slice(state: &AppState, is_changing: bool) -> ScanSummary {
    let backlog = Some(Arc::new(AtomicUsize::new(0)));
    refresh_with(state, ScanOptions { revision_budget: Some(FINGERPRINT_SLICE), backlog, leaves_fresh_files: is_changing })
}

fn refresh_with(state: &AppState, options: ScanOptions) -> ScanSummary {
    let _only_one = state
        .0
        .refresh_gate
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let (sender, receiver) = async_channel::unbounded();
    let backlog = options.backlog.clone();
    spawn_scan(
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
    state.0.store.set_state(FOLDER_AWAY, if summary.is_folder_away { "1" } else { "" });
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

async fn refresh_in_background(state: &AppState, is_changing: bool) -> ScanSummary {
    let state = state.clone();
    tokio::task::spawn_blocking(move || refresh_slice(&state, is_changing)).await.unwrap_or_else(|err| {
        logger::error(
            "server",
            &format!("the scan thread stopped unexpectedly: {err}; the next change to the music folder starts a new one"),
        );
        ScanSummary::default()
    })
}

/// Scans once at start, then again after every burst of changes to the music
/// folder, until the task is dropped, and keeps going through the hashing a big
/// first scan leaves behind. Runs the scans on blocking threads so requests are
/// never held up.
pub async fn keep_current(state: AppState) {
    keep_current_at(state, Pace::default()).await;
}

/// Beside what the folder's follower calls for, a scan is due when some time has
/// passed, because not everything is reported, and after a `flaccy-server scan`,
/// which reads the songs into the database and not into this process.
pub(crate) async fn keep_current_at(state: AppState, pace: Pace) {
    let root = state.music_root().to_path_buf();
    let due = folder_watch::follow(move || root.clone(), vec![state.0.config.data_dir()], pace);
    let mut scanned_by_hand = state.0.store.state(SCANNED_BY_HAND_AT);
    let mut last = ScanSummary::default();
    let mut scanned_at = Instant::now();
    let mut round = None;
    loop {
        let patience = if last.backlog > 0 { FINGERPRINT_PAUSE } else { pace.look };
        let called = next_call(&due, patience).await;
        if let Some(due) = &called {
            round = round_for(&due.reports);
            note_reports(&state, &due.reports);
        }
        let by_hand = state.0.store.state(SCANNED_BY_HAND_AT);
        let is_scanned_by_hand = by_hand != scanned_by_hand;
        let reason = match &called {
            Some(due) if due.is_changing => Some("the music folder is still changing; scanning what is there"),
            Some(due) => Some(due.reason.describe()),
            None if is_scanned_by_hand => Some("the music folder was scanned by hand"),
            None if round.is_some_and(|round| scanned_at.elapsed() >= round) => Some("it is time to look the music folder over"),
            None => None,
        };
        match reason {
            Some(reason) => logger::info("server", &format!("{reason}; scanning")),
            None if last.backlog > 0 => {}
            None => continue,
        }
        scanned_by_hand = by_hand;
        last = refresh_in_background(&state, called.is_some_and(|due| due.is_changing)).await;
        scanned_at = Instant::now();
        if is_scanned_by_hand {
            mark_library_changed(&state);
        }
    }
}

/// What the folder's follower calls for within `patience`. One that could not start calls for nothing.
async fn next_call(due: &async_channel::Receiver<Due>, patience: Duration) -> Option<Due> {
    match tokio::time::timeout(patience, due.recv()).await {
        Ok(Ok(due)) => Some(due),
        Ok(Err(_)) => {
            tokio::time::sleep(patience).await;
            None
        }
        Err(_) => None,
    }
}

/// How long the folder goes without a scan while no change is reported, unless it is away.
fn round_for(reports: &Reports) -> Option<Duration> {
    match reports {
        Reports::Everything => Some(LONG_ROUND),
        Reports::OnlyFromHere | Reports::Refused(_) => Some(ROUND),
        Reports::Away => None,
    }
}

/// Keeps why the system reports no changes for `flaccy-server doctor`, and says it once.
fn note_reports(state: &AppState, reports: &Reports) {
    let refusal = if let Reports::Refused(cause) = reports { cause.as_str() } else { "" };
    if state.0.store.state(WATCH_REFUSED).unwrap_or_default() == refusal {
        return;
    }
    state.0.store.set_state(WATCH_REFUSED, refusal);
    if !refusal.is_empty() {
        logger::warn(
            "server",
            &format!("could not watch {}: {refusal}; it is scanned every hour instead, and `flaccy-server scan` does it at once. If the folder has too many subfolders, raise fs.inotify.max_user_watches", state.music_root().display()),
        );
    }
}
