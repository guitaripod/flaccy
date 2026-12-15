//! One level of playlist folders, local to this computer. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyEngine/Database/DatabaseManager+PlaylistFolders.swift`.
//! A folder's playlists keep their own rows; deleting the folder only clears
//! their `folderId`.

use super::{now_string, unix_from_string, Db};
use rusqlite::{params, Connection, OptionalExtension};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlaylistFolderRow {
    pub id: i64,
    pub name: String,
    pub position: i64,
    pub created_at: i64,
}

/// Creates the folders table and adds `folderId` to playlists once; safe to
/// run on every open.
pub(super) fn migrate(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS playlistFolders (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            position INTEGER NOT NULL,
            createdAt DATETIME NOT NULL
        );",
    )?;
    let has_folder_id: bool = conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM pragma_table_info('playlists') WHERE name = 'folderId')",
        [],
        |row| row.get(0),
    )?;
    if !has_folder_id {
        let _ = conn.execute(
            "ALTER TABLE playlists ADD COLUMN folderId INTEGER REFERENCES playlistFolders(id) ON DELETE SET NULL",
            [],
        );
    }
    Ok(())
}

fn cleaned_name(name: &str) -> rusqlite::Result<String> {
    let cleaned = name.trim();
    if cleaned.is_empty() {
        return Err(rusqlite::Error::InvalidParameterName("name".into()));
    }
    Ok(cleaned.to_owned())
}

impl Db {
    /// Every playlist folder in display order: position, creation time, id.
    pub fn playlist_folders(&self) -> Vec<PlaylistFolderRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT id, name, position, createdAt FROM playlistFolders
             ORDER BY position, createdAt, id",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            let created = match row.get::<_, rusqlite::types::Value>(3)? {
                rusqlite::types::Value::Text(text) => unix_from_string(&text),
                rusqlite::types::Value::Integer(seconds) => seconds,
                rusqlite::types::Value::Real(seconds) => seconds as i64,
                _ => 0,
            };
            Ok(PlaylistFolderRow {
                id: row.get(0)?,
                name: row.get(1)?,
                position: row.get(2)?,
                created_at: created,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// Creates a folder at the end of the folder order.
    pub fn create_playlist_folder(&self, name: &str) -> rusqlite::Result<i64> {
        let name = cleaned_name(name)?;
        let position: i64 = self
            .conn
            .query_row(
                "SELECT COALESCE(MAX(position), -1) + 1 FROM playlistFolders",
                [],
                |row| row.get(0),
            )
            .unwrap_or(0);
        self.conn.execute(
            "INSERT INTO playlistFolders (name, position, createdAt) VALUES (?1, ?2, ?3)",
            params![name, position, now_string()],
        )?;
        Ok(self.conn.last_insert_rowid())
    }

    pub fn rename_playlist_folder(&self, id: i64, name: &str) -> rusqlite::Result<()> {
        let name = cleaned_name(name)?;
        let changed = self.conn.execute(
            "UPDATE playlistFolders SET name = ?1 WHERE id = ?2",
            params![name, id],
        )?;
        if changed == 0 {
            return Err(rusqlite::Error::QueryReturnedNoRows);
        }
        Ok(())
    }

    /// Removes a folder and leaves every playlist it held alive and unfiled.
    pub fn delete_playlist_folder(&self, id: i64) -> rusqlite::Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            "UPDATE playlists SET folderId = NULL WHERE folderId = ?1",
            params![id],
        )?;
        tx.execute("DELETE FROM playlistFolders WHERE id = ?1", params![id])?;
        tx.commit()
    }

    /// Files a playlist in a folder, or returns it to the root group for None.
    pub fn move_playlist_to_folder(
        &self,
        playlist_id: i64,
        folder_id: Option<i64>,
    ) -> rusqlite::Result<()> {
        let exists: bool = self.conn.query_row(
            "SELECT EXISTS (SELECT 1 FROM playlists WHERE id = ?1)",
            params![playlist_id],
            |row| row.get(0),
        )?;
        if !exists {
            return Err(rusqlite::Error::QueryReturnedNoRows);
        }
        if let Some(folder_id) = folder_id {
            let folder_exists: bool = self.conn.query_row(
                "SELECT EXISTS (SELECT 1 FROM playlistFolders WHERE id = ?1)",
                params![folder_id],
                |row| row.get(0),
            )?;
            if !folder_exists {
                return Err(rusqlite::Error::QueryReturnedNoRows);
            }
        }
        self.conn.execute(
            "UPDATE playlists SET folderId = ?1 WHERE id = ?2",
            params![folder_id, playlist_id],
        )?;
        Ok(())
    }

    pub(crate) fn playlist_folder_exists(&self, id: i64) -> rusqlite::Result<bool> {
        self.conn
            .query_row(
                "SELECT EXISTS (SELECT 1 FROM playlistFolders WHERE id = ?1)",
                params![id],
                |row| row.get(0),
            )
            .optional()
            .map(|value| value.unwrap_or(false))
    }
}

#[cfg(test)]
mod tests {
    use super::super::cleanup_tests::TempDb;
    use super::*;

    #[test]
    fn folders_are_created_in_order_renamed_and_validated() {
        let temp = TempDb::open();
        let late = temp.db.create_playlist_folder("  Late  ").unwrap();
        let gym = temp.db.create_playlist_folder("Gym").unwrap();
        let early = temp.db.create_playlist_folder("Early").unwrap();
        let rows = temp.db.playlist_folders();
        assert_eq!(
            rows.iter().map(|row| row.name.as_str()).collect::<Vec<_>>(),
            ["Late", "Gym", "Early"]
        );
        assert_eq!(
            rows.iter().map(|row| row.id).collect::<Vec<_>>(),
            [late, gym, early]
        );
        assert_eq!(
            rows.iter().map(|row| row.position).collect::<Vec<_>>(),
            [0, 1, 2]
        );
        temp.db.rename_playlist_folder(early, "  First  ").unwrap();
        assert_eq!(
            temp.db
                .playlist_folders()
                .into_iter()
                .find(|row| row.id == early)
                .map(|row| row.name),
            Some("First".to_string())
        );
        assert!(temp.db.create_playlist_folder("   ").is_err());
        assert!(temp.db.rename_playlist_folder(early, "\n").is_err());
        assert!(temp.db.rename_playlist_folder(9_999, "Gone").is_err());
    }

    #[test]
    fn deleting_a_folder_keeps_its_playlists_alive_and_unfiled() {
        let temp = TempDb::open();
        let folder = temp.db.create_playlist_folder("Road").unwrap();
        let inside = temp.db.create_playlist("Drive").unwrap();
        let outside = temp.db.create_playlist("Home").unwrap();
        temp.db.move_playlist_to_folder(inside, Some(folder)).unwrap();
        temp.db.delete_playlist_folder(folder).unwrap();
        assert!(temp.db.playlist_folders().is_empty());
        let rows = temp.db.fetch_playlists();
        assert!(rows.iter().any(|row| row.id == inside && row.folder_id.is_none()));
        assert!(rows.iter().any(|row| row.id == outside && row.folder_id.is_none()));
        assert_eq!(rows.len(), 2);
    }

    #[test]
    fn moving_files_and_unfiles_and_validates_the_folder() {
        let temp = TempDb::open();
        let folder = temp.db.create_playlist_folder("Road").unwrap();
        let playlist = temp.db.create_playlist("Mix").unwrap();
        temp.db.move_playlist_to_folder(playlist, Some(folder)).unwrap();
        assert_eq!(
            temp.db.fetch_playlists().into_iter().find(|row| row.id == playlist).unwrap().folder_id,
            Some(folder)
        );
        assert!(temp.db.move_playlist_to_folder(playlist, Some(9_999)).is_err());
        assert_eq!(
            temp.db.fetch_playlists().into_iter().find(|row| row.id == playlist).unwrap().folder_id,
            Some(folder)
        );
        assert!(temp.db.move_playlist_to_folder(9_999, Some(folder)).is_err());
        temp.db.move_playlist_to_folder(playlist, None).unwrap();
        assert_eq!(
            temp.db.fetch_playlists().into_iter().find(|row| row.id == playlist).unwrap().folder_id,
            None
        );
    }

    #[test]
    fn creating_with_and_duplicating_a_playlist_keeps_its_folder() {
        let temp = TempDb::open();
        let folder = temp.db.create_playlist_folder("Road").unwrap();
        let original = temp
            .db
            .create_playlist_with_tracks_in_folder("Mix", &["a.flac".to_string()], Some(folder))
            .unwrap();
        let copy = temp.db.duplicate_playlist(original, "Mix Copy").unwrap();
        let rows = temp.db.fetch_playlists();
        let folder_of = |id: i64| rows.iter().find(|row| row.id == id).and_then(|row| row.folder_id);
        assert_eq!(folder_of(original), Some(folder));
        assert_eq!(folder_of(copy), Some(folder));
        assert!(temp.db.create_playlist_with_tracks_in_folder("Bad", &[], Some(9_999)).is_err());
    }

    #[test]
    fn a_legacy_database_gains_folders_and_the_folder_column() {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!(
            "flaccy-legacy-folders-test-{}-{unique}.sqlite",
            std::process::id()
        ));
        let cleanup = |path: &std::path::Path| {
            for suffix in ["", "-wal", "-shm"] {
                let mut name = path.as_os_str().to_os_string();
                name.push(suffix);
                let _ = std::fs::remove_file(std::path::PathBuf::from(name));
            }
        };
        cleanup(&path);
        let legacy = Connection::open(&path).unwrap();
        legacy
            .execute_batch(
                "CREATE TABLE playlists (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL
                );
                INSERT INTO playlists (name, createdAt) VALUES ('Old', 0);",
            )
            .unwrap();
        drop(legacy);
        let db = Db::open(&path).unwrap();
        let row = db.fetch_playlists().into_iter().next().expect("old playlist");
        assert_eq!(row.name, "Old");
        assert_eq!(row.folder_id, None);
        let folder = db.create_playlist_folder("New").unwrap();
        db.move_playlist_to_folder(row.id, Some(folder)).unwrap();
        assert_eq!(
            db.fetch_playlists().into_iter().next().and_then(|row| row.folder_id),
            Some(folder)
        );
        drop(db);
        cleanup(&path);
    }
}
