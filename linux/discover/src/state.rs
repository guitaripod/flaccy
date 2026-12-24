//! What the builder has read, kept between runs so each one asks only for what
//! changed: one SQLite file beside the job, never published.

use std::io::{Read, Write};
use std::path::Path;

use flate2::{read::GzDecoder, write::GzEncoder, Compression};
use rusqlite::{params, Connection, OptionalExtension};

use crate::mb::MbAlbum;

pub struct State {
    pub db: Connection,
}

/// An album as Wikidata knows it: its item, its MusicBrainz release group, how
/// many Wikipedias have an article on it, and the English one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Known {
    pub item: u64,
    pub group: String,
    pub links: u32,
    pub title: String,
}

pub type Result<T> = std::result::Result<T, String>;

fn told<T>(result: rusqlite::Result<T>) -> Result<T> {
    result.map_err(|error| format!("the builder's database: {error}"))
}

impl State {
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(folder) = path.parent() {
            std::fs::create_dir_all(folder).map_err(|e| e.to_string())?;
        }
        let db = told(Connection::open(path))?;
        told(db.execute_batch(
            "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;
             CREATE TABLE IF NOT EXISTS known (item INTEGER PRIMARY KEY, grp TEXT NOT NULL, links INTEGER NOT NULL, title TEXT NOT NULL);
             CREATE INDEX IF NOT EXISTS known_title ON known (title);
             CREATE TABLE IF NOT EXISTS mb (item INTEGER PRIMARY KEY, album TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS article (title TEXT PRIMARY KEY, item INTEGER NOT NULL, revision INTEGER NOT NULL, checked INTEGER NOT NULL, text BLOB NOT NULL);
             CREATE INDEX IF NOT EXISTS article_item ON article (item);
             CREATE TABLE IF NOT EXISTS seen (day INTEGER NOT NULL, page TEXT NOT NULL, readers INTEGER NOT NULL, PRIMARY KEY (day, page)) WITHOUT ROWID;
             CREATE TABLE IF NOT EXISTS seen_day (day INTEGER PRIMARY KEY);
             CREATE TABLE IF NOT EXISTS filled_in (page TEXT PRIMARY KEY);
             CREATE TABLE IF NOT EXISTS artist (page TEXT PRIMARY KEY, mbid TEXT NOT NULL, checked INTEGER NOT NULL);
             CREATE TABLE IF NOT EXISTS chart (country TEXT NOT NULL, list TEXT NOT NULL, day INTEGER NOT NULL, albums TEXT NOT NULL, PRIMARY KEY (country, list, day));
             CREATE TABLE IF NOT EXISTS called (mbid TEXT PRIMARY KEY, page TEXT NOT NULL, checked INTEGER NOT NULL);
             CREATE TABLE IF NOT EXISTS near (mbid TEXT PRIMARY KEY, checked INTEGER NOT NULL, artists TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS apple (id TEXT PRIMARY KEY, album INTEGER NOT NULL, art TEXT NOT NULL, checked INTEGER NOT NULL);
             CREATE TABLE IF NOT EXISTS colour (art TEXT PRIMARY KEY, hex TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS prize (prize TEXT NOT NULL, title TEXT NOT NULL, PRIMARY KEY (prize, title));
             CREATE TABLE IF NOT EXISTS note (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
        ))?;
        Ok(Self { db })
    }

    pub fn replace_known(&mut self, albums: &[Known]) -> Result<()> {
        let change = told(self.db.transaction())?;
        told(change.execute("DELETE FROM known", []))?;
        {
            let mut insert = told(change.prepare("INSERT OR REPLACE INTO known VALUES (?1, ?2, ?3, ?4)"))?;
            for album in albums {
                told(insert.execute(params![album.item, album.group, album.links, album.title]))?;
            }
        }
        told(change.commit())
    }

    pub fn known(&self) -> Result<Vec<Known>> {
        let mut read = told(self.db.prepare("SELECT item, grp, links, title FROM known ORDER BY item"))?;
        let rows = told(read.query_map([], |row| Ok(Known { item: row.get(0)?, group: row.get(1)?, links: row.get(2)?, title: row.get(3)? })))?;
        told(rows.collect())
    }

    pub fn replace_mb(&mut self, albums: &[(u64, MbAlbum)]) -> Result<()> {
        let change = told(self.db.transaction())?;
        told(change.execute("DELETE FROM mb", []))?;
        {
            let mut insert = told(change.prepare("INSERT OR REPLACE INTO mb VALUES (?1, ?2)"))?;
            for (item, album) in albums {
                told(insert.execute(params![item, serde_json::to_string(album).map_err(|e| e.to_string())?]))?;
            }
        }
        told(change.commit())
    }

    pub fn mb(&self) -> Result<Vec<(u64, MbAlbum)>> {
        let mut read = told(self.db.prepare("SELECT item, album FROM mb ORDER BY item"))?;
        let rows = told(read.query_map([], |row| Ok((row.get::<_, u64>(0)?, row.get::<_, String>(1)?))))?;
        told(rows.collect::<rusqlite::Result<Vec<_>>>())?
            .into_iter()
            .map(|(item, text)| serde_json::from_str(&text).map(|album| (item, album)).map_err(|e| e.to_string()))
            .collect()
    }

    /// The text of the article under `title`, if it was read.
    pub fn article(&self, title: &str) -> Result<Option<String>> {
        let packed: Option<Vec<u8>> = told(self.db.query_row("SELECT text FROM article WHERE title = ?1", [title], |row| row.get(0)).optional())?;
        Ok(packed.map(|text| unpacked(&text)))
    }

    /// Every stored article's title, item and revision.
    pub fn articles(&self) -> Result<Vec<(String, u64, u64)>> {
        let mut read = told(self.db.prepare("SELECT title, item, revision FROM article ORDER BY title"))?;
        let rows = told(read.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?))))?;
        told(rows.collect())
    }

    pub fn note(&self, key: &str) -> Result<Option<String>> {
        told(self.db.query_row("SELECT value FROM note WHERE key = ?1", [key], |row| row.get(0)).optional())
    }

    pub fn set_note(&self, key: &str, value: &str) -> Result<()> {
        told(self.db.execute("INSERT OR REPLACE INTO note VALUES (?1, ?2)", params![key, value])).map(|_| ())
    }
}

pub fn packed(text: &str) -> Vec<u8> {
    let mut encoder = GzEncoder::new(Vec::new(), Compression::default());
    encoder.write_all(text.as_bytes()).expect("writing to memory");
    encoder.finish().expect("writing to memory")
}

pub fn unpacked(bytes: &[u8]) -> String {
    let mut text = String::new();
    let _ = GzDecoder::new(bytes).read_to_string(&mut text);
    text
}
