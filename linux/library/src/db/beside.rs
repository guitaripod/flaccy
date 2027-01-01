//! Looking into the library database of another Flaccy program on this computer, without touching it.

use super::Db;
use rusqlite::{Connection, OpenFlags};
use std::path::Path;

impl Db {
    /// Opens the database at `path` to read it only: nothing is created, migrated or written, since it belongs to
    /// another program that may be running. `None` when there is none.
    pub fn open_beside(path: &Path) -> Option<Self> {
        let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
        let conn = path.is_file().then(|| Connection::open_with_flags(path, flags).ok()).flatten()?;
        conn.busy_timeout(std::time::Duration::from_secs(2)).ok()?;
        Some(Self { conn })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn another_programs_library_is_read_and_never_written() {
        let dir = std::env::temp_dir().join(format!("flaccy-beside-{}", std::process::id()));
        let path = dir.join("library.sqlite");
        assert!(Db::open_beside(&path).is_none());
        assert!(!path.exists());
        Db::open(&path).unwrap().save_music_video("Song", "Band", None, 0.0, 7);
        let beside = Db::open_beside(&path).unwrap();
        beside.save_music_video("Other", "Band", None, 0.0, 7);
        assert_eq!(beside.fetch_music_video("Song", "Band").unwrap().match_version, 7);
        assert!(beside.fetch_music_video("Other", "Band").is_none());
        let _ = std::fs::remove_dir_all(dir);
    }
}
