//! Folders of what can be fetched or made again: artist photos, resized
//! covers, what a download left behind. Each is held to an age and a size, and
//! what was used longest ago goes first. Reading a file counts as using it.

use std::fs::{self, File};
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime};

const DAY: Duration = Duration::from_secs(24 * 60 * 60);
/// How long a file is left alone whatever the size says: a download still
/// running and the cover on screen are both this young.
const SETTLING: Duration = Duration::from_secs(60 * 60);

/// A folder of files that can be made again, and how much of them is kept.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CacheFolder {
    path: PathBuf,
    max_age: Duration,
    max_bytes: u64,
}

/// What one sweep of a folder removed.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Pruned {
    pub files: usize,
    pub bytes: u64,
}

struct Entry {
    path: PathBuf,
    bytes: u64,
    unused_for: Duration,
}

impl CacheFolder {
    /// The folder at `path`, holding files for `max_days` after their last use
    /// and no more than `max_bytes` of them.
    pub fn new(path: impl Into<PathBuf>, max_days: u32, max_bytes: u64) -> Self {
        Self {
            path: path.into(),
            max_age: DAY * max_days,
            max_bytes,
        }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    /// The file kept under `name`, which counts as used from now on.
    pub fn read(&self, name: &str) -> Option<Vec<u8>> {
        let path = self.path.join(name);
        let data = fs::read(&path).ok()?;
        mark_used(&path);
        Some(data)
    }

    /// Keeps `data` under `name`, whole or not at all, and says where.
    pub fn keep(&self, name: &str, data: &[u8]) -> io::Result<PathBuf> {
        static SEQUENCE: AtomicU64 = AtomicU64::new(0);
        fs::create_dir_all(&self.path)?;
        let path = self.path.join(name);
        let unique = SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let staging = self.path.join(format!(".{}-{unique}.part", std::process::id()));
        let written = fs::write(&staging, data).and_then(|()| fs::rename(&staging, &path));
        if written.is_err() {
            let _ = fs::remove_file(&staging);
        }
        written.map(|()| path)
    }

    /// Removes what went unused for longer than the folder's age, then, used
    /// longest ago first, whatever is over its size, and folders inside it that
    /// have stood empty for a day.
    pub fn prune(&self, now: SystemTime) -> Pruned {
        let mut kept = Vec::new();
        let mut pruned = Pruned::default();
        collect(&self.path, now, &mut kept);
        kept.sort_by_key(|entry| entry.unused_for);
        let mut total = 0u64;
        for entry in kept {
            total = total.saturating_add(entry.bytes);
            let is_over = total > self.max_bytes && entry.unused_for > SETTLING;
            if (is_over || entry.unused_for > self.max_age) && fs::remove_file(&entry.path).is_ok() {
                pruned.files += 1;
                pruned.bytes += entry.bytes;
            }
        }
        pruned
    }
}

/// Dates the file at `path` today, at most once a day, so a sweep sees that it
/// is still in use.
pub fn mark_used(path: &Path) {
    let now = SystemTime::now();
    let is_dated_today = fs::metadata(path)
        .and_then(|found| found.modified())
        .is_ok_and(|modified| unused_for(modified, now) < DAY);
    if is_dated_today {
        return;
    }
    let _ = File::options()
        .append(true)
        .open(path)
        .and_then(|file| file.set_modified(now));
}

/// How long ago `modified` was. A date more than a day ahead was written by a
/// clock that has been set back since, and says nothing: it counts as the
/// oldest there is.
fn unused_for(modified: SystemTime, now: SystemTime) -> Duration {
    now.duration_since(modified)
        .unwrap_or_else(|ahead| if ahead.duration() > DAY { Duration::MAX } else { Duration::ZERO })
}

/// Lists every file under `folder` without following links, and removes the
/// folders inside it that are empty and have been for a day.
fn collect(folder: &Path, now: SystemTime, found: &mut Vec<Entry>) {
    let Ok(entries) = fs::read_dir(folder) else {
        return;
    };
    for entry in entries.flatten() {
        let Ok(details) = entry.metadata() else {
            continue;
        };
        let unused_for = details.modified().map_or(Duration::ZERO, |modified| unused_for(modified, now));
        let path = entry.path();
        if !details.is_dir() {
            found.push(Entry {
                path,
                bytes: details.len(),
                unused_for,
            });
            continue;
        }
        collect(&path, now, found);
        if unused_for > DAY {
            let _ = fs::remove_dir(&path);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Shelf(CacheFolder);

    impl Shelf {
        fn new(name: &str, max_days: u32, max_bytes: u64) -> Self {
            let path = std::env::temp_dir().join(format!("flaccy-disk-cache-{name}-{}", std::process::id()));
            let _ = fs::remove_dir_all(&path);
            Self(CacheFolder::new(path, max_days, max_bytes))
        }

        fn put(&self, name: &str, bytes: usize, unused_for: Duration) {
            let path = self.0.path().join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, vec![0u8; bytes]).unwrap();
            date(&path, SystemTime::now() - unused_for);
        }

        fn names(&self) -> Vec<String> {
            let mut found = Vec::new();
            collect(self.0.path(), SystemTime::now(), &mut found);
            let mut names: Vec<String> = found
                .iter()
                .map(|entry| crate::os::library_path(entry.path.strip_prefix(self.0.path()).unwrap()))
                .collect();
            names.sort();
            names
        }
    }

    impl Drop for Shelf {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(self.0.path());
        }
    }

    fn date(path: &Path, modified: SystemTime) {
        File::options().append(true).open(path).unwrap().set_modified(modified).unwrap();
    }

    #[test]
    fn what_nobody_used_for_too_long_goes() {
        let shelf = Shelf::new("age", 90, 1_000);
        shelf.put("old", 10, DAY * 91);
        shelf.put("recent", 10, DAY * 89);
        assert_eq!(shelf.0.prune(SystemTime::now()), Pruned { files: 1, bytes: 10 });
        assert_eq!(shelf.names(), ["recent"]);
        assert_eq!(shelf.0.prune(SystemTime::now()), Pruned::default());
    }

    #[test]
    fn over_its_size_a_folder_loses_what_was_used_longest_ago() {
        let shelf = Shelf::new("size", 90, 250);
        shelf.put("a", 10, DAY * 4);
        shelf.put("b", 100, DAY * 3);
        shelf.put("c", 100, DAY * 2);
        shelf.put("d", 100, DAY);
        assert_eq!(shelf.0.prune(SystemTime::now()), Pruned { files: 2, bytes: 110 });
        assert_eq!(shelf.names(), ["c", "d"]);
    }

    #[test]
    fn a_file_just_written_stays_whatever_the_size_says() {
        let shelf = Shelf::new("settling", 90, 50);
        shelf.put("downloading", 400, Duration::from_secs(60));
        shelf.put("older", 40, DAY);
        shelf.0.prune(SystemTime::now());
        assert_eq!(shelf.names(), ["downloading"]);
    }

    #[test]
    fn reading_a_file_keeps_it_from_growing_old() {
        let shelf = Shelf::new("used", 90, 1_000);
        shelf.put("photo", 10, DAY * 89);
        assert_eq!(shelf.0.read("photo").map(|data| data.len()), Some(10));
        assert_eq!(shelf.0.read("nothing"), None);
        shelf.0.prune(SystemTime::now() + DAY * 30);
        assert_eq!(shelf.names(), ["photo"]);
    }

    #[test]
    fn a_date_from_a_clock_that_was_wrong_is_the_oldest_of_all() {
        let shelf = Shelf::new("clock", 90, 1_000);
        shelf.put("ahead", 10, Duration::ZERO);
        date(&shelf.0.path().join("ahead"), SystemTime::now() + DAY * 400);
        shelf.put("today", 10, Duration::ZERO);
        shelf.0.prune(SystemTime::now());
        assert_eq!(shelf.names(), ["today"]);
    }

    #[test]
    fn files_in_folders_count_and_an_empty_folder_goes_a_day_later() {
        let shelf = Shelf::new("nested", 30, 1_000);
        shelf.put("Artist/Album/song.opus", 10, DAY * 31);
        shelf.put("Artist/Single/song.part", 10, Duration::from_secs(5));
        shelf.0.prune(SystemTime::now());
        assert_eq!(shelf.names(), ["Artist/Single/song.part"]);
        assert!(shelf.0.path().join("Artist/Album").is_dir(), "emptied a moment ago");
        shelf.0.prune(SystemTime::now() + DAY * 2);
        assert!(!shelf.0.path().join("Artist/Album").exists());
        assert!(shelf.0.path().join("Artist/Single/song.part").exists());
        shelf.0.prune(SystemTime::now() + DAY * 40);
        shelf.0.prune(SystemTime::now() + DAY * 80);
        shelf.0.prune(SystemTime::now() + DAY * 80);
        assert!(shelf.0.path().is_dir(), "the folder itself stays");
        assert!(!shelf.0.path().join("Artist").exists());
    }

    #[cfg(unix)]
    #[test]
    fn a_link_is_never_followed_out_of_the_folder() {
        let outside = Shelf::new("outside", 30, 1_000);
        outside.put("music.flac", 10, DAY * 400);
        let shelf = Shelf::new("links", 30, 1_000);
        shelf.put("own", 10, Duration::ZERO);
        std::os::unix::fs::symlink(outside.0.path(), shelf.0.path().join("elsewhere")).unwrap();
        shelf.0.prune(SystemTime::now() + DAY * 400);
        assert_eq!(outside.names(), ["music.flac"]);
        assert!(shelf.names().is_empty());
    }

    #[test]
    fn what_is_kept_lands_whole_and_leaves_nothing_else() {
        let shelf = Shelf::new("keep", 30, 1_000);
        let path = shelf.0.keep("photo", b"one").unwrap();
        assert_eq!(shelf.0.keep("photo", b"two").unwrap(), path);
        assert_eq!(fs::read(&path).unwrap(), b"two");
        assert_eq!(shelf.names(), ["photo"]);
    }
}
