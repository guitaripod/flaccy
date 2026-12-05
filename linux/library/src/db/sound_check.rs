//! Every file's measured loudness for Sound Check, with the size and
//! modification time it was measured at so a rewritten file is measured
//! again. Keyed by the path relative to the music folder, the way the Apple
//! clients key it. Mirrors `DatabaseManager+SoundCheck.swift`.

use super::Db;
use flaccy_shared::equalizer::sound_check;
use rusqlite::{params, Connection};
use std::collections::HashMap;

const SCHEMA_SQL: &str = "
    CREATE TABLE IF NOT EXISTS soundCheck (
        fileKey TEXT PRIMARY KEY NOT NULL,
        sizeBytes INTEGER NOT NULL,
        modifiedMs INTEGER NOT NULL,
        lufs REAL,
        peak REAL NOT NULL
    ) WITHOUT ROWID;
";

pub(super) fn migrate(conn: &Connection) -> rusqlite::Result<()> {
    conn.execute_batch(SCHEMA_SQL)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SoundCheckMeasurement {
    pub size_bytes: i64,
    pub modified_ms: i64,
    pub lufs: Option<f64>,
    pub peak: f64,
}

/// The modification time a measurement taken by a Flaccy Server carries, which no file on this computer has.
pub const SERVER_STAMP: i64 = -1;

impl SoundCheckMeasurement {
    /// A song's loudness as its server measured it, filed against the song's size there.
    pub fn from_server(size_bytes: i64, lufs: f64, peak: f64) -> Self {
        Self { size_bytes, modified_ms: SERVER_STAMP, lufs: Some(lufs), peak }
    }

    /// Whether a server measured this, rather than this computer.
    pub fn is_from_server(&self) -> bool {
        self.modified_ms == SERVER_STAMP
    }

    /// The Sound Check level this measurement gives its song.
    pub fn tenths(&self) -> i32 {
        sound_check::tenths(self.lufs, self.peak)
    }

    /// True while the file on disk is still the one measured.
    pub fn matches(&self, size_bytes: i64, modified_ms: i64) -> bool {
        self.size_bytes == size_bytes && self.modified_ms == modified_ms
    }
}

impl Db {
    /// Every file's measured loudness, by file key.
    pub fn sound_check_measurements(&self) -> rusqlite::Result<HashMap<String, SoundCheckMeasurement>> {
        let mut statement = self
            .conn
            .prepare("SELECT fileKey, sizeBytes, modifiedMs, lufs, peak FROM soundCheck")?;
        let rows = statement.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                SoundCheckMeasurement {
                    size_bytes: row.get(1)?,
                    modified_ms: row.get(2)?,
                    lufs: row.get(3)?,
                    peak: row.get(4)?,
                },
            ))
        })?;
        rows.collect()
    }

    /// Keeps a file's measured loudness, replacing an older measurement of it.
    pub fn record_sound_check(&self, file_key: &str, measurement: &SoundCheckMeasurement) -> rusqlite::Result<()> {
        self.conn.execute(
            "INSERT INTO soundCheck (fileKey, sizeBytes, modifiedMs, lufs, peak) VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(fileKey) DO UPDATE SET sizeBytes = excluded.sizeBytes, modifiedMs = excluded.modifiedMs,
                 lufs = excluded.lufs, peak = excluded.peak",
            params![file_key, measurement.size_bytes, measurement.modified_ms, measurement.lufs, measurement.peak],
        )?;
        Ok(())
    }

    /// Files the loudness servers measured, in one transaction, where this computer has no measurement of its own;
    /// a measurement this computer took is never replaced. Answers how many were new or changed.
    pub fn adopt_server_sound_checks(&self, measured: &HashMap<String, SoundCheckMeasurement>) -> rusqlite::Result<usize> {
        if measured.is_empty() {
            return Ok(0);
        }
        let known = self.sound_check_measurements()?;
        let tx = self.conn.unchecked_transaction()?;
        let mut adopted = 0;
        {
            let mut statement = tx.prepare(
                "INSERT INTO soundCheck (fileKey, sizeBytes, modifiedMs, lufs, peak) VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT(fileKey) DO UPDATE SET sizeBytes = excluded.sizeBytes, modifiedMs = excluded.modifiedMs,
                     lufs = excluded.lufs, peak = excluded.peak",
            )?;
            for (key, measurement) in measured {
                if known.get(key).is_some_and(|existing| !existing.is_from_server() || existing == measurement) {
                    continue;
                }
                statement.execute(params![key, measurement.size_bytes, measurement.modified_ms, measurement.lufs, measurement.peak])?;
                adopted += 1;
            }
        }
        tx.commit()?;
        Ok(adopted)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn temp_path() -> PathBuf {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        std::env::temp_dir().join(format!("flaccy-sound-check-test-{}-{unique}.sqlite", std::process::id()))
    }

    fn remove_all(path: &std::path::Path) {
        let _ = std::fs::remove_file(path);
        for suffix in ["-wal", "-shm"] {
            let _ = std::fs::remove_file(PathBuf::from(format!("{}{}", path.display(), suffix)));
        }
    }

    #[test]
    fn a_measurement_is_kept_and_a_re_measurement_replaces_it() {
        let path = temp_path();
        remove_all(&path);
        {
            let db = Db::open(&path).expect("temp db opens");
            let first = SoundCheckMeasurement { size_bytes: 100, modified_ms: 1, lufs: Some(-9.5), peak: 0.99 };
            db.record_sound_check("A/B/01 Song.flac", &first).unwrap();
            assert_eq!(db.sound_check_measurements().unwrap().get("A/B/01 Song.flac"), Some(&first));
            assert_eq!(first.tenths(), -65);

            let rewritten = SoundCheckMeasurement { size_bytes: 120, modified_ms: 2, lufs: None, peak: 0.0 };
            db.record_sound_check("A/B/01 Song.flac", &rewritten).unwrap();
            let stored = db.sound_check_measurements().unwrap()["A/B/01 Song.flac"];
            assert_eq!(stored, rewritten);
            assert_eq!(stored.tenths(), 0);
            assert!(stored.matches(120, 2));
            assert!(!stored.matches(120, 3));
        }
        remove_all(&path);
    }

    #[test]
    fn server_loudness_fills_gaps_and_never_replaces_this_computers_own_measurement() {
        let path = temp_path();
        let db = Db::open(&path).unwrap();
        let own = SoundCheckMeasurement { size_bytes: 10, modified_ms: 5, lufs: Some(-12.0), peak: 0.9 };
        db.record_sound_check("remote://srv/s1", &own).unwrap();
        let from_server = SoundCheckMeasurement::from_server(10, -13.06, 0.525);
        assert!(from_server.is_from_server());
        assert!(!own.is_from_server());

        let both: HashMap<String, SoundCheckMeasurement> =
            [("remote://srv/s1".to_string(), from_server), ("remote://srv/s2".to_string(), from_server)].into();
        assert_eq!(db.adopt_server_sound_checks(&both).unwrap(), 1);
        let stored = db.sound_check_measurements().unwrap();
        assert_eq!(stored["remote://srv/s1"], own);
        assert_eq!(stored["remote://srv/s2"], from_server);

        assert_eq!(db.adopt_server_sound_checks(&both).unwrap(), 0);
        let remeasured = SoundCheckMeasurement::from_server(11, -9.0, 1.0);
        let changed: HashMap<String, SoundCheckMeasurement> = [("remote://srv/s2".to_string(), remeasured)].into();
        assert_eq!(db.adopt_server_sound_checks(&changed).unwrap(), 1);
        assert_eq!(db.sound_check_measurements().unwrap()["remote://srv/s2"], remeasured);
        drop(db);
        remove_all(&path);
    }
}
