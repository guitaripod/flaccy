//! Hearing of changes to the music folder, and noticing when nobody would tell.

use std::ffi::OsStr;
use std::path::Path;
use std::time::Duration;

use flaccy_library::logger;
use flaccy_library::scanner::holds_anything;
use flaccy_shared::system_folders::is_system_folder;
use notify::{EventKind, RecommendedWatcher, RecursiveMode, Watcher};
use tokio::sync::mpsc::UnboundedSender;
use tokio::task::spawn_blocking;

use crate::runner::SystemRunner;
use crate::state::AppState;
use crate::storage::{self, Medium};

/// How often a folder is scanned whose changes are not all reported.
const ROUND: Duration = Duration::from_secs(60 * 60);
/// How often any other is, should its watch have gone without a word all the same.
const LONG_ROUND: Duration = Duration::from_secs(24 * 60 * 60);
/// The `serverState` key holding why the system would not report changes to the folder, empty while it does.
pub const WATCH_REFUSED: &str = "folderWatchRefused";

/// The watch on the music folder, and the file system it was begun on.
///
/// The folder is asked about away from the requests, because a network drive can take its time.
#[derive(Default)]
pub struct FolderWatch {
    watcher: Option<RecommendedWatcher>,
    /// A watch on the folder alone, ended and begun again at every look. Linux takes back every watch on a drive that is
    /// unplugged and tells nobody, and then there is none to end.
    probe: Option<RecommendedWatcher>,
    /// Nothing while the folder is missing or empty, when there is nothing to watch.
    volume: Option<u64>,
    /// Whether another computer can change the folder, which is not reported here.
    is_shared: bool,
}

impl FolderWatch {
    /// Watches the music folder where it is now, and sends for every change.
    pub async fn begin(state: &AppState, sender: &UnboundedSender<()>) -> Self {
        let (state, sender) = (state.clone(), sender.clone());
        let begun = spawn_blocking(move || {
            let root = state.music_root();
            let volume = volume_of(root);
            let watcher = volume.and_then(|_| watch_folder(&state, sender));
            Self {
                probe: watcher.as_ref().filter(|_| cfg!(target_os = "linux")).and_then(|_| probe_on(root)),
                watcher,
                volume,
                is_shared: matches!(storage::medium_here(root, &SystemRunner), Medium::Network(_)),
            }
        });
        begun.await.unwrap_or_default()
    }

    /// Whether the folder is on the drive it was on when the watch began, or still away, and the watch still on it.
    pub async fn holds(&mut self, state: &AppState) -> bool {
        let root = state.music_root().to_path_buf();
        let (probe, volume) = (self.probe.take(), self.volume);
        let had_probe = probe.is_some();
        let looked = spawn_blocking(move || {
            let begin_again = |mut probe: RecommendedWatcher| {
                let is_on = probe.unwatch(&root).is_ok() && probe.watch(&root, RecursiveMode::NonRecursive).is_ok();
                is_on.then_some(probe)
            };
            (probe.and_then(begin_again), volume_of(&root) == volume)
        });
        let (probe, is_on_its_drive) = looked.await.unwrap_or_default();
        self.probe = probe;
        is_on_its_drive && self.probe.is_some() == had_probe
    }

    pub fn is_without_folder(&self) -> bool {
        self.volume.is_none()
    }

    /// How long the folder goes without a scan while no change is reported, unless it is away.
    pub fn round(&self) -> Option<Duration> {
        self.volume.map(|_| if self.watcher.is_some() && !self.is_shared { LONG_ROUND } else { ROUND })
    }
}

/// The file system the folder is on, or nothing while it is missing or empty: the place a drive is mounted at is often
/// there without the drive.
fn volume_of(root: &Path) -> Option<u64> {
    holds_anything(root).then(|| storage::file_system_of(root))
}

fn probe_on(root: &Path) -> Option<RecommendedWatcher> {
    let mut probe = notify::recommended_watcher(|_: notify::Result<notify::Event>| {}).ok()?;
    probe.watch(root, RecursiveMode::NonRecursive).ok()?;
    Some(probe)
}

fn watch_folder(state: &AppState, sender: UnboundedSender<()>) -> Option<RecommendedWatcher> {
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
    let watching = notify::recommended_watcher(handler).and_then(|mut watcher| {
        watcher.watch(&root, RecursiveMode::Recursive)?;
        Ok(watcher)
    });
    state.0.store.set_state(WATCH_REFUSED, &watching.as_ref().err().map(ToString::to_string).unwrap_or_default());
    if let Err(err) = &watching {
        logger::warn(
            "server",
            &format!("could not watch {}: {err}; it is scanned every hour instead, and `flaccy-server scan` does it at once. If the folder has too many subfolders, raise fs.inotify.max_user_watches", root.display()),
        );
    }
    watching.ok()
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
