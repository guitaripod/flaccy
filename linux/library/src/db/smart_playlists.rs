//! Smart playlists as stored: a name and rules as JSON
//! (`flaccy_shared::smart_playlist::SmartPlaylistRules`). Their songs are never
//! stored; `crate::library::smart_songs` works them out from the loaded
//! library whenever a page reads them, so a playlist follows every play, love,
//! edit and import. Flaccy Server carries each one under
//! `pref/smart/<syncId>` (`flaccy_shared::library_edit_sync`). Mirrors
//! `DatabaseManager+SmartPlaylists.swift`.

use super::{now_string, unix_from_string, Db};
use crate::server_sync;
use flaccy_shared::smart_playlist::{
    SmartCondition, SmartField, SmartOperator, SmartPlaylistRules,
};
use rusqlite::{params, Connection, OptionalExtension};

const SCHEMA_SQL: &str = "
    CREATE TABLE IF NOT EXISTS smartPlaylists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        rules TEXT NOT NULL,
        createdAt TEXT NOT NULL
    );
";

/// Creates the table, and gives every playlist a sync id the first time it
/// opens with the `syncId` column; safe to run on every open.
pub(super) fn migrate(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(SCHEMA_SQL)?;
    let has_sync_id: bool = conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM pragma_table_info('smartPlaylists') WHERE name = 'syncId')",
        [],
        |row| row.get(0),
    )?;
    if !has_sync_id {
        conn.execute_batch(
            "ALTER TABLE smartPlaylists ADD COLUMN syncId TEXT;
             UPDATE smartPlaylists SET syncId = lower(hex(randomblob(16)));",
        )?;
    }
    conn.execute_batch("CREATE UNIQUE INDEX IF NOT EXISTS smartPlaylists_on_syncId ON smartPlaylists(syncId);")
}

/// A fresh id for a smart playlist, the form `pref/smart/` keys use.
fn new_sync_id() -> String {
    let bytes: [u8; 16] = rand::random();
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[derive(Clone, Debug, PartialEq)]
pub struct SmartPlaylist {
    pub id: i64,
    pub name: String,
    pub rules: SmartPlaylistRules,
    pub created_at: i64,
}

/// Rules that match nothing, for a row whose JSON cannot be read.
fn unreadable() -> SmartPlaylistRules {
    SmartPlaylistRules {
        conditions: vec![SmartCondition {
            text: Some("\u{0}".into()),
            ..SmartCondition::new(SmartField::Title, SmartOperator::Is)
        }],
        ..Default::default()
    }
}

impl Db {
    pub fn create_smart_playlist(
        &self,
        name: &str,
        rules: &SmartPlaylistRules,
    ) -> rusqlite::Result<i64> {
        let sync_id = new_sync_id();
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "INSERT INTO smartPlaylists (name, rules, createdAt, syncId) VALUES (?1, ?2, ?3, ?4)",
                params![name, rules.encoded(), now_string(), sync_id],
            )?;
            let id = self.conn.last_insert_rowid();
            let stored = smart_playlist(&self.conn, id)?;
            super::library_edit_sync::record_smart_playlist(&sync_id, stored.as_ref(), recorder)?;
            Ok(id)
        })
    }

    pub fn update_smart_playlist(
        &self,
        id: i64,
        name: &str,
        rules: &SmartPlaylistRules,
    ) -> rusqlite::Result<()> {
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "UPDATE smartPlaylists SET name = ?1, rules = ?2 WHERE id = ?3",
                params![name, rules.encoded(), id],
            )?;
            if let Some(sync_id) = sync_id_of(&self.conn, id)? {
                let stored = smart_playlist(&self.conn, id)?;
                super::library_edit_sync::record_smart_playlist(&sync_id, stored.as_ref(), recorder)?;
            }
            Ok(())
        })
    }

    pub fn delete_smart_playlist(&self, id: i64) -> rusqlite::Result<()> {
        server_sync::record(&self.conn, |recorder| {
            let sync_id = sync_id_of(&self.conn, id)?;
            self.conn
                .execute("DELETE FROM smartPlaylists WHERE id = ?1", params![id])?;
            if let Some(sync_id) = sync_id {
                super::library_edit_sync::record_smart_playlist(&sync_id, None, recorder)?;
            }
            Ok(())
        })
    }

    /// Every smart playlist, newest first.
    pub fn smart_playlists(&self) -> rusqlite::Result<Vec<SmartPlaylist>> {
        let mut stmt = self
            .conn
            .prepare("SELECT id, name, rules, createdAt FROM smartPlaylists ORDER BY createdAt DESC, id DESC")?;
        let rows = stmt.query_map([], read)?;
        rows.collect()
    }

    /// Every song's play count and last play now, for smart playlist rules.
    pub fn play_stats(&self) -> crate::library::PlayStats {
        let Ok(mut stmt) = self.conn.prepare("SELECT fileURL, playCount, lastPlayed FROM tracks") else {
            return Default::default();
        };
        let rows = stmt.query_map([], |row| {
            let last: Option<String> = row.get(2)?;
            Ok((
                row.get::<_, String>(0)?,
                (row.get::<_, i64>(1)?, last.map(|text| unix_from_string(&text)).filter(|stamp| *stamp > 0)),
            ))
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Default::default(),
        }
    }

    pub fn smart_playlist(&self, id: i64) -> rusqlite::Result<Option<SmartPlaylist>> {
        smart_playlist(&self.conn, id)
    }

    /// The id a smart playlist has on Flaccy Server and every linked device.
    pub fn smart_playlist_sync_id(&self, id: i64) -> rusqlite::Result<Option<String>> {
        sync_id_of(&self.conn, id)
    }
}

fn smart_playlist(conn: &Connection, id: i64) -> rusqlite::Result<Option<SmartPlaylist>> {
    conn.query_row(
        "SELECT id, name, rules, createdAt FROM smartPlaylists WHERE id = ?1",
        params![id],
        read,
    )
    .optional()
}

fn sync_id_of(conn: &Connection, id: i64) -> rusqlite::Result<Option<String>> {
    conn.query_row("SELECT syncId FROM smartPlaylists WHERE id = ?1", params![id], |row| row.get(0))
        .optional()
        .map(Option::flatten)
}

fn read(row: &rusqlite::Row) -> rusqlite::Result<SmartPlaylist> {
    let rules: String = row.get(2)?;
    Ok(SmartPlaylist {
        id: row.get(0)?,
        name: row.get(1)?,
        rules: SmartPlaylistRules::decoded(&rules).unwrap_or_else(unreadable),
        created_at: unix_from_string(&row.get::<_, String>(3)?),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::NewTrack;
    use crate::library::{load, smart_songs};
    use flaccy_shared::smart_playlist::{SmartLimit, SmartLimitUnit, SmartSelection};
    use std::path::PathBuf;

    struct TempDb {
        path: PathBuf,
        db: Db,
    }

    impl TempDb {
        fn open() -> Self {
            static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            let path = std::env::temp_dir().join(format!(
                "flaccy-smart-playlists-test-{}-{unique}.sqlite",
                std::process::id()
            ));
            remove_all(&path);
            let db = Db::open(&path).expect("temp db opens");
            Self { path, db }
        }
    }

    impl Drop for TempDb {
        fn drop(&mut self) {
            remove_all(&self.path);
        }
    }

    fn remove_all(path: &std::path::Path) {
        let _ = std::fs::remove_file(path);
        for suffix in ["-wal", "-shm"] {
            let _ = std::fs::remove_file(PathBuf::from(format!("{}{}", path.display(), suffix)));
        }
    }

    fn file(
        rel_path: &str,
        title: &str,
        artist: &str,
        album: &str,
        number: i32,
        codec: &str,
    ) -> NewTrack {
        NewTrack {
            rel_path: rel_path.to_string(),
            title: title.to_string(),
            artist: artist.to_string(),
            album: album.to_string(),
            album_artist: None,
            track_number: number,
            duration: 240.0,
            codec: Some(codec.to_string()),
            bit_depth: Some(16),
            sample_rate: Some(44_100),
            channels: Some(2),
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        }
    }

    fn id_of(db: &Db, rel_path: &str) -> i64 {
        db.fetch_all_tracks()
            .into_iter()
            .find(|track| track.rel_path == rel_path)
            .map(|track| track.id)
            .expect("track")
    }

    fn seed(db: &Db) {
        db.insert_track(&file(
            "takk/1.flac",
            "Glósóli",
            "Sigur Rós",
            "Takk",
            3,
            "FLAC",
        ))
        .unwrap();
        db.insert_track(&file(
            "takk/2.flac",
            "Hoppípolla",
            "Sigur Rós",
            "Takk",
            4,
            "FLAC",
        ))
        .unwrap();
        db.insert_track(&file(
            "mezz/1.mp3",
            "Teardrop",
            "Massive Attack",
            "Mezzanine",
            3,
            "MP3",
        ))
        .unwrap();
        db.conn
            .execute_batch(
                "UPDATE tracks SET playCount = 4 WHERE fileURL = 'takk/1.flac';
                 UPDATE tracks SET playCount = 9 WHERE fileURL = 'takk/2.flac';",
            )
            .unwrap();
        let takk = id_of(db, "takk/1.flac");
        let mezzanine = id_of(db, "mezz/1.mp3");
        db.set_album_details(
            &[takk],
            "Takk",
            "Sigur Rós",
            Some(Some("2005")),
            Some(Some("Post-Rock")),
        )
        .unwrap();
        db.set_album_details(
            &[mezzanine],
            "Mezzanine",
            "Massive Attack",
            Some(Some("1998-04-20")),
            Some(Some("Trip Hop")),
        )
        .unwrap();
    }

    fn keys(db: &Db, rules: &SmartPlaylistRules) -> Vec<String> {
        let library = load(db, true);
        smart_songs(&library, &db.play_stats(), rules, chrono::Utc::now().timestamp())
            .into_iter()
            .map(|track| track.rel_path)
            .collect()
    }

    fn one(condition: SmartCondition) -> SmartPlaylistRules {
        SmartPlaylistRules {
            conditions: vec![condition],
            ..Default::default()
        }
    }

    #[test]
    fn rules_are_stored_and_their_songs_come_from_the_library() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed(db);
        let rules = SmartPlaylistRules {
            conditions: vec![
                SmartCondition {
                    text: Some("rock".into()),
                    ..SmartCondition::new(SmartField::Genre, SmartOperator::Contains)
                },
                SmartCondition {
                    number: Some(2010.0),
                    ..SmartCondition::new(SmartField::Year, SmartOperator::LessThan)
                },
            ],
            ..Default::default()
        };
        let id = db.create_smart_playlist("Post-rock", &rules).unwrap();
        let names: Vec<String> = db
            .smart_playlists()
            .unwrap()
            .into_iter()
            .map(|p| p.name)
            .collect();
        assert_eq!(names, ["Post-rock"]);
        assert_eq!(
            db.smart_playlist(id).unwrap().map(|p| p.rules),
            Some(rules.clone())
        );
        assert_eq!(keys(db, &rules), ["takk/1.flac", "takk/2.flac"]);

        let year = one(SmartCondition {
            number: Some(1998.0),
            ..SmartCondition::new(SmartField::Year, SmartOperator::Is)
        });
        assert_eq!(keys(db, &year), ["mezz/1.mp3"]);
        assert_eq!(
            keys(
                db,
                &one(SmartCondition::new(
                    SmartField::Lossless,
                    SmartOperator::IsFalse
                ))
            ),
            ["mezz/1.mp3"]
        );

        let top = SmartPlaylistRules {
            limit: Some(SmartLimit {
                count: 1,
                unit: SmartLimitUnit::Songs,
                by: SmartSelection::MostPlayed,
            }),
            ..Default::default()
        };
        db.update_smart_playlist(id, "Top", &top).unwrap();
        let stored = db.smart_playlist(id).unwrap().expect("row");
        assert_eq!(stored.name, "Top");
        assert_eq!(keys(db, &stored.rules), ["takk/2.flac"]);

        db.delete_smart_playlist(id).unwrap();
        assert!(db.smart_playlists().unwrap().is_empty());
    }

    #[test]
    fn rules_that_cannot_be_read_match_nothing() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed(db);
        db.conn
            .execute(
                "INSERT INTO smartPlaylists (name, rules, createdAt) VALUES ('Broken', '{', ?1)",
                params![now_string()],
            )
            .unwrap();
        let stored = db.smart_playlists().unwrap().remove(0);
        assert!(keys(db, &stored.rules).is_empty());
    }

    #[test]
    fn a_play_reaches_the_playlist_without_a_reload() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed(db);
        let library = load(db, true);
        let played = one(SmartCondition { number: Some(9.0), ..SmartCondition::new(SmartField::Plays, SmartOperator::GreaterThan) });
        let now = chrono::Utc::now().timestamp();
        assert!(smart_songs(&library, &db.play_stats(), &played, now).is_empty());
        db.increment_play_count("takk/2.flac").unwrap();
        let picked: Vec<String> = smart_songs(&library, &db.play_stats(), &played, now).into_iter().map(|t| t.rel_path).collect();
        assert_eq!(picked, ["takk/2.flac"]);
        let recent = one(SmartCondition {
            number: Some(1.0),
            unit: Some(flaccy_shared::smart_playlist::SmartDateUnit::Days),
            ..SmartCondition::new(SmartField::LastPlayed, SmartOperator::InTheLast)
        });
        let picked: Vec<String> = smart_songs(&library, &db.play_stats(), &recent, now).into_iter().map(|t| t.rel_path).collect();
        assert_eq!(picked, ["takk/2.flac"]);
    }

    #[test]
    fn a_love_reaches_the_playlist_on_the_next_load() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed(db);
        let loved = one(SmartCondition::new(
            SmartField::Loved,
            SmartOperator::IsTrue,
        ));
        assert!(keys(db, &loved).is_empty());
        db.mark_loved(&["mezz/1.mp3".to_string()], true).unwrap();
        assert_eq!(keys(db, &loved), ["mezz/1.mp3"]);
    }
}
