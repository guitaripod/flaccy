use crate::library::TrackRow;
use crate::os::FileIdentity;
use crate::server_sync;
use chrono::{DateTime, NaiveDateTime, Utc};
use flaccy_shared::album_credit;
use flaccy_shared::enrichment_job::{self as job, EnrichmentRecord, Fields, Scope, Status};
use flaccy_shared::equalizer::song_gain;
use flaccy_shared::song_times::SongTimes;
use flaccy_shared::library_debut::DebutSummary;
use flaccy_shared::song_details::SongDetails;
use flaccy_shared::track_revision::{FileSignature, StoredVersion};
use rusqlite::functions::FunctionFlags;
use rusqlite::{named_params, params, Connection, OptionalExtension, TransactionBehavior};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

/// Gives a credited release its own `albumInfo` row, seeded with the cover a
/// member track already hoisted.
///
/// Covers are hoisted per track as the scan commits, long before anything knows
/// the release is a compilation, so they land under the performing artist. The
/// album surface asks by *credit*, and a soundtrack credited to Various Artists
/// would otherwise show a blank tile above thirty-one tracks whose art is
/// already on disk. Year and genre need no equivalent: `library::load` already
/// falls back to a member's metadata row, and enrichment deliberately keeps
/// asking Last.fm under the performing artist, which is the name it can answer.
/// Of the covers the performers hold it takes the one most of them share, then
/// the one over the most songs: the art in the files is the same for everyone,
/// while a cover looked up for one performer of a soundtrack is often another
/// record's. Covers are told apart by their length, which SQLite reads without
/// the BLOB, so an adoption pass reads only the covers it adopts: a
/// 1,139-track soundtrack with a 500 KB cover in every file once spent 570 MB
/// here. Releases whose credited row already has a cover are left out.
const ADOPT_COVERS_FOR_CREDITED_RELEASES_SQL: &str = "
    INSERT INTO albumInfo (title, artist, coverArtData)
    SELECT pick.albumTitle, pick.albumArtist, chosen.coverArtData
    FROM (
        SELECT shared.*, ROW_NUMBER() OVER (
            PARTITION BY shared.albumTitle, shared.albumArtist
            ORDER BY shared.performers DESC, shared.songs DESC, shared.infoId
        ) AS place
        FROM (
            SELECT pair.albumTitle, pair.albumArtist, MIN(ai.id) AS infoId,
                   COUNT(*) AS performers, SUM(pair.songs) AS songs
            FROM (
                SELECT albumTitle, albumArtist, artist, COUNT(*) AS songs
                FROM tracks
                WHERE albumArtist IS NOT NULL
                  AND albumArtist <> ''
                  AND albumArtist <> artist
                GROUP BY albumTitle, albumArtist, artist
            ) AS pair
            JOIN albumInfo ai ON ai.title = pair.albumTitle AND ai.artist = pair.artist
            WHERE ai.coverArtData IS NOT NULL
              AND NOT EXISTS (
                  SELECT 1 FROM albumInfo credited
                  WHERE credited.title = pair.albumTitle
                    AND credited.artist = pair.albumArtist
                    AND credited.coverArtData IS NOT NULL
              )
            GROUP BY pair.albumTitle, pair.albumArtist, LENGTH(ai.coverArtData)
        ) AS shared
    ) AS pick
    JOIN albumInfo chosen ON chosen.id = pick.infoId
    WHERE pick.place = 1
    ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
    WHERE albumInfo.coverArtData IS NULL";

/// Takes back every cover a credited release adopted from a performer, for the
/// next pass to choose again. Adoption took an arbitrary one until 2026-12-22,
/// so Final Fantasy VII Remake wore whatever a lookup had found for one of its
/// composers.
const FORGET_ADOPTED_COVERS_SQL: &str = "
    UPDATE albumInfo SET coverArtData = NULL
    WHERE id IN (
        SELECT credited.id
        FROM (
            SELECT DISTINCT albumTitle, albumArtist, artist
            FROM tracks
            WHERE albumArtist IS NOT NULL
              AND albumArtist <> ''
              AND albumArtist <> artist
        ) AS pair
        JOIN albumInfo credited ON credited.title = pair.albumTitle AND credited.artist = pair.albumArtist
        JOIN albumInfo own ON own.title = pair.albumTitle AND own.artist = pair.artist
        WHERE LENGTH(own.coverArtData) = LENGTH(credited.coverArtData)
          AND own.coverArtData = credited.coverArtData
    )";

mod album_gains;
#[cfg(feature = "music-videos")]
mod beside;
pub(crate) use album_gains::{clear_album_gain, read_album_gains, write_album_gain};
pub use album_gains::album_gain_key;
pub mod discover;
mod hidden_songs;
pub(crate) use hidden_songs::{carry_hidden_song, clear_hidden_song, read_hidden_songs, write_hidden_song};
pub use hidden_songs::{hidden_song_key, HiddenSongs};
mod library_edit_sync;
pub(crate) use library_edit_sync::{
    apply_synced_album_details, apply_synced_smart_playlist, apply_synced_song_edit, library_edit_import, SourceSongKeyIndex,
};
mod listens;
mod music_place;
mod overview;
mod playlist_folders;
mod playlist_playhead;
mod remote;
mod smart_playlists;
mod song_details;
mod sound_analysis;
mod sound_check;
mod track_edits;
mod whole_names;

pub(crate) use playlist_playhead::apply_remote as apply_remote_playhead;
mod video_cache;

pub use listens::{ListenTally, PulledListen};
pub use playlist_folders::PlaylistFolderRow;
pub use smart_playlists::SmartPlaylist;
pub use sound_analysis::{NamedTag, SongSound, SoundRecord};
pub use sound_check::SoundCheckMeasurement;
pub use track_edits::{TrackInfoRestore, TrackInfoSnapshot};
pub use overview::LibraryOverviewTotals;
pub use remote::{ApplyReport, MissingCover, RemoteSongMeta};
pub use video_cache::{VideoCacheRow, STATE_FAILED, STATE_PART, STATE_READY};

/// The read-only twin of `ADOPT_COVERS_FOR_CREDITED_RELEASES_SQL`: yields a row
/// exactly when that statement would insert a credited release's `albumInfo`
/// row or fill its empty cover, and touches no cover BLOB to say so.
const HAS_COVERS_TO_ADOPT_SQL: &str = "
    SELECT 1
    FROM tracks t
    JOIN albumInfo ai ON ai.title = t.albumTitle AND ai.artist = t.artist
    LEFT JOIN albumInfo credited
           ON credited.title = t.albumTitle AND credited.artist = t.albumArtist
    WHERE t.albumArtist IS NOT NULL
      AND t.albumArtist <> ''
      AND t.albumArtist <> t.artist
      AND ai.coverArtData IS NOT NULL
      AND (credited.id IS NULL OR credited.coverArtData IS NULL)
    LIMIT 1";

pub struct Db {
    conn: Connection,
}

static MIGRATED_DATABASES: std::sync::Mutex<Vec<DatabaseIdentity>> =
    std::sync::Mutex::new(Vec::new());

/// A database file as this process has seen it: its path plus which file sits
/// there now, so one deleted and recreated at the same path (a recovery rename,
/// a reset, a test) is migrated again instead of being taken for the one already
/// prepared.
#[derive(Clone, PartialEq, Eq)]
struct DatabaseIdentity {
    path: PathBuf,
    file: FileIdentity,
}

impl DatabaseIdentity {
    fn of(path: &Path) -> Option<Self> {
        Some(Self { path: path.to_path_buf(), file: FileIdentity::of(path)? })
    }

    fn is_migrated(&self) -> bool {
        MIGRATED_DATABASES
            .lock()
            .map(|known| known.contains(self))
            .unwrap_or(false)
    }

    /// Records the migration, replacing any earlier file at the same path.
    fn mark_migrated(self) {
        if let Ok(mut known) = MIGRATED_DATABASES.lock() {
            known.retain(|entry| entry.path != self.path);
            known.push(self);
        }
    }
}

pub struct NewTrack {
    pub rel_path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    /// The `ALBUMARTIST` tag when the file carries one. Rows without it are
    /// filled in by `Db::resolve_album_credits` once the whole release is
    /// visible, which is the only point at which a compilation can be
    /// recognised at all.
    pub album_artist: Option<String>,
    pub track_number: i32,
    pub duration: f64,
    pub codec: Option<String>,
    pub bit_depth: Option<i32>,
    pub sample_rate: Option<i32>,
    pub channels: Option<i32>,
    pub artwork: Option<Vec<u8>>,
    /// The file's size and modification time as the scan saw them, stored with
    /// the row so a later scan can tell an untouched file from a changed one.
    pub signature: Option<FileSignature>,
    /// What identifies the audio itself, stored as the baseline a re-export is
    /// told apart from by `track_revision::classify`.
    pub fingerprint: Option<String>,
    /// The year and the genres its tags state.
    pub tagged: SongDetails,
}

/// A song of the music folder with the names its cover is stored under.
pub(crate) struct FolderSong {
    pub path: String,
    pub album: String,
    pub artist: String,
}

/// The file `previousVersions` keeps for a track whose audio was replaced.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PreviousVersion {
    pub rel_path: String,
    pub stored_path: String,
    pub moved_at_ms: i64,
}

pub struct PendingScrobble {
    pub id: i64,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub timestamp_unix: i64,
    pub duration: i64,
}

pub struct PendingLoveOp {
    pub rel_path: String,
    pub title: String,
    pub artist: String,
    pub op: String,
}

pub struct PlaylistRow {
    pub id: i64,
    pub name: String,
    pub created_at: i64,
    pub folder_id: Option<i64>,
}

pub struct PlaylistTrackRow {
    pub row_id: i64,
    pub rel_path: String,
}

/// An entry taken out of a playlist: the song and the index it held, all that
/// Undo needs to put it back.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RemovedPlaylistEntry {
    pub rel_path: String,
    pub index: i64,
}

#[derive(Clone, Debug)]
pub struct ScrobbleRow {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub timestamp_unix: i64,
    pub duration: i64,
}

/// How a song stood in the library before its file was read again.
struct Filed {
    /// Its album title and performer.
    album: (String, String),
    credit: String,
    /// The year and genres it stated, `None` when it was never asked.
    stated: Option<SongDetails>,
}

/// What an album has. A year or a genre is known when it is there and when the
/// person cleared it: nobody is asked about either.
pub struct AlbumInfoStatus {
    pub year: Option<String>,
    pub genre: Option<String>,
    pub year_known: bool,
    pub genre_known: bool,
    pub has_cover: bool,
}

#[derive(Clone, Debug)]
pub struct WantlistItemRow {
    pub norm_key: String,
    pub kind: String,
    pub title: String,
    pub artist: String,
    pub image_url: Option<String>,
    pub source: String,
    pub score: f64,
    pub reason: String,
    pub play_count: i64,
}

#[derive(Clone, Debug)]
pub struct NewReleaseRow {
    pub artist: String,
    pub album: String,
    pub release_unix: i64,
    pub image_url: Option<String>,
    pub store_url: Option<String>,
}

pub struct LyricsRow {
    pub synced: Option<String>,
    pub plain: Option<String>,
    pub lyricsfile: Option<String>,
    pub instrumental: bool,
    /// The listener's own timing correction in milliseconds; positive shows
    /// every line later. Survives a refetch of the lyrics.
    pub offset_ms: i64,
    /// Which generation of the lyrics pipeline stored the row, so rows saved
    /// before line ends and word timing existed can be asked for again.
    pub revision: i64,
    /// Age of the cache entry in days, so a remembered miss can expire and be
    /// looked up again once lrclib's corpus has grown.
    pub age_days: f64,
}

/// The SQL for "this lyrics row holds something to show". `row` is the name the
/// row goes by in the statement.
fn holds_lyrics(row: &str) -> String {
    let filled = |column: &str| format!("TRIM(COALESCE({row}.{column}, ''), ' ' || char(9, 10, 13)) <> ''");
    format!(
        "{row}.instrumental = 1 OR {} OR {} OR {}",
        filled("syncedLyrics"),
        filled("plainLyrics"),
        filled("lyricsfile"),
    )
}

/// What a lyrics source answered, in the shape the cache stores it.
pub struct LyricsContent {
    pub synced: Option<String>,
    pub plain: Option<String>,
    pub lyricsfile: Option<String>,
    pub instrumental: bool,
    pub revision: i64,
}

pub struct MusicVideoRow {
    /// `None` records a search that found nothing, so the same fruitless
    /// search isn't repeated on every play.
    pub video_id: Option<String>,
    pub video_title: String,
    pub channel: String,
    pub duration: f64,
    pub offset: f64,
    pub aligned: bool,
    pub chosen_by_user: bool,
    pub reason: String,
    pub age_days: f64,
    pub map: crate::music_video::TimeMap,
    pub trim: f64,
    pub align_version: i64,
    /// Which version of the matcher made this decision, so a better matcher
    /// can look at an older one's again.
    pub match_version: i64,
}

/// Moves the songs one performer has on one release to another album. The
/// release credit keeps a compilation that happens to share the title out of it.
pub struct AlbumRetitle {
    pub from_title: String,
    pub from_artist: String,
    pub from_credit: String,
    pub to_title: String,
    pub to_artist: String,
}

pub struct KeeperUpdate {
    pub rel_path: String,
    pub loved: bool,
    pub play_count: i64,
}

pub struct AlbumInfoMerge {
    pub canonical_title: String,
    pub canonical_artist: String,
    /// `(variant_title, variant_artist)` pairs folded into the canonical album.
    pub variants: Vec<(String, String)>,
}

#[derive(Clone, Debug)]
pub struct DownloadRow {
    pub id: i64,
    pub url: String,
    pub kind: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub playlist_title: Option<String>,
    pub playlist_index: Option<i64>,
    pub status: String,
    pub error: Option<String>,
}

pub fn default_db_path() -> PathBuf {
    dirs::data_dir()
        .unwrap_or_default()
        .join("flaccy")
        .join("library.sqlite")
}

pub fn now_string() -> String {
    Utc::now().format("%Y-%m-%d %H:%M:%S%.3f").to_string()
}

pub fn string_from_unix(ts: i64) -> String {
    DateTime::<Utc>::from_timestamp(ts, 0)
        .unwrap_or_default()
        .format("%Y-%m-%d %H:%M:%S%.3f")
        .to_string()
}

pub fn string_from_unix_ms(ms: i64) -> String {
    DateTime::<Utc>::from_timestamp_millis(ms)
        .unwrap_or_default()
        .format("%Y-%m-%d %H:%M:%S%.3f")
        .to_string()
}

pub fn unix_ms_from_string(text: &str) -> i64 {
    NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S%.3f")
        .or_else(|_| NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S"))
        .map(|naive| naive.and_utc().timestamp_millis())
        .unwrap_or(0)
}

pub fn now_ms() -> i64 {
    Utc::now().timestamp_millis()
}

pub fn unix_from_string(text: &str) -> i64 {
    NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S%.3f")
        .or_else(|_| NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S"))
        .map(|naive| naive.and_utc().timestamp())
        .unwrap_or(0)
}

/// The columns `track_row` reads, in its order.
const TRACK_COLUMNS: &str = "id, fileURL, title, artist, albumTitle, trackNumber, duration,
    codec, bitDepth, sampleRate, channels, loved, playCount,
    dateAdded, lastPlayed, albumArtist, revision, revisedAt, fileModifiedMs,
    remoteDisc, taggedYear, taggedGenre";

/// A library track from a row of `TRACK_COLUMNS`.
fn track_row(row: &rusqlite::Row) -> rusqlite::Result<TrackRow> {
    Ok(TrackRow {
        id: row.get(0)?,
        rel_path: row.get(1)?,
        title: row.get(2)?,
        artist: row.get(3)?,
        album: row.get(4)?,
        track_number: row.get(5)?,
        duration: row.get(6)?,
        codec: row.get(7)?,
        bit_depth: row.get(8)?,
        sample_rate: row.get(9)?,
        channels: row.get(10)?,
        loved: row.get(11)?,
        play_count: row.get(12)?,
        date_added: unix_from_string(&row.get::<_, String>(13)?),
        last_played: row
            .get::<_, Option<String>>(14)?
            .map(|text| unix_from_string(&text)),
        album_artist: row.get::<_, Option<String>>(15)?.filter(|s| !s.is_empty()),
        revision: row.get(16)?,
        revised_at: row
            .get::<_, Option<String>>(17)?
            .map(|text| unix_ms_from_string(&text)),
        file_modified_ms: row.get(18)?,
        disc_number: row.get(19)?,
        tagged: song_details::stated(row, 20)?,
    })
}

impl Db {
    pub fn open(path: &Path) -> Result<Self, rusqlite::Error> {
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let mut conn = Connection::open(path)?;
        Self::tune_connection(&mut conn);
        Self::register_normalizer(&conn)?;
        let db = Self { conn };
        let identity = DatabaseIdentity::of(path);
        if !identity.as_ref().is_some_and(DatabaseIdentity::is_migrated) {
            db.migrate()?;
            db.run_staged_backfills()?;
            if let Some(identity) = identity {
                identity.mark_migrated();
            }
        }
        Ok(db)
    }

    /// Per-connection settings every open path shares: WAL with the relaxed
    /// `synchronous` level that is still crash-safe under it, a cache and
    /// memory map sized for a library of cover BLOBs, and temp storage in RAM.
    /// A transaction takes its turn to write as it begins: SQLite refuses one
    /// that has read first, without any waiting, once another connection has
    /// written in between, and a song's new tags were lost to that.
    fn tune_connection(conn: &mut Connection) {
        conn.set_transaction_behavior(TransactionBehavior::Immediate);
        let _ = conn.busy_timeout(std::time::Duration::from_secs(5));
        let _ = conn.pragma_update(None, "journal_mode", "WAL");
        let _ = conn.pragma_update(None, "synchronous", "NORMAL");
        let _ = conn.pragma_update(None, "foreign_keys", "ON");
        let _ = conn.pragma_update(None, "cache_size", -32768);
        let _ = conn.pragma_update(None, "temp_store", "MEMORY");
        let _ = conn.pragma_update(None, "mmap_size", 256 * 1024 * 1024_i64);
    }

    /// Teaches this connection the key normalizer every enrichment statement
    /// calls, before a migration or a seed can run against it.
    ///
    /// SQLite's own `lower()` folds ASCII only and its `trim()` strips spaces
    /// only, so an album titled "Ágætis byrjun" would be keyed one way by the
    /// queue and another by the code that reads and writes the row — and the
    /// orphan sweep, which runs at the end of every scan, would delete the state
    /// and re-enrich the library from zero, forever. Deterministic so SQLite may
    /// still use the `enrichmentState(scope, key)` index seek.
    fn register_normalizer(conn: &Connection) -> Result<(), rusqlite::Error> {
        conn.create_scalar_function(
            job::NORM_FN,
            1,
            FunctionFlags::SQLITE_UTF8
                | FunctionFlags::SQLITE_DETERMINISTIC
                | FunctionFlags::SQLITE_INNOCUOUS,
            |ctx| Ok(job::normalize(ctx.get_raw(0).as_str()?)),
        )
    }

    /// Opens the library database, renaming the file aside and starting a fresh
    /// one only when SQLite says the file itself is damaged (mirrors
    /// `DatabaseManager.openOrRecover(at:)`). Any other failure, such as a
    /// permission, a full disk or a failed migration, is returned with the file
    /// untouched, since recreating there would empty the library for a reason
    /// that goes away on its own.
    pub fn open_with_recovery(path: &Path) -> Result<Self, rusqlite::Error> {
        match Self::open(path) {
            Ok(db) => Ok(db),
            Err(err) if !is_damaged(&err) => {
                crate::logger::error("database", &format!("open failed, file left as it was: {err}"));
                Err(err)
            }
            Err(err) => {
                crate::logger::error("database", &format!("database is damaged, moving it aside: {err}"));
                let stamp = Utc::now().timestamp();
                let corrupt = path.with_file_name(format!("library.sqlite.corrupt-{stamp}"));
                let _ = std::fs::rename(path, &corrupt);
                for suffix in ["-wal", "-shm"] {
                    let side = PathBuf::from(format!("{}{}", path.display(), suffix));
                    let _ = std::fs::remove_file(side);
                }
                Self::open(path)
            }
        }
    }

    /// Staged one-time backfills, guarded by `user_version`.
    ///
    /// Stage 1 clears the `lastFetched` a scan-era cover hoist stamped onto
    /// albumInfo rows that were never actually enriched. Stage 2 seeds
    /// `enrichmentState` from what the library already resolved, at
    /// `version = 0` — below `Scope::current_version` — so legacy exhausted and
    /// partial rows are due exactly once and legacy satisfied rows are left
    /// alone. Linux has no `aiBatch` scope (it never calls Groq), so that seed
    /// is deliberately absent. Stage 3 lets credited releases choose their
    /// adopted cover again. Stage 4 keys the plays and the wantlist rows of
    /// albums titled in signs. Stage 5 has every artist photo looked up again
    /// that may be somebody else's. Stage 6 hands what was looked up for a
    /// release by two artists to the name it is shown under now. Stage 7 takes
    /// every album that was looked up as asked about its genre.
    fn run_staged_backfills(&self) -> Result<(), rusqlite::Error> {
        let version: i64 = self
            .conn
            .query_row("PRAGMA user_version", [], |row| row.get(0))
            .unwrap_or(0);

        if version < 1 {
            self.conn.execute(
                "UPDATE albumInfo SET lastFetched = NULL
                 WHERE coverArtURL IS NULL AND musicBrainzID IS NULL
                   AND year IS NULL AND genre IS NULL",
                [],
            )?;
            self.conn.pragma_update(None, "user_version", 1)?;
        }

        if version < 2 {
            self.conn.execute(job::SEED_ALBUM_STATE_SQL, [])?;
            self.conn.execute(job::SEED_ARTIST_STATE_SQL, [])?;
            self.conn.pragma_update(None, "user_version", 2)?;
        }

        if version < 3 {
            self.conn.execute(FORGET_ADOPTED_COVERS_SQL, [])?;
            self.conn.pragma_update(None, "user_version", 3)?;
        }

        if version < 4 {
            self.key_albums_titled_in_signs()?;
            self.key_wantlist_albums_titled_in_signs()?;
            self.conn.pragma_update(None, "user_version", 4)?;
        }

        if version < 5 {
            self.conn.execute(job::DOUBT_PORTRAITS_SQL, [])?;
            self.conn.pragma_update(None, "user_version", 5)?;
        }

        if version < 6 {
            self.hand_facts_to_whole_names()?;
            self.conn.pragma_update(None, "user_version", 6)?;
        }

        if version < 7 {
            self.conn.execute(job::MARK_GENRES_ASKED_SQL, [])?;
            self.conn.pragma_update(None, "user_version", 7)?;
        }
        Ok(())
    }

    fn migrate(&self) -> Result<(), rusqlite::Error> {
        self.conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS tracks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                fileURL TEXT NOT NULL UNIQUE,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                albumTitle TEXT NOT NULL,
                albumArtist TEXT,
                trackNumber INTEGER NOT NULL,
                duration DOUBLE NOT NULL,
                artworkData BLOB,
                lastFMArtworkURL TEXT,
                musicBrainzID TEXT,
                albumMusicBrainzID TEXT,
                dateAdded DATETIME NOT NULL,
                lastPlayed DATETIME,
                playCount INTEGER NOT NULL DEFAULT 0,
                aiAnalyzed BOOLEAN NOT NULL DEFAULT 0,
                analysisAttemptedAt DATETIME,
                codec TEXT,
                bitDepth INTEGER,
                sampleRate INTEGER,
                channels INTEGER,
                loved BOOLEAN NOT NULL DEFAULT 0,
                lovedPendingOp TEXT
            );
            CREATE INDEX IF NOT EXISTS tracks_on_artist ON tracks(artist);
            CREATE INDEX IF NOT EXISTS tracks_on_albumTitle_artist ON tracks(albumTitle, artist);
            CREATE INDEX IF NOT EXISTS tracks_on_loved ON tracks(loved);
            CREATE TABLE IF NOT EXISTS albumInfo (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                coverArtURL TEXT,
                coverArtData BLOB,
                musicBrainzID TEXT,
                year TEXT,
                genre TEXT,
                lastFetched DATETIME,
                UNIQUE(title, artist)
            );
            CREATE INDEX IF NOT EXISTS albumInfo_on_artist ON albumInfo(artist);
            CREATE TABLE IF NOT EXISTS scrobbles (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                trackTitle TEXT NOT NULL,
                artist TEXT NOT NULL,
                albumTitle TEXT NOT NULL,
                timestamp DATETIME NOT NULL,
                duration INTEGER NOT NULL,
                submitted BOOLEAN NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS scrobbles_on_submitted_timestamp ON scrobbles(submitted, timestamp);
            CREATE INDEX IF NOT EXISTS scrobbles_on_timestamp ON scrobbles(timestamp);
            CREATE INDEX IF NOT EXISTS scrobbles_on_trackTitle_artist ON scrobbles(trackTitle, artist);
            CREATE TABLE IF NOT EXISTS playlists (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                createdAt DATETIME NOT NULL,
                visibility TEXT NOT NULL DEFAULT 'private'
            );
            CREATE TABLE IF NOT EXISTS playlistTracks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                playlistId INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
                trackFileURL TEXT NOT NULL,
                position INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS playlistTracks_on_playlistId ON playlistTracks(playlistId);
            CREATE TABLE IF NOT EXISTS playlistPlayheads (
                playlistId INTEGER PRIMARY KEY,
                entryId TEXT,
                songKey TEXT NOT NULL,
                entryIndex INTEGER NOT NULL,
                offsetMs INTEGER NOT NULL,
                playing BOOLEAN NOT NULL,
                device TEXT NOT NULL,
                updatedAt INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS lyrics (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                trackTitle TEXT NOT NULL,
                artist TEXT NOT NULL,
                syncedLyrics TEXT,
                plainLyrics TEXT,
                instrumental BOOLEAN NOT NULL DEFAULT 0,
                UNIQUE(trackTitle, artist)
            );
            CREATE TABLE IF NOT EXISTS artists (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE,
                bio TEXT,
                imageURL TEXT,
                musicBrainzID TEXT,
                lastFetched DATETIME
            );
            CREATE TABLE IF NOT EXISTS similarArtistCache (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                artist TEXT NOT NULL,
                similarName TEXT NOT NULL,
                \"match\" DOUBLE NOT NULL DEFAULT 0,
                fetchedAt DATETIME NOT NULL,
                UNIQUE(artist, similarName)
            );
            CREATE TABLE IF NOT EXISTS wantlist (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                normKey TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                imageURL TEXT,
                state TEXT NOT NULL,
                source TEXT NOT NULL,
                score DOUBLE NOT NULL DEFAULT 0,
                reason TEXT NOT NULL DEFAULT '',
                playCount INTEGER NOT NULL DEFAULT 0,
                addedAt DATETIME NOT NULL,
                resolvedAt DATETIME,
                acknowledged BOOLEAN NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS wantlist_on_state ON wantlist(state);
            CREATE TABLE IF NOT EXISTS newReleaseCache (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                artist TEXT NOT NULL,
                albumTitle TEXT NOT NULL,
                releaseDate DATETIME NOT NULL,
                imageURL TEXT,
                storeURL TEXT,
                fetchedAt DATETIME NOT NULL,
                UNIQUE(artist, albumTitle)
            );
            CREATE TABLE IF NOT EXISTS downloads (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                url TEXT NOT NULL,
                kind TEXT NOT NULL DEFAULT 'link',
                title TEXT,
                artist TEXT,
                playlistTitle TEXT,
                playlistIndex INTEGER,
                status TEXT NOT NULL DEFAULT 'queued',
                error TEXT,
                filePath TEXT,
                createdAt DATETIME NOT NULL,
                completedAt DATETIME
            );
            CREATE INDEX IF NOT EXISTS downloads_on_status ON downloads(status);
            CREATE TABLE IF NOT EXISTS musicVideos (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                trackTitle TEXT NOT NULL,
                artist TEXT NOT NULL,
                videoId TEXT,
                videoTitle TEXT NOT NULL DEFAULT '',
                channel TEXT NOT NULL DEFAULT '',
                duration DOUBLE NOT NULL DEFAULT 0,
                offsetSeconds DOUBLE NOT NULL DEFAULT 0,
                aligned BOOLEAN NOT NULL DEFAULT 0,
                chosenByUser BOOLEAN NOT NULL DEFAULT 0,
                score DOUBLE NOT NULL DEFAULT 0,
                reason TEXT NOT NULL DEFAULT '',
                fetchedAt DATETIME NOT NULL,
                UNIQUE(trackTitle, artist)
            );
            CREATE TABLE IF NOT EXISTS musicVideoHidden (
                trackTitle TEXT NOT NULL,
                artist TEXT NOT NULL,
                PRIMARY KEY (trackTitle, artist)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS videoCache (
                videoId TEXT NOT NULL,
                ceiling INTEGER NOT NULL,
                height INTEGER NOT NULL DEFAULT 0,
                codec TEXT NOT NULL DEFAULT '',
                bytes INTEGER NOT NULL DEFAULT 0,
                expectedBytes INTEGER NOT NULL DEFAULT 0,
                state TEXT NOT NULL,
                fileName TEXT NOT NULL DEFAULT '',
                pinned BOOLEAN NOT NULL DEFAULT 0,
                plays INTEGER NOT NULL DEFAULT 0,
                createdAt INTEGER NOT NULL,
                lastPlayedAt INTEGER,
                attempts INTEGER NOT NULL DEFAULT 0,
                nextAttemptAt INTEGER,
                failureClass TEXT,
                failure TEXT,
                PRIMARY KEY (videoId, ceiling)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS enrichmentState (
                scope TEXT NOT NULL,
                key TEXT NOT NULL,
                version INTEGER NOT NULL DEFAULT 0,
                status INTEGER NOT NULL DEFAULT 0,
                fields INTEGER NOT NULL DEFAULT 0,
                attempts INTEGER NOT NULL DEFAULT 0,
                lastAttemptAt DATETIME,
                nextEligibleAt DATETIME,
                lastFailure TEXT,
                PRIMARY KEY (scope, key)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS enrichmentState_on_due
                ON enrichmentState(scope, status, nextEligibleAt);
            CREATE TABLE IF NOT EXISTS libraryDebut (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                completedAt DATETIME NOT NULL,
                summaryJSON TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS previousVersions (
                trackFileURL TEXT PRIMARY KEY,
                storedPath TEXT NOT NULL,
                movedAt DATETIME NOT NULL
            );
            CREATE TABLE IF NOT EXISTS songGains (
                songKey TEXT PRIMARY KEY,
                tenths INTEGER NOT NULL
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS albumGains (
                albumKey TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                tenths INTEGER NOT NULL
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS hiddenSongs (
                songKey TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS songTimes (
                songKey TEXT PRIMARY KEY,
                startMs INTEGER NOT NULL,
                stopMs INTEGER
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS preferredSongVersions (
                workKey TEXT PRIMARY KEY,
                relPath TEXT NOT NULL,
                chosenAt DATETIME NOT NULL
            );
            CREATE TABLE IF NOT EXISTS lyricMeanings (
                trackTitle TEXT NOT NULL,
                artist TEXT NOT NULL,
                scope TEXT NOT NULL,
                language TEXT NOT NULL,
                body TEXT NOT NULL,
                fetchedAt DATETIME NOT NULL,
                PRIMARY KEY (trackTitle, artist, scope, language)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS serverLookups (
                server TEXT PRIMARY KEY
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS musicPlace (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                folder TEXT NOT NULL,
                mountPoint TEXT NOT NULL
            );",
        )?;
        // Added after 1.8.0 so a remembered "no lyrics" answer can expire;
        // duplicate-column on an already-migrated database is the success case.
        let _ = self
            .conn
            .execute("ALTER TABLE lyrics ADD COLUMN fetchedAt DATETIME", []);
        for column in [
            "lyricsfile TEXT",
            "offsetMs INTEGER NOT NULL DEFAULT 0",
            "revision INTEGER NOT NULL DEFAULT 0",
        ] {
            let _ = self
                .conn
                .execute(&format!("ALTER TABLE lyrics ADD COLUMN {column}"), []);
        }
        let _ = self.conn.execute(
            "ALTER TABLE downloads ADD COLUMN codecChecked INTEGER NOT NULL DEFAULT 0",
            [],
        );
        // The resolved release credit, added after 1.13.1. Left NULL on an
        // already-indexed library; the first `resolve_album_credits` after
        // launch fills it without a rescan.
        let _ = self
            .conn
            .execute("ALTER TABLE tracks ADD COLUMN albumArtist TEXT", []);
        let _ = self
            .conn
            .execute("ALTER TABLE albumInfo ADD COLUMN customCoverData BLOB", []);
        let _ = self
            .conn
            .execute("ALTER TABLE playlists ADD COLUMN customCoverData BLOB", []);
        let _ = self.conn.execute(
            "ALTER TABLE playlists ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private'",
            [],
        );
        for column in [
            "fileSize INTEGER",
            "fileModifiedMs INTEGER",
            "audioFingerprint TEXT",
            "revision INTEGER NOT NULL DEFAULT 1",
            "revisedAt DATETIME",
        ] {
            let _ = self
                .conn
                .execute(&format!("ALTER TABLE tracks ADD COLUMN {column}"), []);
        }
        for column in [
            "timeMap TEXT NOT NULL DEFAULT ''",
            "trimSeconds DOUBLE NOT NULL DEFAULT 0",
            "alignVersion INTEGER NOT NULL DEFAULT 0",
            "matchVersion INTEGER NOT NULL DEFAULT 0",
        ] {
            let _ = self
                .conn
                .execute(&format!("ALTER TABLE musicVideos ADD COLUMN {column}"), []);
        }
        song_details::migrate(&self.conn);
        self.migrate_remote_columns()?;
        self.migrate_listen_key_columns()?;
        server_sync::migrate(&self.conn)?;
        track_edits::migrate(&self.conn)?;
        smart_playlists::migrate(&self.conn)?;
        playlist_folders::migrate(&self.conn)?;
        sound_check::migrate(&self.conn)?;
        sound_analysis::migrate(&self.conn)?;
        Ok(())
    }

    pub(crate) fn connection(&self) -> &Connection {
        &self.conn
    }

    /// The paths the folder scan owns: every indexed song except the ones a
    /// server supplies, which the scan neither adds nor prunes.
    pub fn fetch_relative_paths(&self) -> HashSet<String> {
        let mut result = HashSet::new();
        let Ok(mut stmt) = self
            .conn
            .prepare("SELECT fileURL FROM tracks WHERE remoteServer IS NULL")
        else {
            return result;
        };
        let rows = stmt.query_map([], |row| row.get::<_, String>(0));
        if let Ok(rows) = rows {
            for row in rows.flatten() {
                result.insert(row);
            }
        }
        result
    }

    /// Opens the transaction a run of `insert_track` calls shares, so a scan
    /// pays one commit per batch instead of one per statement. Pair with
    /// `commit_inserts`; dropping the `Db` first rolls the open batch back.
    pub fn begin_inserts(&self) -> Result<(), rusqlite::Error> {
        self.conn.execute_batch("BEGIN IMMEDIATE")
    }

    /// Commits the batch `begin_inserts` opened; a commit that fails rolls the
    /// batch back so the connection is never left inside a dangling transaction.
    pub fn commit_inserts(&self) -> Result<(), rusqlite::Error> {
        let result = self.conn.execute_batch("COMMIT");
        if result.is_err() {
            let _ = self.conn.execute_batch("ROLLBACK");
        }
        result
    }

    pub fn insert_track(&self, track: &NewTrack) -> Result<(), rusqlite::Error> {
        self.conn.prepare_cached(
            "INSERT OR REPLACE INTO tracks
             (fileURL, title, artist, albumTitle, albumArtist, trackNumber, duration,
              dateAdded, codec, bitDepth, sampleRate, channels,
              fileSize, fileModifiedMs, audioFingerprint, taggedYear, taggedGenre, revision)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, 1)",
        )?
        .execute(params![
            track.rel_path,
            track.title,
            track.artist,
            track.album,
            track.album_artist,
            track.track_number,
            track.duration,
            now_string(),
            track.codec,
            track.bit_depth,
            track.sample_rate,
            track.channels,
            track.signature.map(|signature| signature.size),
            track.signature.map(|signature| signature.modified_ms),
            track.fingerprint,
            song_details::stored(&track.tagged.year),
            song_details::stored(&track.tagged.genre),
        ])?;
        if let Some(artwork) = &track.artwork {
            self.save_album_cover_if_missing(&track.album, &track.artist, artwork)?;
        }
        Ok(())
    }

    /// Every indexed path with what the last scan stored about its file.
    pub fn fetch_stored_versions(&self) -> HashMap<String, StoredVersion> {
        let mut result = HashMap::new();
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT fileURL, fileSize, fileModifiedMs, audioFingerprint, revision, revisedAt
             FROM tracks",
        ) else {
            return result;
        };
        let rows = stmt.query_map([], |row| {
            let size = row.get::<_, Option<i64>>(1)?;
            let modified_ms = row.get::<_, Option<i64>>(2)?;
            Ok((
                row.get::<_, String>(0)?,
                StoredVersion {
                    signature: size
                        .zip(modified_ms)
                        .map(|(size, modified_ms)| FileSignature { size, modified_ms }),
                    fingerprint: row.get(3)?,
                    revision: row.get(4)?,
                    revised_at: row
                        .get::<_, Option<String>>(5)?
                        .map(|text| unix_ms_from_string(&text)),
                },
            ))
        });
        if let Ok(rows) = rows {
            result.extend(rows.flatten());
        }
        result
    }

    /// Writes one path's version fields. Everything else on the row, its id
    /// included, stays as it was.
    pub fn update_version(
        &self,
        rel_path: &str,
        version: &StoredVersion,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE tracks SET fileSize = ?1, fileModifiedMs = ?2, audioFingerprint = ?3,
                    revision = ?4, revisedAt = ?5
             WHERE fileURL = ?6",
            params![
                version.signature.map(|signature| signature.size),
                version.signature.map(|signature| signature.modified_ms),
                version.fingerprint,
                version.revision,
                version.revised_at.map(string_from_unix_ms),
                rel_path,
            ],
        )?;
        Ok(())
    }

    /// Rewrites each title `clean` changes, in one transaction, and returns how many rows changed.
    /// Only the title moves: the row keeps its id, revision and play history.
    pub fn retitle_tracks(&self, clean: impl Fn(&str, i32) -> String) -> Result<usize, rusqlite::Error> {
        let changed: Vec<(i64, String)> = {
            let mut statement = self.conn.prepare("SELECT id, title, trackNumber FROM tracks")?;
            let rows = statement.query_map([], |row| {
                Ok((row.get::<_, i64>(0)?, row.get::<_, String>(1)?, row.get::<_, i32>(2)?))
            })?;
            rows.filter_map(Result::ok)
                .filter_map(|(id, title, number)| {
                    let cleaned = clean(&title, number);
                    (cleaned != title).then_some((id, cleaned))
                })
                .collect()
        };
        if changed.is_empty() {
            return Ok(0);
        }
        let transaction = self.conn.unchecked_transaction()?;
        {
            let mut update = transaction.prepare("UPDATE tracks SET title = ?1 WHERE id = ?2")?;
            for (id, title) in &changed {
                update.execute(params![title, id])?;
            }
        }
        transaction.commit()?;
        Ok(changed.len())
    }

    /// Re-reads a known file into its existing row with an `UPDATE`, because
    /// `INSERT OR REPLACE` would hand the row a new id and take it out of every
    /// playlist and play history that points at it. Technical fields, the year
    /// and the genres always follow the file; the other tags do only while no
    /// analysis has rewritten them. Returns whether the track moved to another
    /// album, which leaves the old album's enrichment state orphaned until
    /// `sweep_orphaned_enrichment`. All of it is kept or none, so a refresh that
    /// was cut short still finds the tags new the next time.
    pub fn refresh_track_in_place(&self, track: &NewTrack) -> Result<bool, rusqlite::Error> {
        let transaction = self.conn.unchecked_transaction()?;
        let filed = self
            .conn
            .query_row(
                "SELECT albumTitle, artist, COALESCE(NULLIF(albumArtist, ''), artist), taggedYear, taggedGenre
                 FROM tracks WHERE fileURL = ?1",
                params![track.rel_path],
                |row| {
                    let was_asked = row.get::<_, Option<String>>(4)?.is_some();
                    Ok(Filed {
                        album: (row.get(0)?, row.get(1)?),
                        credit: row.get(2)?,
                        stated: was_asked.then(|| song_details::stated(row, 3)).transpose()?,
                    })
                },
            )
            .optional()?;
        self.conn.execute(
            "UPDATE tracks SET
                taggedYear = ?12, taggedGenre = ?13,
                duration = ?1, codec = ?2, bitDepth = ?3, sampleRate = ?4, channels = ?5,
                title = CASE WHEN aiAnalyzed = 0 THEN ?6 ELSE title END,
                artist = CASE WHEN aiAnalyzed = 0 THEN ?7 ELSE artist END,
                albumTitle = CASE WHEN aiAnalyzed = 0 THEN ?8 ELSE albumTitle END,
                albumArtist = CASE WHEN aiAnalyzed = 0 THEN COALESCE(?9, albumArtist) ELSE albumArtist END,
                trackNumber = CASE WHEN aiAnalyzed = 0 THEN ?10 ELSE trackNumber END
             WHERE fileURL = ?11",
            params![
                track.duration,
                track.codec,
                track.bit_depth,
                track.sample_rate,
                track.channels,
                track.title,
                track.artist,
                track.album,
                track.album_artist,
                track.track_number,
                track.rel_path,
                song_details::stored(&track.tagged.year),
                song_details::stored(&track.tagged.genre),
            ],
        )?;
        let after: Option<(String, String)> = self
            .conn
            .query_row(
                "SELECT albumTitle, artist FROM tracks WHERE fileURL = ?1",
                params![track.rel_path],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()?;
        if let Some(artwork) = &track.artwork {
            if let Some((album, artist)) = &after {
                self.save_album_cover_if_missing(album, artist, artwork)?;
            }
        }
        let has_stayed = filed.as_ref().map(|filed| &filed.album) == after.as_ref();
        if let Some(filed) = filed.filter(|_| has_stayed) {
            song_details::follow_new_tags(&self.conn, &track.rel_path, &filed.credit, filed.stated.as_ref(), &track.tagged)?;
        }
        transaction.commit()?;
        Ok(!has_stayed)
    }

    /// Drops the enrichment state of albums no track belongs to any more, the
    /// same sweep every retitle and removal ends with.
    pub fn sweep_orphaned_enrichment(&self) -> Result<(), rusqlite::Error> {
        self.conn.execute(job::ORPHAN_SWEEP_SQL, [])?;
        Ok(())
    }

    pub fn upsert_previous_version(
        &self,
        rel_path: &str,
        stored_path: &str,
        moved_at_ms: i64,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "INSERT INTO previousVersions (trackFileURL, storedPath, movedAt)
             VALUES (?1, ?2, ?3)
             ON CONFLICT(trackFileURL) DO UPDATE SET
                storedPath = excluded.storedPath, movedAt = excluded.movedAt",
            params![rel_path, stored_path, string_from_unix_ms(moved_at_ms)],
        )?;
        Ok(())
    }

    pub fn previous_version(&self, rel_path: &str) -> Option<PreviousVersion> {
        self.conn
            .query_row(
                "SELECT trackFileURL, storedPath, movedAt FROM previousVersions
                 WHERE trackFileURL = ?1",
                params![rel_path],
                previous_version_from_row,
            )
            .optional()
            .ok()
            .flatten()
    }

    pub fn fetch_previous_versions(&self) -> Vec<PreviousVersion> {
        let Ok(mut stmt) = self
            .conn
            .prepare("SELECT trackFileURL, storedPath, movedAt FROM previousVersions")
        else {
            return Vec::new();
        };
        let rows = stmt.query_map([], previous_version_from_row);
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn delete_previous_version(&self, rel_path: &str) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "DELETE FROM previousVersions WHERE trackFileURL = ?1",
            params![rel_path],
        )?;
        Ok(())
    }

    pub fn save_album_cover_if_missing(
        &self,
        title: &str,
        artist: &str,
        data: &[u8],
    ) -> Result<(), rusqlite::Error> {
        self.conn
            .prepare_cached(
                "INSERT INTO albumInfo (title, artist, coverArtData)
                 VALUES (?1, ?2, ?3)
                 ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
                 WHERE albumInfo.coverArtData IS NULL",
            )?
            .execute(params![title, artist, data])?;
        Ok(())
    }

    /// Keeps `data` as the album's cover in place of the one it had. A cover
    /// the person chose still outranks it.
    pub fn replace_album_cover(&self, title: &str, artist: &str, data: &[u8]) -> Result<(), rusqlite::Error> {
        self.conn
            .prepare_cached(
                "INSERT INTO albumInfo (title, artist, coverArtData)
                 VALUES (?1, ?2, ?3)
                 ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData",
            )?
            .execute(params![title, artist, data])?;
        Ok(())
    }

    /// The songs of the music folder with no cover stored under their names,
    /// neither found nor chosen, in the order of their paths. A song without an
    /// album title is left out: no row could hold a cover for it. Reads no
    /// picture.
    pub(crate) fn fetch_folder_songs_without_cover(&self) -> Vec<FolderSong> {
        self.rows(
            "SELECT t.fileURL, t.albumTitle, t.artist FROM tracks t
             WHERE t.remoteServer IS NULL AND t.albumTitle <> '' AND NOT EXISTS (
                 SELECT 1 FROM albumInfo i
                 WHERE i.title = t.albumTitle AND i.artist = t.artist
                   AND (i.coverArtData IS NOT NULL OR i.customCoverData IS NOT NULL)
             )
             ORDER BY t.fileURL",
            [],
            |row| Ok(FolderSong { path: row.get(0)?, album: row.get(1)?, artist: row.get(2)? }),
        )
    }

    /// The path of every song of the music folder with the album title it is
    /// filed under.
    pub(crate) fn fetch_folder_album_titles(&self) -> Vec<(String, String)> {
        self.rows(
            "SELECT fileURL, albumTitle FROM tracks WHERE remoteServer IS NULL",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
    }

    /// Album title and performer pairs led by the credits their releases are
    /// shown under, each pair once.
    pub(crate) fn with_credits(&self, names: Vec<(String, String)>) -> Vec<(String, String)> {
        let mut shown: Vec<(String, String)> = Vec::new();
        for (title, artist) in &names {
            let credits: Vec<String> = self.rows(
                "SELECT DISTINCT COALESCE(NULLIF(albumArtist, ''), artist) FROM tracks
                 WHERE albumTitle = ?1 AND artist = ?2 AND remoteServer IS NULL",
                params![title, artist],
                |row| row.get(0),
            );
            shown.extend(credits.into_iter().map(|credit| (title.clone(), credit)));
        }
        shown.extend(names);
        let mut seen = HashSet::new();
        shown.retain(|pair| seen.insert(pair.clone()));
        shown
    }

    /// The rows a query answers with, none when it cannot be asked.
    fn rows<T, P, F>(&self, sql: &str, params: P, read: F) -> Vec<T>
    where
        P: rusqlite::Params,
        F: FnMut(&rusqlite::Row<'_>) -> rusqlite::Result<T>,
    {
        let Ok(mut statement) = self.conn.prepare_cached(sql) else {
            return Vec::new();
        };
        let rows = statement.query_map(params, read);
        rows.map(|rows| rows.flatten().collect()).unwrap_or_default()
    }

    /// Settles `tracks.albumArtist` for every release in the library, which is
    /// the step that lets a compilation exist at all.
    ///
    /// A credit cannot be decided one file at a time — "eleven of thirty-one
    /// tracks" is only a fact about a whole release — so the scanner stores the
    /// `ALBUMARTIST` tag and nothing else, and this pass fills in the rest once
    /// every track is on the table. Releases are clustered by normalized album
    /// title within their containing folder, so `Album/CD1` and `Album/CD2`
    /// resolve separately and then group back together under one credit, while
    /// two unrelated "Greatest Hits" sitting loose at the library root stay
    /// apart (`album_credit::release_scope` returns None there and the
    /// performing artist scopes the cluster instead, which is the behavior that
    /// predates this pass).
    ///
    /// Returns how many rows changed credit. Idempotent: a second run over an
    /// unchanged library writes nothing.
    pub fn resolve_album_credits(&self) -> usize {
        let Ok(mut stmt) = self
            .conn
            .prepare(
                "SELECT t.fileURL, t.albumTitle, t.artist, t.albumArtist, t.remoteAlbumId,
                        COALESCE(e.fields, 0) & 8 <> 0
                 FROM tracks t LEFT JOIN trackEdits e ON e.trackId = t.id",
            )
        else {
            return 0;
        };
        let Ok(rows) = stmt.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                row.get::<_, String>(2)?,
                row.get::<_, Option<String>>(3)?,
                row.get::<_, Option<String>>(4)?,
                row.get::<_, bool>(5)?,
            ))
        }) else {
            return 0;
        };

        let mut held: HashSet<String> = HashSet::new();
        let mut clusters: HashMap<String, Vec<(String, String, Option<String>)>> = HashMap::new();
        for (rel_path, album, artist, stored, server_album, credit_held) in rows.flatten() {
            if credit_held {
                held.insert(rel_path.clone());
            }
            let scope = match (server_album, album_credit::release_scope(&rel_path)) {
                (Some(release), _) => format!("\x02{release}"),
                (None, Some(folder)) => folder.to_string(),
                (None, None) => format!("\x01{}", crate::artist_names::key(&artist)),
            };
            let key = format!(
                "{}\x00{}",
                crate::keys::album_title_key(&crate::keys::release_title(&album)),
                scope
            );
            clusters
                .entry(key)
                .or_default()
                .push((rel_path, artist, stored));
        }

        let mut updates: Vec<(String, String)> = Vec::new();
        for members in clusters.into_values() {
            let credit = album_credit::credit(
                &members
                    .iter()
                    .map(|(_, artist, stored)| {
                        album_credit::Member::new(
                            stored.as_deref(),
                            artist,
                            &crate::artist_names::key(artist),
                        )
                    })
                    .collect::<Vec<_>>(),
            );
            for (rel_path, _, stored) in members {
                if stored.as_deref() != Some(credit.as_str()) && !held.contains(&rel_path) {
                    updates.push((rel_path, credit.clone()));
                }
            }
        }
        if updates.is_empty() && !self.has_covers_to_adopt() {
            return 0;
        }
        let Ok(tx) = self.conn.unchecked_transaction() else {
            return 0;
        };
        let mut changed = 0;
        if let Ok(mut update) = tx.prepare_cached("UPDATE tracks SET albumArtist = ?1 WHERE fileURL = ?2")
        {
            for (rel_path, credit) in &updates {
                changed += update.execute(params![credit, rel_path]).unwrap_or(0);
            }
        }
        let _ = tx.execute(ADOPT_COVERS_FOR_CREDITED_RELEASES_SQL, []);
        let _ = tx.commit();
        changed
    }

    /// Whether `ADOPT_COVERS_FOR_CREDITED_RELEASES_SQL` would insert or fill
    /// any row, answered without reading a cover BLOB or taking the write lock.
    ///
    /// The adoption cannot be gated on the credits having changed: a release's
    /// credit settles on the first pass, while the cover it adopts may only be
    /// fetched by enrichment several reloads later. It can be gated on this,
    /// which is the same join with the conflict target looked up beside it, so
    /// every reload over a settled library skips the statement entirely.
    fn has_covers_to_adopt(&self) -> bool {
        self.conn
            .query_row(HAS_COVERS_TO_ADOPT_SQL, [], |_| Ok(()))
            .optional()
            .map(|row| row.is_some())
            .unwrap_or(true)
    }

    /// Revives every entity that burned all its attempts, so a user asking for
    /// a retry gets exactly those and nothing else. `fields` is deliberately
    /// preserved: a retry chases only what is still missing. Returns how many
    /// rows re-entered the queue.
    pub fn reset_exhausted(&self, scope: Scope) -> usize {
        self.conn
            .execute(
                "UPDATE enrichmentState
                 SET status = 0, attempts = 0, nextEligibleAt = NULL, lastFailure = NULL
                 WHERE scope = ?1 AND status = ?2",
                params![scope.as_str(), Status::Exhausted.as_i64()],
            )
            .unwrap_or(0)
    }

    /// The cover to show for a release: the one the person chose, which
    /// outranks every embedded and downloaded cover, else the hoisted or
    /// enriched one. When the exact names miss it falls back to the names the
    /// release's songs are stored under: each disc's title for a release folded
    /// into one album from its discs, or a performer with guests, since a single
    /// by "Pitbull feat. Ke$ha" is shown as Pitbull's.
    pub fn fetch_album_artwork(&self, title: &str, artist: &str) -> Option<Vec<u8>> {
        if let Some(playlist_id) = flaccy_shared::playlist_cover::playlist_id(title, artist) {
            return self.playlist_cover(playlist_id);
        }
        if let Some(exact) = self.cover_row(title, artist) {
            return Some(exact);
        }
        self.release_cover_row(title, artist)
    }

    fn cover_row(&self, title: &str, artist: &str) -> Option<Vec<u8>> {
        self.conn
            .query_row(
                "SELECT COALESCE(customCoverData, coverArtData) FROM albumInfo
                 WHERE title = ?1 AND artist = ?2",
                params![title, artist],
                |row| row.get::<_, Option<Vec<u8>>>(0),
            )
            .optional()
            .ok()
            .flatten()
            .flatten()
    }

    /// The titles and performers the songs of the release shown as `title` by
    /// `artist` are stored under. Every arm reads an index alone, so a release
    /// without a cover costs next to nothing to ask about.
    fn stored_names(&self, title: &str, artist: &str) -> Option<Vec<(String, String)>> {
        let base = |title: &str| {
            crate::hygiene::consolidation_base_title(&crate::keys::release_title(title))
        };
        let (release, act) = (base(title), crate::artist_names::key(artist));
        let stored = self
            .conn
            .prepare(
                "SELECT albumTitle, artist FROM tracks WHERE artist = ?1
                 UNION
                 SELECT title, artist FROM albumInfo WHERE artist = ?1
                 UNION
                 SELECT albumTitle, artist FROM tracks WHERE albumTitle = ?2",
            )
            .ok()?
            .query_map(params![artist, title], |row| Ok((row.get(0)?, row.get(1)?)))
            .ok()?
            .flatten()
            .filter(|(title, artist): &(String, String)| {
                crate::artist_names::key(artist) == act && base(title) == release
            })
            .collect();
        Some(stored)
    }

    /// The best cover among the names the release is stored under: a chosen
    /// cover wins outright, otherwise the largest stored one, matching the Apple
    /// clients' fallback.
    fn release_cover_row(&self, title: &str, artist: &str) -> Option<Vec<u8>> {
        let mut best: Option<Vec<u8>> = None;
        for (title, artist) in self.stored_names(title, artist)? {
            let Ok(row) = self.conn.query_row(
                "SELECT customCoverData, coverArtData FROM albumInfo
                 WHERE title = ?1 AND artist = ?2",
                params![title, artist],
                |row| {
                    Ok((
                        row.get::<_, Option<Vec<u8>>>(0)?,
                        row.get::<_, Option<Vec<u8>>>(1)?,
                    ))
                },
            ) else {
                continue;
            };
            if let Some(custom) = row.0 {
                return Some(custom);
            }
            let Some(cover) = row.1 else {
                continue;
            };
            if best.as_ref().is_none_or(|current| cover.len() > current.len()) {
                best = Some(cover);
            }
        }
        best
    }

    /// Stores a person-chosen cover under every key a surface can ask for the
    /// release by, in one transaction. Only `customCoverData` is written, so
    /// enrichment, hoisting and adoption never see it and it never loses to them.
    pub fn set_custom_cover(
        &self,
        keys: &[(String, String)],
        data: &[u8],
    ) -> Result<(), rusqlite::Error> {
        crate::server_sync::record(&self.conn, |recorder| {
            for (title, artist) in keys {
                self.conn.execute(
                    "INSERT INTO albumInfo (title, artist, customCoverData) VALUES (?1, ?2, ?3)
                     ON CONFLICT(title, artist) DO UPDATE SET customCoverData = excluded.customCoverData",
                    params![title, artist, data],
                )?;
            }
            recorder.album_cover_set(keys, data)
        })
    }

    /// Takes the person's cover away from every key, so the original artwork
    /// shows again. Rows the editor created stay: they are ordinary empty
    /// `albumInfo` rows, the same thing enrichment leaves behind.
    pub fn clear_custom_cover(&self, keys: &[(String, String)]) -> Result<(), rusqlite::Error> {
        crate::server_sync::record(&self.conn, |recorder| {
            for (title, artist) in keys {
                self.conn.execute(
                    "UPDATE albumInfo SET customCoverData = NULL WHERE title = ?1 AND artist = ?2",
                    params![title, artist],
                )?;
            }
            recorder.album_cover_cleared(keys)
        })
    }

    pub fn has_custom_cover(&self, keys: &[(String, String)]) -> bool {
        keys.iter().any(|(title, artist)| {
            self.conn
                .query_row(
                    "SELECT 1 FROM albumInfo
                     WHERE title = ?1 AND artist = ?2 AND customCoverData IS NOT NULL",
                    params![title, artist],
                    |_| Ok(()),
                )
                .optional()
                .ok()
                .flatten()
                .is_some()
        })
    }

    /// The picture the person chose for a playlist, or None while it shows the
    /// automatic mosaic of its albums.
    pub fn playlist_cover(&self, playlist_id: i64) -> Option<Vec<u8>> {
        self.conn
            .query_row(
                "SELECT customCoverData FROM playlists WHERE id = ?1",
                params![playlist_id],
                |row| row.get::<_, Option<Vec<u8>>>(0),
            )
            .optional()
            .ok()
            .flatten()
            .flatten()
    }

    pub fn set_playlist_cover(&self, playlist_id: i64, data: &[u8]) -> Result<(), rusqlite::Error> {
        crate::server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "UPDATE playlists SET customCoverData = ?1 WHERE id = ?2",
                params![data, playlist_id],
            )?;
            recorder.playlist_cover_set(playlist_id, data)
        })
    }

    pub fn clear_playlist_cover(&self, playlist_id: i64) -> Result<(), rusqlite::Error> {
        crate::server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "UPDATE playlists SET customCoverData = NULL WHERE id = ?1",
                params![playlist_id],
            )?;
            recorder.playlist_cover_cleared(playlist_id)
        })
    }

    /// The playlists here that are known to the server under these ids.
    pub fn playlist_ids_synced_as(&self, sync_ids: &std::collections::BTreeSet<String>) -> Vec<i64> {
        let Ok(mut stmt) = self.conn.prepare_cached("SELECT id FROM playlists WHERE syncId = ?1") else {
            return Vec::new();
        };
        sync_ids
            .iter()
            .filter_map(|id| stmt.query_row(params![id], |row| row.get(0)).ok())
            .collect()
    }

    pub fn has_playlist_cover(&self, playlist_id: i64) -> bool {
        self.conn
            .query_row(
                "SELECT 1 FROM playlists WHERE id = ?1 AND customCoverData IS NOT NULL",
                params![playlist_id],
                |_| Ok(()),
            )
            .optional()
            .ok()
            .flatten()
            .is_some()
    }

    /// Removes the songs at the paths in `gone`, whose files a scan found
    /// missing, and the playlist entries and enrichment state that pointed at
    /// them. A song a server supplies stays, whatever its path. A library that
    /// still matches the disk and has nothing left dangling, which is nearly
    /// every launch, returns without opening a write transaction.
    pub fn delete_missing_songs(&self, gone: &[String]) -> Result<usize, rusqlite::Error> {
        if gone.is_empty() && !self.has_orphans_to_sweep() {
            return Ok(0);
        }
        let tx = self.conn.unchecked_transaction()?;
        let mut removed = 0;
        for path in gone {
            removed += tx.execute("DELETE FROM tracks WHERE fileURL = ?1 AND remoteServer IS NULL", params![path])?;
        }
        tx.execute(
            "DELETE FROM playlistTracks WHERE trackFileURL NOT IN (SELECT fileURL FROM tracks)",
            [],
        )?;
        tx.execute(job::ORPHAN_SWEEP_SQL, [])?;
        tx.commit()?;
        Ok(removed)
    }

    /// Whether a playlist entry or an album's enrichment state points at a
    /// track that no longer exists, found by reads alone. Rows a deletion made
    /// elsewhere (`delete_track_by_rel_path` sweeps only the playlist) are
    /// still cleared by the next scan, as they were when it always swept.
    fn has_orphans_to_sweep(&self) -> bool {
        let dangling = |sql: &str| {
            self.conn
                .query_row(sql, [], |_| Ok(()))
                .optional()
                .map(|row| row.is_some())
                .unwrap_or(true)
        };
        dangling(
            "SELECT 1 FROM playlistTracks
             WHERE trackFileURL NOT IN (SELECT fileURL FROM tracks) LIMIT 1",
        ) || dangling(&job::ORPHAN_SWEEP_SQL.replacen("DELETE FROM", "SELECT 1 FROM", 1))
    }

    /// Every song of the library but the ones the person hid.
    pub fn fetch_shown_tracks(&self) -> Vec<TrackRow> {
        hidden_songs::without_hidden(self, self.fetch_all_tracks())
    }

    pub fn fetch_all_tracks(&self) -> Vec<TrackRow> {
        let Ok(mut stmt) = self.conn.prepare(&format!(
            "SELECT {TRACK_COLUMNS} FROM tracks ORDER BY albumTitle, trackNumber, title"
        )) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], track_row);
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// The tracks stored at these `fileURL`s, keyed by it; a path the library does not hold is left out.
    pub fn tracks_by_file_urls(&self, urls: &[String]) -> Result<HashMap<String, TrackRow>, rusqlite::Error> {
        let mut found = HashMap::new();
        for chunk in urls.chunks(400) {
            let marks = vec!["?"; chunk.len()].join(",");
            let mut stmt = self
                .conn
                .prepare(&format!("SELECT {TRACK_COLUMNS} FROM tracks WHERE fileURL IN ({marks})"))?;
            for row in stmt.query_map(rusqlite::params_from_iter(chunk.iter()), track_row)? {
                let row = row?;
                found.insert(row.rel_path.clone(), row);
            }
        }
        Ok(found)
    }

    pub fn album_meta(&self) -> HashMap<(String, String), (Option<String>, Option<String>)> {
        let mut result = HashMap::new();
        let Ok(mut stmt) = self
            .conn
            .prepare("SELECT title, artist, year, genre FROM albumInfo")
        else {
            return result;
        };
        let rows = stmt.query_map([], |row| {
            Ok((
                (row.get::<_, String>(0)?, row.get::<_, String>(1)?),
                (
                    row.get::<_, Option<String>>(2)?,
                    row.get::<_, Option<String>>(3)?,
                ),
            ))
        });
        if let Ok(rows) = rows {
            for (key, value) in rows.flatten() {
                result.insert(key, value);
            }
        }
        result
    }

    pub fn set_loved(
        &self,
        rel_path: &str,
        loved: bool,
        pending_op: Option<&str>,
    ) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "UPDATE tracks SET loved = ?1, lovedPendingOp = ?2 WHERE fileURL = ?3",
                params![loved, pending_op, rel_path],
            )?;
            recorder.loved(rel_path, loved)
        })
    }

    pub fn clear_pending_love_op(&self, rel_path: &str) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE tracks SET lovedPendingOp = NULL WHERE fileURL = ?1",
            params![rel_path],
        )?;
        Ok(())
    }

    pub fn fetch_pending_love_ops(&self) -> Vec<PendingLoveOp> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT fileURL, title, artist, lovedPendingOp FROM tracks
             WHERE lovedPendingOp IS NOT NULL",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(PendingLoveOp {
                rel_path: row.get(0)?,
                title: row.get(1)?,
                artist: row.get(2)?,
                op: row.get(3)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn increment_play_count(&self, rel_path: &str) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE tracks SET playCount = playCount + 1, lastPlayed = ?1 WHERE fileURL = ?2",
            params![now_string(), rel_path],
        )?;
        Ok(())
    }

    /// Backfills each track's play count and last-played time from the scrobble
    /// history (which includes imported Last.fm plays), so the Plays column and
    /// every play-based sort reflect a freshly imported history rather than only
    /// local playback.
    pub fn set_play_count(&self, rel_path: &str, count: i64) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE tracks SET playCount = ?1 WHERE fileURL = ?2",
            params![count, rel_path],
        )?;
        Ok(())
    }

    /// Retitles the songs one performer has on a variant pressing onto the
    /// canonical album, under the spelling the retitle gives them. Diff-based
    /// rescans never re-read existing rows, so this persists.
    fn rewrite_album_title(&self, retitle: &AlbumRetitle) -> Result<usize, rusqlite::Error> {
        self.conn.execute(
            "UPDATE tracks SET albumTitle = ?1, artist = ?2
             WHERE albumTitle = ?3 AND artist = ?4 AND COALESCE(NULLIF(albumArtist, ''), artist) = ?5 AND remoteServer IS NULL",
            params![
                retitle.to_title,
                retitle.to_artist,
                retitle.from_title,
                retitle.from_artist,
                retitle.from_credit
            ],
        )
    }

    /// COALESCE-folds each variant `albumInfo` row into the canonical album,
    /// then deletes the orphaned variant row. Runs on the current connection so
    /// `apply_cleanup` can wrap it in a single transaction; the variant's
    /// enrichment state is swept by the orphan pass at the end of that same
    /// transaction, because the fused album is a different entity with a
    /// different key.
    fn merge_album_info(
        &self,
        canonical_title: &str,
        canonical_artist: &str,
        variants: &[(String, String)],
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "INSERT OR IGNORE INTO albumInfo (title, artist) VALUES (?1, ?2)",
            params![canonical_title, canonical_artist],
        )?;
        for (variant_title, variant_artist) in variants {
            if variant_title == canonical_title && variant_artist == canonical_artist {
                continue;
            }
            self.conn.execute(
                "UPDATE albumInfo SET
                    coverArtURL = COALESCE(coverArtURL, (SELECT coverArtURL FROM albumInfo WHERE title = ?1 AND artist = ?2)),
                    coverArtData = COALESCE(coverArtData, (SELECT coverArtData FROM albumInfo WHERE title = ?1 AND artist = ?2)),
                    customCoverData = COALESCE(customCoverData, (SELECT customCoverData FROM albumInfo WHERE title = ?1 AND artist = ?2)),
                    musicBrainzID = COALESCE(musicBrainzID, (SELECT musicBrainzID FROM albumInfo WHERE title = ?1 AND artist = ?2)),
                    year = COALESCE(year, (SELECT year FROM albumInfo WHERE title = ?1 AND artist = ?2)),
                    genre = COALESCE(genre, (SELECT genre FROM albumInfo WHERE title = ?1 AND artist = ?2)),
                    lastFetched = COALESCE(lastFetched, (SELECT lastFetched FROM albumInfo WHERE title = ?1 AND artist = ?2))
                 WHERE title = ?3 AND artist = ?4",
                params![variant_title, variant_artist, canonical_title, canonical_artist],
            )?;
            self.conn.execute(
                "DELETE FROM albumInfo WHERE title = ?1 AND artist = ?2",
                params![variant_title, variant_artist],
            )?;
        }
        Ok(())
    }

    /// Applies a whole library-hygiene plan in ONE transaction (mirrors the
    /// macOS `applyHygiene`): losers are unlinked from playlists and the track
    /// table, each redundant variant's `albumInfo` is folded into the canonical
    /// album, variant tracks are retitled onto the canonical title/artist, and
    /// each surviving keeper inherits its group's loved flag and highest play
    /// count. Trashing the loser files happens after this commits — files can
    /// not join a DB transaction.
    pub fn apply_cleanup(
        &self,
        retitles: &[AlbumRetitle],
        keeper_updates: &[KeeperUpdate],
        album_info_merges: &[AlbumInfoMerge],
        loser_rel_paths: &[String],
    ) -> Result<(), rusqlite::Error> {
        let tx = self.conn.unchecked_transaction()?;
        for path in loser_rel_paths {
            self.delete_track_by_rel_path(path)?;
        }
        for merge in album_info_merges {
            self.merge_album_info(
                &merge.canonical_title,
                &merge.canonical_artist,
                &merge.variants,
            )?;
        }
        for retitle in retitles {
            self.rewrite_album_title(retitle)?;
        }
        for update in keeper_updates {
            self.set_play_count(&update.rel_path, update.play_count)?;
            tx.execute(
                "UPDATE tracks SET loved = ?1 WHERE fileURL = ?2",
                params![update.loved, update.rel_path],
            )?;
        }
        tx.execute(job::ORPHAN_SWEEP_SQL, [])?;
        tx.commit()
    }

    pub fn delete_track_by_rel_path(&self, rel_path: &str) -> Result<(), rusqlite::Error> {
        self.conn
            .execute("DELETE FROM tracks WHERE fileURL = ?1", params![rel_path])?;
        self.conn.execute(
            "DELETE FROM playlistTracks WHERE trackFileURL = ?1",
            params![rel_path],
        )?;
        Ok(())
    }

    /// Runs `work` inside one transaction on this connection, so several
    /// statements share a single commit. When no transaction can be opened the
    /// work still runs, statement by statement, exactly as it would without this.
    pub fn in_transaction<T>(&self, work: impl FnOnce() -> T) -> T {
        let Ok(tx) = self.conn.unchecked_transaction() else {
            return work();
        };
        let outcome = work();
        let _ = tx.commit();
        outcome
    }

    pub fn insert_scrobble(
        &self,
        title: &str,
        artist: &str,
        album: &str,
        timestamp_unix: i64,
        duration: i64,
        submitted: bool,
    ) -> Result<(), rusqlite::Error> {
        let keys = crate::listen_history::ListenKeys::of(title, artist, album);
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "INSERT INTO scrobbles
                 (trackTitle, artist, albumTitle, timestamp, duration, submitted, titleKey, artistKey, albumKey)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
                params![
                    title,
                    artist,
                    album,
                    string_from_unix(timestamp_unix),
                    duration,
                    submitted,
                    keys.title,
                    keys.artist,
                    keys.album
                ],
            )?;
            recorder.played(title, artist, album, timestamp_unix, duration)
        })
    }

    /// Inserts a page of imported scrobbles inside one transaction so a large
    /// history import commits per-page (hundreds) instead of per-row (tens of
    /// thousands), keeping the pull fast and easy on the disk.
    pub fn insert_scrobbles_batch(
        &self,
        rows: &[(String, String, String, i64, i64, bool)],
    ) -> Result<usize, rusqlite::Error> {
        if rows.is_empty() {
            return Ok(0);
        }
        let tx = self.conn.unchecked_transaction()?;
        let mut inserted = 0usize;
        {
            let mut stmt = tx.prepare(
                "INSERT INTO scrobbles
                 (trackTitle, artist, albumTitle, timestamp, duration, submitted, titleKey, artistKey, albumKey)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
            )?;
            let mut cache = crate::listen_history::ListenKeyCache::default();
            for (title, artist, album, timestamp_unix, duration, submitted) in rows {
                let keys = cache.keys(title, artist, album);
                stmt.execute(params![
                    title,
                    artist,
                    album,
                    string_from_unix(*timestamp_unix),
                    duration,
                    submitted,
                    keys.title,
                    keys.artist,
                    keys.album
                ])?;
                inserted += 1;
            }
        }
        tx.commit()?;
        Ok(inserted)
    }

    pub fn fetch_pending_scrobbles(&self) -> Vec<PendingScrobble> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT id, trackTitle, artist, albumTitle, timestamp, duration
             FROM scrobbles WHERE submitted = 0 AND suppressed = 0 ORDER BY timestamp",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(PendingScrobble {
                id: row.get(0)?,
                title: row.get(1)?,
                artist: row.get(2)?,
                album: row.get(3)?,
                timestamp_unix: unix_from_string(&row.get::<_, String>(4)?),
                duration: row.get(5)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn mark_scrobbles_submitted(&self, ids: &[i64]) -> Result<(), rusqlite::Error> {
        if ids.is_empty() {
            return Ok(());
        }
        let tx = self.conn.unchecked_transaction()?;
        {
            let mut mark = tx.prepare_cached("UPDATE scrobbles SET submitted = 1 WHERE id = ?1")?;
            for id in ids {
                mark.execute(params![id])?;
            }
        }
        tx.commit()
    }

    pub fn retire_pending_scrobbles_older_than(&self, cutoff_unix: i64) -> usize {
        self.conn
            .execute(
                "UPDATE scrobbles SET submitted = 1 WHERE submitted = 0 AND timestamp < ?1",
                params![string_from_unix(cutoff_unix)],
            )
            .unwrap_or(0)
    }

    pub fn retire_all_pending_scrobbles(&self) -> usize {
        self.conn
            .execute("UPDATE scrobbles SET submitted = 1 WHERE submitted = 0", [])
            .unwrap_or(0)
    }

    pub fn create_playlist(&self, name: &str) -> Result<i64, rusqlite::Error> {
        self.create_playlist_in_folder(name, None)
    }

    pub fn create_playlist_in_folder(
        &self,
        name: &str,
        folder_id: Option<i64>,
    ) -> Result<i64, rusqlite::Error> {
        if let Some(folder_id) = folder_id {
            if !self.playlist_folder_exists(folder_id)? {
                return Err(rusqlite::Error::QueryReturnedNoRows);
            }
        }
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "INSERT INTO playlists (name, createdAt, folderId) VALUES (?1, ?2, ?3)",
                params![name, now_string(), folder_id],
            )?;
            let id = self.conn.last_insert_rowid();
            recorder.playlist_created(id, name)?;
            Ok(id)
        })
    }

    pub fn delete_playlist(&self, id: i64) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            recorder.playlist_deleted(id)?;
            self.conn
                .execute("DELETE FROM playlistPlayheads WHERE playlistId = ?1", params![id])?;
            self.conn
                .execute("DELETE FROM playlists WHERE id = ?1", params![id])?;
            Ok(())
        })
    }

    pub fn rename_playlist(&self, id: i64, name: &str) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            recorder.playlist_renamed(id, name)?;
            self.conn.execute(
                "UPDATE playlists SET name = ?1 WHERE id = ?2",
                params![name, id],
            )?;
            Ok(())
        })
    }

    /// Shares a playlist with the server's household, or makes it private again.
    pub fn set_playlist_visibility(
        &self,
        id: i64,
        visibility: &str,
    ) -> Result<(), rusqlite::Error> {
        if !matches!(visibility, "private" | "household") {
            return Ok(());
        }
        server_sync::record(&self.conn, |recorder| {
            recorder.playlist_visibility(id, visibility)?;
            self.conn.execute(
                "UPDATE playlists SET visibility = ?1 WHERE id = ?2",
                params![visibility, id],
            )?;
            Ok(())
        })
    }

    pub fn playlist_visibility(&self, id: i64) -> String {
        self.conn
            .query_row(
                "SELECT visibility FROM playlists WHERE id = ?1",
                params![id],
                |row| row.get(0),
            )
            .unwrap_or_else(|_| "private".to_owned())
    }

    pub fn fetch_playlists(&self) -> Vec<PlaylistRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT p.id, p.name, p.createdAt, p.folderId FROM playlists p ORDER BY p.createdAt, p.id",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(PlaylistRow {
                id: row.get(0)?,
                name: row.get(1)?,
                created_at: match row.get::<_, rusqlite::types::Value>(2)? {
                    rusqlite::types::Value::Text(text) => unix_from_string(&text),
                    rusqlite::types::Value::Integer(seconds) => seconds,
                    rusqlite::types::Value::Real(seconds) => seconds as i64,
                    _ => 0,
                },
                folder_id: row.get(3)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// Every playlist's tracks in play order, as (playlist id, rel path) pairs,
    /// so the playlists grid can resolve all of them with one query.
    pub fn all_playlist_tracks(&self) -> Vec<(i64, String)> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT playlistId, trackFileURL FROM playlistTracks ORDER BY playlistId, position, id",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)));
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn add_track_to_playlist(
        &self,
        playlist_id: i64,
        rel_path: &str,
    ) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            let next: i64 = self
                .conn
                .query_row(
                    "SELECT COALESCE(MAX(position), -1) + 1 FROM playlistTracks WHERE playlistId = ?1",
                    params![playlist_id],
                    |row| row.get(0),
                )
                .unwrap_or(0);
            self.conn.execute(
                "INSERT INTO playlistTracks (playlistId, trackFileURL, position) VALUES (?1, ?2, ?3)",
                params![playlist_id, rel_path, next],
            )?;
            let row_id = self.conn.last_insert_rowid();
            recorder.tracks_added(playlist_id, &[(row_id, rel_path.to_owned())])
        })
    }

    /// Appends `rel_paths` to a playlist in the order given, in one transaction
    /// so saving a few hundred songs is a single commit rather than one each.
    pub fn add_tracks_to_playlist(
        &self,
        playlist_id: i64,
        rel_paths: &[String],
    ) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            let next: i64 = self
                .conn
                .query_row(
                    "SELECT COALESCE(MAX(position), -1) + 1 FROM playlistTracks WHERE playlistId = ?1",
                    params![playlist_id],
                    |row| row.get(0),
                )
                .unwrap_or(0);
            let mut added = Vec::with_capacity(rel_paths.len());
            {
                let mut stmt = self.conn.prepare(
                    "INSERT INTO playlistTracks (playlistId, trackFileURL, position) VALUES (?1, ?2, ?3)",
                )?;
                for (offset, rel_path) in rel_paths.iter().enumerate() {
                    stmt.execute(params![playlist_id, rel_path, next + offset as i64])?;
                    added.push((self.conn.last_insert_rowid(), rel_path.clone()));
                }
            }
            recorder.tracks_added(playlist_id, &added)
        })
    }

    pub fn playlist_tracks(&self, playlist_id: i64) -> Vec<PlaylistTrackRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT id, trackFileURL FROM playlistTracks
             WHERE playlistId = ?1 ORDER BY position, id",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(params![playlist_id], |row| {
            Ok(PlaylistTrackRow {
                row_id: row.get(0)?,
                rel_path: row.get(1)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn remove_playlist_track(&self, row_id: i64) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            recorder.track_removed(row_id)?;
            self.conn
                .execute("DELETE FROM playlistTracks WHERE id = ?1", params![row_id])?;
            Ok(())
        })
    }

    pub fn reorder_playlist(
        &self,
        playlist_id: i64,
        ordered_row_ids: &[i64],
    ) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| self.apply_order(recorder, playlist_id, ordered_row_ids))
    }

    /// Creates a playlist holding `rel_paths`, each once and in the order
    /// given, in one transaction, so a failure never leaves an empty playlist.
    pub fn create_playlist_with_tracks(
        &self,
        name: &str,
        rel_paths: &[String],
    ) -> Result<i64, rusqlite::Error> {
        self.create_playlist_with_tracks_in_folder(name, rel_paths, None)
    }

    pub fn create_playlist_with_tracks_in_folder(
        &self,
        name: &str,
        rel_paths: &[String],
        folder_id: Option<i64>,
    ) -> Result<i64, rusqlite::Error> {
        if let Some(folder_id) = folder_id {
            if !self.playlist_folder_exists(folder_id)? {
                return Err(rusqlite::Error::QueryReturnedNoRows);
            }
        }
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "INSERT INTO playlists (name, createdAt, folderId) VALUES (?1, ?2, ?3)",
                params![name, now_string(), folder_id],
            )?;
            let id = self.conn.last_insert_rowid();
            recorder.playlist_created(id, name)?;
            let files = flaccy_shared::playlist_editing::addition(&[], rel_paths).added;
            self.append_entries(recorder, id, &files)?;
            Ok(id)
        })
    }

    /// Appends the songs the playlist does not hold yet, in the order given,
    /// in one transaction, and answers which were added and which it held.
    pub fn add_missing_tracks_to_playlist(
        &self,
        playlist_id: i64,
        rel_paths: &[String],
    ) -> Result<flaccy_shared::playlist_editing::Addition, rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            let existing: Vec<String> = self
                .playlist_tracks(playlist_id)
                .into_iter()
                .map(|row| row.rel_path)
                .collect();
            let addition = flaccy_shared::playlist_editing::addition(&existing, rel_paths);
            self.append_entries(recorder, playlist_id, &addition.added)?;
            Ok(addition)
        })
    }

    /// Puts into a playlist what it still lacks of `rel_paths`, the list it was
    /// once made from, each song in its place and in one transaction, and
    /// answers what that was. `None`, with nothing changed, for a playlist that
    /// is something else by now (`playlist_editing::lacking`).
    pub fn complete_playlist(
        &self,
        playlist_id: i64,
        rel_paths: &[String],
    ) -> Result<Option<Vec<String>>, rusqlite::Error> {
        let files = flaccy_shared::playlist_editing::addition(&[], rel_paths).added;
        server_sync::record(&self.conn, |recorder| {
            let (rows, existing): (Vec<i64>, Vec<String>) = self
                .playlist_tracks(playlist_id)
                .into_iter()
                .map(|row| (row.row_id, row.rel_path))
                .unzip();
            let lacking = match flaccy_shared::playlist_editing::lacking(&existing, &files) {
                Some(lacking) if !lacking.is_empty() => lacking,
                settled => return Ok(settled),
            };
            let added = self.append_entries(recorder, playlist_id, &lacking)?;
            let held = existing.iter().chain(&lacking).zip(rows.into_iter().chain(added));
            let rows: HashMap<&String, i64> = held.collect();
            let order: Vec<i64> = files.iter().filter_map(|file| rows.get(file).copied()).collect();
            self.apply_order(recorder, playlist_id, &order)?;
            Ok(Some(lacking))
        })
    }

    /// Takes entries out of a playlist in one transaction and answers what
    /// Undo needs to put them back where they stood.
    pub fn remove_playlist_entries(
        &self,
        playlist_id: i64,
        row_ids: &[i64],
    ) -> Result<Vec<RemovedPlaylistEntry>, rusqlite::Error> {
        if row_ids.is_empty() {
            return Ok(Vec::new());
        }
        server_sync::record(&self.conn, |recorder| {
            let wanted: std::collections::HashSet<i64> = row_ids.iter().copied().collect();
            let mut removed = Vec::new();
            for (index, row) in self.playlist_tracks(playlist_id).into_iter().enumerate() {
                if !wanted.contains(&row.row_id) {
                    continue;
                }
                recorder.track_removed(row.row_id)?;
                self.conn.execute(
                    "DELETE FROM playlistTracks WHERE id = ?1",
                    params![row.row_id],
                )?;
                removed.push(RemovedPlaylistEntry {
                    rel_path: row.rel_path,
                    index: index as i64,
                });
            }
            self.renumber_playlist(playlist_id)?;
            Ok(removed)
        })
    }

    /// Puts entries that `remove_playlist_entries` took out back where they
    /// stood, in one transaction.
    pub fn restore_playlist_entries(
        &self,
        playlist_id: i64,
        entries: &[RemovedPlaylistEntry],
    ) -> Result<(), rusqlite::Error> {
        if entries.is_empty() {
            return Ok(());
        }
        server_sync::record(&self.conn, |recorder| {
            let kept: Vec<i64> = self
                .playlist_tracks(playlist_id)
                .into_iter()
                .map(|row| row.row_id)
                .collect();
            let mut sorted: Vec<&RemovedPlaylistEntry> = entries.iter().collect();
            sorted.sort_by_key(|entry| entry.index);
            let files: Vec<String> = sorted.iter().map(|entry| entry.rel_path.clone()).collect();
            let added = self.append_entries(recorder, playlist_id, &files)?;
            let removed: Vec<(i64, i64)> = added
                .into_iter()
                .zip(sorted.iter().map(|entry| entry.index))
                .collect();
            let order = flaccy_shared::playlist_editing::restored(&kept, &removed);
            self.apply_order(recorder, playlist_id, &order)
        })
    }

    /// Makes a new playlist called `name` with the same songs in the same order
    /// and the same chosen cover, in one transaction.
    pub fn duplicate_playlist(&self, id: i64, name: &str) -> Result<i64, rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            let files: Vec<String> = self
                .playlist_tracks(id)
                .into_iter()
                .map(|row| row.rel_path)
                .collect();
            self.conn.execute(
                "INSERT INTO playlists (name, createdAt, folderId)
                 VALUES (?1, ?2, (SELECT folderId FROM playlists WHERE id = ?3))",
                params![name, now_string(), id],
            )?;
            let copy = self.conn.last_insert_rowid();
            recorder.playlist_created(copy, name)?;
            self.append_entries(recorder, copy, &files)?;
            self.conn.execute(
                "UPDATE playlists SET customCoverData = (SELECT customCoverData FROM playlists WHERE id = ?1) WHERE id = ?2",
                params![id, copy],
            )?;
            if let Some(cover) = self.playlist_cover(copy) {
                recorder.playlist_cover_set(copy, &cover)?;
            }
            Ok(copy)
        })
    }

    /// The playlists that hold the song at `rel_path`.
    pub fn playlists_containing(&self, rel_path: &str) -> std::collections::HashSet<i64> {
        let Ok(mut stmt) = self
            .conn
            .prepare("SELECT DISTINCT playlistId FROM playlistTracks WHERE trackFileURL = ?1")
        else {
            return std::collections::HashSet::new();
        };
        let rows = stmt.query_map(params![rel_path], |row| row.get(0));
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => std::collections::HashSet::new(),
        }
    }

    fn append_entries(
        &self,
        recorder: &server_sync::Recorder,
        playlist_id: i64,
        rel_paths: &[String],
    ) -> server_sync::Result<Vec<i64>> {
        if rel_paths.is_empty() {
            return Ok(Vec::new());
        }
        let next: i64 = self
            .conn
            .query_row(
                "SELECT COALESCE(MAX(position), -1) + 1 FROM playlistTracks WHERE playlistId = ?1",
                params![playlist_id],
                |row| row.get(0),
            )
            .unwrap_or(0);
        let mut added = Vec::with_capacity(rel_paths.len());
        {
            let mut stmt = self.conn.prepare(
                "INSERT INTO playlistTracks (playlistId, trackFileURL, position) VALUES (?1, ?2, ?3)",
            )?;
            for (offset, rel_path) in rel_paths.iter().enumerate() {
                stmt.execute(params![playlist_id, rel_path, next + offset as i64])?;
                added.push((self.conn.last_insert_rowid(), rel_path.clone()));
            }
        }
        recorder.tracks_added(playlist_id, &added)?;
        Ok(added.into_iter().map(|(row_id, _)| row_id).collect())
    }

    /// Gives the playlist's entries the order `row_ids`; a server learns only
    /// the moves that order needs.
    fn apply_order(&self, recorder: &server_sync::Recorder, playlist_id: i64, row_ids: &[i64]) -> server_sync::Result<()> {
        recorder.playlist_reordered(playlist_id, row_ids)?;
        for (position, row_id) in row_ids.iter().enumerate() {
            self.conn.execute(
                "UPDATE playlistTracks SET position = ?1 WHERE id = ?2 AND playlistId = ?3",
                params![position as i64, row_id, playlist_id],
            )?;
        }
        Ok(())
    }

    fn renumber_playlist(&self, playlist_id: i64) -> server_sync::Result<()> {
        for (position, row) in self.playlist_tracks(playlist_id).into_iter().enumerate() {
            self.conn.execute(
                "UPDATE playlistTracks SET position = ?1 WHERE id = ?2",
                params![position as i64, row.row_id],
            )?;
        }
        Ok(())
    }

    pub fn playlist_name(&self, playlist_id: i64) -> Option<String> {
        self.conn
            .query_row(
                "SELECT name FROM playlists WHERE id = ?1",
                params![playlist_id],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten()
    }

    pub fn fetch_lyrics(&self, title: &str, artist: &str) -> Option<LyricsRow> {
        self.conn
            .query_row(
                "SELECT syncedLyrics, plainLyrics, instrumental,
                        COALESCE(julianday('now') - julianday(fetchedAt), 0.0),
                        lyricsfile, offsetMs, revision
                 FROM lyrics WHERE trackTitle = ?1 AND artist = ?2",
                params![title, artist],
                |row| {
                    Ok(LyricsRow {
                        synced: row.get(0)?,
                        plain: row.get(1)?,
                        instrumental: row.get(2)?,
                        age_days: row.get(3)?,
                        lyricsfile: row.get(4)?,
                        offset_ms: row.get(5)?,
                        revision: row.get(6)?,
                    })
                },
            )
            .optional()
            .ok()
            .flatten()
    }

    /// Every stored lyrics row without its text, keyed by title and artist:
    /// enough to tell which songs still need a lookup without reading every
    /// lyric in the library.
    pub fn lyrics_overview(&self) -> HashMap<(String, String), LyricsRow> {
        let mut overview = HashMap::new();
        let Ok(mut statement) = self.conn.prepare(
            "SELECT trackTitle, artist,
                    length(trim(COALESCE(syncedLyrics, ''))) > 0,
                    length(trim(COALESCE(plainLyrics, ''))) > 0,
                    length(trim(COALESCE(lyricsfile, ''))) > 0,
                    instrumental,
                    COALESCE(julianday('now') - julianday(fetchedAt), 0.0),
                    revision
             FROM lyrics",
        ) else {
            return overview;
        };
        let marker = |present: bool| present.then(|| "\u{2026}".to_string());
        let rows = statement.query_map([], |row| {
            Ok((
                (row.get::<_, String>(0)?, row.get::<_, String>(1)?),
                LyricsRow {
                    synced: marker(row.get(2)?),
                    plain: marker(row.get(3)?),
                    lyricsfile: marker(row.get(4)?),
                    instrumental: row.get(5)?,
                    offset_ms: 0,
                    age_days: row.get(6)?,
                    revision: row.get(7)?,
                },
            ))
        });
        if let Ok(rows) = rows {
            overview.extend(rows.flatten());
        }
        overview
    }

    /// Stores what a source answered. The listener's offset is left alone: a
    /// refetch must not undo a correction they made by ear. An answer without
    /// lyrics never takes the place of lyrics another lookup of the same song
    /// has stored meanwhile.
    pub fn save_lyrics(
        &self,
        title: &str,
        artist: &str,
        content: &LyricsContent,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            &format!(
                "INSERT INTO lyrics
                 (trackTitle, artist, syncedLyrics, plainLyrics, instrumental, fetchedAt,
                  lyricsfile, revision)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                 ON CONFLICT(trackTitle, artist) DO UPDATE SET
                    syncedLyrics = excluded.syncedLyrics,
                    plainLyrics = excluded.plainLyrics,
                    instrumental = excluded.instrumental,
                    fetchedAt = excluded.fetchedAt,
                    lyricsfile = excluded.lyricsfile,
                    revision = excluded.revision
                 WHERE ({}) OR NOT ({})",
                holds_lyrics("excluded"),
                holds_lyrics("lyrics"),
            ),
            params![
                title,
                artist,
                content.synced,
                content.plain,
                content.instrumental,
                now_string(),
                content.lyricsfile,
                content.revision
            ],
        )?;
        Ok(())
    }

    /// Makes a stored answer look `days` older than it is.
    pub fn age_lyrics(&self, title: &str, artist: &str, days: f64) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE lyrics SET fetchedAt = datetime(fetchedAt, '-' || ?3 || ' days')
             WHERE trackTitle = ?1 AND artist = ?2",
            params![title, artist, days],
        )?;
        Ok(())
    }

    pub fn save_lyrics_offset(
        &self,
        title: &str,
        artist: &str,
        offset_ms: i64,
    ) -> Result<(), rusqlite::Error> {
        server_sync::record(&self.conn, |recorder| {
            self.conn.execute(
                "UPDATE lyrics SET offsetMs = ?3 WHERE trackTitle = ?1 AND artist = ?2",
                params![title, artist, offset_ms],
            )?;
            recorder.lyrics_offset(title, artist, offset_ms)
        })
    }

    /// A stored reading of a song's meaning (`flaccy_shared::meaning` names the
    /// scopes) with how many days old it is. Mirrors
    /// `DatabaseManager.lyricMeaning(trackTitle:artist:scope:language:)`.
    pub fn fetch_lyric_meaning(
        &self,
        title: &str,
        artist: &str,
        scope: &str,
        language: &str,
    ) -> Option<(String, f64)> {
        self.conn
            .query_row(
                "SELECT body, julianday('now') - julianday(fetchedAt) FROM lyricMeanings
                 WHERE trackTitle = ?1 AND artist = ?2 AND scope = ?3 AND language = ?4",
                params![title, artist, scope, language],
                |row| Ok((row.get(0)?, row.get::<_, Option<f64>>(1)?.unwrap_or(f64::MAX))),
            )
            .optional()
            .ok()
            .flatten()
    }

    /// Remembers a reading, replacing an older one for the same question.
    pub fn save_lyric_meaning(
        &self,
        title: &str,
        artist: &str,
        scope: &str,
        language: &str,
        body: &str,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "INSERT INTO lyricMeanings (trackTitle, artist, scope, language, body, fetchedAt)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(trackTitle, artist, scope, language) DO UPDATE SET
                body = excluded.body,
                fetchedAt = excluded.fetchedAt",
            params![title, artist, scope, language, body, now_string()],
        )?;
        Ok(())
    }

    /// The person's own volume for a song, in tenths of a decibel: 0 when they
    /// never set one. Mirrors `DatabaseManager.songGain(title:artist:)`.
    pub fn song_gain(&self, title: &str, artist: &str) -> Result<i32, rusqlite::Error> {
        let key = server_sync::song_key_of(title, artist);
        self.conn
            .query_row(
                "SELECT tenths FROM songGains WHERE songKey = ?1",
                params![key],
                |row| row.get(0),
            )
            .optional()
            .map(|level| level.unwrap_or(0))
    }

    /// Every song the person gave a volume of its own, by song key.
    pub fn song_gains(&self) -> Result<HashMap<String, i32>, rusqlite::Error> {
        let mut stmt = self
            .conn
            .prepare("SELECT songKey, tenths FROM songGains")?;
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
        rows.collect()
    }

    /// Sets a song's own volume and queues it for Flaccy Server; 0 forgets it.
    /// Returns the level stored, kept inside what the controls offer. Mirrors
    /// `DatabaseManager.setSongGain(title:artist:tenths:)`.
    pub fn set_song_gain(
        &self,
        title: &str,
        artist: &str,
        tenths: i32,
    ) -> Result<i32, rusqlite::Error> {
        let level = song_gain::clamped(tenths);
        let key = server_sync::song_key_of(title, artist);
        server_sync::record(&self.conn, |recorder| {
            if write_song_gain(&self.conn, &key, level)? {
                recorder.song_gain(&key, level)?;
            }
            Ok(())
        })?;
        Ok(level)
    }

    /// Every song the person gave a start or a stop time, by song key. Mirrors
    /// `DatabaseManager.songTimes()`.
    pub fn song_times(&self) -> Result<HashMap<String, SongTimes>, rusqlite::Error> {
        read_song_times(&self.conn)
    }

    /// Sets where a song starts and stops and queues it for Flaccy Server;
    /// empty times forget them. Mirrors `DatabaseManager.setSongTimes`.
    pub fn set_song_times(&self, title: &str, artist: &str, times: SongTimes) -> Result<(), rusqlite::Error> {
        if !times.is_valid() {
            return Ok(());
        }
        let key = server_sync::song_key_of(title, artist);
        server_sync::record(&self.conn, |recorder| {
            if write_song_times(&self.conn, &key, times)? {
                recorder.song_times(&key, times)?;
            }
            Ok(())
        })
    }

    /// Every song work the person gave a preferred copy, by work key. This is
    /// a local choice; it does not leave the device yet.
    pub fn preferred_song_versions(&self) -> HashMap<String, String> {
        let Ok(mut stmt) = self
            .conn
            .prepare("SELECT workKey, relPath FROM preferredSongVersions")
        else {
            return HashMap::new();
        };
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)));
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => HashMap::new(),
        }
    }

    /// Makes `rel_path` the copy that stands for `work_key` everywhere the
    /// song is shown as one song.
    pub fn set_preferred_song_version(
        &self,
        work_key: &str,
        rel_path: &str,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "INSERT INTO preferredSongVersions (workKey, relPath, chosenAt)
             VALUES (?1, ?2, ?3)
             ON CONFLICT(workKey) DO UPDATE SET
                relPath = excluded.relPath,
                chosenAt = excluded.chosenAt",
            params![work_key, rel_path, now_string()],
        )?;
        Ok(())
    }

    /// Forgets the person's choice for a work, so the automatic pick applies.
    pub fn clear_preferred_song_version(&self, work_key: &str) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "DELETE FROM preferredSongVersions WHERE workKey = ?1",
            params![work_key],
        )?;
        Ok(())
    }

    /// Marks a row as current without changing what it holds, for when the
    /// source was asked again and had nothing better.
    pub fn set_lyrics_revision(
        &self,
        title: &str,
        artist: &str,
        revision: i64,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE lyrics SET revision = ?3 WHERE trackTitle = ?1 AND artist = ?2",
            params![title, artist, revision],
        )?;
        Ok(())
    }

    /// Every song with a video, as (title, artist, video id).
    pub fn music_video_matches(&self) -> Vec<(String, String, String)> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT trackTitle, artist, videoId FROM musicVideos WHERE videoId IS NOT NULL AND videoId <> ''",
        ) else {
            return Vec::new();
        };
        let Ok(rows) = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?))) else {
            return Vec::new();
        };
        rows.flatten().collect()
    }

    pub fn fetch_music_video(&self, title: &str, artist: &str) -> Option<MusicVideoRow> {
        self.conn
            .query_row(
                "SELECT videoId, videoTitle, channel, duration, offsetSeconds, aligned,
                        chosenByUser, reason,
                        COALESCE(julianday('now') - julianday(fetchedAt), 0.0),
                        timeMap, trimSeconds, alignVersion, matchVersion
                 FROM musicVideos WHERE trackTitle = ?1 AND artist = ?2",
                params![title, artist],
                |row| {
                    Ok(MusicVideoRow {
                        video_id: row.get(0)?,
                        video_title: row.get(1)?,
                        channel: row.get(2)?,
                        duration: row.get(3)?,
                        offset: row.get(4)?,
                        aligned: row.get(5)?,
                        chosen_by_user: row.get(6)?,
                        reason: row.get(7)?,
                        age_days: row.get(8)?,
                        map: crate::music_video::TimeMap::decode(&row.get::<_, String>(9)?),
                        trim: row.get(10)?,
                        align_version: row.get(11)?,
                        match_version: row.get(12)?,
                    })
                },
            )
            .optional()
            .ok()
            .flatten()
    }

    /// Records a decision made by matcher version `matcher`. `None` stores
    /// the fact that nothing matched, which expires on its own so a video
    /// uploaded later is still found.
    pub fn save_music_video(
        &self,
        title: &str,
        artist: &str,
        found: Option<&crate::music_video::VideoMatch>,
        score: f64,
        matcher: i64,
    ) {
        let _ = self.conn.execute(
            "INSERT INTO musicVideos
             (trackTitle, artist, videoId, videoTitle, channel, duration, offsetSeconds,
              aligned, chosenByUser, score, reason, fetchedAt, timeMap, trimSeconds,
              alignVersion, matchVersion)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16)
             ON CONFLICT(trackTitle, artist) DO UPDATE SET
                videoId = excluded.videoId,
                videoTitle = excluded.videoTitle,
                channel = excluded.channel,
                duration = excluded.duration,
                offsetSeconds = excluded.offsetSeconds,
                aligned = excluded.aligned,
                chosenByUser = excluded.chosenByUser,
                score = excluded.score,
                reason = excluded.reason,
                fetchedAt = excluded.fetchedAt,
                timeMap = excluded.timeMap,
                trimSeconds = excluded.trimSeconds,
                alignVersion = excluded.alignVersion,
                matchVersion = excluded.matchVersion",
            params![
                title,
                artist,
                found.map(|f| f.video_id.as_str()),
                found.map(|f| f.title.as_str()).unwrap_or_default(),
                found.map(|f| f.channel.as_str()).unwrap_or_default(),
                found.map(|f| f.duration).unwrap_or(0.0),
                found.map(|f| f.offset).unwrap_or(0.0),
                found.is_some_and(|f| f.aligned),
                found.is_some_and(|f| f.chosen_by_user),
                score,
                found.map(|f| f.reason.as_str()).unwrap_or_default(),
                now_string(),
                found.map(|f| f.map.encode()).unwrap_or_default(),
                found.map(|f| f.trim).unwrap_or(0.0),
                found.map(|f| f.align_version).unwrap_or(0),
                matcher
            ],
        );
    }

    /// Marks a remembered match as looked at again by matcher version
    /// `matcher`, which kept it.
    pub fn set_music_video_matcher(&self, title: &str, artist: &str, matcher: i64) {
        let _ = self.conn.execute(
            "UPDATE musicVideos SET matchVersion = ?3 WHERE trackTitle = ?1 AND artist = ?2",
            params![title, artist, matcher],
        );
    }

    /// Stores what an aligner heard, leaving the listener's trim alone. Only
    /// touches the row while it still holds `video_id`, so an alignment that
    /// finishes after the match was replaced can't land on the new video.
    pub fn set_music_video_alignment(
        &self,
        title: &str,
        artist: &str,
        video_id: &str,
        found: &crate::music_video::VideoMatch,
    ) {
        let _ = self.conn.execute(
            "UPDATE musicVideos SET offsetSeconds = ?4, aligned = ?5, timeMap = ?6,
                    alignVersion = ?7
             WHERE trackTitle = ?1 AND artist = ?2 AND videoId = ?3",
            params![
                title,
                artist,
                video_id,
                found.offset,
                found.aligned,
                found.map.encode(),
                found.align_version
            ],
        );
    }

    pub fn set_music_video_trim(&self, title: &str, artist: &str, trim: f64) {
        let _ = self.conn.execute(
            "UPDATE musicVideos SET trimSeconds = ?3 WHERE trackTitle = ?1 AND artist = ?2",
            params![title, artist, trim],
        );
    }

    /// Whether the listener turned this song's video off by hand.
    pub fn music_video_hidden(&self, title: &str, artist: &str) -> bool {
        self.conn
            .query_row(
                "SELECT 1 FROM musicVideoHidden WHERE trackTitle = ?1 AND artist = ?2",
                params![title, artist],
                |_| Ok(()),
            )
            .optional()
            .ok()
            .flatten()
            .is_some()
    }

    /// Every song whose video was turned off by hand, as (title, artist).
    pub fn hidden_music_videos(&self) -> HashSet<(String, String)> {
        let Ok(mut stmt) = self
            .conn
            .prepare("SELECT trackTitle, artist FROM musicVideoHidden")
        else {
            return HashSet::new();
        };
        let Ok(rows) = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?))) else {
            return HashSet::new();
        };
        rows.flatten().collect()
    }

    /// Turns one song's video off or on. Hiding is the row itself, so showing
    /// again leaves nothing behind and the remembered match stays as it was.
    pub fn set_music_video_hidden(&self, title: &str, artist: &str, hidden: bool) {
        if hidden {
            let _ = self.conn.execute(
                "INSERT OR IGNORE INTO musicVideoHidden (trackTitle, artist) VALUES (?1, ?2)",
                params![title, artist],
            );
        } else {
            let _ = self.conn.execute(
                "DELETE FROM musicVideoHidden WHERE trackTitle = ?1 AND artist = ?2",
                params![title, artist],
            );
        }
    }

    /// How many songs have their video turned off by hand.
    pub fn hidden_music_video_count(&self) -> i64 {
        self.conn
            .query_row("SELECT COUNT(*) FROM musicVideoHidden", [], |row| {
                row.get(0)
            })
            .unwrap_or(0)
    }

    /// Turns every song's video back on.
    pub fn clear_hidden_music_videos(&self) -> usize {
        self.conn
            .execute("DELETE FROM musicVideoHidden", [])
            .unwrap_or(0)
    }

    pub fn clear_music_videos(&self) -> usize {
        self.conn
            .execute("DELETE FROM musicVideos", [])
            .unwrap_or(0)
    }

    pub fn music_video_count(&self) -> i64 {
        self.conn
            .query_row(
                "SELECT COUNT(*) FROM musicVideos WHERE videoId IS NOT NULL",
                [],
                |row| row.get(0),
            )
            .unwrap_or(0)
    }

    pub fn scrobble_count(&self) -> i64 {
        self.conn
            .query_row("SELECT COUNT(*) FROM scrobbles WHERE suppressed = 0", [], |row| row.get(0))
            .unwrap_or(0)
    }

    pub fn fetch_all_scrobble_rows(&self) -> Vec<ScrobbleRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT trackTitle, artist, albumTitle, timestamp, duration
             FROM scrobbles WHERE suppressed = 0 ORDER BY timestamp",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(ScrobbleRow {
                title: row.get(0)?,
                artist: row.get(1)?,
                album: row.get(2)?,
                timestamp_unix: unix_from_string(&row.get::<_, String>(3)?),
                duration: row.get(4)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// Demo runs only: forgets every play so Home shows a library with no
    /// history (`FLACCY_DEMO_HOME=dayone`) without a second seed.
    pub fn delete_all_scrobbles(&self) {
        let _ = self.conn.execute("DELETE FROM scrobbles", []);
    }

    pub fn has_scrobbles(&self) -> bool {
        self.conn
            .query_row("SELECT 1 FROM scrobbles WHERE suppressed = 0 LIMIT 1", [], |_| Ok(()))
            .is_ok()
    }

    /// Whether any song is indexed, answered from the first row alone so
    /// launch can ask it before the library loads.
    pub fn has_tracks(&self) -> bool {
        self.conn
            .query_row("SELECT 1 FROM tracks LIMIT 1", [], |_| Ok(()))
            .is_ok()
    }

    /// The scrobbles from `since_unix` onward, oldest first. The timestamp
    /// column is indexed text in one fixed UTC format, so the range is a plain
    /// index seek instead of a scan of the whole history.
    pub fn fetch_scrobble_rows_since(&self, since_unix: i64) -> Vec<ScrobbleRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT trackTitle, artist, albumTitle, timestamp, duration
             FROM scrobbles WHERE timestamp >= ?1 AND suppressed = 0 ORDER BY timestamp",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(params![string_from_unix(since_unix)], |row| {
            Ok(ScrobbleRow {
                title: row.get(0)?,
                artist: row.get(1)?,
                album: row.get(2)?,
                timestamp_unix: unix_from_string(&row.get::<_, String>(3)?),
                duration: row.get(4)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// The scrobbles in `[from, to)`, oldest first: an index seek on the
    /// timestamp, so asking for a few days costs a few days of rows.
    pub fn fetch_scrobble_rows_between(&self, from_unix: i64, to_unix: i64) -> Vec<ScrobbleRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT trackTitle, artist, albumTitle, timestamp, duration
             FROM scrobbles WHERE timestamp >= ?1 AND timestamp < ?2 AND suppressed = 0 ORDER BY timestamp",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(
            params![string_from_unix(from_unix), string_from_unix(to_unix)],
            |row| {
                Ok(ScrobbleRow {
                    title: row.get(0)?,
                    artist: row.get(1)?,
                    album: row.get(2)?,
                    timestamp_unix: unix_from_string(&row.get::<_, String>(3)?),
                    duration: row.get(4)?,
                })
            },
        );
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// The albums played since `since_unix`, newest play first, each with the
    /// artist and time of its latest play: what Jump Back In reads of history.
    pub fn recent_album_plays(&self, since_unix: i64, limit: usize) -> Vec<(String, String, i64)> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT albumTitle, artist, MAX(timestamp) AS latest FROM scrobbles
             WHERE timestamp >= ?1 AND albumTitle <> '' AND suppressed = 0
             GROUP BY albumTitle ORDER BY latest DESC LIMIT ?2",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(params![string_from_unix(since_unix), limit as i64], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                unix_from_string(&row.get::<_, String>(2)?),
            ))
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// How many plays, and how many seconds of them, fall in `[from, to)`.
    pub fn scrobble_totals_between(&self, from_unix: i64, to_unix: i64) -> (i64, i64) {
        self.conn
            .query_row(
                "SELECT COUNT(*), COALESCE(SUM(duration), 0) FROM scrobbles
                 WHERE timestamp >= ?1 AND timestamp < ?2 AND suppressed = 0",
                params![string_from_unix(from_unix), string_from_unix(to_unix)],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .unwrap_or((0, 0))
    }

    /// The newest scrobble times strictly before `before_unix`, newest first,
    /// at most `limit` of them: the feed for a streak, which only ever needs to
    /// read back as far as its first gap.
    pub fn scrobble_times_before(&self, before_unix: i64, limit: usize) -> Vec<i64> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT timestamp FROM scrobbles WHERE timestamp < ?1 AND suppressed = 0
             ORDER BY timestamp DESC LIMIT ?2",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(
            params![string_from_unix(before_unix), limit as i64],
            |row| Ok(unix_from_string(&row.get::<_, String>(0)?)),
        );
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// Plays per song since `since_unix` (all of history when `None`), keyed by
    /// `recap::track_key`, the listen key the rest of the app matches on.
    pub fn scrobble_counts_since(&self, since_unix: Option<i64>) -> HashMap<String, i64> {
        self.listen_counts_since(since_unix)
    }

    pub fn play_counts_by_track(&self) -> Vec<(String, String, i64)> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT MAX(trackTitle), MAX(artist), COUNT(*) FROM scrobbles WHERE suppressed = 0 GROUP BY titleKey, artistKey",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)));
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn track_sort_keys(&self) -> HashMap<String, Option<i64>> {
        let mut result = HashMap::new();
        let Ok(mut stmt) = self.conn.prepare("SELECT fileURL, lastPlayed FROM tracks") else {
            return result;
        };
        let rows = stmt.query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, Option<String>>(1)?))
        });
        if let Ok(rows) = rows {
            for (path, last_played) in rows.flatten() {
                result.insert(path, last_played.map(|s| unix_from_string(&s)));
            }
        }
        result
    }

    /// What an album already has, without ever selecting the cover BLOB: its
    /// own row first, then what its songs state. `None` when neither knows it.
    /// `lastFetched` is deliberately not read: scheduling moved to
    /// `enrichmentState` and the column survives only for one release of
    /// migration history.
    pub fn album_info_status(&self, title: &str, artist: &str) -> Option<AlbumInfoStatus> {
        let row: Option<(Option<String>, Option<String>, bool)> = self
            .conn
            .query_row(
                "SELECT year, genre, coverArtData IS NOT NULL
                 FROM albumInfo WHERE title = ?1 AND artist = ?2",
                params![title, artist],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()
            .ok()
            .flatten();
        let has_row = row.is_some();
        let (mut year, mut genre, has_cover) = row.unwrap_or_default();
        if year.is_none() || genre.is_none() {
            let songs = song_details::of_release(&self.conn, title, artist).unwrap_or_default();
            year = year.or(songs.year);
            genre = genre.or(songs.genre);
        }
        (has_row || year.is_some() || genre.is_some()).then(|| AlbumInfoStatus {
            year_known: year.is_some(),
            genre_known: genre.is_some(),
            year: year.filter(|year| !year.is_empty()),
            genre: genre.filter(|genre| !genre.is_empty()),
            has_cover,
        })
    }

    /// Whether the library keeps a cover under `title` and `artist`.
    pub fn has_album_cover(&self, title: &str, artist: &str) -> bool {
        self.conn
            .prepare_cached("SELECT 1 FROM albumInfo WHERE title = ?1 AND artist = ?2 AND coverArtData IS NOT NULL")
            .and_then(|mut statement| statement.exists(params![title, artist]))
            .unwrap_or(false)
    }

    /// Writes enrichment results into albumInfo, only filling columns that are
    /// still missing (iOS fill-missing semantics). It deliberately does NOT
    /// stamp `lastFetched`: every scheduling decision lives in
    /// `enrichmentState`, so one offline launch can no longer write off an
    /// album for the length of a retry window.
    #[allow(clippy::too_many_arguments)]
    pub fn apply_album_enrichment(
        &self,
        title: &str,
        artist: &str,
        year: Option<&str>,
        genre: Option<&str>,
        cover_url: Option<&str>,
        cover_data: Option<&[u8]>,
        mbid: Option<&str>,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "INSERT INTO albumInfo (title, artist, year, genre, coverArtURL, coverArtData, musicBrainzID)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
             ON CONFLICT(title, artist) DO UPDATE SET
                year = COALESCE(albumInfo.year, excluded.year),
                genre = COALESCE(albumInfo.genre, excluded.genre),
                coverArtURL = COALESCE(albumInfo.coverArtURL, excluded.coverArtURL),
                coverArtData = COALESCE(albumInfo.coverArtData, excluded.coverArtData),
                musicBrainzID = COALESCE(albumInfo.musicBrainzID, excluded.musicBrainzID)",
            params![title, artist, year, genre, cover_url, cover_data, mbid],
        )?;
        Ok(())
    }

    /// The metadata write and the `enrichmentState` write are ONE transaction,
    /// per album, on purpose. Three worker threads share this database through
    /// WAL with a busy timeout, and two separate statements with a crash between
    /// them would leave a satisfied album marked pending — harmless in itself,
    /// but the invariant is cheaper to hold than to rediscover.
    #[allow(clippy::too_many_arguments)]
    pub fn commit_album_enrichment(
        &self,
        title: &str,
        artist: &str,
        year: Option<&str>,
        genre: Option<&str>,
        cover_url: Option<&str>,
        cover_data: Option<&[u8]>,
        mbid: Option<&str>,
        record: &EnrichmentRecord,
    ) -> Result<(), rusqlite::Error> {
        let tx = self.conn.unchecked_transaction()?;
        self.apply_album_enrichment(title, artist, year, genre, cover_url, cover_data, mbid)?;
        self.upsert_enrichment_record(record)?;
        tx.commit()
    }

    /// The artist twin of `commit_album_enrichment`, with the same one-write
    /// invariant. When every source answered and none has a photo of them, one
    /// kept from before is somebody else's or gone, so it goes.
    pub fn commit_artist_enrichment(
        &self,
        name: &str,
        bio: Option<&str>,
        image_url: Option<&str>,
        mbid: Option<&str>,
        record: &EnrichmentRecord,
    ) -> Result<(), rusqlite::Error> {
        let tx = self.conn.unchecked_transaction()?;
        self.upsert_artist_info(name, bio, image_url, mbid)?;
        if record.last_failure == Some(job::Failure::NotFound) && image_url.is_none() {
            self.conn.execute("UPDATE artists SET imageURL = NULL WHERE name = ?1", params![name])?;
        }
        self.upsert_enrichment_record(record)?;
        tx.commit()
    }

    pub fn upsert_artist_info(
        &self,
        name: &str,
        bio: Option<&str>,
        image_url: Option<&str>,
        mbid: Option<&str>,
    ) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "INSERT INTO artists (name, bio, imageURL, musicBrainzID, lastFetched)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(name) DO UPDATE SET
                bio = COALESCE(excluded.bio, artists.bio),
                imageURL = COALESCE(excluded.imageURL, artists.imageURL),
                musicBrainzID = COALESCE(excluded.musicBrainzID, artists.musicBrainzID),
                lastFetched = excluded.lastFetched",
            params![name, bio, image_url, mbid, now_string()],
        )?;
        Ok(())
    }

    pub fn artist_bio(&self, name: &str) -> Option<String> {
        self.conn
            .query_row(
                "SELECT bio FROM artists WHERE name = ?1",
                params![name],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten()
            .flatten()
    }

    pub fn artist_image_url(&self, name: &str) -> Option<String> {
        self.conn
            .query_row(
                "SELECT imageURL FROM artists WHERE name = ?1",
                params![name],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten()
            .flatten()
    }

    pub fn similar_artists(&self, artist: &str) -> Vec<(String, f64, i64)> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT similarName, \"match\", fetchedAt FROM similarArtistCache
             WHERE artist = ?1 ORDER BY \"match\" DESC",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(params![artist], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, f64>(1)?,
                unix_from_string(&row.get::<_, String>(2)?),
            ))
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn mark_loved(&self, rel_paths: &[String], loved: bool) -> Result<(), rusqlite::Error> {
        for rel_path in rel_paths {
            self.conn.execute(
                "UPDATE tracks SET loved = ?1 WHERE fileURL = ?2 AND lovedPendingOp IS NULL",
                params![loved, rel_path],
            )?;
        }
        Ok(())
    }

    pub fn fetch_wanted_items(&self) -> Vec<WantlistItemRow> {
        self.fetch_wantlist("state = 'wanted'")
    }

    fn fetch_wantlist(&self, filter: &str) -> Vec<WantlistItemRow> {
        let Ok(mut stmt) = self.conn.prepare(&format!(
            "SELECT normKey, kind, title, artist, imageURL, source, score, reason, playCount
             FROM wantlist WHERE {filter} ORDER BY score DESC, addedAt DESC",
        )) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(WantlistItemRow {
                norm_key: row.get(0)?,
                kind: row.get(1)?,
                title: row.get(2)?,
                artist: row.get(3)?,
                image_url: row.get(4)?,
                source: row.get(5)?,
                score: row.get(6)?,
                reason: row.get(7)?,
                play_count: row.get(8)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// Upserts computed suggestions without resurrecting dismissed or acquired
    /// rows (iOS mergeWantlistSuggestions semantics): fresh metadata only lands
    /// on rows still in the wanted state; unknown keys insert as wanted.
    pub fn merge_wantlist_suggestions(
        &self,
        suggestions: &[WantlistItemRow],
    ) -> Result<(), rusqlite::Error> {
        let now = now_string();
        for item in suggestions {
            self.conn.execute(
                "INSERT INTO wantlist
                 (normKey, kind, title, artist, imageURL, state, source, score, reason, playCount, addedAt, acknowledged)
                 VALUES (?1, ?2, ?3, ?4, ?5, 'wanted', ?6, ?7, ?8, ?9, ?10, ?11)
                 ON CONFLICT(normKey) DO UPDATE SET
                    title = excluded.title,
                    artist = excluded.artist,
                    score = excluded.score,
                    reason = excluded.reason,
                    playCount = excluded.playCount,
                    imageURL = COALESCE(excluded.imageURL, wantlist.imageURL)
                 WHERE wantlist.state = 'wanted'",
                params![
                    item.norm_key,
                    item.kind,
                    item.title,
                    item.artist,
                    item.image_url,
                    item.source,
                    item.score,
                    item.reason,
                    item.play_count,
                    now,
                    item.source == "manual",
                ],
            )?;
        }
        Ok(())
    }

    /// Gives the wantlist's albums titled in signs, such as "÷", the title half
    /// their key was stored without, so one taken off the list stays off it.
    fn key_wantlist_albums_titled_in_signs(&self) -> Result<(), rusqlite::Error> {
        let rows: Vec<(String, String)> = self
            .conn
            .prepare("SELECT normKey, title FROM wantlist WHERE kind = 'album'")?
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<Result<_, _>>()?;
        for (key, title) in rows {
            let mut parts: Vec<&str> = key.split('\u{0}').collect();
            if parts.get(2) != Some(&"") {
                continue;
            }
            let title = crate::keys::album_base_title(&title, &crate::hygiene::WANTLIST_KEYWORDS);
            parts[2] = &title;
            self.conn.execute(
                "UPDATE OR IGNORE wantlist SET normKey = ?1 WHERE normKey = ?2",
                params![parts.join("\u{0}"), key],
            )?;
        }
        Ok(())
    }

    pub fn set_wantlist_state(&self, norm_key: &str, state: &str) -> Result<(), rusqlite::Error> {
        let resolved_at = if state == "wanted" {
            None
        } else {
            Some(now_string())
        };
        self.conn.execute(
            "UPDATE wantlist SET state = ?1, resolvedAt = ?2 WHERE normKey = ?3",
            params![state, resolved_at, norm_key],
        )?;
        Ok(())
    }

    pub fn unseen_wanted_count(&self) -> i64 {
        self.conn
            .query_row(
                "SELECT COUNT(*) FROM wantlist WHERE state = 'wanted' AND acknowledged = 0",
                [],
                |row| row.get(0),
            )
            .unwrap_or(0)
    }

    pub fn acknowledge_wantlist(&self) -> Result<(), rusqlite::Error> {
        self.conn.execute(
            "UPDATE wantlist SET acknowledged = 1 WHERE state = 'wanted'",
            [],
        )?;
        Ok(())
    }

    pub fn fetch_new_releases(&self) -> Vec<NewReleaseRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT artist, albumTitle, releaseDate, imageURL, storeURL FROM newReleaseCache
             ORDER BY releaseDate DESC",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(NewReleaseRow {
                artist: row.get(0)?,
                album: row.get(1)?,
                release_unix: unix_from_string(&row.get::<_, String>(2)?),
                image_url: row.get(3)?,
                store_url: row.get(4)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn new_releases_fetched_at(&self) -> Option<i64> {
        self.conn
            .query_row("SELECT MAX(fetchedAt) FROM newReleaseCache", [], |row| {
                row.get::<_, Option<String>>(0)
            })
            .ok()
            .flatten()
            .map(|s| unix_from_string(&s))
    }

    pub fn replace_new_releases(&self, releases: &[NewReleaseRow]) -> Result<(), rusqlite::Error> {
        let now = now_string();
        self.conn.execute("DELETE FROM newReleaseCache", [])?;
        for release in releases {
            self.conn.execute(
                "INSERT OR REPLACE INTO newReleaseCache
                 (artist, albumTitle, releaseDate, imageURL, storeURL, fetchedAt)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![
                    release.artist,
                    release.album,
                    string_from_unix(release.release_unix),
                    release.image_url,
                    release.store_url,
                    now
                ],
            )?;
        }
        Ok(())
    }

    pub fn replace_similar_artists(
        &self,
        artist: &str,
        entries: &[(String, f64)],
    ) -> Result<(), rusqlite::Error> {
        let now = now_string();
        self.conn.execute(
            "DELETE FROM similarArtistCache WHERE artist = ?1",
            params![artist],
        )?;
        for (name, matched) in entries {
            self.conn.execute(
                "INSERT INTO similarArtistCache (artist, similarName, \"match\", fetchedAt)
                 VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(artist, similarName) DO UPDATE SET
                    \"match\" = excluded.\"match\", fetchedAt = excluded.fetchedAt",
                params![artist, name, matched, now],
            )?;
        }
        Ok(())
    }
}

/// The durable enrichment queue. Everything here reads or writes
/// `enrichmentState`, whose rows *are* the cursor: there is no in-memory
/// position to lose to a force-quit, and no launch-scoped "already seen" set.
impl Db {
    /// The albums the §2.3 predicate says are due, coverless ones first so the
    /// visible gap in the grid is repaired before anything else. Reads no BLOB.
    pub fn due_album_keys(
        &self,
        version: i64,
        now: DateTime<Utc>,
        limit: usize,
    ) -> Vec<(String, String)> {
        let Ok(mut stmt) = self.conn.prepare(job::DUE_ALBUMS_SQL) else {
            return Vec::new();
        };
        let rows = stmt.query_map(
            named_params! {
                ":requiredFields": Fields::required(Scope::Album).0,
                ":version": version,
                ":now": job::encode_timestamp(now),
                ":limit": limit as i64,
            },
            |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)),
        );
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// The artist twin of `due_album_keys`, over the artists the track table
    /// actually credits. Artists are a first-class scope rather than an inline
    /// side effect of album enrichment, so each one is looked up once ever.
    pub fn due_artist_names(&self, version: i64, now: DateTime<Utc>, limit: usize) -> Vec<String> {
        let Ok(mut stmt) = self.conn.prepare(job::DUE_ARTISTS_SQL) else {
            return Vec::new();
        };
        let rows = stmt.query_map(
            named_params! {
                ":requiredFields": Fields::required(Scope::Artist).0,
                ":version": version,
                ":now": job::encode_timestamp(now),
                ":limit": limit as i64,
            },
            |row| row.get::<_, String>(0),
        );
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    /// `count(*)` over the identical FROM/WHERE the queue drains, so a reported
    /// "12 left" is a fact about the database rather than a counter that can
    /// drift. `Scope::AiBatch` is always zero here: Linux never calls Groq.
    pub fn count_due(&self, scope: Scope, version: i64, now: DateTime<Utc>) -> usize {
        let (sql, required) = match scope {
            Scope::Album => (job::COUNT_DUE_ALBUMS_SQL, Fields::required(Scope::Album)),
            Scope::Artist => (job::COUNT_DUE_ARTISTS_SQL, Fields::required(Scope::Artist)),
            Scope::AiBatch => return 0,
        };
        self.conn
            .query_row(
                sql,
                named_params! {
                    ":requiredFields": required.0,
                    ":version": version,
                    ":now": job::encode_timestamp(now),
                },
                |row| row.get::<_, i64>(0),
            )
            .unwrap_or(0)
            .max(0) as usize
    }

    /// How many of the library's albums or artists still lack a field their scope
    /// needs and were not given up on, those waiting for another try included.
    /// This is what a report calls in progress: counting only what is due now
    /// would call an album complete the moment it is put off.
    pub fn count_unfinished(&self, scope: Scope) -> usize {
        self.count_due(scope, scope.current_version(), job::end_of_time())
    }

    /// When the first of what a busy source put off comes due, looking at what
    /// was put off since `since`, the start of the pass that just ended.
    pub fn next_deferred_enrichment(&self, since: DateTime<Utc>) -> Option<DateTime<Utc>> {
        let arguments = named_params! { ":since": job::encode_timestamp(since) };
        let due: Option<String> = self.conn.query_row(job::NEXT_DEFERRED_SQL, arguments, |row| row.get(0)).ok()?;
        due.as_deref().and_then(job::decode_timestamp)
    }

    pub fn count_exhausted(&self, scope: Scope) -> usize {
        self.conn
            .query_row(
                "SELECT count(*) FROM enrichmentState WHERE scope = ?1 AND status = ?2",
                params![scope.as_str(), Status::Exhausted.as_i64()],
                |row| row.get::<_, i64>(0),
            )
            .unwrap_or(0)
            .max(0) as usize
    }

    /// Every entity that burned all its attempts, most recently attempted
    /// first — the rows the Preferences report lists one by one.
    pub fn exhausted_entities(&self, scope: Scope) -> Vec<EnrichmentRecord> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT scope, key, version, status, fields, attempts,
                    lastAttemptAt, nextEligibleAt, lastFailure
             FROM enrichmentState
             WHERE scope = ?1 AND status = ?2
             ORDER BY lastAttemptAt DESC, key",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map(
            params![scope.as_str(), Status::Exhausted.as_i64()],
            record_from_row,
        );
        match rows {
            Ok(rows) => rows.flatten().flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn fetch_enrichment_record(&self, scope: Scope, key: &str) -> Option<EnrichmentRecord> {
        self.conn
            .query_row(
                "SELECT scope, key, version, status, fields, attempts,
                        lastAttemptAt, nextEligibleAt, lastFailure
                 FROM enrichmentState WHERE scope = ?1 AND key = ?2",
                params![scope.as_str(), key],
                record_from_row,
            )
            .optional()
            .ok()
            .flatten()
            .flatten()
    }

    pub fn upsert_enrichment_record(
        &self,
        record: &EnrichmentRecord,
    ) -> Result<(), rusqlite::Error> {
        let columns = record.columns();
        self.conn.execute(
            "INSERT INTO enrichmentState
                (scope, key, version, status, fields, attempts, lastAttemptAt, nextEligibleAt, lastFailure)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
             ON CONFLICT(scope, key) DO UPDATE SET
                version = excluded.version,
                status = excluded.status,
                fields = excluded.fields,
                attempts = excluded.attempts,
                lastAttemptAt = excluded.lastAttemptAt,
                nextEligibleAt = excluded.nextEligibleAt,
                lastFailure = excluded.lastFailure",
            params![
                columns.scope,
                columns.key,
                columns.version,
                columns.status,
                columns.fields,
                columns.attempts,
                columns.last_attempt_at,
                columns.next_eligible_at,
                columns.last_failure,
            ],
        )?;
        Ok(())
    }

    /// The once-per-library setup summary, or `None` while the Debut has never
    /// run to completion. A row that fails to decode is treated as absent
    /// rather than wedging the client on it.
    pub fn library_debut(&self) -> Option<DebutSummary> {
        let json: String = self
            .conn
            .query_row(
                "SELECT summaryJSON FROM libraryDebut WHERE id = 1",
                [],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten()?;
        match serde_json::from_str(&json) {
            Ok(summary) => Some(summary),
            Err(err) => {
                crate::logger::warn("database", &format!("libraryDebut decode failed: {err}"));
                None
            }
        }
    }

    pub fn save_library_debut(&self, summary: &DebutSummary) -> Result<(), rusqlite::Error> {
        let json = serde_json::to_string(summary).unwrap_or_default();
        self.conn.execute(
            "INSERT INTO libraryDebut (id, completedAt, summaryJSON) VALUES (1, ?1, ?2)
             ON CONFLICT(id) DO UPDATE SET
                completedAt = excluded.completedAt,
                summaryJSON = excluded.summaryJSON",
            params![job::encode_timestamp(summary.completed_at), json],
        )?;
        Ok(())
    }
}

/// Decodes one `enrichmentState` row through the shared record's persistence
/// contract, so timestamp encoding lives in exactly one place across both
/// languages.
/// Stores a song's own volume by song key, forgetting it at 0. True when the stored level changed.
pub(crate) fn write_song_gain(conn: &Connection, song_key: &str, tenths: i32) -> rusqlite::Result<bool> {
    let changed = if tenths == 0 {
        conn.prepare_cached("DELETE FROM songGains WHERE songKey = ?1")?
            .execute(params![song_key])?
    } else {
        conn.prepare_cached(
            "INSERT INTO songGains (songKey, tenths) VALUES (?1, ?2)
             ON CONFLICT(songKey) DO UPDATE SET tenths = excluded.tenths
             WHERE tenths <> excluded.tenths",
        )?
        .execute(params![song_key, tenths])?
    };
    Ok(changed > 0)
}

/// Every song's start and stop times, by song key.
pub(crate) fn read_song_times(conn: &Connection) -> rusqlite::Result<HashMap<String, SongTimes>> {
    let mut stmt = conn.prepare_cached("SELECT songKey, startMs, stopMs FROM songTimes")?;
    let rows = stmt.query_map([], |row| Ok((row.get(0)?, SongTimes::new(row.get(1)?, row.get(2)?))))?;
    rows.collect()
}

/// One song's start and stop times, when it has any.
pub(crate) fn song_times_of(conn: &Connection, song_key: &str) -> rusqlite::Result<Option<SongTimes>> {
    conn.query_row(
        "SELECT startMs, stopMs FROM songTimes WHERE songKey = ?1",
        params![song_key],
        |row| Ok(SongTimes::new(row.get(0)?, row.get(1)?)),
    )
    .optional()
}

/// Stores a song's start and stop times by song key, forgetting them when
/// empty. True when what is stored changed.
pub(crate) fn write_song_times(conn: &Connection, song_key: &str, times: SongTimes) -> rusqlite::Result<bool> {
    let changed = if times.is_empty() {
        conn.prepare_cached("DELETE FROM songTimes WHERE songKey = ?1")?
            .execute(params![song_key])?
    } else {
        conn.prepare_cached(
            "INSERT INTO songTimes (songKey, startMs, stopMs) VALUES (?1, ?2, ?3)
             ON CONFLICT(songKey) DO UPDATE SET startMs = excluded.startMs, stopMs = excluded.stopMs
             WHERE startMs IS NOT excluded.startMs OR stopMs IS NOT excluded.stopMs",
        )?
        .execute(params![song_key, times.start_ms, times.stop_ms])?
    };
    Ok(changed > 0)
}

fn previous_version_from_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<PreviousVersion> {
    Ok(PreviousVersion {
        rel_path: row.get(0)?,
        stored_path: row.get(1)?,
        moved_at_ms: unix_ms_from_string(&row.get::<_, String>(2)?),
    })
}

fn record_from_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<Option<EnrichmentRecord>> {
    let scope: String = row.get(0)?;
    let key: String = row.get(1)?;
    let last_attempt_at: Option<String> = row.get(6)?;
    let next_eligible_at: Option<String> = row.get(7)?;
    let last_failure: Option<String> = row.get(8)?;
    Ok(EnrichmentRecord::from_columns(
        &scope,
        key,
        row.get(2)?,
        row.get(3)?,
        row.get(4)?,
        row.get(5)?,
        last_attempt_at.as_deref(),
        next_eligible_at.as_deref(),
        last_failure.as_deref(),
    ))
}

impl Db {
    pub fn insert_download(&self, url: &str) -> Result<i64, rusqlite::Error> {
        self.conn.execute(
            "INSERT INTO downloads (url, kind, status, createdAt) VALUES (?1, 'link', 'queued', ?2)",
            params![url, now_string()],
        )?;
        Ok(self.conn.last_insert_rowid())
    }

    /// Atomically transitions a queued row into an active status
    /// (fetching/downloading), returning false when the row is no longer queued
    /// — the guard that lets a cancel arriving as the worker picks the row up
    /// win the race instead of being silently overwritten back to active.
    pub fn claim_download(&self, id: i64, status: &str) -> bool {
        self.conn
            .execute(
                "UPDATE downloads SET status = ?1, error = NULL WHERE id = ?2 AND status = 'queued'",
                params![status, id],
            )
            .map(|affected| affected == 1)
            .unwrap_or(false)
    }

    /// Replaces a playlist link row with its expanded track rows in one
    /// transaction, so a crash mid-expansion rolls back wholesale — the link row
    /// survives with no orphan entries and the next launch re-probes cleanly
    /// instead of duplicating the whole playlist.
    pub fn expand_playlist(
        &self,
        link_id: i64,
        entries: &[(String, String, String, i64)],
        playlist_title: &str,
    ) -> Result<(), rusqlite::Error> {
        let tx = self.conn.unchecked_transaction()?;
        let now = now_string();
        for (url, title, artist, index) in entries {
            tx.execute(
                "INSERT INTO downloads (url, kind, title, artist, playlistTitle, playlistIndex, status, createdAt)
                 VALUES (?1, 'track', ?2, ?3, ?4, ?5, 'queued', ?6)",
                params![url, title, artist, playlist_title, index, now],
            )?;
        }
        tx.execute("DELETE FROM downloads WHERE id = ?1", params![link_id])?;
        tx.commit()
    }

    /// Queue rows ordered for display: live work first, then waiting, then the
    /// finished history (newest first within each group).
    pub fn download_rows(&self) -> Vec<DownloadRow> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT id, url, kind, title, artist, playlistTitle, playlistIndex, status, error
             FROM downloads
             ORDER BY CASE status
                 WHEN 'downloading' THEN 0
                 WHEN 'fetching' THEN 0
                 WHEN 'queued' THEN 1
                 ELSE 2
             END,
             CASE WHEN status IN ('queued', 'fetching', 'downloading') THEN id ELSE -id END",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| {
            Ok(DownloadRow {
                id: row.get(0)?,
                url: row.get(1)?,
                kind: row.get(2)?,
                title: row.get(3)?,
                artist: row.get(4)?,
                playlist_title: row.get(5)?,
                playlist_index: row.get(6)?,
                status: row.get(7)?,
                error: row.get(8)?,
            })
        });
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn next_queued_download(&self) -> Option<DownloadRow> {
        self.conn
            .query_row(
                "SELECT id, url, kind, title, artist, playlistTitle, playlistIndex, status, error
                 FROM downloads WHERE status = 'queued' ORDER BY id LIMIT 1",
                [],
                |row| {
                    Ok(DownloadRow {
                        id: row.get(0)?,
                        url: row.get(1)?,
                        kind: row.get(2)?,
                        title: row.get(3)?,
                        artist: row.get(4)?,
                        playlist_title: row.get(5)?,
                        playlist_index: row.get(6)?,
                        status: row.get(7)?,
                        error: row.get(8)?,
                    })
                },
            )
            .optional()
            .ok()
            .flatten()
    }

    pub fn set_download_status(&self, id: i64, status: &str, error: Option<&str>) {
        let completed = matches!(status, "done" | "failed" | "cancelled").then(now_string);
        let _ = self.conn.execute(
            "UPDATE downloads SET status = ?1, error = ?2, completedAt = COALESCE(?3, completedAt)
             WHERE id = ?4",
            params![status, error, completed, id],
        );
    }

    pub fn set_download_meta(&self, id: i64, kind: &str, title: &str, artist: &str) {
        let _ = self.conn.execute(
            "UPDATE downloads SET kind = ?1, title = ?2, artist = ?3 WHERE id = ?4",
            params![kind, title, artist, id],
        );
    }

    /// Records the file a download landed on. Every caller has already put the
    /// file through the playability check, so this is also what marks the row
    /// as checked.
    pub fn set_download_file(&self, id: i64, path: &str) {
        let _ = self.conn.execute(
            "UPDATE downloads SET filePath = ?1, codecChecked = 1 WHERE id = ?2",
            params![path, id],
        );
    }

    pub fn mark_download_codec_checked(&self, id: i64) {
        let _ = self.conn.execute(
            "UPDATE downloads SET codecChecked = 1 WHERE id = ?1",
            params![id],
        );
    }

    /// Finished downloads whose file has never been checked against this
    /// machine's decoders. `codecChecked` is what keeps the sweep to the
    /// backlog a pre-conversion Flaccy left behind instead of re-prerolling the
    /// whole download history on every launch.
    pub fn unchecked_download_files(&self) -> Vec<(i64, String)> {
        let Ok(mut stmt) = self.conn.prepare(
            "SELECT id, filePath FROM downloads
             WHERE status = 'done' AND codecChecked = 0
               AND filePath IS NOT NULL AND filePath <> ''
             ORDER BY id",
        ) else {
            return Vec::new();
        };
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)));
        match rows {
            Ok(rows) => rows.flatten().collect(),
            Err(_) => Vec::new(),
        }
    }

    pub fn download_status(&self, id: i64) -> Option<String> {
        self.conn
            .query_row(
                "SELECT status FROM downloads WHERE id = ?1",
                params![id],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten()
    }

    /// Has a download that nobody cancelled wait in the queue, for the reason its row then shows.
    pub fn hold_download(&self, id: i64, reason: &str) {
        let _ = self.conn.execute(
            "UPDATE downloads SET status = 'queued', error = ?1 WHERE id = ?2 AND status IN ('queued', 'downloading')",
            params![reason, id],
        );
    }

    pub fn requeue_download(&self, id: i64) {
        let _ = self.conn.execute(
            "UPDATE downloads SET status = 'queued', error = NULL, completedAt = NULL WHERE id = ?1",
            params![id],
        );
    }

    pub fn delete_download(&self, id: i64) {
        let _ = self
            .conn
            .execute("DELETE FROM downloads WHERE id = ?1", params![id]);
    }

    pub fn clear_finished_downloads(&self) -> usize {
        self.conn
            .execute(
                "DELETE FROM downloads WHERE status IN ('done', 'failed', 'cancelled')",
                [],
            )
            .unwrap_or(0)
    }

    pub fn active_download_count(&self) -> i64 {
        self.conn
            .query_row(
                "SELECT COUNT(*) FROM downloads WHERE status IN ('queued', 'fetching', 'downloading')",
                [],
                |row| row.get(0),
            )
            .unwrap_or(0)
    }

    pub fn finished_download_count(&self) -> i64 {
        self.conn
            .query_row(
                "SELECT COUNT(*) FROM downloads WHERE status IN ('done', 'failed', 'cancelled')",
                [],
                |row| row.get(0),
            )
            .unwrap_or(0)
    }

    pub fn has_active_download_url(&self, url: &str) -> bool {
        self.conn
            .query_row(
                "SELECT COUNT(*) FROM downloads
                 WHERE url = ?1 AND status IN ('queued', 'fetching', 'downloading')",
                params![url],
                |row| row.get::<_, i64>(0),
            )
            .unwrap_or(0)
            > 0
    }

    /// Startup recovery: anything the previous session left mid-flight goes
    /// back to the queue so the worker resumes it.
    pub fn reset_interrupted_downloads(&self) {
        let _ = self.conn.execute(
            "UPDATE downloads SET status = 'queued' WHERE status IN ('fetching', 'downloading')",
            [],
        );
    }
}

/// Whether `err` says the file is not a usable database, as opposed to one that
/// could not be reached or written just now.
fn is_damaged(err: &rusqlite::Error) -> bool {
    matches!(
        err,
        rusqlite::Error::SqliteFailure(failure, _)
            if matches!(failure.code, rusqlite::ErrorCode::DatabaseCorrupt | rusqlite::ErrorCode::NotADatabase)
    )
}

#[cfg(test)]
mod cleanup_tests {
    use super::*;
    use crate::hygiene::{self, ConsolidationGroup, DuplicateGroup};
    use crate::library;

    pub(super) struct TempDb {
        pub(super) path: PathBuf,
        pub(super) db: Db,
    }

    impl TempDb {
        pub(super) fn open() -> Self {
            static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            let path = std::env::temp_dir().join(format!(
                "flaccy-cleanup-test-{}-{unique}.sqlite",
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

    #[test]
    fn preferred_song_versions_round_trip_and_forget() {
        let temp = TempDb::open();
        let db = &temp.db;
        assert!(db.preferred_song_versions().is_empty());
        db.set_preferred_song_version("kanye\0jesuswalks", "a.flac")
            .unwrap();
        assert_eq!(
            db.preferred_song_versions().get("kanye\0jesuswalks"),
            Some(&"a.flac".to_string())
        );
        db.set_preferred_song_version("kanye\0jesuswalks", "b.flac")
            .unwrap();
        assert_eq!(
            db.preferred_song_versions().get("kanye\0jesuswalks"),
            Some(&"b.flac".to_string())
        );
        db.clear_preferred_song_version("kanye\0jesuswalks")
            .unwrap();
        assert!(db.preferred_song_versions().is_empty());
    }

    fn lyrics(synced: Option<&str>, plain: Option<&str>, instrumental: bool) -> LyricsContent {
        LyricsContent {
            synced: synced.map(str::to_string),
            plain: plain.map(str::to_string),
            lyricsfile: None,
            instrumental,
            revision: 2,
        }
    }

    #[test]
    fn an_answer_without_lyrics_never_replaces_lyrics() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.save_lyrics("Sung", "Pilot", &lyrics(None, Some("hello"), false)).unwrap();
        db.save_lyrics_offset("Sung", "Pilot", 120).unwrap();
        db.save_lyrics("Sung", "Pilot", &lyrics(Some("[00:01.00]hello"), None, false)).unwrap();
        db.save_lyrics("Wordless", "Pilot", &lyrics(None, None, true)).unwrap();
        for title in ["Sung", "Wordless", "Unknown"] {
            db.save_lyrics(title, "Pilot", &lyrics(None, Some(" \n"), false)).unwrap();
        }
        let sung = db.fetch_lyrics("Sung", "Pilot").unwrap();
        assert_eq!(sung.synced.as_deref(), Some("[00:01.00]hello"));
        assert_eq!(sung.plain, None);
        assert_eq!(sung.offset_ms, 120);
        assert!(db.fetch_lyrics("Wordless", "Pilot").unwrap().instrumental);

        db.save_lyrics("Unknown", "Pilot", &lyrics(Some("[00:01.00]found"), None, false)).unwrap();
        let found = db.fetch_lyrics("Unknown", "Pilot").unwrap();
        assert_eq!(found.synced.as_deref(), Some("[00:01.00]found"));
    }

    fn music_video(video_id: &str) -> crate::music_video::VideoMatch {
        crate::music_video::VideoMatch {
            video_id: video_id.into(),
            title: "Song (Official Video)".into(),
            channel: "Band".into(),
            duration: 205.0,
            offset: 0.0,
            aligned: false,
            chosen_by_user: false,
            reason: "Matched".into(),
            map: Default::default(),
            trim: 0.0,
            align_version: 0,
        }
    }

    #[test]
    fn a_music_videos_time_map_and_trim_round_trip() {
        use crate::music_video::{Segment, TimeMap};
        let temp = TempDb::open();
        let db = &temp.db;
        db.save_music_video("Song", "Band", Some(&music_video("abc")), 1.0, 1);

        let mut aligned = music_video("abc");
        aligned.map = TimeMap::new(vec![
            Segment { start: 0.0, offset: 10.5, rate: 1.0 },
            Segment { start: 71.9, offset: 5.25, rate: 1.0016 },
        ]);
        aligned.offset = 10.5;
        aligned.aligned = true;
        aligned.align_version = 2;
        db.set_music_video_trim("Song", "Band", 0.25);
        db.set_music_video_alignment("Song", "Band", "abc", &aligned);

        let row = db.fetch_music_video("Song", "Band").expect("row");
        assert_eq!(row.map, aligned.map);
        assert_eq!(row.offset, 10.5);
        assert!(row.aligned);
        assert_eq!(row.align_version, 2);
        assert_eq!(row.trim, 0.25, "an alignment never overwrites the listener's trim");

        db.save_music_video("Song", "Band", Some(&music_video("xyz")), 1.0, 1);
        db.set_music_video_alignment("Song", "Band", "abc", &aligned);
        let replaced = db.fetch_music_video("Song", "Band").expect("row");
        assert_eq!(replaced.video_id.as_deref(), Some("xyz"));
        assert!(
            replaced.map.is_empty(),
            "a late alignment of the old video must not land on the new one"
        );
        assert_eq!(replaced.match_version, 1);
        db.set_music_video_matcher("Song", "Band", 3);
        let rechecked = db.fetch_music_video("Song", "Band").expect("row");
        assert_eq!(rechecked.match_version, 3);
        assert_eq!(rechecked.video_id.as_deref(), Some("xyz"));
    }

    #[test]
    fn a_song_can_turn_its_music_video_off_and_back_on() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.save_music_video("Song", "Band", Some(&music_video("abc")), 1.0, 1);
        assert!(!db.music_video_hidden("Song", "Band"));

        db.set_music_video_hidden("Song", "Band", true);
        assert!(db.music_video_hidden("Song", "Band"));
        assert!(db
            .hidden_music_videos()
            .contains(&("Song".to_string(), "Band".to_string())));

        db.set_music_video_hidden("Song", "Band", true);
        assert_eq!(
            db.hidden_music_videos().len(),
            1,
            "hiding twice leaves one row"
        );
        assert_eq!(db.hidden_music_video_count(), 1);

        db.set_music_video_hidden("Other", "Band", true);
        assert_eq!(
            db.clear_hidden_music_videos(),
            2,
            "every song's video comes back"
        );
        assert_eq!(db.hidden_music_video_count(), 0);

        db.set_music_video_hidden("Song", "Band", true);
        db.save_music_video("Song", "Band", Some(&music_video("xyz")), 1.0, 1);
        assert!(
            db.music_video_hidden("Song", "Band"),
            "a new match never turns the song's video back on"
        );

        db.set_music_video_hidden("Song", "Band", false);
        assert!(!db.music_video_hidden("Song", "Band"));
        assert!(db.hidden_music_videos().is_empty());
        assert_eq!(db.hidden_music_video_count(), 0);
    }

    fn remove_all(path: &Path) {
        let _ = std::fs::remove_file(path);
        for suffix in ["-wal", "-shm"] {
            let _ = std::fs::remove_file(PathBuf::from(format!("{}{}", path.display(), suffix)));
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn insert(
        db: &Db,
        rel_path: &str,
        title: &str,
        artist: &str,
        album: &str,
        track_number: i32,
        duration: f64,
        codec: &str,
        bit_depth: Option<i32>,
        sample_rate: Option<i32>,
    ) {
        db.insert_track(&NewTrack {
            rel_path: rel_path.to_string(),
            title: title.to_string(),
            artist: artist.to_string(),
            album: album.to_string(),
            album_artist: None,
            track_number,
            duration,
            codec: Some(codec.to_string()),
            bit_depth,
            sample_rate,
            channels: Some(2),
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        })
        .expect("insert track");
    }

    pub(super) fn insert_credited(db: &Db, rel_path: &str, artist: &str, album: &str, tag: Option<&str>) {
        db.insert_track(&NewTrack {
            rel_path: rel_path.to_string(),
            title: rel_path.to_string(),
            artist: artist.to_string(),
            album: album.to_string(),
            album_artist: tag.map(str::to_string),
            track_number: 1,
            duration: 100.0,
            codec: Some("FLAC".to_string()),
            bit_depth: Some(16),
            sample_rate: Some(44100),
            channels: Some(2),
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        })
        .expect("insert track");
    }

    fn credits(db: &Db) -> HashMap<String, Option<String>> {
        db.fetch_all_tracks()
            .into_iter()
            .map(|track| (track.rel_path, track.album_artist))
            .collect()
    }

    #[test]
    fn has_tracks_answers_from_the_first_row() {
        let temp = TempDb::open();
        assert!(!temp.db.has_tracks());
        insert(&temp.db, "a/1.flac", "One", "Artist", "Album", 1, 200.0, "flac", Some(16), Some(44_100));
        assert!(temp.db.has_tracks());
    }

    #[test]
    fn a_folder_of_one_album_by_many_artists_resolves_to_various_artists() {
        let temp = TempDb::open();
        let composers = [
            "Gerard K. Marino",
            "Mike Reagan",
            "Cris Velasco",
            "Ron Fish",
            "Junkie XL",
        ];
        for (index, artist) in composers.iter().cycle().take(20).enumerate() {
            insert_credited(
                &temp.db,
                &format!("God of War II/{index:02}.track.flac"),
                artist,
                "God Of War II",
                None,
            );
        }

        assert_eq!(temp.db.resolve_album_credits(), 20);
        let resolved = credits(&temp.db);
        assert_eq!(resolved.len(), 20);
        for credit in resolved.values() {
            assert_eq!(credit.as_deref(), Some(album_credit::VARIOUS_ARTISTS));
        }
        assert_eq!(temp.db.resolve_album_credits(), 0);
    }

    #[test]
    fn discs_in_separate_folders_resolve_to_the_same_credit() {
        let temp = TempDb::open();
        for disc in 1..=2 {
            for index in 0..6 {
                insert_credited(
                    &temp.db,
                    &format!("Anthology/CD{disc}/{index:02}.flac"),
                    if index % 2 == 0 { "Artist A" } else { "Artist B" },
                    "Anthology",
                    None,
                );
            }
        }

        temp.db.resolve_album_credits();
        let resolved = credits(&temp.db);
        for credit in resolved.values() {
            assert_eq!(credit.as_deref(), Some(album_credit::VARIOUS_ARTISTS));
        }
    }

    #[test]
    fn discs_tagged_with_different_spellings_of_the_credit_agree() {
        let temp = TempDb::open();
        for disc in 1..=4 {
            for index in 0..5 {
                insert_credited(
                    &temp.db,
                    &format!("Score/Disc {disc}/{index:02}.flac"),
                    &format!("Composer {index}"),
                    &format!("Score (Disc {disc})"),
                    Some(if disc == 1 { "Various" } else { "Various Artists" }),
                );
            }
        }

        temp.db.resolve_album_credits();
        let resolved = credits(&temp.db);
        assert_eq!(resolved.len(), 20);
        for credit in resolved.values() {
            assert_eq!(credit.as_deref(), Some(album_credit::VARIOUS_ARTISTS));
        }
        assert_eq!(temp.db.resolve_album_credits(), 0);
    }

    #[test]
    fn the_discs_of_one_release_load_as_one_album() {
        let temp = TempDb::open();
        for disc in 1..=4 {
            for index in 0..3 {
                insert_credited(
                    &temp.db,
                    &format!("Score/Disc {disc}/{index:02}.flac"),
                    &format!("Composer {index}"),
                    &format!("Score (Disc {disc})"),
                    Some(if disc == 1 { "Various" } else { "Various Artists" }),
                );
            }
        }

        temp.db.resolve_album_credits();
        let loaded = library::load(&temp.db, false);
        assert_eq!(loaded.albums.len(), 1);
        assert_eq!(loaded.albums[0].title, "Score");
        assert_eq!(loaded.albums[0].artist, album_credit::VARIOUS_ARTISTS);
        assert_eq!(loaded.albums[0].tracks.len(), 12);
    }

    #[test]
    fn an_act_with_a_joint_name_loads_under_its_whole_name() {
        let temp = TempDb::open();
        for (album, artist, songs) in [
            ("Bookends", "Simon & Garfunkel", 3),
            ("Graceland", "Paul Simon", 2),
            ("I Am", "Earth, Wind & Fire", 2),
            ("Late Registration", "Kanye West", 2),
        ] {
            for index in 0..songs {
                insert_credited(&temp.db, &format!("{album}/{index:02}.flac"), artist, album, None);
            }
        }
        insert_credited(
            &temp.db,
            "Late Registration/09.flac",
            "Kanye West feat. Jamie Foxx",
            "Late Registration",
            None,
        );

        temp.db.resolve_album_credits();
        let loaded = library::load(&temp.db, true);
        let mut albums: Vec<(&str, &str)> = loaded
            .albums
            .iter()
            .map(|album| (album.title.as_str(), album.artist.as_str()))
            .collect();
        albums.sort_unstable();
        assert_eq!(
            albums,
            [
                ("Bookends", "Simon & Garfunkel"),
                ("Graceland", "Paul Simon"),
                ("I Am", "Earth, Wind & Fire"),
                ("Late Registration", "Kanye West"),
            ]
        );
        let mut artists: Vec<&str> = loaded.artists.iter().map(|artist| artist.name.as_str()).collect();
        artists.sort_unstable();
        assert_eq!(artists, ["Earth, Wind & Fire", "Kanye West", "Paul Simon", "Simon & Garfunkel"]);
        assert_eq!(loaded.artist_tracks("Kanye West").len(), 3);
    }

    #[test]
    fn loose_files_at_the_root_are_scoped_by_artist_not_by_folder() {
        let temp = TempDb::open();
        insert_credited(&temp.db, "a.flac", "Artist A", "Greatest Hits", None);
        insert_credited(&temp.db, "b.flac", "Artist B", "Greatest Hits", None);

        temp.db.resolve_album_credits();
        let resolved = credits(&temp.db);
        assert_eq!(resolved["a.flac"].as_deref(), Some("Artist A"));
        assert_eq!(resolved["b.flac"].as_deref(), Some("Artist B"));
    }

    #[test]
    fn an_album_artist_tag_beats_the_derived_credit() {
        let temp = TempDb::open();
        for index in 0..4 {
            insert_credited(
                &temp.db,
                &format!("Split/{index}.flac"),
                if index < 2 { "Artist A" } else { "Artist B" },
                "Split",
                Some("The Duo"),
            );
        }

        temp.db.resolve_album_credits();
        for credit in credits(&temp.db).values() {
            assert_eq!(credit.as_deref(), Some("The Duo"));
        }
    }

    #[test]
    fn a_credited_release_adopts_the_cover_its_tracks_hoisted() {
        let temp = TempDb::open();
        for (index, artist) in ["Composer A", "Composer B", "Composer C", "Composer D"]
            .iter()
            .enumerate()
        {
            insert_credited(
                &temp.db,
                &format!("Score/{index}.flac"),
                artist,
                "Score",
                None,
            );
        }
        temp.db
            .save_album_cover_if_missing("Score", "Composer B", &[1, 2, 3])
            .expect("hoist cover");
        assert!(temp.db.fetch_album_artwork("Score", "Various Artists").is_none());

        temp.db.resolve_album_credits();

        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![1, 2, 3])
        );
    }

    fn score_by_four(db: &Db, covers: [&[u8]; 4]) {
        for (index, cover) in covers.iter().enumerate() {
            let artist = format!("Composer {index}");
            insert_credited(db, &format!("Score/{index}.flac"), &artist, "Score", None);
            db.save_album_cover_if_missing("Score", &artist, cover).expect("cover");
        }
    }

    #[test]
    fn a_credited_release_takes_the_cover_most_of_its_performers_share() {
        let temp = TempDb::open();
        score_by_four(&temp.db, [&[1], &[7, 7, 7], &[2, 2], &[7, 7, 7]]);
        temp.db.resolve_album_credits();
        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![7, 7, 7])
        );
    }

    #[test]
    fn a_cover_adopted_before_the_choice_was_by_share_is_chosen_again_and_a_found_one_is_kept() {
        let temp = TempDb::open();
        score_by_four(&temp.db, [&[1], &[7, 7, 7], &[2, 2], &[7, 7, 7]]);
        insert_credited(&temp.db, "Found/1.flac", "Composer 0", "Found", None);
        insert_credited(&temp.db, "Found/2.flac", "Composer 1", "Found", None);
        temp.db.save_album_cover_if_missing("Found", "Composer 0", &[5]).expect("cover");
        temp.db.save_album_cover_if_missing("Score", album_credit::VARIOUS_ARTISTS, &[1]).expect("adopted");
        temp.db.save_album_cover_if_missing("Found", album_credit::VARIOUS_ARTISTS, &[6]).expect("found");
        temp.db.resolve_album_credits();
        assert_eq!(temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS), Some(vec![1]));

        temp.db.conn.pragma_update(None, "user_version", 2).expect("an older database");
        temp.db.run_staged_backfills().expect("stage 3");
        temp.db.resolve_album_credits();

        assert_eq!(temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS), Some(vec![7, 7, 7]));
        assert_eq!(temp.db.fetch_album_artwork("Found", album_credit::VARIOUS_ARTISTS), Some(vec![6]));
    }

    /// A cover is stored under each song's own performer, so an album shown under
    /// a name no song carries has to look there. Mirrors
    /// `testAnAlbumShownWithoutItsGuestsFindsTheCoverItsSongsStored`.
    #[test]
    fn an_album_shown_without_its_guests_finds_the_cover_its_songs_stored() {
        let temp = TempDb::open();
        for (album, artist) in [("Timber", "Pitbull feat. Ke$ha"), ("Timber (Deluxe)", "Pitbull"), ("Timber II", "Pitbull")] {
            insert_credited(&temp.db, &format!("{album}/1.flac"), artist, album, None);
        }
        temp.db.save_album_cover_if_missing("Timber II", "Pitbull", &[9, 9, 9, 9]).expect("another album's cover");
        assert_eq!(temp.db.fetch_album_artwork("Timber", "Pitbull"), None);

        temp.db.save_album_cover_if_missing("Timber", "Pitbull feat. Ke$ha", &[1, 2]).expect("the song's cover");
        assert_eq!(temp.db.fetch_album_artwork("Timber", "Pitbull"), Some(vec![1, 2]));

        temp.db.set_custom_cover(&[("Timber".into(), "Pitbull feat. Ke$ha".into())], &[7]).expect("the chosen cover");
        assert_eq!(temp.db.fetch_album_artwork("Timber", "Pitbull"), Some(vec![7]));
        assert_eq!(temp.db.fetch_album_artwork("Timber", "Kesha"), None);
    }

    /// Mirrors `testAnAlbumTitledInSignsStaysOffTheWantlistOnceItWasTakenOff`.
    #[test]
    fn an_album_titled_in_signs_stays_off_the_wantlist_once_it_was_taken_off() {
        let temp = TempDb::open();
        let stored = [
            ("album\u{0}edsheeran\u{0}\u{0}gap", "÷ (Deluxe)"),
            ("album\u{0}sigurros\u{0}", "( )"),
            ("album\u{0}edsheeran\u{0}x\u{0}gap", "x"),
            ("album\u{0}nobody\u{0}", ""),
            ("album\u{0}edsheeran\u{0}\u{0}top", "+ (Acoustic Version)"),
        ];
        for (key, title) in stored {
            temp.db
                .conn
                .execute(
                    "INSERT INTO wantlist (normKey, kind, title, artist, state, source, addedAt)
                     VALUES (?1, 'album', ?2, '', 'dismissed', 'gap', '2026-01-01 00:00:00.000')",
                    params![key, title],
                )
                .expect("a row");
        }
        temp.db.key_wantlist_albums_titled_in_signs().expect("keys");
        let keys: Vec<String> = temp
            .db
            .conn
            .prepare("SELECT normKey FROM wantlist ORDER BY id")
            .unwrap()
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(
            keys,
            [
                "album\u{0}edsheeran\u{0}÷\u{0}gap",
                "album\u{0}sigurros\u{0}()",
                "album\u{0}edsheeran\u{0}x\u{0}gap",
                "album\u{0}nobody\u{0}",
                "album\u{0}edsheeran\u{0}+\u{0}top",
            ]
        );
    }

    /// Ed Sheeran's "+", "÷" and "=" hold no letter or digit and once shared one
    /// empty key: the library showed them as one album, each could take
    /// another's cover, and Clean Up Library offered to write one title into them
    /// all. Mirrors `testAlbumsTitledInSignsStayApart`.
    #[test]
    fn albums_titled_in_signs_stay_apart() {
        let temp = TempDb::open();
        for (album, songs) in [("+", 2), ("÷", 1), ("÷ (Deluxe)", 3), ("=", 2), ("-", 1)] {
            for song in 1..=songs {
                insert_credited(&temp.db, &format!("{album}/{song}.flac"), "Ed Sheeran", album, None);
            }
        }
        let loaded = |editions: bool| {
            let mut albums: Vec<(String, usize)> = crate::library::load(&temp.db, editions)
                .albums
                .iter()
                .map(|album| (album.title.clone(), album.tracks.len()))
                .collect();
            albums.sort();
            albums
        };
        let named = |albums: &[(&str, usize)]| -> Vec<(String, usize)> {
            albums.iter().map(|(title, songs)| (title.to_string(), *songs)).collect()
        };
        assert_eq!(loaded(false), named(&[("+", 2), ("-", 1), ("=", 2), ("÷", 1), ("÷ (Deluxe)", 3)]));
        assert_eq!(loaded(true), named(&[("+", 2), ("-", 1), ("=", 2), ("÷ (Deluxe)", 4)]));
        let merges = crate::hygiene::consolidation_groups(&crate::library::load(&temp.db, false).albums);
        assert_eq!(
            merges.iter().map(|group| group.canonical_title.as_str()).collect::<Vec<_>>(),
            ["÷ (Deluxe)"],
            "only the two editions of one record are offered as one"
        );

        temp.db.save_album_cover_if_missing("+", "Ed Sheeran", &[1]).expect("a cover");
        assert_eq!(temp.db.fetch_album_artwork("=", "Ed Sheeran"), None);
        temp.db.save_album_cover_if_missing("÷", "Ed Sheeran", &[2]).expect("a cover");
        assert_eq!(temp.db.fetch_album_artwork("÷ (Deluxe)", "Ed Sheeran"), Some(vec![2]));
    }

    /// A cover enrichment fetches after the credits have already settled is
    /// still adopted: the pass that would carry it across writes no credit that
    /// run, and gating the adoption on that count left compilations permanently
    /// blank.
    #[test]
    fn a_cover_that_arrives_after_the_credits_is_still_adopted() {
        let temp = TempDb::open();
        for (index, artist) in ["Composer A", "Composer B"].iter().enumerate() {
            insert_credited(
                &temp.db,
                &format!("Late/{index}.flac"),
                artist,
                "Late",
                None,
            );
        }
        assert_eq!(temp.db.resolve_album_credits(), 2);
        assert_eq!(temp.db.resolve_album_credits(), 0);

        temp.db
            .save_album_cover_if_missing("Late", "Composer A", &[9, 9])
            .expect("late cover");
        assert_eq!(temp.db.resolve_album_credits(), 0);

        assert_eq!(
            temp.db.fetch_album_artwork("Late", album_credit::VARIOUS_ARTISTS),
            Some(vec![9, 9])
        );
    }

    /// Runs the adoption statement itself and reports whether it wrote a row,
    /// the ground truth `has_covers_to_adopt` has to predict without writing.
    fn adoption_writes_a_row(db: &Db) -> bool {
        let before = db.conn.total_changes();
        db.conn
            .execute(ADOPT_COVERS_FOR_CREDITED_RELEASES_SQL, [])
            .expect("adopt");
        db.conn.total_changes() > before
    }

    #[test]
    fn the_adoption_probe_predicts_exactly_when_the_adoption_writes() {
        let temp = TempDb::open();
        for (index, artist) in ["Composer A", "Composer B"].iter().enumerate() {
            insert_credited(&temp.db, &format!("Score/{index}.flac"), artist, "Score", None);
        }
        insert_credited(&temp.db, "Solo/0.flac", "Solo Artist", "Solo", None);
        temp.db.resolve_album_credits();

        assert!(!temp.db.has_covers_to_adopt());
        assert!(!adoption_writes_a_row(&temp.db));

        temp.db
            .save_album_cover_if_missing("Solo", "Solo Artist", &[7])
            .expect("solo cover");
        assert!(!temp.db.has_covers_to_adopt());
        assert!(!adoption_writes_a_row(&temp.db));

        temp.db
            .save_album_cover_if_missing("Score", "Composer A", &[1])
            .expect("member cover");
        assert!(temp.db.has_covers_to_adopt());
        assert!(adoption_writes_a_row(&temp.db));
        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![1])
        );
        assert!(!temp.db.has_covers_to_adopt());
        assert!(!adoption_writes_a_row(&temp.db));

        temp.db
            .save_album_cover_if_missing("Score", "Composer B", &[2])
            .expect("second member cover");
        assert!(!temp.db.has_covers_to_adopt());
        assert!(!adoption_writes_a_row(&temp.db));
        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![1])
        );
    }

    #[test]
    fn an_empty_credited_row_is_filled_by_the_probe_gated_pass() {
        let temp = TempDb::open();
        for (index, artist) in ["Composer A", "Composer B"].iter().enumerate() {
            insert_credited(&temp.db, &format!("Score/{index}.flac"), artist, "Score", None);
        }
        temp.db.resolve_album_credits();
        temp.db
            .conn
            .execute(
                "INSERT INTO albumInfo (title, artist) VALUES ('Score', ?1)",
                params![album_credit::VARIOUS_ARTISTS],
            )
            .expect("empty credited row");
        assert!(!temp.db.has_covers_to_adopt());

        temp.db
            .save_album_cover_if_missing("Score", "Composer B", &[5, 5])
            .expect("member cover");
        assert!(temp.db.has_covers_to_adopt());
        assert_eq!(temp.db.resolve_album_credits(), 0);
        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![5, 5])
        );
    }

    fn plan_vectors(
        consolidations: &[ConsolidationGroup],
        duplicates: &[DuplicateGroup],
    ) -> (
        Vec<AlbumRetitle>,
        Vec<KeeperUpdate>,
        Vec<AlbumInfoMerge>,
        Vec<String>,
    ) {
        let retitles = consolidations
            .iter()
            .flat_map(ConsolidationGroup::retitles)
            .collect();
        let merges = consolidations
            .iter()
            .map(|group| AlbumInfoMerge {
                canonical_title: group.canonical_title.clone(),
                canonical_artist: group.artist.clone(),
                variants: group
                    .variants
                    .iter()
                    .map(|variant| (variant.title.clone(), variant.artist.clone()))
                    .collect(),
            })
            .collect();
        let keeper_updates = duplicates
            .iter()
            .map(|group| KeeperUpdate {
                rel_path: group.keeper.rel_path.clone(),
                loved: group.loved,
                play_count: group.play_count,
            })
            .collect();
        let loser_rel_paths = duplicates
            .iter()
            .flat_map(|group| group.losers.iter().map(|loser| loser.rel_path.clone()))
            .collect();
        (retitles, keeper_updates, merges, loser_rel_paths)
    }

    /// A merge files every song of the other edition under the album, a guest's included, and keeps who performs it.
    #[test]
    fn cleanup_merges_a_duos_editions_whole_and_keeps_each_performer() {
        let temp = TempDb::open();
        let db = &temp.db;
        let duo = "Simon & Garfunkel";
        let guest = "Simon & Garfunkel feat. Percy Faith";
        for (path, title, artist, album) in [
            ("standard/01.flac", "America", duo, "Bookends"),
            ("standard/02.flac", "Overs", duo, "Bookends"),
            ("standard/03.flac", "Fakin' It", duo, "Bookends"),
            ("deluxe/04.flac", "Old Friends", "simon & garfunkel", "Bookends (Deluxe Edition)"),
            ("deluxe/05.flac", "You Don't Know", guest, "Bookends (Deluxe Edition)"),
        ] {
            insert(db, path, title, artist, album, 1, 200.0, "flac", Some(16), Some(44100));
        }
        let raw = library::load(db, false);
        let consolidations = hygiene::consolidation_groups(&raw.albums);
        assert_eq!(consolidations.len(), 1);
        assert_eq!(consolidations[0].artist, duo);
        let (retitles, keepers, merges, losers) = plan_vectors(&consolidations, &[]);
        db.apply_cleanup(&retitles, &keepers, &merges, &losers).expect("cleanup");

        let stored: std::collections::BTreeMap<String, (String, String)> = db
            .fetch_all_tracks()
            .into_iter()
            .map(|track| (track.rel_path, (track.album, track.artist)))
            .collect();
        for (path, performer) in [("standard/01.flac", duo), ("deluxe/04.flac", duo), ("deluxe/05.flac", guest)] {
            assert_eq!(stored[path], ("Bookends".to_string(), performer.to_string()), "{path}");
        }
        assert!(hygiene::consolidation_groups(&library::load(db, false).albums).is_empty());
    }

    /// A server's songs keep the album the server files them under: fusing editions rewrites only the
    /// songs in the music folder, since the next sync would undo a rewrite of a server's row anyway.
    #[test]
    fn cleanup_retitles_leave_server_songs_and_a_compilation_of_the_same_name_alone() {
        let temp = TempDb::open();
        let db = &temp.db;
        let deluxe = "Aurora (Deluxe Edition)";
        for path in ["aurora-deluxe/01.flac", "aurora-deluxe/02.flac", "sampler/07.flac", "remote://home/s1"] {
            insert(db, path, "Opening", "Aurora Band", deluxe, 1, 200.0, "flac", Some(16), Some(44100));
        }
        for (column, value, path) in [
            ("remoteServer", "home", "remote://home/s1"),
            ("albumArtist", "Aurora Band", "aurora-deluxe/02.flac"),
            ("albumArtist", "Various Artists", "sampler/07.flac"),
        ] {
            db.conn
                .execute(&format!("UPDATE tracks SET {column} = ?1 WHERE fileURL = ?2"), [value, path])
                .expect("mark the row");
        }
        let retitles = [AlbumRetitle {
            from_title: deluxe.into(),
            from_artist: "Aurora Band".into(),
            from_credit: "Aurora Band".into(),
            to_title: "Aurora".into(),
            to_artist: "Aurora Band".into(),
        }];
        db.apply_cleanup(&retitles, &[], &[], &[]).expect("cleanup");
        let album = |path: &str| -> String {
            db.conn
                .query_row("SELECT albumTitle FROM tracks WHERE fileURL = ?1", [path], |row| row.get(0))
                .expect("row")
        };
        assert_eq!(album("aurora-deluxe/01.flac"), "Aurora");
        assert_eq!(album("aurora-deluxe/02.flac"), "Aurora");
        assert_eq!(album("sampler/07.flac"), deluxe);
        assert_eq!(album("remote://home/s1"), deluxe);
    }

    /// End-to-end proof of the "Clean Up Library" apply path against a real
    /// on-disk SQLite database: a Deluxe edition folds into its standard release
    /// (title AND normalize-equal artist converging), and two exact-duplicate
    /// pairs collapse to their highest-fidelity keeper, atomically and
    /// idempotently.
    #[test]
    fn apply_cleanup_folds_editions_and_dedupes() {
        let temp = TempDb::open();
        let db = &temp.db;
        let root = std::env::temp_dir();

        insert(
            db,
            "aurora/01.flac",
            "Opening",
            "Aurora Band",
            "Aurora",
            1,
            200.0,
            "flac",
            Some(24),
            Some(96000),
        );
        insert(
            db,
            "aurora/02.flac",
            "Second",
            "Aurora Band",
            "Aurora",
            2,
            210.0,
            "flac",
            Some(24),
            Some(96000),
        );
        insert(
            db,
            "aurora/03.flac",
            "Third",
            "Aurora Band",
            "Aurora",
            3,
            220.0,
            "flac",
            Some(24),
            Some(96000),
        );
        insert(
            db,
            "aurora/04.flac",
            "Fourth",
            "Aurora Band",
            "Aurora",
            4,
            230.0,
            "flac",
            Some(24),
            Some(96000),
        );
        insert(
            db,
            "aurora-deluxe/01.flac",
            "Opening",
            "aurora band",
            "Aurora (Deluxe Edition)",
            1,
            200.5,
            "flac",
            Some(16),
            Some(44100),
        );
        insert(
            db,
            "aurora-deluxe/12.flac",
            "Bonus Cut",
            "aurora band",
            "Aurora (Deluxe Edition)",
            12,
            180.0,
            "flac",
            Some(16),
            Some(44100),
        );

        insert(
            db,
            "nova/01.flac",
            "Dusk",
            "Nova",
            "Nightfall",
            1,
            250.0,
            "flac",
            Some(24),
            Some(96000),
        );
        insert(
            db,
            "nova/01.mp3",
            "Dusk",
            "Nova",
            "Nightfall",
            1,
            250.0,
            "mp3",
            None,
            Some(44100),
        );

        db.set_play_count("aurora/01.flac", 5).expect("play count");
        db.set_play_count("aurora-deluxe/01.flac", 9)
            .expect("play count");
        db.set_loved("aurora-deluxe/01.flac", true, None)
            .expect("loved");
        db.set_play_count("nova/01.flac", 3).expect("play count");
        db.set_play_count("nova/01.mp3", 1).expect("play count");
        db.set_loved("nova/01.mp3", true, None).expect("loved");

        db.apply_album_enrichment(
            "Aurora (Deluxe Edition)",
            "aurora band",
            Some("2021"),
            Some("Dream Pop"),
            None,
            None,
            None,
        )
        .expect("seed variant albumInfo");
        let variant_key = job::key_album("Aurora (Deluxe Edition)", "aurora band");
        seed_state(
            db,
            &variant_key,
            Status::Satisfied,
            Fields::COVER.union(Fields::YEAR),
            1,
        );

        let raw = library::load(db, false);
        let consolidations = hygiene::consolidation_groups(&raw.albums);
        let duplicates = hygiene::find_duplicate_groups(&raw.tracks, &root);

        assert_eq!(consolidations.len(), 1, "one edition group");
        assert_eq!(
            consolidations[0].canonical_title, "Aurora",
            "standard is the fuller pressing"
        );
        assert_eq!(
            consolidations[0].artist, "Aurora Band",
            "canonical carries the clean artist spelling"
        );
        assert_eq!(consolidations[0].variants.len(), 1);
        assert_eq!(
            consolidations[0].variants[0].artist, "aurora band",
            "variant keeps its raw artist"
        );
        assert_eq!(
            duplicates.len(),
            2,
            "the shared track and the FLAC/MP3 pair"
        );

        let (retitles, keeper_updates, merges, losers) = plan_vectors(&consolidations, &duplicates);
        db.apply_cleanup(&retitles, &keeper_updates, &merges, &losers)
            .expect("apply cleanup");

        let tracks = db.fetch_all_tracks();
        let by_path = |rel: &str| tracks.iter().find(|t| t.rel_path == rel);

        assert!(
            !tracks.iter().any(|t| t.album == "Aurora (Deluxe Edition)"),
            "no track keeps the Deluxe title"
        );
        let bonus = by_path("aurora-deluxe/12.flac").expect("bonus track survives");
        assert_eq!(
            bonus.album, "Aurora",
            "bonus track retitled to the canonical album"
        );
        assert_eq!(
            bonus.artist, "Aurora Band",
            "bonus track artist converged to canonical"
        );

        assert!(
            by_path("aurora-deluxe/01.flac").is_none(),
            "Deluxe duplicate loser is gone"
        );
        assert!(
            by_path("nova/01.mp3").is_none(),
            "MP3 duplicate loser is gone"
        );

        let nova_keeper = by_path("nova/01.flac").expect("FLAC keeper survives");
        assert_eq!(
            nova_keeper.codec.as_deref(),
            Some("flac"),
            "the FLAC is kept"
        );
        assert_eq!(nova_keeper.play_count, 3, "keeper takes the max play count");
        assert!(nova_keeper.loved, "keeper takes the OR of loved");

        let aurora_keeper = by_path("aurora/01.flac").expect("Aurora keeper survives");
        assert_eq!(
            aurora_keeper.play_count, 9,
            "shared-track keeper takes the max play count"
        );
        assert!(
            aurora_keeper.loved,
            "shared-track keeper inherits loved from the loser"
        );

        let canonical_info = db
            .album_info_status("Aurora", "Aurora Band")
            .expect("canonical albumInfo exists");
        assert_eq!(
            canonical_info.year.as_deref(),
            Some("2021"),
            "variant year folded in"
        );
        assert_eq!(
            canonical_info.genre.as_deref(),
            Some("Dream Pop"),
            "variant genre folded in"
        );
        assert!(
            db.album_info_status("Aurora (Deluxe Edition)", "aurora band")
                .is_none(),
            "variant albumInfo row removed"
        );
        assert!(
            state_row(db, &variant_key).is_none(),
            "the folded edition's enrichment state is swept in the same transaction"
        );

        let after = library::load(db, false);
        assert!(
            hygiene::consolidation_groups(&after.albums).is_empty(),
            "re-running finds no edition to merge"
        );
        assert!(
            hygiene::find_duplicate_groups(&after.tracks, &root).is_empty(),
            "re-running finds no duplicates"
        );
    }

    #[test]
    fn marking_scrobbles_submitted_retires_exactly_the_given_ids_in_one_commit() {
        let temp = TempDb::open();
        let db = &temp.db;
        for offset in 0..3 {
            db.insert_scrobble("Song", "Artist", "Album", 1_700_000_000 + offset, 200, false)
                .expect("insert");
        }
        let pending = db.fetch_pending_scrobbles();
        assert_eq!(pending.len(), 3);

        db.mark_scrobbles_submitted(&[pending[0].id, pending[2].id])
            .expect("mark");
        db.mark_scrobbles_submitted(&[]).expect("nothing to mark");

        let remaining = db.fetch_pending_scrobbles();
        assert_eq!(remaining.len(), 1);
        assert_eq!(remaining[0].id, pending[1].id);
    }

    #[test]
    fn a_play_and_its_scrobble_commit_together_inside_one_transaction() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert_credited(db, "a.flac", "Artist", "Album", None);
        let outcome = db.in_transaction(|| {
            db.insert_scrobble("a", "Artist", "Album", 1_700_000_000, 200, false)
                .expect("scrobble");
            db.increment_play_count("a.flac").expect("play count");
            7
        });
        assert_eq!(outcome, 7);
        assert_eq!(db.fetch_pending_scrobbles().len(), 1);
        assert_eq!(db.fetch_all_tracks()[0].play_count, 1);
    }

    #[test]
    fn insert_scrobbles_batch_commits_all_rows() {
        let temp = TempDb::open();
        let db = &temp.db;
        assert_eq!(db.scrobble_count(), 0);

        let rows: Vec<(String, String, String, i64, i64, bool)> = (0..5)
            .map(|i| {
                (
                    format!("Track {i}"),
                    "Artist".to_string(),
                    "Album".to_string(),
                    1_700_000_000 + i as i64,
                    0,
                    true,
                )
            })
            .collect();
        assert_eq!(db.insert_scrobbles_batch(&rows).expect("batch insert"), 5);
        assert_eq!(db.scrobble_count(), 5);

        assert_eq!(db.insert_scrobbles_batch(&[]).expect("empty batch"), 0);
        assert_eq!(db.scrobble_count(), 5, "an empty batch is a no-op");
    }

    fn seed_scrobbles(db: &Db, plays: &[(&str, &str, i64, i64)]) {
        let rows: Vec<(String, String, String, i64, i64, bool)> = plays
            .iter()
            .map(|(title, artist, at, duration)| {
                (
                    title.to_string(),
                    artist.to_string(),
                    "Album".to_string(),
                    *at,
                    *duration,
                    true,
                )
            })
            .collect();
        db.insert_scrobbles_batch(&rows).expect("seed scrobbles");
    }

    #[test]
    fn scrobble_range_queries_read_only_what_the_range_holds() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed_scrobbles(
            db,
            &[
                ("Old", "A", 1_000_000_000, 100),
                ("Mid", "A", 1_700_000_000, 120),
                ("New", "B", 1_700_000_500, 180),
            ],
        );
        let since: Vec<String> = db
            .fetch_scrobble_rows_since(1_700_000_000)
            .into_iter()
            .map(|row| row.title)
            .collect();
        assert_eq!(
            since,
            vec!["Mid", "New"],
            "oldest first, the bound inclusive"
        );

        assert_eq!(
            db.scrobble_totals_between(1_700_000_000, 1_700_000_500),
            (1, 120),
            "the upper bound is exclusive"
        );
        assert_eq!(db.scrobble_totals_between(0, 2_000_000_000), (3, 400));

        assert_eq!(
            db.scrobble_times_before(1_700_000_500, 10),
            vec![1_700_000_000, 1_000_000_000],
            "newest first, strictly before the bound"
        );
        assert_eq!(
            db.scrobble_times_before(2_000_000_000, 1),
            vec![1_700_000_500]
        );
    }

    #[test]
    fn scrobble_counts_fold_case_and_honour_the_range() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed_scrobbles(
            db,
            &[
                ("Song", "Artist", 1_000_000_000, 0),
                ("Song", "Artist", 1_700_000_000, 0),
                ("SONG", "ARTIST", 1_700_000_100, 0),
                ("Other", "Artist", 1_700_000_200, 0),
            ],
        );
        let key = crate::recap::track_key("Song", "Artist");
        let all = db.scrobble_counts_since(None);
        assert_eq!(all.get(&key), Some(&3), "different casings are one song");
        let recent = db.scrobble_counts_since(Some(1_700_000_000));
        assert_eq!(recent.get(&key), Some(&2));
        assert_eq!(
            recent.get(&crate::recap::track_key("Other", "Artist")),
            Some(&1)
        );
    }

    #[test]
    fn recap_load_reads_a_period_without_the_older_history() {
        let temp = TempDb::open();
        let db = &temp.db;
        let now = chrono::TimeZone::with_ymd_and_hms(&chrono::Local, 2027, 1, 15, 12, 0, 0)
            .single()
            .expect("valid local time")
            .timestamp();
        let day = 86_400;
        seed_scrobbles(
            db,
            &[
                ("Undated", "A", 7, 60),
                ("Ancient", "A", now - 900 * day, 60),
                ("Prior", "A", now - 10 * day, 120),
                ("Prior", "A", now - 9 * day, 120),
                ("Now", "A", now - 3600, 180),
                ("Now", "B", now - 60, 180),
            ],
        );
        let week = crate::recap::load(db, crate::recap::Period::Week, now, &HashMap::new());
        assert_eq!(week.total_plays, 2);
        assert_eq!(week.total_minutes, 6);
        assert_eq!(
            week.previous,
            Some(crate::recap::PreviousTotals {
                plays: 2,
                minutes: 4
            })
        );
        assert_eq!(week.streak_days, 1);

        let all = crate::recap::load(db, crate::recap::Period::AllTime, now, &HashMap::new());
        assert_eq!(
            all.total_plays, 6,
            "All Time reads every row, undated included"
        );
        assert_eq!(all.previous, None);
        assert_eq!(
            all.heatmap.values().sum::<i64>(),
            5,
            "undated stays off the calendar"
        );
    }

    #[test]
    fn add_tracks_to_playlist_keeps_the_order_and_appends() {
        let temp = TempDb::open();
        let db = &temp.db;
        let id = db.create_playlist("Mix").expect("playlist");
        db.add_track_to_playlist(id, "first.flac").expect("first");
        let more: Vec<String> = ["c.flac", "a.flac", "b.flac"]
            .iter()
            .map(|s| s.to_string())
            .collect();
        db.add_tracks_to_playlist(id, &more).expect("batch");
        let order: Vec<String> = db
            .playlist_tracks(id)
            .into_iter()
            .map(|row| row.rel_path)
            .collect();
        assert_eq!(order, vec!["first.flac", "c.flac", "a.flac", "b.flac"]);
    }

    #[test]
    fn reconcile_backfills_play_counts_from_scrobbles() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert(
            db,
            "a/01.flac",
            "Loved Song",
            "The Band",
            "Record",
            1,
            200.0,
            "flac",
            Some(24),
            Some(96000),
        );
        insert(
            db,
            "a/02.flac",
            "Never Played",
            "The Band",
            "Record",
            2,
            210.0,
            "flac",
            Some(24),
            Some(96000),
        );

        let scrobbles: Vec<(String, String, String, i64, i64, bool)> =
            [1_700_000_100i64, 1_700_000_200, 1_700_000_300]
                .iter()
                .map(|ts| {
                    (
                        "Loved Song".to_string(),
                        "The Band".to_string(),
                        "Record".to_string(),
                        *ts,
                        0,
                        true,
                    )
                })
                .collect();
        db.insert_scrobbles_batch(&scrobbles)
            .expect("insert scrobbles");

        db.reconcile_play_counts_from_scrobbles();

        let tracks = db.fetch_all_tracks();
        let loved = tracks
            .iter()
            .find(|t| t.title == "Loved Song")
            .expect("track present");
        let never = tracks
            .iter()
            .find(|t| t.title == "Never Played")
            .expect("track present");
        assert_eq!(loved.play_count, 3, "reconciled to the scrobble count");
        assert_eq!(
            never.play_count, 0,
            "a track with no scrobbles is left untouched"
        );

        let last_played: Option<String> = db
            .conn
            .query_row(
                "SELECT lastPlayed FROM tracks WHERE title = 'Loved Song'",
                [],
                |row| row.get(0),
            )
            .expect("query lastPlayed");
        assert!(
            last_played.is_some(),
            "lastPlayed stamped from MAX(scrobble timestamp)"
        );
    }

    #[test]
    fn claim_download_wins_only_while_queued() {
        let temp = TempDb::open();
        let db = &temp.db;
        let id = db.insert_download("https://example.com/a").expect("insert");

        assert!(
            db.claim_download(id, "downloading"),
            "first claim of a queued row succeeds"
        );
        assert_eq!(db.download_status(id).as_deref(), Some("downloading"));
        assert!(
            !db.claim_download(id, "downloading"),
            "a second claim fails because the row is no longer queued"
        );

        let cancelled = db.insert_download("https://example.com/b").expect("insert");
        db.set_download_status(cancelled, "cancelled", None);
        assert!(
            !db.claim_download(cancelled, "downloading"),
            "a cancel that lands before pickup blocks the claim, so the worker skips it"
        );

        db.hold_download(cancelled, "Waiting for the drive");
        assert_eq!(db.download_status(cancelled).as_deref(), Some("cancelled"), "nor does it wait for anything");
        db.hold_download(id, "Waiting for the drive");
        let waiting = db.next_queued_download().expect("it is queued again");
        assert_eq!((waiting.id, waiting.error.as_deref()), (id, Some("Waiting for the drive")));
        assert_eq!(db.download_status(cancelled).as_deref(), Some("cancelled"));
    }

    #[test]
    fn expand_playlist_is_atomic() {
        let temp = TempDb::open();
        let db = &temp.db;
        let link = db
            .insert_download("https://example.com/list")
            .expect("insert");
        let entries = vec![
            (
                "https://example.com/1".to_string(),
                "One".to_string(),
                "Artist".to_string(),
                1,
            ),
            (
                "https://example.com/2".to_string(),
                "Two".to_string(),
                "Artist".to_string(),
                2,
            ),
        ];
        db.expand_playlist(link, &entries, "The List")
            .expect("expand");

        assert!(
            db.download_status(link).is_none(),
            "the link row is gone after expansion"
        );
        let rows = db.download_rows();
        assert_eq!(
            rows.len(),
            2,
            "one row per playlist entry, no leftover link row"
        );
        assert!(rows
            .iter()
            .all(|r| r.kind == "track" && r.status == "queued"));
        assert!(rows
            .iter()
            .any(|r| r.playlist_index == Some(1) && r.title.as_deref() == Some("One")));
    }

    fn seed_state(db: &Db, key: &str, status: Status, fields: Fields, attempts: i64) {
        let mut record = EnrichmentRecord::new(Scope::Album, key);
        record.status = status;
        record.fields = fields;
        record.attempts = attempts;
        record.version = Scope::Album.current_version();
        record.last_attempt_at = Some(Utc::now());
        db.upsert_enrichment_record(&record).expect("seed state");
    }

    fn state_row(db: &Db, key: &str) -> Option<EnrichmentRecord> {
        db.fetch_enrichment_record(Scope::Album, key)
    }

    /// The queue is a query, never a cursor. What it hands out has to follow the
    /// durable rows exactly, and `count_due` has to agree with it — the whole
    /// point of reading `remaining` from the database is that it cannot drift.
    #[test]
    fn due_queue_follows_the_durable_state() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert(
            db,
            "a/01.flac",
            "One",
            "Alpha",
            "First",
            1,
            100.0,
            "flac",
            Some(16),
            Some(44100),
        );
        insert(
            db,
            "b/01.flac",
            "Two",
            "Beta",
            "Second",
            1,
            100.0,
            "flac",
            Some(16),
            Some(44100),
        );
        let now = Utc::now();
        let version = Scope::Album.current_version();

        assert_eq!(
            db.due_album_keys(version, now, 10).len(),
            2,
            "an album with no state row is due"
        );
        assert_eq!(
            db.count_due(Scope::Album, version, now),
            2,
            "the count agrees with the queue"
        );
        assert_eq!(
            db.due_artist_names(Scope::Artist.current_version(), now, 10),
            vec!["Alpha".to_string(), "Beta".to_string()],
            "artists are their own queue, in name order"
        );

        seed_state(
            db,
            &job::key_album("First", "Alpha"),
            Status::Satisfied,
            Fields::required(Scope::Album),
            1,
        );
        assert_eq!(
            db.due_album_keys(version, now, 10),
            vec![("Second".to_string(), "Beta".to_string())],
            "a satisfied album leaves the queue"
        );
        assert_eq!(db.count_due(Scope::Album, version, now), 1);

        seed_state(
            db,
            &job::key_album("Second", "Beta"),
            Status::Exhausted,
            Fields::NONE,
            4,
        );
        assert!(
            db.due_album_keys(version, now, 10).is_empty(),
            "a terminal album leaves the queue"
        );
        assert_eq!(db.count_due(Scope::Album, version, now), 0);
        assert_eq!(db.count_exhausted(Scope::Album), 1);
        assert_eq!(
            db.exhausted_entities(Scope::Album).len(),
            1,
            "the report lists it"
        );
    }

    #[test]
    fn a_photo_that_may_be_somebody_elses_is_looked_up_once_more_and_stays_until_the_answer() {
        let temp = TempDb::open();
        let db = &temp.db;
        let deezer = "https://cdn-images.dzcdn.net/images/artist/abc/1000x1000-000000-80-0-0.jpg";
        let kept = [("Alpha", Some(deezer)), ("Beta", Some("https://example.org/beta.jpg")), ("Gamma", Some(deezer)), ("Delta", None)];
        for (index, (name, photo)) in kept.into_iter().enumerate() {
            insert(db, &format!("{name}/01.flac"), "Song", name, "Album", index as i32 + 1, 100.0, "flac", Some(16), Some(44100));
            db.upsert_artist_info(name, None, photo, None).expect("artist");
            let mut record = EnrichmentRecord::new(Scope::Artist, job::key_artist(name));
            record.version = 1;
            record.status = if photo.is_some() { Status::Satisfied } else { Status::Exhausted };
            record.fields = if photo.is_some() { Fields::ARTIST_IMAGE } else { Fields::NONE };
            db.upsert_enrichment_record(&record).expect("record");
        }
        let due = || db.due_artist_names(Scope::Artist.current_version(), Utc::now(), 10);
        assert_eq!(due(), ["Delta"]);
        db.conn.execute(job::DOUBT_PORTRAITS_SQL, []).expect("doubt");
        assert_eq!(due(), ["Alpha", "Delta", "Gamma"]);
        assert_eq!(db.artist_image_url("Alpha").as_deref(), Some(deezer));

        let settle = |name: &str, photo: Option<&str>, failure: Option<job::Failure>| {
            let mut record = db.fetch_enrichment_record(Scope::Artist, &job::key_artist(name)).expect("record");
            let found = if photo.is_some() { Fields::ARTIST_IMAGE } else { Fields::NONE };
            job::apply(&mut record, Scope::Artist, found, failure, Utc::now());
            db.commit_artist_enrichment(name, None, photo, None, &record).expect("commit");
        };
        settle("Alpha", None, Some(job::Failure::RateLimited));
        assert_eq!(db.artist_image_url("Alpha").as_deref(), Some(deezer));
        settle("Alpha", None, Some(job::Failure::NotFound));
        assert_eq!(db.artist_image_url("Alpha"), None);
        settle("Gamma", Some("https://example.org/gamma.jpg"), None);
        assert_eq!(db.artist_image_url("Gamma").as_deref(), Some("https://example.org/gamma.jpg"));
        assert_eq!(due(), ["Delta"]);
    }

    #[test]
    fn what_a_busy_source_put_off_is_unfinished_and_says_when_to_look_again() {
        let temp = TempDb::open();
        let db = &temp.db;
        for (file, album) in [("a/01.flac", "First"), ("b/01.flac", "Second"), ("c/01.flac", "Third")] {
            insert(db, file, "Song", "Alpha", album, 1, 100.0, "flac", Some(16), Some(44100));
        }
        let began = job::decode_timestamp("2026-08-21T12:00:00Z").expect("a moment");
        let version = Scope::Album.current_version();
        assert_eq!(db.next_deferred_enrichment(began), None);
        let attempt = |album: &str, failure, minutes: i64| {
            let mut record = EnrichmentRecord::new(Scope::Album, job::key_album(album, "Alpha"));
            job::apply(&mut record, Scope::Album, Fields::COVER, Some(failure), began + chrono::Duration::minutes(minutes));
            db.upsert_enrichment_record(&record).expect("attempt");
        };
        attempt("First", job::Failure::RateLimited, 2);
        attempt("Second", job::Failure::RateLimited, 1);
        attempt("Third", job::Failure::NotFound, 0);
        attempt("No longer here", job::Failure::RateLimited, -60);

        assert_eq!(db.next_deferred_enrichment(began), Some(began + chrono::Duration::minutes(16)));
        assert_eq!(db.count_due(Scope::Album, version, began), 0);
        assert_eq!(db.count_unfinished(Scope::Album), 3);
        seed_state(db, &job::key_album("Third", "Alpha"), Status::Exhausted, Fields::COVER, 4);
        assert_eq!(db.count_unfinished(Scope::Album), 2);
        assert_eq!(db.next_deferred_enrichment(began + chrono::Duration::minutes(30)), None);
    }

    #[test]
    fn library_debut_round_trips() {
        let temp = TempDb::open();
        let db = &temp.db;
        assert!(
            db.library_debut().is_none(),
            "no debut until a build produces one"
        );

        let summary = DebutSummary {
            track_count: 2847,
            album_count: 214,
            artist_count: 38,
            covers_resolved: 191,
            albums_dated: 168,
            ai_cleaned_tracks: 0,
            lossless_track_count: 2619,
            average_bitrate: 1984,
            total_duration_seconds: 1_656_000.0,
            completed_at: Utc::now(),
        };
        db.save_library_debut(&summary).expect("save debut");

        let stored = db.library_debut().expect("debut present");
        assert_eq!(stored.track_count, 2847);
        assert_eq!(stored.covers_resolved, 191);
        assert_eq!(stored.average_bitrate, 1984);
        assert_eq!(
            stored.completed_at.timestamp(),
            summary.completed_at.timestamp(),
            "the completion instant survives the round trip"
        );
    }

    /// The build writes the row, and Act III overwrites it with what the reader
    /// actually saw. Without the upsert the card's covers — every one the job
    /// fetched during Act II — would be lost to the build-time figures.
    #[test]
    fn saving_the_debut_twice_keeps_the_later_figures() {
        let temp = TempDb::open();
        let db = &temp.db;
        let mut summary = DebutSummary {
            track_count: 2847,
            album_count: 214,
            artist_count: 38,
            covers_resolved: 61,
            albums_dated: 40,
            ai_cleaned_tracks: 0,
            lossless_track_count: 2619,
            average_bitrate: 1984,
            total_duration_seconds: 1_656_000.0,
            completed_at: Utc::now(),
        };
        db.save_library_debut(&summary).expect("save build figures");

        summary.covers_resolved = 191;
        summary.albums_dated = 168;
        db.save_library_debut(&summary).expect("save card figures");

        let stored = db.library_debut().expect("debut present");
        assert_eq!(stored.covers_resolved, 191);
        assert_eq!(stored.albums_dated, 168);
    }

    /// A vanished album must not keep a durable row claiming it is settled —
    /// otherwise a folder that comes back (or an AI retitle, which changes the
    /// key) inherits the wrong verdict.
    #[test]
    fn orphan_sweep_drops_removed_albums() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert(
            db,
            "keep/01.flac",
            "Kept",
            "Stayer",
            "Stays",
            1,
            100.0,
            "flac",
            Some(16),
            Some(44100),
        );
        insert(
            db,
            "gone/01.flac",
            "Left",
            "Leaver",
            "Leaves",
            1,
            100.0,
            "flac",
            Some(16),
            Some(44100),
        );
        let kept_key = job::key_album("Stays", "Stayer");
        let gone_key = job::key_album("Leaves", "Leaver");
        seed_state(
            db,
            &kept_key,
            Status::Satisfied,
            Fields::COVER.union(Fields::YEAR),
            1,
        );
        seed_state(
            db,
            &gone_key,
            Status::Satisfied,
            Fields::COVER.union(Fields::YEAR),
            1,
        );

        let mut gone = db.fetch_relative_paths();
        assert!(gone.remove("keep/01.flac"));
        let removed = db.delete_missing_songs(&Vec::from_iter(gone)).expect("delete");

        assert_eq!(
            removed, 1,
            "exactly the track that left the disk is deleted"
        );
        assert!(
            state_row(db, &kept_key).is_some(),
            "a surviving album keeps its verdict"
        );
        assert!(
            state_row(db, &gone_key).is_none(),
            "the departed album's enrichment state is swept in the same transaction"
        );
    }

    #[test]
    fn a_scan_over_an_unchanged_disk_still_sweeps_state_a_deletion_left_dangling() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert(db, "keep/01.flac", "Kept", "Stayer", "Stays", 1, 100.0, "flac", Some(16), Some(44100));
        let kept_key = job::key_album("Stays", "Stayer");
        let dangling_key = job::key_album("Deleted", "Elsewhere");
        for key in [&kept_key, &dangling_key] {
            seed_state(db, key, Status::Satisfied, Fields::COVER.union(Fields::YEAR), 1);
        }
        assert!(db.has_orphans_to_sweep());

        assert_eq!(db.delete_missing_songs(&[]).expect("sweep"), 0);

        assert!(state_row(db, &kept_key).is_some());
        assert!(state_row(db, &dangling_key).is_none());
        assert!(!db.has_orphans_to_sweep());
    }

    /// The bug this kills: one offline pass used to stamp `lastFetched` on every
    /// queued album, writing all of them off for the length of the retry window.
    /// All scheduling now lives in `enrichmentState`.
    #[test]
    fn apply_album_enrichment_no_longer_stamps_last_fetched() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert(
            db,
            "a/01.flac",
            "One",
            "Band",
            "Record",
            1,
            100.0,
            "flac",
            Some(16),
            Some(44100),
        );

        db.apply_album_enrichment("Record", "Band", Some("1994"), None, None, None, None)
            .expect("apply enrichment");

        let (year, last_fetched): (Option<String>, Option<String>) = db
            .conn
            .query_row(
                "SELECT year, lastFetched FROM albumInfo WHERE title = 'Record' AND artist = 'Band'",
                [],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .expect("albumInfo row");
        assert_eq!(year.as_deref(), Some("1994"), "the missing year is filled");
        assert!(
            last_fetched.is_none(),
            "no retry stamp is written to albumInfo"
        );

        db.apply_album_enrichment(
            "Record",
            "Band",
            Some("2001"),
            Some("Jazz"),
            None,
            None,
            None,
        )
        .expect("apply enrichment again");
        let year: Option<String> = db
            .conn
            .query_row(
                "SELECT year FROM albumInfo WHERE title = 'Record' AND artist = 'Band'",
                [],
                |row| row.get(0),
            )
            .expect("albumInfo row");
        assert_eq!(
            year.as_deref(),
            Some("1994"),
            "fill-missing never overwrites what is there"
        );
    }

    /// "Try Again" means exactly the entities that gave up, and it must not
    /// throw away the fields they did resolve — a retry chases the gap only.
    #[test]
    fn reset_exhausted_requeues_only_terminal_rows() {
        let temp = TempDb::open();
        let db = &temp.db;
        seed_state(db, "pending", Status::Pending, Fields::NONE, 0);
        seed_state(db, "partial", Status::Partial, Fields::COVER, 2);
        seed_state(
            db,
            "satisfied",
            Status::Satisfied,
            Fields::COVER.union(Fields::YEAR),
            1,
        );
        seed_state(db, "exhausted", Status::Exhausted, Fields::COVER, 4);

        assert_eq!(db.count_exhausted(Scope::Album), 1);
        let revived = db.reset_exhausted(Scope::Album);
        assert_eq!(revived, 1, "only the terminal row re-enters the queue");
        assert_eq!(db.count_exhausted(Scope::Album), 0);

        let revived_row = state_row(db, "exhausted").expect("row survives the reset");
        assert_eq!(revived_row.status, Status::Pending);
        assert_eq!(revived_row.attempts, 0, "the ladder starts over");
        assert!(revived_row.next_eligible_at.is_none());
        assert!(revived_row.last_failure.is_none());
        assert_eq!(
            revived_row.fields,
            Fields::COVER,
            "partial resolution is preserved"
        );

        assert_eq!(
            state_row(db, "partial").expect("row").attempts,
            2,
            "a backing-off row is untouched"
        );
        assert_eq!(
            state_row(db, "satisfied").expect("row").status,
            Status::Satisfied
        );
        assert_eq!(
            state_row(db, "pending").expect("row").status,
            Status::Pending
        );
    }

    fn keys(pairs: &[(&str, &str)]) -> Vec<(String, String)> {
        pairs
            .iter()
            .map(|(title, artist)| (title.to_string(), artist.to_string()))
            .collect()
    }

    fn custom_cover_column(temp: &TempDb, title: &str, artist: &str) -> Option<Vec<u8>> {
        temp.db
            .conn
            .query_row(
                "SELECT customCoverData FROM albumInfo WHERE title = ?1 AND artist = ?2",
                params![title, artist],
                |row| row.get::<_, Option<Vec<u8>>>(0),
            )
            .optional()
            .expect("query")
            .flatten()
    }

    #[test]
    fn a_chosen_cover_outranks_the_embedded_one_and_resetting_brings_the_original_back() {
        let temp = TempDb::open();
        let both = keys(&[("Record", "Band"), ("Record", "Guest")]);
        temp.db
            .save_album_cover_if_missing("Record", "Band", &[1, 1])
            .expect("embedded cover");
        assert_eq!(
            temp.db.fetch_album_artwork("Record", "Band"),
            Some(vec![1, 1])
        );
        assert!(!temp.db.has_custom_cover(&both));

        temp.db.set_custom_cover(&both, &[7, 7, 7]).expect("save");
        assert_eq!(
            temp.db.fetch_album_artwork("Record", "Band"),
            Some(vec![7, 7, 7]),
            "the chosen cover wins on a key that already had one"
        );
        assert_eq!(
            temp.db.fetch_album_artwork("Record", "Guest"),
            Some(vec![7, 7, 7]),
            "and a key that had no row at all gets one"
        );
        assert!(temp.db.has_custom_cover(&both));
        assert!(temp.db.has_custom_cover(&keys(&[("Record", "Guest")])));

        temp.db.clear_custom_cover(&both).expect("reset");
        assert_eq!(
            temp.db.fetch_album_artwork("Record", "Band"),
            Some(vec![1, 1]),
            "the original returns"
        );
        assert!(temp.db.fetch_album_artwork("Record", "Guest").is_none());
        assert!(!temp.db.has_custom_cover(&both));
    }

    #[test]
    fn a_release_folded_from_its_discs_finds_the_cover_stored_under_a_disc_title() {
        let temp = TempDb::open();
        temp.db
            .save_album_cover_if_missing("Score (Disc 2)", album_credit::VARIOUS_ARTISTS, &[5, 5])
            .expect("disc cover");

        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![5, 5]),
            "the folded title asks for the release, not one disc's spelling"
        );
        assert!(
            temp.db.fetch_album_artwork("Other", album_credit::VARIOUS_ARTISTS).is_none(),
            "another release does not borrow it"
        );
    }

    #[test]
    fn saving_a_cover_again_replaces_it_on_every_key() {
        let temp = TempDb::open();
        let both = keys(&[("Record", "Band"), ("Record", "Guest")]);
        temp.db.set_custom_cover(&both, &[1]).expect("first");
        temp.db.set_custom_cover(&both, &[2, 2]).expect("second");
        for (title, artist) in &both {
            assert_eq!(
                custom_cover_column(&temp, title, artist),
                Some(vec![2, 2])
            );
        }
    }

    #[test]
    fn a_chosen_cover_survives_hoisting_enrichment_and_a_rescan() {
        let temp = TempDb::open();
        temp.db
            .set_custom_cover(&keys(&[("Record", "Band")]), &[9, 9, 9])
            .expect("save");

        temp.db
            .save_album_cover_if_missing("Record", "Band", &[1])
            .expect("a later hoist");
        temp.db
            .apply_album_enrichment(
                "Record",
                "Band",
                Some("2020"),
                Some("rock"),
                Some("https://example.invalid/cover.jpg"),
                Some(&[2, 2]),
                Some("mbid"),
            )
            .expect("enrichment writes a cover");
        temp.db
            .insert_track(&NewTrack {
                rel_path: "Record/01.flac".into(),
                title: "One".into(),
                artist: "Band".into(),
                album: "Record".into(),
                album_artist: None,
                track_number: 1,
                duration: 100.0,
                codec: Some("FLAC".into()),
                bit_depth: Some(16),
                sample_rate: Some(44100),
                channels: Some(2),
                artwork: Some(vec![3, 3, 3, 3]),
                signature: None,
                fingerprint: None,
                tagged: Default::default(),
            })
            .expect("a rescan re-inserts the track and hoists its art");

        assert_eq!(
            temp.db.fetch_album_artwork("Record", "Band"),
            Some(vec![9, 9, 9])
        );
        assert_eq!(
            custom_cover_column(&temp, "Record", "Band"),
            Some(vec![9, 9, 9])
        );
        let status = temp.db.album_info_status("Record", "Band").expect("row");
        assert_eq!(status.year.as_deref(), Some("2020"), "enrichment still fills the rest");
    }

    #[test]
    fn credit_adoption_neither_overwrites_nor_erases_a_chosen_cover() {
        let temp = TempDb::open();
        for (index, artist) in ["Composer A", "Composer B", "Composer C"].iter().enumerate() {
            insert_credited(&temp.db, &format!("Score/{index}.flac"), artist, "Score", None);
        }
        temp.db
            .save_album_cover_if_missing("Score", "Composer B", &[1, 2, 3])
            .expect("hoist");
        temp.db
            .set_custom_cover(
                &keys(&[("Score", "Various Artists"), ("Score", "Composer B")]),
                &[8, 8],
            )
            .expect("save");

        temp.db.resolve_album_credits();
        temp.db.resolve_album_credits();

        assert_eq!(
            temp.db.fetch_album_artwork("Score", album_credit::VARIOUS_ARTISTS),
            Some(vec![8, 8]),
            "the credited release keeps the chosen cover"
        );
        assert_eq!(
            custom_cover_column(&temp, "Score", "Composer B"),
            Some(vec![8, 8])
        );
        assert_eq!(
            temp.db.fetch_album_artwork("Score", "Composer A"),
            None,
            "a performer the person never keyed gets no cover from it"
        );
    }

    #[test]
    fn a_chosen_cover_on_a_folded_edition_moves_to_the_canonical_album() {
        let temp = TempDb::open();
        temp.db
            .set_custom_cover(&keys(&[("Aurora (Deluxe Edition)", "aurora band")]), &[5, 5])
            .expect("save on the variant");
        temp.db
            .apply_cleanup(
                &[],
                &[],
                &[AlbumInfoMerge {
                    canonical_title: "Aurora".into(),
                    canonical_artist: "Aurora Band".into(),
                    variants: vec![("Aurora (Deluxe Edition)".into(), "aurora band".into())],
                }],
                &[],
            )
            .expect("cleanup");
        assert_eq!(
            temp.db.fetch_album_artwork("Aurora", "Aurora Band"),
            Some(vec![5, 5])
        );

        temp.db
            .set_custom_cover(&keys(&[("Aurora (Reissue)", "aurora band")]), &[6])
            .expect("save on another variant");
        temp.db
            .apply_cleanup(
                &[],
                &[],
                &[AlbumInfoMerge {
                    canonical_title: "Aurora".into(),
                    canonical_artist: "Aurora Band".into(),
                    variants: vec![("Aurora (Reissue)".into(), "aurora band".into())],
                }],
                &[],
            )
            .expect("cleanup again");
        assert_eq!(
            temp.db.fetch_album_artwork("Aurora", "Aurora Band"),
            Some(vec![5, 5]),
            "a canonical album keeps the cover it already had"
        );
    }

    #[test]
    fn a_library_from_before_custom_covers_gains_the_column_and_keeps_its_art() {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!(
            "flaccy-legacy-test-{}-{unique}.sqlite",
            std::process::id()
        ));
        remove_all(&path);
        {
            let legacy = Connection::open(&path).expect("legacy db");
            legacy
                .execute_batch(
                    "CREATE TABLE albumInfo (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        title TEXT NOT NULL,
                        artist TEXT NOT NULL,
                        coverArtURL TEXT,
                        coverArtData BLOB,
                        musicBrainzID TEXT,
                        year TEXT,
                        genre TEXT,
                        lastFetched DATETIME,
                        UNIQUE(title, artist)
                    );
                    INSERT INTO albumInfo (title, artist, coverArtData)
                    VALUES ('Old', 'Band', x'0102');",
                )
                .expect("legacy schema");
        }
        let db = Db::open(&path).expect("migrates");
        assert_eq!(db.fetch_album_artwork("Old", "Band"), Some(vec![1, 2]));
        db.set_custom_cover(&keys(&[("Old", "Band")]), &[4])
            .expect("the column exists");
        assert_eq!(db.fetch_album_artwork("Old", "Band"), Some(vec![4]));
        drop(db);
        let reopened = Db::open(&path).expect("a second open is a no-op");
        assert_eq!(reopened.fetch_album_artwork("Old", "Band"), Some(vec![4]));
        drop(reopened);
        remove_all(&path);
    }

    fn recovery_dir(name: &str) -> PathBuf {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let dir = std::env::temp_dir().join(format!("flaccy-recovery-{name}-{}-{unique}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("temp dir");
        dir
    }

    fn aside_files(dir: &Path) -> Vec<PathBuf> {
        std::fs::read_dir(dir)
            .expect("list")
            .filter_map(|entry| entry.ok().map(|entry| entry.path()))
            .filter(|path| path.to_string_lossy().contains(".corrupt-"))
            .collect()
    }

    #[test]
    fn a_damaged_file_is_moved_aside_for_a_fresh_library() {
        let dir = recovery_dir("damaged");
        let path = dir.join("library.sqlite");
        let garbage = "not a database ".repeat(512).into_bytes();
        std::fs::write(&path, &garbage).expect("write garbage");
        Db::open_with_recovery(&path).expect("a fresh library opens");
        let aside = aside_files(&dir);
        assert_eq!(aside.len(), 1);
        assert_eq!(std::fs::read(&aside[0]).expect("read aside"), garbage);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[cfg(unix)]
    #[test]
    fn a_library_that_cannot_be_opened_is_left_where_it_is() {
        use std::os::unix::fs::PermissionsExt;
        let dir = recovery_dir("unreadable");
        let path = dir.join("library.sqlite");
        drop(Db::open(&path).expect("first open migrates"));
        let before = std::fs::read(&path).expect("read");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o000)).expect("chmod");
        let refused = Db::open_with_recovery(&path).is_err();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).expect("chmod back");
        assert!(refused, "an unreadable library is an error, not a fresh start");
        assert!(aside_files(&dir).is_empty());
        assert_eq!(std::fs::read(&path).expect("read"), before);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_corruption_and_not_a_database_count_as_damage() {
        let failure = |code: i32| rusqlite::Error::SqliteFailure(rusqlite::ffi::Error::new(code), None);
        assert!(is_damaged(&failure(rusqlite::ffi::SQLITE_CORRUPT)));
        assert!(is_damaged(&failure(rusqlite::ffi::SQLITE_NOTADB)));
        for code in [
            rusqlite::ffi::SQLITE_CANTOPEN,
            rusqlite::ffi::SQLITE_PERM,
            rusqlite::ffi::SQLITE_AUTH,
            rusqlite::ffi::SQLITE_IOERR,
            rusqlite::ffi::SQLITE_FULL,
            rusqlite::ffi::SQLITE_BUSY,
            rusqlite::ffi::SQLITE_READONLY,
            rusqlite::ffi::SQLITE_ERROR,
        ] {
            assert!(!is_damaged(&failure(code)), "code {code}");
        }
        assert!(!is_damaged(&rusqlite::Error::InvalidQuery));
    }

    #[test]
    fn a_database_recreated_at_the_same_path_is_migrated_again() {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!(
            "flaccy-recreate-test-{}-{unique}.sqlite",
            std::process::id()
        ));
        remove_all(&path);
        drop(Db::open(&path).expect("first open migrates"));
        remove_all(&path);

        let db = Db::open(&path).expect("the recreated file migrates too");
        insert_credited(&db, "a.flac", "Artist", "Album", None);
        assert_eq!(db.fetch_relative_paths().len(), 1);
        drop(db);
        remove_all(&path);
    }

    #[test]
    fn every_connection_carries_the_tuned_pragmas() {
        let temp = TempDb::open();
        let pragma = |name: &str| -> i64 {
            temp.db
                .conn
                .query_row(&format!("PRAGMA {name}"), [], |row| row.get(0))
                .expect("pragma")
        };
        assert_eq!(pragma("synchronous"), 1);
        assert_eq!(pragma("cache_size"), -32768);
        assert_eq!(pragma("temp_store"), 2);
        assert_eq!(pragma("foreign_keys"), 1);
    }

    #[test]
    fn a_playlist_cover_is_stored_read_through_the_reserved_key_and_cleared() {
        let temp = TempDb::open();
        let id = temp.db.create_playlist("Road Trip").expect("playlist");
        let other = temp.db.create_playlist("Gym").expect("playlist");
        assert!(!temp.db.has_playlist_cover(id));
        assert_eq!(temp.db.playlist_cover(id), None);

        temp.db.set_playlist_cover(id, &[3, 1, 4]).expect("save");
        let title = flaccy_shared::playlist_cover::title_for(id);
        let artist = flaccy_shared::playlist_cover::ARTIST;
        assert_eq!(temp.db.fetch_album_artwork(&title, artist), Some(vec![3, 1, 4]));
        assert!(temp.db.has_playlist_cover(id));
        assert!(!temp.db.has_playlist_cover(other), "another playlist is untouched");

        temp.db.rename_playlist(id, "Road Trip 2").expect("rename");
        assert_eq!(temp.db.playlist_cover(id), Some(vec![3, 1, 4]), "a rename keeps the cover");

        temp.db.clear_playlist_cover(id).expect("clear");
        assert_eq!(temp.db.fetch_album_artwork(&title, artist), None);
        assert!(!temp.db.has_playlist_cover(id));
    }

    #[test]
    fn a_playlist_key_never_answers_for_an_album_and_an_album_never_for_a_playlist() {
        let temp = TempDb::open();
        let id = temp.db.create_playlist("Mix").expect("playlist");
        temp.db.set_playlist_cover(id, &[9]).expect("save");
        temp.db
            .set_custom_cover(&keys(&[("playlist:1", "Band")]), &[7])
            .expect("album save");
        assert_eq!(temp.db.fetch_album_artwork("playlist:1", "Band"), Some(vec![7]));
        assert_eq!(
            temp.db.fetch_album_artwork(
                &flaccy_shared::playlist_cover::title_for(id),
                flaccy_shared::playlist_cover::ARTIST
            ),
            Some(vec![9])
        );
    }

    #[test]
    fn deleting_a_playlist_takes_its_cover_with_it() {
        let temp = TempDb::open();
        let id = temp.db.create_playlist("Gone").expect("playlist");
        temp.db.set_playlist_cover(id, &[1]).expect("save");
        temp.db.delete_playlist(id).expect("delete");
        assert_eq!(temp.db.playlist_cover(id), None);
    }

    #[test]
    fn a_library_from_before_playlist_covers_gains_the_column() {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!(
            "flaccy-legacy-playlist-test-{}-{unique}.sqlite",
            std::process::id()
        ));
        remove_all(&path);
        {
            let legacy = Connection::open(&path).expect("legacy db");
            legacy
                .execute_batch(
                    "CREATE TABLE playlists (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        name TEXT NOT NULL,
                        createdAt DATETIME NOT NULL
                    );
                    INSERT INTO playlists (name, createdAt) VALUES ('Old', 0);",
                )
                .expect("legacy schema");
        }
        let db = Db::open(&path).expect("migrates");
        let id = db.fetch_playlists()[0].id;
        db.set_playlist_cover(id, &[5]).expect("the column exists");
        assert_eq!(db.playlist_cover(id), Some(vec![5]));
        drop(db);
        let reopened = Db::open(&path).expect("a second open is a no-op");
        assert_eq!(reopened.playlist_cover(id), Some(vec![5]));
        drop(reopened);
        remove_all(&path);
    }

    fn new_track(rel_path: &str, title: &str, album: &str) -> NewTrack {
        NewTrack {
            rel_path: rel_path.to_string(),
            title: title.to_string(),
            artist: "Artist".to_string(),
            album: album.to_string(),
            album_artist: None,
            track_number: 1,
            duration: 100.0,
            codec: Some("WAV".to_string()),
            bit_depth: Some(16),
            sample_rate: Some(8000),
            channels: Some(1),
            artwork: None,
            signature: Some(FileSignature {
                size: 10,
                modified_ms: 20,
            }),
            fingerprint: Some("sha256:one".to_string()),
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

    #[test]
    fn a_song_takes_its_new_tags_while_somebody_else_writes() {
        use std::sync::atomic::{AtomicBool, Ordering};
        let temp = TempDb::open();
        temp.db.insert_track(&new_track("a.wav", "Song", "Album")).unwrap();
        temp.db.insert_track(&new_track("b.wav", "Other", "Album")).unwrap();
        let is_over = AtomicBool::new(false);
        std::thread::scope(|scope| {
            scope.spawn(|| {
                let lookup = Db::open(&temp.path).unwrap();
                while !is_over.load(Ordering::SeqCst) {
                    lookup.increment_play_count("b.wav").unwrap();
                    std::thread::yield_now();
                }
            });
            let retagged = |number| temp.db.refresh_track_in_place(&new_track("a.wav", &format!("Take {number}"), "Album"));
            let refused = (0..200).filter(|number| retagged(*number).is_err()).count();
            is_over.store(true, Ordering::SeqCst);
            assert_eq!(refused, 0, "of 200");
        });
    }

    #[test]
    fn a_first_index_baselines_the_file_at_revision_one() {
        let temp = TempDb::open();
        temp.db.insert_track(&new_track("a.wav", "Song", "Album")).unwrap();
        let stored = temp.db.fetch_stored_versions().remove("a.wav").expect("version");
        assert_eq!(
            stored,
            StoredVersion {
                signature: Some(FileSignature {
                    size: 10,
                    modified_ms: 20
                }),
                fingerprint: Some("sha256:one".to_string()),
                revision: 1,
                revised_at: None,
            }
        );
    }

    #[test]
    fn refreshing_in_place_keeps_the_id_and_the_playlist_row() {
        let temp = TempDb::open();
        temp.db.insert_track(&new_track("a.wav", "Song", "Album")).unwrap();
        let id = id_of(&temp.db, "a.wav");
        let playlist = temp.db.create_playlist("Mixes").unwrap();
        temp.db.add_track_to_playlist(playlist, "a.wav").unwrap();
        let row_before = temp.db.playlist_tracks(playlist);

        let mut changed = new_track("a.wav", "Song (Remaster)", "Album");
        changed.duration = 240.0;
        changed.sample_rate = Some(96_000);
        assert!(!temp.db.refresh_track_in_place(&changed).unwrap());
        temp.db
            .update_version(
                "a.wav",
                &StoredVersion {
                    signature: Some(FileSignature {
                        size: 11,
                        modified_ms: 21,
                    }),
                    fingerprint: Some("sha256:two".to_string()),
                    revision: 2,
                    revised_at: Some(1_800_000_000_123),
                },
            )
            .unwrap();

        assert_eq!(id_of(&temp.db, "a.wav"), id);
        let after = temp.db.playlist_tracks(playlist);
        assert_eq!(after.len(), 1);
        assert_eq!((after[0].row_id, &after[0].rel_path), (row_before[0].row_id, &row_before[0].rel_path));
        let row = temp.db.fetch_all_tracks().remove(0);
        assert_eq!((row.title.as_str(), row.duration, row.sample_rate), ("Song (Remaster)", 240.0, Some(96_000)));
        assert_eq!((row.revision, row.revised_at), (2, Some(1_800_000_000_123)));
        let stored = temp.db.fetch_stored_versions().remove("a.wav").unwrap();
        assert_eq!(stored.fingerprint.as_deref(), Some("sha256:two"));
    }

    #[test]
    fn analysis_keeps_the_tags_it_rewrote_while_the_stream_follows_the_file() {
        let temp = TempDb::open();
        temp.db.insert_track(&new_track("a.wav", "Song", "Album")).unwrap();
        temp.db
            .conn
            .execute("UPDATE tracks SET aiAnalyzed = 1, title = 'Cleaned Song'", [])
            .unwrap();
        let mut changed = new_track("a.wav", "Raw Tag Title", "Other Album");
        changed.duration = 300.0;
        temp.db.refresh_track_in_place(&changed).unwrap();
        let row = temp.db.fetch_all_tracks().remove(0);
        assert_eq!((row.title.as_str(), row.album.as_str(), row.duration), ("Cleaned Song", "Album", 300.0));
    }

    #[test]
    fn a_track_that_moves_album_reports_it_and_sweeps_the_old_state() {
        let temp = TempDb::open();
        temp.db.insert_track(&new_track("a.wav", "Song", "Old Album")).unwrap();
        let old_key = job::key_album("Old Album", "Artist");
        seed_state(&temp.db, &old_key, Status::Satisfied, Fields::COVER, 1);
        assert!(temp
            .db
            .refresh_track_in_place(&new_track("a.wav", "Song", "New Album"))
            .unwrap());
        temp.db.sweep_orphaned_enrichment().unwrap();
        assert!(state_row(&temp.db, &old_key).is_none());
    }

    #[test]
    fn previous_versions_round_trip_and_upsert_by_path() {
        let temp = TempDb::open();
        temp.db.upsert_previous_version("a.wav", "/kept/a.wav", 1_700_000_000_000).unwrap();
        temp.db.upsert_previous_version("a.wav", "/kept/a2.wav", 1_700_000_005_000).unwrap();
        assert_eq!(
            temp.db.previous_version("a.wav"),
            Some(PreviousVersion {
                rel_path: "a.wav".into(),
                stored_path: "/kept/a2.wav".into(),
                moved_at_ms: 1_700_000_005_000,
            })
        );
        assert_eq!(temp.db.fetch_previous_versions().len(), 1);
        temp.db.delete_previous_version("a.wav").unwrap();
        assert!(temp.db.previous_version("a.wav").is_none());
    }

    #[test]
    fn a_library_from_before_track_versions_gains_the_columns_at_revision_one() {
        static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!(
            "flaccy-legacy-version-test-{}-{unique}.sqlite",
            std::process::id()
        ));
        remove_all(&path);
        {
            let legacy = Connection::open(&path).expect("legacy db");
            legacy
                .execute_batch(
                    "CREATE TABLE tracks (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        fileURL TEXT NOT NULL UNIQUE,
                        title TEXT NOT NULL,
                        artist TEXT NOT NULL,
                        albumTitle TEXT NOT NULL,
                        albumArtist TEXT,
                        trackNumber INTEGER NOT NULL,
                        duration DOUBLE NOT NULL,
                        artworkData BLOB,
                        lastFMArtworkURL TEXT,
                        musicBrainzID TEXT,
                        albumMusicBrainzID TEXT,
                        dateAdded DATETIME NOT NULL,
                        lastPlayed DATETIME,
                        playCount INTEGER NOT NULL DEFAULT 0,
                        aiAnalyzed BOOLEAN NOT NULL DEFAULT 0,
                        analysisAttemptedAt DATETIME,
                        codec TEXT,
                        bitDepth INTEGER,
                        sampleRate INTEGER,
                        channels INTEGER,
                        loved BOOLEAN NOT NULL DEFAULT 0,
                        lovedPendingOp TEXT
                    );
                    INSERT INTO tracks (fileURL, title, artist, albumTitle, trackNumber, duration, dateAdded)
                    VALUES ('old.flac', 'Old', 'Artist', 'Album', 1, 60.0, '2024-01-01 00:00:00.000');",
                )
                .expect("legacy schema");
        }
        let db = Db::open(&path).expect("migrates");
        let stored = db.fetch_stored_versions().remove("old.flac").expect("row");
        assert_eq!((stored.signature, stored.fingerprint, stored.revision), (None, None, 1));
        drop(db);
        remove_all(&path);
    }
}
