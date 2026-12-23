//! The drive the music folder was on when its songs were last read. Without that drive its place is often still there, and
//! may hold a song some program has put into it meanwhile.

use std::path::{Path, PathBuf};

use rusqlite::params;

use super::Db;
use crate::medium::mount_point_of;

impl Db {
    /// Keeps where the drive that holds `folder` is mounted, for its songs have just been read.
    pub fn note_music_place(&self, folder: &Path) {
        if let Some(mounted_at) = mount_point_of(folder) {
            self.keep_music_place(folder, &mounted_at);
        }
    }

    pub(crate) fn keep_music_place(&self, folder: &Path, mounted_at: &Path) {
        let kept = self.conn.execute(
            "INSERT INTO musicPlace (id, folder, mountPoint) VALUES (1, ?1, ?2)
             ON CONFLICT (id) DO UPDATE SET folder = excluded.folder, mountPoint = excluded.mountPoint
             WHERE folder <> excluded.folder OR mountPoint <> excluded.mountPoint",
            params![folder.to_string_lossy(), mounted_at.to_string_lossy()],
        );
        if let Err(error) = kept {
            crate::logger::error("library", &format!("the place of the music folder was not kept: {error}"));
        }
    }

    /// Where the drive `folder` was on when its songs were last read is mounted, when the folder is there without it now.
    pub fn missing_drive_of(&self, folder: &Path) -> Option<PathBuf> {
        let kept = self.conn.query_row("SELECT folder, mountPoint FROM musicPlace", [], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)));
        let (_, was_at) = kept.ok().filter(|(known, _)| *known == folder.to_string_lossy())?;
        let is_at = mount_point_of(folder)?;
        Some(PathBuf::from(was_at)).filter(|was_at| *was_at != is_at && was_at.starts_with(&is_at))
    }

    /// Has the next scan take the music folder as it finds it, which the person asks for by choosing it, be it again.
    pub fn forget_music_place(&self) {
        if let Err(error) = self.conn.execute("DELETE FROM musicPlace", []) {
            crate::logger::error("library", &format!("the place of the music folder was not forgotten: {error}"));
        }
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use crate::fingerprint::fixtures::TempDir;

    #[test]
    fn a_folder_is_missing_its_drive_once_the_disk_below_shows_in_its_place() {
        let dir = TempDir::new("music-place");
        let db = Db::open(&dir.path().join("library.db")).unwrap();
        let folder = dir.path();
        assert_eq!(db.missing_drive_of(folder), None, "nothing was read yet");
        db.note_music_place(folder);
        assert_eq!(db.missing_drive_of(folder), None);

        db.keep_music_place(folder, folder);
        assert_eq!(db.missing_drive_of(folder).as_deref(), Some(folder));
        assert_eq!(db.missing_drive_of(&std::env::temp_dir()), None, "another folder was chosen");
        db.keep_music_place(folder, Path::new("/"));
        assert_eq!(db.missing_drive_of(folder), None, "a drive was mounted over it");
        db.keep_music_place(folder, folder);
        db.forget_music_place();
        assert_eq!(db.missing_drive_of(folder), None);
    }
}
