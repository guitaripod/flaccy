//! Keeping the library current: a scan and revision pass at start and again,
//! three seconds after the last change, whenever the music folder changes.

use std::ffi::OsStr;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use flaccy_library::db::Db;
use flaccy_library::logger;
use flaccy_library::scanner::{spawn_scan_with, ScanEvent, ScanOptions};
use flaccy_shared::system_folders::is_system_folder;
use notify::{EventKind, RecursiveMode, Watcher};
use tokio::sync::mpsc;

use crate::scan_progress::ScanReporter;
use crate::state::AppState;

const SETTLE: Duration = Duration::from_secs(3);
/// How long one background scan may spend hashing the audio of files that have no MD5 of their own, before it
/// lets the next change to the music folder in.
const FINGERPRINT_SLICE: Duration = Duration::from_secs(60);
/// The `serverState` key holding when a scan last changed the songs the library lists, as RFC 3339 UTC.
pub const LIBRARY_CHANGED_AT: &str = "libraryChangedAt";
/// The pause between two slices of that hashing.
const FINGERPRINT_PAUSE: Duration = Duration::from_secs(1);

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
            None => format!(
                "scan finished: {} added, {} removed, {} new versions{}{}{}, {songs} songs in the library{}",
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
                match self.backlog {
                    0 => String::new(),
                    left => format!("; {} still being fingerprinted in the background", crate::setup::grouped(left)),
                }
            ),
        }
    }
}

/// Scans the music folder, runs the revision pass behind it and rebuilds the
/// catalog. Blocks until all of it is done, so call it from a blocking thread.
pub fn refresh_now(state: &AppState) -> ScanSummary {
    refresh_with(state, ScanOptions::default())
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

async fn refresh_in_background(state: &AppState) -> usize {
    let state = state.clone();
    match tokio::task::spawn_blocking(move || refresh_slice(&state)).await {
        Ok(summary) => summary.backlog,
        Err(err) => {
            logger::error(
                "server",
                &format!("the scan thread stopped unexpectedly: {err}; the next change to the music folder starts a new one"),
            );
            0
        }
    }
}

/// Scans once at start, then again after every burst of changes to the music
/// folder, until the task is dropped, and keeps going through the hashing a big
/// first scan leaves behind. Runs the scans on blocking threads so requests are
/// never held up.
pub async fn keep_current(state: AppState) {
    let (sender, mut changes) = mpsc::unbounded_channel::<()>();
    let _watcher = watch_folder(&state, sender);
    let mut backlog = refresh_in_background(&state).await;
    loop {
        let changed = if backlog > 0 {
            match tokio::time::timeout(FINGERPRINT_PAUSE, changes.recv()).await {
                Ok(None) => return,
                Ok(Some(())) => true,
                Err(_) => false,
            }
        } else {
            match changes.recv().await {
                Some(()) => true,
                None => return,
            }
        };
        if changed {
            while let Ok(Some(())) = tokio::time::timeout(SETTLE, changes.recv()).await {}
            logger::info("server", "the music folder changed; scanning");
        }
        backlog = refresh_in_background(&state).await;
    }
}

fn watch_folder(state: &AppState, sender: mpsc::UnboundedSender<()>) -> Option<notify::RecommendedWatcher> {
    let data_dir = state.0.config.data_dir();
    let root = state.music_root().to_path_buf();
    let watched = root.clone();
    let handler = move |event: notify::Result<notify::Event>| {
        if let Ok(event) = event {
            if is_content_change(&event, &watched, &data_dir) {
                let _ = sender.send(());
            }
        }
    };
    let mut watcher = match notify::recommended_watcher(handler) {
        Ok(watcher) => watcher,
        Err(err) => {
            logger::warn(
                "server",
                &format!("could not start watching the music folder: {err}; changes are picked up only when the server restarts or `flaccy-server scan` runs"),
            );
            return None;
        }
    };
    if let Err(err) = watcher.watch(&root, RecursiveMode::Recursive) {
        logger::warn(
            "server",
            &format!("could not watch {}: {err}; if the folder has too many subfolders raise fs.inotify.max_user_watches, otherwise run `flaccy-server scan` after adding music", root.display()),
        );
        return None;
    }
    Some(watcher)
}

/// Whether a scan could find something new after `event`. Scans pass by what is hidden and what a system keeps for itself,
/// and a network drive writes its thumbnails and its recycle bin all day.
fn is_content_change(event: &notify::Event, root: &Path, data_dir: &Path) -> bool {
    if matches!(event.kind, EventKind::Access(_) | EventKind::Other) {
        return false;
    }
    let is_passed_by = |part: &OsStr| {
        let part = part.to_string_lossy();
        part.starts_with('.') || is_system_folder(&part)
    };
    event.paths.iter().any(|path| {
        let inside = path.strip_prefix(root).ok().or_else(|| path.file_name().map(Path::new));
        !path.starts_with(data_dir) && !inside.is_some_and(|inside| inside.iter().any(is_passed_by))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn matters(path: &str) -> bool {
        let event = notify::Event::new(EventKind::Any).add_path(path.into());
        is_content_change(&event, Path::new("/srv/.media/music"), Path::new("/srv/.media/music/server-data"))
    }

    #[test]
    fn only_what_a_scan_reads_starts_one() {
        assert!(matters("/srv/.media/music/Album/01.flac"));
        assert!(matters("/srv/.media/music/Album"));
        for passed_by in ["Album/.01.flac.part", ".cache/01.flac", "#recycle/Album/01.flac", "Album/@eaDir/01.flac@SynoEAStream", "server-data/state.sqlite-wal"] {
            assert!(!matters(&format!("/srv/.media/music/{passed_by}")), "{passed_by}");
        }
    }

    #[test]
    fn a_path_told_under_another_name_of_the_folder_is_judged_by_its_own() {
        assert!(matters("/private/srv/.media/music/Album/01.flac"));
        assert!(!matters("/private/srv/.media/music/Album/.DS_Store"));
    }
}
