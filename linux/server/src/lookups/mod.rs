//! Looking up, once for every device, what the music files do not say: a
//! cover, year and genre for each album, a photo of each artist and the lyrics
//! of each song. Two lanes run for the life of the server, one for albums and
//! artists (MusicBrainz, the Cover Art Archive, Deezer) and one for lyrics
//! (LRCLIB), each at the pace its sources ask for, each resting once nobody
//! answers, and each starting again when a scan adds music. What they find
//! is kept in the library database and served by the calls the devices
//! already make (`getCoverArt`, `getAlbum`, `getArtistInfo2`,
//! `getLyricsBySongId`) and by `GET /flaccy/v1/library/lyrics`, so a Flaccy
//! app linked to this server asks nobody else. `online_lookups = false` in
//! the configuration turns the lookups off; lyrics kept beside the songs are
//! still served.

mod albums;
mod lyrics;
mod progress;
mod sources;

use std::collections::HashMap;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use chrono::{DateTime, Utc};
use flaccy_library::db::Db;
use flaccy_library::logger;
use flaccy_shared::enrichment_job::deferral_wait;
use flaccy_shared::lyrics::LyricsFailure;

pub use lyrics::{lyrics_for, LyricsAnswer};
pub use progress::{LyricsTally, Progress, Snapshot, Tally};
pub use sources::{AlbumAnswer, ArtistAnswer, ArtistPhoto, LookupSources, PublicSources, SourcesHandle};

use crate::state::AppState;

/// The `hello` feature a server that looks things up announces: a device
/// linked to it leaves covers, years, genres, artist photos and lyrics of the
/// server's songs to the server.
pub const FEATURE: &str = "lookups";

/// How long a lane rests after a pass before it looks again when no scan
/// wakes it sooner: long enough that a library with nothing left to find costs
/// nothing, short enough that a miss from a month ago comes due within a day.
const IDLE: Duration = Duration::from_secs(6 * 3600);

/// The fewest changed albums that rebuild the catalog mid-pass, and the least
/// time between two such rebuilds, so a long first pass shows its covers and
/// years in steps without regrouping the library after every album. Each
/// rebuild moves `lastScan`, and every linked device then fetches the whole
/// catalog again (9,514 songs from a phone in about 6 s), so the steps are
/// minutes apart.
const PUBLISH_EVERY: usize = 25;
const PUBLISH_GAP: Duration = Duration::from_secs(5 * 60);

/// How long a song whose lookup failed waits before the lane asks about it
/// again, so a rebuilt catalog does not repeat a failure minutes old.
const RETRY_FAILED: Duration = Duration::from_secs(3600);

/// Failures in a row that rest a lane: the network is down or a source is
/// refusing, and asking about every album in turn would only repeat it.
const TRIP_AFTER: u32 = 5;

/// How long a tripped lane rests, doubling each time it trips again in a row.
const FIRST_REST: Duration = Duration::from_secs(5 * 60);
const LONGEST_REST: Duration = Duration::from_secs(4 * 3600);

/// Whether the lookups run and where they ask.
pub struct Lookups {
    enabled: bool,
    sources: Arc<dyn LookupSources>,
    progress: Progress,
}

impl Lookups {
    pub fn new(enabled: bool, sources: SourcesHandle) -> Self {
        let progress = Progress::default();
        progress.set_enabled(enabled);
        Self { enabled, sources: sources.0, progress }
    }

    /// Whether this server looks anything up online.
    pub fn enabled(&self) -> bool {
        self.enabled
    }

    pub fn sources(&self) -> &dyn LookupSources {
        self.sources.as_ref()
    }

    pub fn progress(&self) -> &Progress {
        &self.progress
    }

    /// How far the lookups have got.
    pub fn snapshot(&self) -> Snapshot {
        self.progress.snapshot()
    }
}

/// How far the lookups have got, counted from the library database rather than
/// a running lane, for `flaccy-server status` in a process of its own. Reads the
/// catalog and the database; call it off the runtime.
pub fn counted(state: &AppState) -> Snapshot {
    let plan = albums::plan(state);
    let (_, lyrics) = lyrics::plan(state);
    Snapshot {
        enabled: state.0.lookups.enabled(),
        working: false,
        albums: plan.album_tally,
        artists: plan.artist_tally,
        lyrics,
        resting_until_ms: None,
    }
}

/// Runs both lanes until the task is dropped; returns at once when the lookups
/// are off.
pub async fn keep_looked_up(state: AppState) {
    if !state.0.lookups.enabled() {
        logger::info("lookups", "online lookups are off (online_lookups = false); covers, years and lyrics come only from the files");
        return;
    }
    tokio::join!(keep_albums_looked_up(state.clone()), keep_lyrics_looked_up(state));
}

/// Rests a lane after consecutive failures, for longer each time.
#[derive(Default)]
struct Breaker {
    in_a_row: u32,
    trips: u32,
}

impl Breaker {
    fn succeeded(&mut self) {
        self.in_a_row = 0;
        self.trips = 0;
    }

    /// Counts a failure; `Some` is how long to rest now. One that refused this
    /// server rests the lane at once.
    fn failed(&mut self, refused: bool) -> Option<Duration> {
        self.in_a_row += 1;
        if !refused && self.in_a_row < TRIP_AFTER {
            return None;
        }
        self.in_a_row = 0;
        let rest = FIRST_REST.saturating_mul(1 << self.trips.min(6)).min(LONGEST_REST);
        self.trips += 1;
        Some(rest)
    }
}

async fn rest(state: &AppState, lane: &str, rest: Duration) {
    let until = chrono::Utc::now() + chrono::Duration::from_std(rest).unwrap_or_default();
    logger::warn(
        "lookups",
        &format!("the {lane} sources are not answering; resting {} min before asking again", rest.as_secs() / 60),
    );
    state.0.lookups.progress().set_resting(Some(until.timestamp_millis()));
    tokio::time::sleep(rest).await;
    state.0.lookups.progress().set_resting(None);
}

async fn blocking<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> Option<T> {
    tokio::task::spawn_blocking(work).await.ok()
}

fn open_db(state: &AppState) -> Option<Db> {
    match Db::open(&state.0.config.database_path()) {
        Ok(db) => Some(db),
        Err(err) => {
            logger::error("lookups", &format!("could not open the library database for the lookups: {err}"));
            None
        }
    }
}

fn locked(db: &Mutex<Db>) -> MutexGuard<'_, Db> {
    db.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Publishes what the album lane changed: the catalog is grouped afresh so
/// years and genres show, and `lastScan` moves so every device fetches the
/// albums, and their covers, again.
async fn publish(state: &AppState) {
    let worker = state.clone();
    blocking(move || worker.rebuild_catalog()).await;
    crate::refresh::mark_library_changed(state);
}

/// Starts once the songs have been asked themselves: a year or genre their tags
/// name is not looked up.
async fn keep_albums_looked_up(state: AppState) {
    state.0.scan.details_read().await;
    let mut rebuilt = state.catalog_watch();
    let mut breaker = Breaker::default();
    loop {
        rebuilt.borrow_and_update();
        let began = chrono::Utc::now();
        let planner = state.clone();
        let Some(plan) = blocking(move || albums::plan(&planner)).await else { return };
        let progress = state.0.lookups.progress();
        progress.begin_albums(plan.album_tally, plan.artist_tally);
        let total = plan.albums.len() + plan.artists.len();
        if total > 0 {
            logger::info(
                "lookups",
                &format!("looking up {} albums and {} artists", plan.albums.len(), plan.artists.len()),
            );
            progress.set_album_lane_working(true);
        }
        let Some(db) = open_db(&state).map(|db| Arc::new(Mutex::new(db))) else { return };
        let mut unpublished = 0usize;
        let mut published_at = Instant::now();
        for album in plan.albums {
            let counted = album.cover_counted;
            let (db_job, state_job) = (Arc::clone(&db), state.clone());
            let Some(settled) = blocking(move || albums::look_up_album(&locked(&db_job), state_job.0.lookups.sources(), &album)).await else {
                continue;
            };
            progress.album_settled(settled.found && !counted);
            unpublished += usize::from(settled.changed);
            if unpublished >= PUBLISH_EVERY && published_at.elapsed() >= PUBLISH_GAP {
                publish(&state).await;
                rebuilt.borrow_and_update();
                unpublished = 0;
                published_at = Instant::now();
            }
            if let Some(pause) = note(&mut breaker, settled) {
                rest(&state, "cover", pause).await;
            }
        }
        for artist in plan.artists {
            let (db_job, state_job) = (Arc::clone(&db), state.clone());
            let Some(settled) = blocking(move || albums::look_up_artist(&state_job, &locked(&db_job), state_job.0.lookups.sources(), &artist)).await else {
                continue;
            };
            progress.artist_settled(settled.found);
            unpublished += usize::from(settled.changed);
            if let Some(pause) = note(&mut breaker, settled) {
                rest(&state, "photo", pause).await;
            }
        }
        if unpublished > 0 {
            publish(&state).await;
            rebuilt.borrow_and_update();
        }
        if total > 0 {
            logger::info("lookups", &state.0.lookups.snapshot().describe());
        }
        progress.set_album_lane_working(false);
        let deferred = blocking(move || locked(&db).next_deferred_enrichment(began)).await.flatten();
        tokio::select! {
            _ = rebuilt.changed() => {}
            () = tokio::time::sleep(until_next_look(deferred, chrono::Utc::now())) => {}
        }
    }
}

/// How long the album lane idles: until what a busy source put off comes due,
/// `IDLE` when nothing was.
fn until_next_look(deferred: Option<DateTime<Utc>>, now: DateTime<Utc>) -> Duration {
    deferred.map_or(IDLE, |due| deferral_wait(due, now).min(IDLE))
}

/// Counts an attempt for the album lane, which rests only when a run of albums
/// was asked about in vain. A source that is too busy rests by itself and its
/// album is put off, so the lane goes on with what the others have.
fn note(breaker: &mut Breaker, settled: albums::Settled) -> Option<Duration> {
    if settled.in_vain {
        return breaker.failed(false);
    }
    breaker.succeeded();
    None
}

/// Whether a lyrics failure is LRCLIB refusing this server, which rests the
/// lane at once: asked to slow down, or turned away. Any other answer, a 400
/// about one song's question included, counts toward a run of failures like
/// a dropped connection does.
fn refuses(failure: LyricsFailure) -> bool {
    matches!(failure, LyricsFailure::Busy | LyricsFailure::Rejected(401 | 403))
}

async fn keep_lyrics_looked_up(state: AppState) {
    let mut rebuilt = state.catalog_watch();
    let mut breaker = Breaker::default();
    let mut failed: HashMap<(String, String), Instant> = HashMap::new();
    loop {
        rebuilt.borrow_and_update();
        let planner = state.clone();
        let Some((mut songs, tally)) = blocking(move || lyrics::plan(&planner)).await else { return };
        failed.retain(|_, at| at.elapsed() < RETRY_FAILED);
        songs.retain(|song| !failed.contains_key(&song.key()));
        let progress = state.0.lookups.progress();
        progress.begin_lyrics(tally);
        if !songs.is_empty() {
            logger::info("lookups", &format!("looking up the lyrics of {} songs", songs.len()));
            progress.set_lyrics_lane_working(true);
        }
        let Some(db) = open_db(&state).map(|db| Arc::new(Mutex::new(db))) else { return };
        let mut found = 0usize;
        for song in songs {
            let key = song.key();
            let (db_job, state_job) = (Arc::clone(&db), state.clone());
            let Some(outcome) = blocking(move || lyrics::look_up(&locked(&db_job), state_job.0.lookups.sources(), &song, true)).await else {
                continue;
            };
            match outcome {
                lyrics::Outcome::Found => {
                    found += 1;
                    progress.lyrics_settled(true);
                    breaker.succeeded();
                }
                lyrics::Outcome::Missing => {
                    progress.lyrics_settled(false);
                    breaker.succeeded();
                }
                lyrics::Outcome::Failed(failure) => {
                    failed.insert(key, Instant::now());
                    if let Some(pause) = breaker.failed(refuses(failure)) {
                        rest(&state, "lyrics", pause).await;
                    }
                }
            }
        }
        if found > 0 {
            logger::info("lookups", &format!("found the lyrics of {found} songs"));
        }
        progress.set_lyrics_lane_working(false);
        tokio::select! {
            _ = rebuilt.changed() => {}
            () = tokio::time::sleep(IDLE) => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_lane_rests_after_a_run_of_failures_and_longer_each_time() {
        let mut breaker = Breaker::default();
        for _ in 1..TRIP_AFTER {
            assert_eq!(breaker.failed(false), None);
        }
        assert_eq!(breaker.failed(false), Some(FIRST_REST));
        assert_eq!(breaker.failed(true), Some(FIRST_REST * 2));
        breaker.succeeded();
        assert_eq!(breaker.failed(true), Some(FIRST_REST));
        for _ in 0..20 {
            breaker.failed(true);
        }
        assert_eq!(breaker.failed(true), Some(LONGEST_REST));
    }

    #[test]
    fn the_album_lane_rests_once_a_run_of_albums_was_asked_about_in_vain() {
        let mut breaker = Breaker::default();
        let in_vain = albums::Settled { in_vain: true, ..albums::Settled::default() };
        for _ in 1..TRIP_AFTER {
            assert_eq!(note(&mut breaker, in_vain), None);
        }
        assert_eq!(note(&mut breaker, albums::Settled::default()), None);
        for _ in 1..TRIP_AFTER {
            assert_eq!(note(&mut breaker, in_vain), None);
        }
        assert_eq!(note(&mut breaker, in_vain), Some(FIRST_REST));
    }

    #[test]
    fn the_album_lane_wakes_for_what_was_put_off() {
        let now = Utc::now();
        assert_eq!(until_next_look(None, now), IDLE);
        assert_eq!(until_next_look(Some(now + chrono::Duration::minutes(15)), now), Duration::from_secs(900));
        assert_eq!(until_next_look(Some(now - chrono::Duration::minutes(5)), now), Duration::from_secs(60));
        assert_eq!(until_next_look(Some(now + chrono::Duration::days(2)), now), IDLE);
    }

    #[test]
    fn only_a_refusal_rests_the_lyrics_lane_at_once() {
        assert!(refuses(LyricsFailure::Busy));
        assert!(refuses(LyricsFailure::Rejected(403)));
        assert!(refuses(LyricsFailure::Rejected(401)));
        assert!(!refuses(LyricsFailure::Rejected(400)));
        assert!(!refuses(LyricsFailure::Server(503)));
        assert!(!refuses(LyricsFailure::Unreachable));
    }
}
