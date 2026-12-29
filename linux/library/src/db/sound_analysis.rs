//! What every song sounds like (tempo, key and energy), filed the way
//! `soundCheck` files its loudness: by the path relative to the music folder,
//! with the size and modification time of the file that was heard. Beside it,
//! the tags Flaccy Server added to files, so each can be taken out again.

use super::Db;
use rusqlite::{params, Connection};
use std::collections::HashMap;

const SCHEMA_SQL: &str = "
    CREATE TABLE IF NOT EXISTS soundAnalysis (
        fileKey TEXT PRIMARY KEY NOT NULL,
        sizeBytes INTEGER NOT NULL,
        modifiedMs INTEGER NOT NULL,
        version INTEGER NOT NULL,
        tempo REAL,
        musicalKey TEXT,
        energy INTEGER
    ) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS addedTags (
        fileKey TEXT NOT NULL,
        name TEXT NOT NULL,
        value TEXT NOT NULL,
        PRIMARY KEY (fileKey, name)
    ) WITHOUT ROWID;
";

pub(super) fn migrate(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(SCHEMA_SQL)
}

/// What is known about how a song sounds, each `None` where nothing could be told.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SongSound {
    /// Beats a minute.
    pub tempo: Option<f64>,
    /// Such as `F#m`.
    pub key: Option<String>,
    /// From 1 to 10.
    pub energy: Option<i64>,
}

/// A [`SongSound`] with the file and the version of the analysis it came from.
#[derive(Clone, Debug, PartialEq)]
pub struct SoundRecord {
    pub size_bytes: i64,
    pub modified_ms: i64,
    pub version: i64,
    pub sound: SongSound,
}

impl SoundRecord {
    /// True while the file is still the one that was heard, by the analysis of today.
    pub fn matches(&self, size_bytes: i64, modified_ms: i64) -> bool {
        self.version == crate::sound_analysis::VERSION && self.size_bytes == size_bytes && self.modified_ms == modified_ms
    }
}

/// A tag's name and what it says.
pub type NamedTag = (String, String);

impl Db {
    /// What every song sounds like, by file key.
    pub fn sound_records(&self) -> rusqlite::Result<HashMap<String, SoundRecord>> {
        let mut statement =
            self.conn.prepare("SELECT fileKey, sizeBytes, modifiedMs, version, tempo, musicalKey, energy FROM soundAnalysis")?;
        let rows = statement.query_map([], |row| {
            let sound = SongSound { tempo: row.get(4)?, key: row.get(5)?, energy: row.get(6)? };
            Ok((row.get(0)?, SoundRecord { size_bytes: row.get(1)?, modified_ms: row.get(2)?, version: row.get(3)?, sound }))
        })?;
        rows.collect()
    }

    /// Keeps what a song sounds like, in place of what was known.
    pub fn record_sound(&self, file_key: &str, record: &SoundRecord) -> rusqlite::Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO soundAnalysis (fileKey, sizeBytes, modifiedMs, version, tempo, musicalKey, energy)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                file_key,
                record.size_bytes,
                record.modified_ms,
                record.version,
                record.sound.tempo,
                record.sound.key,
                record.sound.energy
            ],
        )?;
        Ok(())
    }

    /// The tags Flaccy Server added to files, by file key.
    pub fn added_tags(&self) -> rusqlite::Result<HashMap<String, Vec<NamedTag>>> {
        let mut statement = self.conn.prepare("SELECT fileKey, name, value FROM addedTags ORDER BY fileKey, name")?;
        let rows = statement.query_map([], |row| Ok((row.get::<_, String>(0)?, (row.get(1)?, row.get(2)?))))?;
        let mut all: HashMap<String, Vec<NamedTag>> = HashMap::new();
        for row in rows {
            let (file_key, tag) = row?;
            all.entry(file_key).or_default().push(tag);
        }
        Ok(all)
    }

    /// The tags Flaccy Server added to one file.
    pub fn tags_added_to(&self, file_key: &str) -> rusqlite::Result<Vec<NamedTag>> {
        let mut statement = self.conn.prepare_cached("SELECT name, value FROM addedTags WHERE fileKey = ?1 ORDER BY name")?;
        let rows = statement.query_map([file_key], |row| Ok((row.get(0)?, row.get(1)?)))?;
        rows.collect()
    }

    /// Notes tags that are about to be added to a file, before it is written: a note about a tag that never came does no
    /// harm, a tag without a note could not be taken out again.
    pub fn note_added_tags(&self, file_key: &str, tags: &[NamedTag]) -> rusqlite::Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        for (name, value) in tags {
            tx.execute(
                "INSERT OR REPLACE INTO addedTags (fileKey, name, value) VALUES (?1, ?2, ?3)",
                params![file_key, name, value],
            )?;
        }
        tx.commit()
    }

    /// Forgets the tags added to a file, once they are out of it.
    pub fn forget_added_tags(&self, file_key: &str) -> rusqlite::Result<()> {
        self.conn.execute("DELETE FROM addedTags WHERE fileKey = ?1", [file_key])?;
        Ok(())
    }

    /// Files what was measured of a song under the size its file has now that only its tags changed, so that it is not
    /// decoded again for that.
    pub fn follow_retagged_file(&self, file_key: &str, old_size: i64, new_size: i64) -> rusqlite::Result<()> {
        for table in ["soundCheck", "soundAnalysis"] {
            self.conn.execute(
                &format!("UPDATE {table} SET sizeBytes = ?3 WHERE fileKey = ?1 AND sizeBytes = ?2"),
                params![file_key, old_size, new_size],
            )?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::SoundCheckMeasurement;
    use crate::sound_analysis::VERSION;

    fn database(name: &str) -> (std::path::PathBuf, Db) {
        let folder = std::env::temp_dir().join(format!("flaccy-sound-records-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&folder);
        std::fs::create_dir_all(&folder).unwrap();
        let db = Db::open(&folder.join("library.sqlite")).unwrap();
        (folder, db)
    }

    fn record(version: i64) -> SoundRecord {
        let sound = SongSound { tempo: Some(128.0), key: Some("F#m".into()), energy: Some(8) };
        SoundRecord { size_bytes: 100, modified_ms: 7, version, sound }
    }

    #[test]
    fn what_a_song_sounds_like_is_kept_until_its_file_or_the_analysis_changes() {
        let (folder, db) = database("kept");
        db.record_sound("A/1.flac", &record(VERSION)).unwrap();
        let kept = db.sound_records().unwrap()["A/1.flac"].clone();
        assert_eq!(kept, record(VERSION));
        assert!(kept.matches(100, 7));
        assert!(!kept.matches(101, 7) && !kept.matches(100, 8));
        assert!(!record(VERSION - 1).matches(100, 7));

        let unknown = SoundRecord { sound: SongSound::default(), ..record(VERSION) };
        db.record_sound("A/1.flac", &unknown).unwrap();
        assert_eq!(db.sound_records().unwrap()["A/1.flac"], unknown);
        std::fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn measurements_follow_a_file_whose_tags_grew() {
        let (folder, db) = database("follow");
        db.record_sound("A/1.flac", &record(VERSION)).unwrap();
        let loudness = SoundCheckMeasurement { size_bytes: 100, modified_ms: 7, lufs: Some(-9.0), peak: 1.0 };
        db.record_sound_check("A/1.flac", &loudness).unwrap();
        db.follow_retagged_file("A/1.flac", 100, 140).unwrap();
        assert!(db.sound_records().unwrap()["A/1.flac"].matches(140, 7));
        assert!(db.sound_check_measurements().unwrap()["A/1.flac"].matches(140, 7));

        db.follow_retagged_file("A/1.flac", 100, 160).unwrap();
        assert!(db.sound_records().unwrap()["A/1.flac"].matches(140, 7));
        std::fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn added_tags_are_noted_and_forgotten_file_by_file() {
        let (folder, db) = database("added");
        let bpm = ("BPM".to_owned(), "128".to_owned());
        db.note_added_tags("A/1.flac", std::slice::from_ref(&bpm)).unwrap();
        db.note_added_tags("A/2.flac", std::slice::from_ref(&bpm)).unwrap();
        db.note_added_tags("A/1.flac", &[("BPM".into(), "129".into())]).unwrap();
        assert_eq!(db.tags_added_to("A/1.flac").unwrap(), [("BPM".to_owned(), "129".to_owned())]);
        db.forget_added_tags("A/1.flac").unwrap();
        assert_eq!(db.added_tags().unwrap(), HashMap::from([("A/2.flac".to_owned(), vec![bpm])]));
        std::fs::remove_dir_all(folder).unwrap();
    }
}
