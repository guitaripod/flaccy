//! The folders under `~/.cache/flaccy` whose files can be fetched or made
//! again, and the thread that keeps them small for as long as Flaccy runs.
//! Songs from a server and music videos have sizes of their own, which the
//! person sets, and are swept where they are kept.

use flaccy_library::disk_cache::CacheFolder;
use std::path::PathBuf;
use std::time::{Duration, SystemTime};

const MEGABYTE: u64 = 1_000_000;
const FIRST_SWEEP: Duration = Duration::from_secs(90);
const BETWEEN_SWEEPS: Duration = Duration::from_secs(6 * 60 * 60);

fn folder(name: &str, max_days: u32, max_bytes: u64) -> CacheFolder {
    CacheFolder::new(root().join(name), max_days, max_bytes)
}

fn root() -> PathBuf {
    dirs::cache_dir().unwrap_or_else(std::env::temp_dir).join("flaccy")
}

/// Photos of artists, each filed under its address, so one that is corrected
/// is fetched instead of the old one being shown.
pub fn artist_photos() -> CacheFolder {
    folder("artists", 90, 100 * MEGABYTE)
}

/// Portraits of a band's members, filed under their addresses.
pub fn member_portraits() -> CacheFolder {
    folder("member-portraits", 90, 50 * MEGABYTE)
}

/// Album covers written out for the desktop's media controls.
pub fn desktop_covers() -> CacheFolder {
    folder("mpris", 30, 100 * MEGABYTE)
}

/// Where a download is put together before it moves into the library. What
/// stays here belongs to one that failed or was cancelled.
pub fn downloads() -> CacheFolder {
    folder("downloads", 30, 2_000 * MEGABYTE)
}

/// Discover's catalogue, its charts and the details of the albums looked at.
pub fn discover() -> CacheFolder {
    folder("discover", 60, 80 * MEGABYTE)
}

/// The covers of Discover's albums as they came, filed under their own ids.
pub fn discover_covers() -> CacheFolder {
    folder("discover-covers", 60, 200 * MEGABYTE)
}

fn artist_profiles() -> CacheFolder {
    CacheFolder::new(flaccy_library::artist_profile::cache_folder(), 180, 50 * MEGABYTE)
}

/// Sweeps every folder shortly after the launch and four times a day from then
/// on.
pub fn keep_tidy() {
    let folders = [artist_photos(), member_portraits(), desktop_covers(), downloads(), discover(), discover_covers(), artist_profiles()];
    let _ = std::thread::Builder::new().name("flaccy-caches".into()).spawn(move || {
        std::thread::sleep(FIRST_SWEEP);
        loop {
            sweep(&folders);
            std::thread::sleep(BETWEEN_SWEEPS);
        }
    });
}

fn sweep(folders: &[CacheFolder]) {
    for folder in folders {
        let pruned = folder.prune(SystemTime::now());
        if pruned.files > 0 {
            crate::logger::info(
                "caches",
                &format!("removed {} old files ({} bytes) from {}", pruned.files, pruned.bytes, folder.path().display()),
            );
        }
    }
}
