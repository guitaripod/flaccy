//! The lyrics lane: every song's lyrics, read from a sidecar or a tag when the
//! listener keeps them with the song and looked up on LRCLIB otherwise, kept
//! in the library database's `lyrics` table. Devices ask the server instead of
//! LRCLIB, so a library is looked up once however many devices play it, and a
//! song nobody has played yet already has its words.

use flaccy_library::db::{Db, LyricsContent, LyricsRow};
use flaccy_library::logger;
use flaccy_library::lrclib::{self, has_content, is_current, read_local, Remote, SongQuery, MISS_JITTER_DAYS, REVISION};
use flaccy_shared::lyrics::LyricsFailure;
use serde::Serialize;

use super::progress::LyricsTally;
use super::sources::LookupSources;
use crate::state::AppState;

/// One song the lane may look up.
#[derive(Clone, Debug)]
pub struct SongJob {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration: f64,
    pub path: std::path::PathBuf,
}

impl SongJob {
    /// The song as the `lyrics` table keys it.
    pub fn key(&self) -> (String, String) {
        (self.title.clone(), self.artist.clone())
    }

    fn query(&self) -> SongQuery<'_> {
        SongQuery {
            title: &self.title,
            artist: &self.artist,
            album: &self.album,
            duration: self.duration,
        }
    }
}

/// Every song whose lyrics are not stored, or are a miss old enough to ask
/// about again, newest albums first; and the counts the pass starts from.
pub fn plan(state: &AppState) -> (Vec<SongJob>, LyricsTally) {
    let overview = state.db().lyrics_overview();
    let root = state.music_root().to_path_buf();
    let catalog = state.catalog();
    let mut tally = LyricsTally::default();
    let mut albums: Vec<_> = catalog.albums().iter().collect();
    albums.sort_by_key(|album| std::cmp::Reverse(album.created));
    let mut jobs = Vec::new();
    for album in albums {
        for song in catalog.album_songs(album) {
            let row = &song.row;
            tally.total += 1;
            match overview.get(&(row.title.clone(), row.artist.clone())) {
                Some(stored) if is_current(stored) && has_content(stored) => tally.found += 1,
                Some(stored) if is_current(stored) => tally.none += 1,
                _ => {
                    tally.waiting += 1;
                    jobs.push(SongJob {
                        title: row.title.clone(),
                        artist: row.artist.clone(),
                        album: row.album.clone(),
                        duration: row.duration,
                        path: row.abs_path(&root),
                    });
                }
            }
        }
    }
    (jobs, tally)
}

/// What a song's lookup came to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    /// Lyrics, or the knowledge that the song is instrumental, are stored.
    Found,
    /// LRCLIB has none; the miss is stored and asked about again in a month.
    Missing,
    /// LRCLIB could not be asked or did not answer; nothing was stored.
    Failed(LyricsFailure),
}

/// Looks up one song unless a current answer is already stored, and keeps what
/// was found. With `online` false only the files beside the song are read.
pub fn look_up(db: &Db, sources: &dyn LookupSources, song: &SongJob, online: bool) -> Outcome {
    let stored = db.fetch_lyrics(&song.title, &song.artist);
    if let Some(row) = stored.as_ref().filter(|row| is_current(row)) {
        return if has_content(row) { Outcome::Found } else { Outcome::Missing };
    }
    if let Some(local) = read_local(&song.path) {
        save(db, song, &LyricsContent {
            synced: local.synced_raw,
            plain: local.plain,
            lyricsfile: None,
            instrumental: false,
            revision: REVISION,
        });
        return Outcome::Found;
    }
    if !online {
        return Outcome::Failed(LyricsFailure::Unreachable);
    }
    let stale = stored.filter(has_content);
    match sources.lyrics(&song.query()) {
        Remote::Found(fetched) => {
            save(db, song, &LyricsContent {
                synced: fetched.synced,
                plain: fetched.plain,
                lyricsfile: fetched.lyricsfile,
                instrumental: fetched.instrumental,
                revision: REVISION,
            });
            Outcome::Found
        }
        Remote::Missing if stale.is_some() => {
            let _ = db.set_lyrics_revision(&song.title, &song.artist, REVISION);
            Outcome::Found
        }
        Remote::Missing => {
            save(db, song, &LyricsContent { synced: None, plain: None, lyricsfile: None, instrumental: false, revision: REVISION });
            let _ = db.age_lyrics(&song.title, &song.artist, rand::random::<f64>() * MISS_JITTER_DAYS);
            Outcome::Missing
        }
        Remote::Failed(failure) => Outcome::Failed(failure),
    }
}

fn save(db: &Db, song: &SongJob, content: &LyricsContent) {
    if let Err(err) = db.save_lyrics(&song.title, &song.artist, content) {
        logger::error("lookups", &format!("could not keep the lyrics of {} — {}: {err}", song.artist, song.title));
    }
}

/// The lyrics a device asked for, in the shape `GET /flaccy/v1/library/lyrics`
/// answers.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsAnswer {
    /// `found`, `missing` (looked up, there are none), `pending` (not looked
    /// up yet, or the source did not answer; ask again later) or `off` (this
    /// server does not look lyrics up, and the song keeps none beside it).
    pub status: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub synced: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub plain: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub lyricsfile: Option<String>,
    pub instrumental: bool,
}

impl LyricsAnswer {
    fn from_row(row: &LyricsRow) -> Self {
        if !has_content(row) {
            return Self { status: "missing", ..Self::default() };
        }
        Self {
            status: "found",
            synced: row.synced.clone().filter(|text| lrclib::is_filled(Some(text))),
            plain: row.plain.clone().filter(|text| lrclib::is_filled(Some(text))),
            lyricsfile: row.lyricsfile.clone().filter(|text| lrclib::is_filled(Some(text))),
            instrumental: row.instrumental,
        }
    }

    fn with_status(status: &'static str) -> Self {
        Self { status, ..Self::default() }
    }
}

/// The lyrics of the song in track row `row_id`, looked up now when no current
/// answer is stored. Blocks on the network for at most one LRCLIB lookup; call
/// it off the runtime. `None` when the library holds no such song.
pub fn lyrics_for(state: &AppState, row_id: i64) -> Option<LyricsAnswer> {
    let job = {
        let catalog = state.catalog();
        let song = catalog.song(row_id)?;
        SongJob {
            title: song.row.title.clone(),
            artist: song.row.artist.clone(),
            album: song.row.album.clone(),
            duration: song.row.duration,
            path: song.row.abs_path(state.music_root()),
        }
    };
    let db = Db::open(&state.0.config.database_path()).ok()?;
    if let Some(row) = db.fetch_lyrics(&job.title, &job.artist).filter(is_current) {
        return Some(LyricsAnswer::from_row(&row));
    }
    let online = state.0.lookups.enabled();
    let outcome = look_up(&db, state.0.lookups.sources(), &job, online);
    Some(match outcome {
        Outcome::Found | Outcome::Missing => match db.fetch_lyrics(&job.title, &job.artist) {
            Some(row) => LyricsAnswer::from_row(&row),
            None => LyricsAnswer::with_status("pending"),
        },
        Outcome::Failed(_) if !online => LyricsAnswer::with_status("off"),
        Outcome::Failed(_) => LyricsAnswer::with_status("pending"),
    })
}
