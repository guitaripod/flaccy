//! Music videos for the devices that can show one behind the player: found on YouTube, lined up with the song and kept
//! here for a while. Off unless `music_videos = true` stands in the configuration, and left out of the server inside
//! Flaccy for Mac.
//!
//! A device asks about a song and is told each step as it is made: that the search is on, that the video is here, and
//! how its time runs against the song's. What Flaccy on this computer already decided about a song, the video its
//! listener picked by hand included, is used before YouTube is asked.

mod source;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime};

use flaccy_library::db::Db;
use flaccy_library::disk_cache::{mark_used, CacheFolder};
use flaccy_library::logger;
use flaccy_library::music_video::choose::{self, Pick, Remembered, ALIGN_VERSION, MATCH_VERSION};
use flaccy_library::music_video::search::SearchOutcome;
use flaccy_library::music_video::VideoMatch;
use tokio::sync::{watch, Semaphore};

pub use source::{SourceHandle, VideoSource, YouTube};

use crate::state::AppState;

const CATEGORY: &str = "videos";

/// The `hello` feature of a server that has videos.
pub const FEATURE: &str = "videos";

/// How long a video stays after it was last played, and how much room they take together.
const KEPT_DAYS: u32 = 30;
const KEPT_BYTES: u64 = 10_000_000_000;

/// Songs worked on at once: the one on a screen, and the one that comes after it.
const LANES: usize = 2;

/// How long a failure stands before the song is tried again.
const RETRY_AFTER_MS: u64 = 60_000;

/// How long nobody asks YouTube anything once it turned this computer away.
const REST: Duration = Duration::from_secs(600);

const UNWANTED: &str = "nobody is waiting for this video any more";

/// A song as the videos know it.
#[derive(Clone, Debug)]
pub struct Song {
    pub title: String,
    pub artist: String,
    pub seconds: f64,
    pub file: PathBuf,
}

/// How far a song's video has got.
#[derive(Clone)]
pub enum Stage {
    Finding,
    /// It can be played; `settled` once its time is lined up with the song's, or will not be.
    Ready { found: VideoMatch, settled: bool },
    Missing(String),
    Failed(String),
}

impl Stage {
    /// Whether nothing more will be said.
    pub fn is_final(&self) -> bool {
        match self {
            Stage::Finding => false,
            Stage::Ready { settled, .. } => *settled,
            Stage::Missing(_) | Stage::Failed(_) => true,
        }
    }
}

/// How long work goes on with nobody waiting: devices ask again and again, with a moment between one call and the next.
const GRACE: Duration = Duration::from_secs(5);

/// One song's work: what it has come to, and whether anybody still waits for it.
struct Job {
    /// The stage with its revision, which is the time it was told, so a revision is later than every one before it even
    /// across jobs and restarts.
    stage: watch::Sender<(u64, Stage)>,
    waiting: AtomicUsize,
    last_waited: Mutex<Instant>,
    is_next: AtomicBool,
    /// Set once the server stops, when nobody waits for anything.
    is_stopping: Arc<AtomicBool>,
}

impl Job {
    fn new(is_stopping: Arc<AtomicBool>) -> Self {
        Self {
            is_stopping,
            stage: watch::Sender::new((0, Stage::Finding)),
            waiting: AtomicUsize::new(0),
            last_waited: Mutex::new(Instant::now()),
            is_next: AtomicBool::new(false),
        }
    }

    fn say(&self, stage: Stage) {
        self.stage.send_modify(|(revision, current)| {
            *revision = now_ms().max(*revision + 1);
            *current = stage;
        });
    }

    fn is_unwanted(&self) -> bool {
        let is_waited_for = self.waiting.load(Ordering::Acquire) > 0 || self.is_next.load(Ordering::Acquire);
        self.is_stopping.load(Ordering::Acquire)
            || !is_waited_for && self.last_waited.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).elapsed() > GRACE
    }

    /// Whether a new question about the song should start over.
    fn is_spent(&self) -> bool {
        match &*self.stage.borrow() {
            (told, Stage::Failed(_)) => now_ms().saturating_sub(*told) > RETRY_AFTER_MS,
            (_, stage) => stage.is_final(),
        }
    }
}

fn now_ms() -> u64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |since| since.as_millis() as u64)
}

/// A device's question about a song: the work goes on for as long as it is held.
pub struct Ask(Arc<Job>);

impl Ask {
    fn about(job: &Arc<Job>) -> Self {
        job.waiting.fetch_add(1, Ordering::AcqRel);
        Self(Arc::clone(job))
    }

    /// The first stage after revision `have`, or the one that stands when `patience` runs out.
    pub async fn after(&self, have: Option<u64>, patience: Duration) -> (u64, Stage) {
        let mut stages = self.0.stage.subscribe();
        let news = stages.wait_for(|(revision, stage)| match have {
            Some(have) => *revision > have,
            None => !matches!(stage, Stage::Finding),
        });
        let _ = tokio::time::timeout(patience, news).await.is_ok();
        let current = self.0.stage.borrow().clone();
        current
    }
}

impl Drop for Ask {
    fn drop(&mut self) {
        *self.0.last_waited.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Instant::now();
        self.0.waiting.fetch_sub(1, Ordering::AcqRel);
    }
}

type SongKey = (String, String);

pub struct Videos {
    source: Option<Arc<dyn VideoSource>>,
    folder: PathBuf,
    database: PathBuf,
    beside: Option<PathBuf>,
    jobs: Mutex<HashMap<SongKey, Arc<Job>>>,
    lanes: Arc<Semaphore>,
    resting: Mutex<Option<Instant>>,
    is_stopping: Arc<AtomicBool>,
}

impl Videos {
    /// The videos as `config` wants them: off, or from `source`, YouTube when `None`.
    pub fn new(config: &crate::config::Config, source: Option<SourceHandle>) -> Self {
        let is_given = source.is_some();
        let source = config.music_videos.then(|| source.map_or_else(youtube, |handle| Some(handle.0))).flatten();
        Self {
            source,
            folder: config.data_dir().join("videos"),
            database: config.database_path(),
            beside: (!is_given).then(flaccy_on_this_computer).flatten(),
            jobs: Mutex::default(),
            lanes: Arc::new(Semaphore::new(LANES)),
            resting: Mutex::default(),
            is_stopping: Arc::default(),
        }
    }

    /// Gives up whatever is under way, so the server need not wait for a download to end.
    pub fn stop(&self) {
        self.is_stopping.store(true, Ordering::Release);
    }

    pub fn enabled(&self) -> bool {
        self.source.is_some()
    }

    /// The file of a video that is here, which counts as played from now on.
    pub fn file(&self, video_id: &str) -> Option<PathBuf> {
        let file = self.path(video_id)?;
        file.is_file().then(|| {
            mark_used(&file);
            file
        })
    }

    /// Where a video is kept; `None` for anything that is not the id of one.
    fn path(&self, video_id: &str) -> Option<PathBuf> {
        let is_id = video_id.len() == 11 && video_id.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"-_".contains(&byte));
        is_id.then(|| self.folder.join(format!("{video_id}.mp4")))
    }

    fn jobs(&self) -> MutexGuard<'_, HashMap<SongKey, Arc<Job>>> {
        self.jobs.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The running work on `song`, or work that has just begun. `is_next` keeps it going with nobody waiting, and lets
    /// go of whatever was next before.
    pub fn ask(self: &Arc<Self>, song: Song, is_next: bool) -> Ask {
        let key = (song.title.clone(), song.artist.clone());
        let job = {
            let mut jobs = self.jobs();
            jobs.retain(|_, job| !job.is_spent());
            if is_next {
                jobs.values().for_each(|job| job.is_next.store(false, Ordering::Release));
            }
            if let Some(job) = jobs.get(&key) {
                job.is_next.fetch_or(is_next, Ordering::AcqRel);
                return Ask::about(job);
            }
            let job = Arc::new(Job::new(Arc::clone(&self.is_stopping)));
            job.is_next.store(is_next, Ordering::Release);
            jobs.insert(key.clone(), Arc::clone(&job));
            job
        };
        let ask = Ask::about(&job);
        self.start(key, song, job);
        ask
    }

    fn start(self: &Arc<Self>, key: SongKey, song: Song, job: Arc<Job>) {
        let videos = Arc::clone(self);
        tokio::spawn(async move {
            let Ok(_lane) = Arc::clone(&videos.lanes).acquire_owned().await else { return };
            loop {
                let (worker, working, wanted) = (Arc::clone(&videos), Arc::clone(&job), song.clone());
                let ended = tokio::task::spawn_blocking(move || worker.work(&wanted, &working)).await;
                match ended.unwrap_or_else(|error| Err(format!("the search stopped: {error}"))) {
                    Ok(()) => return,
                    Err(message) if message == UNWANTED => {
                        if videos.let_go(&key, &job) {
                            return;
                        }
                    }
                    Err(message) => {
                        logger::warn(CATEGORY, &format!("no video for \u{201c}{}\u{201d}: {message}", key.0));
                        job.say(Stage::Failed(message));
                        return;
                    }
                }
            }
        });
    }

    /// Drops work nobody waits for; `false` when somebody asked again in the meantime, and it has to go on.
    fn let_go(&self, key: &SongKey, job: &Job) -> bool {
        let mut jobs = self.jobs();
        if !job.is_unwanted() {
            return false;
        }
        jobs.remove(key);
        true
    }

    fn work(&self, song: &Song, job: &Job) -> Result<(), String> {
        let source = self.source.as_deref().ok_or("music videos are off on this server")?;
        let db = Db::open(&self.database).map_err(|error| format!("could not open the library database: {error}"))?;
        let Some(found) = self.decide(&db, source, song, job)? else { return Ok(()) };
        let file = self.path(&found.video_id).ok_or("the video's id is not one YouTube gives")?;
        if file.is_file() {
            mark_used(&file);
        } else {
            self.fetch(source, song, &found, &file, job)?;
        }
        let settled = found.align_version >= ALIGN_VERSION;
        job.say(Stage::Ready { found: found.clone(), settled });
        if !settled {
            let found = self.align(&db, source, song, found);
            job.say(Stage::Ready { found, settled: true });
        }
        Ok(())
    }

    /// The song's video, or `None` once the job was told there is none.
    fn decide(&self, db: &Db, source: &dyn VideoSource, song: &Song, job: &Job) -> Result<Option<VideoMatch>, String> {
        let own = choose::remembered(db, &song.title, &song.artist);
        if let Some(beside) = self.beside.as_deref().and_then(Db::open_beside) {
            if beside.music_video_hidden(&song.title, &song.artist) {
                job.say(Stage::Missing("Flaccy on the server's computer hides this song's video.".to_owned()));
                return Ok(None);
            }
            if let Remembered::Match(theirs) = choose::remembered(&beside, &song.title, &song.artist) {
                return Ok(Some(better_aligned(theirs, &own)));
            }
        }
        let old = match own {
            Remembered::Match(found) => return Ok(Some(found)),
            Remembered::Miss => {
                job.say(Stage::Missing("An earlier search found no matching video for this song.".to_owned()));
                return Ok(None);
            }
            Remembered::Recheck(old) => Some(old),
            Remembered::Unknown => None,
        };
        self.search(db, source, song, job, old)
    }

    /// Asks YouTube, and keeps what an older matcher found when nothing better turns up.
    fn search(&self, db: &Db, source: &dyn VideoSource, song: &Song, job: &Job, old: Option<VideoMatch>) -> Result<Option<VideoMatch>, String> {
        self.may_ask(job)?;
        let pick = match source.search(&song.title, &song.artist) {
            SearchOutcome::Found(list) => {
                choose::decide(&song.title, &song.artist, song.seconds, &list, || None, |_| {}, || job.is_unwanted())
            }
            SearchOutcome::Empty => Pick::Nothing("YouTube returned no results for this song.".to_owned()),
            SearchOutcome::Failed(error) => Pick::Failed(error),
        };
        match (pick, old) {
            (Pick::Chosen(found), Some(old)) if found.video_id == old.video_id => {
                db.set_music_video_matcher(&song.title, &song.artist, MATCH_VERSION);
                Ok(Some(old))
            }
            (Pick::Chosen(found), _) => {
                logger::info(CATEGORY, &format!("matched {} \u{201c}{}\u{201d} to \u{201c}{}\u{201d}: {}", found.video_id, found.title, song.title, found.reason));
                db.save_music_video(&song.title, &song.artist, Some(&found), 1.0, MATCH_VERSION);
                Ok(Some(found))
            }
            (Pick::Nothing(_), Some(old)) => {
                db.set_music_video_matcher(&song.title, &song.artist, MATCH_VERSION);
                Ok(Some(old))
            }
            (Pick::Nothing(reason), None) => {
                db.save_music_video(&song.title, &song.artist, None, 0.0, MATCH_VERSION);
                job.say(Stage::Missing(reason));
                Ok(None)
            }
            (Pick::Failed(_), Some(old)) => Ok(Some(old)),
            (Pick::Failed(error), None) => Err(self.heard(error)),
            (Pick::Stale, _) => Err(UNWANTED.to_owned()),
        }
    }

    fn fetch(&self, source: &dyn VideoSource, song: &Song, found: &VideoMatch, file: &Path, job: &Job) -> Result<(), String> {
        self.may_ask(job)?;
        std::fs::create_dir_all(&self.folder).map_err(|error| format!("could not make {}: {error}", self.folder.display()))?;
        let started = Instant::now();
        source.fetch(&found.video_id, file, &|| job.is_unwanted()).map_err(|error| self.heard(error))?;
        logger::info(CATEGORY, &format!("fetched {} for \u{201c}{}\u{201d} in {:.1} s", found.video_id, song.title, started.elapsed().as_secs_f64()));
        self.prune();
        Ok(())
    }

    /// Lines the video up with the song and remembers how. Sound that could not be had is asked for again next time.
    fn align(&self, db: &Db, source: &dyn VideoSource, song: &Song, mut found: VideoMatch) -> VideoMatch {
        let Some(heard) = source.align(&found.video_id, &song.file, &self.folder.join("sound")) else {
            return found;
        };
        found.align_version = ALIGN_VERSION;
        if let Some(alignment) = heard {
            found.offset = alignment.map.lead_offset();
            found.map = alignment.map;
            found.aligned = true;
        }
        let kept = db.fetch_music_video(&song.title, &song.artist).and_then(|row| row.video_id);
        if kept.as_deref() != Some(&found.video_id) {
            db.save_music_video(&song.title, &song.artist, Some(&found), 1.0, MATCH_VERSION);
        } else {
            db.set_music_video_alignment(&song.title, &song.artist, &found.video_id, &found);
        }
        found
    }

    /// Refuses while nobody waits for the answer or YouTube has turned this computer away.
    fn may_ask(&self, job: &Job) -> Result<(), String> {
        if job.is_unwanted() {
            return Err(UNWANTED.to_owned());
        }
        let resting = self.resting.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        match *resting {
            Some(until) if until > Instant::now() => Err("YouTube turned this server away a moment ago; it asks again in a few minutes".to_owned()),
            _ => Ok(()),
        }
    }

    /// Rests everything when `error` is YouTube turning this computer away, since asking on only prolongs it.
    fn heard(&self, error: String) -> String {
        if error.contains("YouTube blocked") || error.contains("fewer requests") {
            *self.resting.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(Instant::now() + REST);
        }
        error
    }

    /// Drops the videos nobody played for a month and, played longest ago first, those over the folder's size.
    pub fn prune(&self) {
        let pruned = CacheFolder::new(&self.folder, KEPT_DAYS, KEPT_BYTES).prune(SystemTime::now());
        if pruned.files > 0 {
            logger::info(CATEGORY, &format!("{} videos nobody played lately removed, {} MB", pruned.files, pruned.bytes / 1_000_000));
        }
    }
}

/// YouTube, when this computer has the programs that reach it.
fn youtube() -> Option<Arc<dyn VideoSource>> {
    if let Some(missing) = YouTube::missing_tool() {
        logger::warn(CATEGORY, &format!("music_videos is on, but {missing} is not installed, so there are none; install it and restart the server"));
        return None;
    }
    Some(Arc::new(YouTube))
}

/// The library of the Flaccy app on this computer, where its listener may have picked videos by hand.
fn flaccy_on_this_computer() -> Option<PathBuf> {
    dirs::data_dir().map(|folder| folder.join("flaccy").join("library.sqlite"))
}

/// The match Flaccy on this computer made, with the alignment this server worked out for the same video when Flaccy has
/// none of its own.
fn better_aligned(mut theirs: VideoMatch, own: &Remembered) -> VideoMatch {
    if let Remembered::Match(own) = own {
        if own.video_id == theirs.video_id && own.align_version > theirs.align_version {
            theirs.map = own.map.clone();
            theirs.offset = own.offset;
            theirs.aligned = own.aligned;
            theirs.align_version = own.align_version;
        }
    }
    theirs
}

/// Prunes at the pace of the daily housekeeping; does nothing where videos are off and none are left.
pub async fn tidy(state: &AppState) {
    let videos = Arc::clone(&state.0.videos);
    if let Err(error) = tokio::task::spawn_blocking(move || videos.prune()).await {
        logger::warn(CATEGORY, &format!("could not tidy the videos: {error}; the next pass runs in a day"));
    }
}

#[cfg(test)]
mod tests;
