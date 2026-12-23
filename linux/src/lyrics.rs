use crate::db::{Db, LyricsContent, LyricsRow};
use crate::library::Track;
use flaccy_library::lrclib::{
    document_from, has_content, is_current, read_local, Fetched, Lrclib, Remote, SongQuery, MISS_JITTER_DAYS,
    REVISION,
};
use flaccy_library::remote::client::ServerLyrics;
use flaccy_shared::lyrics::{next_retry, Document, LyricsFailure, Retry};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

/// One track's lyrics together with the listener's own timing correction.
#[derive(Clone, Default)]
pub struct Lyrics {
    pub document: Document,
    pub offset_ms: i64,
}

impl Lyrics {
    /// The correction in seconds, positive meaning every line comes later.
    pub fn offset_seconds(&self) -> f64 {
        self.offset_ms as f64 / 1000.0
    }

    /// The moment of the song to look up for a playback position: the position
    /// less the correction.
    pub fn song_time(&self, position: f64) -> f64 {
        position - self.offset_seconds()
    }

    /// The sung line at a playback position, for surfaces that show one line.
    pub fn text_at(&self, position: f64) -> Option<&str> {
        self.document.text_at(self.song_time(position))
    }
}

/// Distinguishes "lrclib has nothing for this track" from "we couldn't ask",
/// and says why we couldn't. A miss is cached (and expires); a failure is not,
/// so a flaky network never leaves a permanently blank panel.
#[derive(Clone)]
pub enum LyricsResult {
    Found(Lyrics),
    Missing,
    Failed(LyricsFailure),
}

fn user_agent() -> String {
    format!(
        "flaccy/{} (https://github.com/guitaripod/flaccy)",
        env!("CARGO_PKG_VERSION")
    )
}

fn lyrics_from_row(row: &LyricsRow) -> Lyrics {
    Lyrics {
        document: document_from(
            row.synced.as_deref(),
            row.plain.as_deref(),
            row.lyricsfile.as_deref(),
            row.instrumental,
        ),
        offset_ms: row.offset_ms,
    }
}

/// The track's lyrics as the database holds them, without asking anyone:
/// `None` when nothing is stored, or what is stored has no words to show.
pub fn cached(db: &Db, track: &Track) -> Option<Lyrics> {
    let lyrics = lyrics_from_row(&db.fetch_lyrics(&track.title, &track.artist)?);
    (!lyrics.document.is_empty() && !lyrics.document.instrumental).then_some(lyrics)
}

/// Whether the track's lyrics need no lookup: a current answer is stored,
/// found or missing.
pub fn is_cached(db: &Db, track: &Track) -> bool {
    db.fetch_lyrics(&track.title, &track.artist)
        .as_ref()
        .is_some_and(is_current)
}

fn found_or_missing(lyrics: Lyrics) -> LyricsResult {
    if lyrics.document.is_empty() {
        LyricsResult::Missing
    } else {
        LyricsResult::Found(lyrics)
    }
}

/// The lookup without a settle gate, for tests that read it straight.
#[cfg(test)]
pub fn fetch_blocking(db_path: &Path, music_root: &Path, track: &Track) -> LyricsResult {
    resolve(db_path, music_root, track, None).unwrap_or(LyricsResult::Missing)
}

/// Resolution order: the local database cache, then lyrics the user keeps
/// alongside the audio (`.lrc` sidecar or an embedded tag), then lrclib. A
/// cached answer from an older pipeline revision is shown if the server cannot
/// improve on it, and a cached miss never hides a file the listener has added
/// since. An unreadable cache costs only the memory, never the lookup.
///
/// `settled` is asked once the cache and the local files have had their say and
/// before lrclib is called: answering false abandons the lookup (`None`)
/// instead of spending a request on a track the listener has already skipped
/// away from.
fn resolve(
    db_path: &Path,
    music_root: &Path,
    track: &Track,
    settled: Option<&dyn Fn() -> bool>,
) -> Option<LyricsResult> {
    let db = Db::open(db_path).ok();
    let cached = db
        .as_ref()
        .and_then(|db| db.fetch_lyrics(&track.title, &track.artist));
    if let Some(row) = cached
        .as_ref()
        .filter(|row| is_current(row) && has_content(row))
    {
        return Some(found_or_missing(lyrics_from_row(row)));
    }
    let offset_ms = cached.as_ref().map_or(0, |row| row.offset_ms);

    if let Some(local) = read_local(&music_root.join(&track.rel_path)) {
        let content = LyricsContent {
            synced: local.synced_raw.clone(),
            plain: local.plain.clone(),
            lyricsfile: None,
            instrumental: false,
            revision: REVISION,
        };
        if let Some(db) = &db {
            let _ = db.save_lyrics(&track.title, &track.artist, &content);
        }
        return Some(found_or_missing(Lyrics {
            document: document_from(local.synced_raw.as_deref(), local.plain.as_deref(), None, false),
            offset_ms,
        }));
    }
    if cached.as_ref().is_some_and(is_current) {
        return Some(LyricsResult::Missing);
    }

    let stale = cached.as_ref().filter(|row| has_content(row));
    if settled.is_some_and(|settled| !settled()) {
        return None;
    }
    Some(match lookup_remote(track) {
        Remote::Found(fetched) => {
            let content = LyricsContent {
                synced: fetched.synced.clone(),
                plain: fetched.plain.clone(),
                lyricsfile: fetched.lyricsfile.clone(),
                instrumental: fetched.instrumental,
                revision: REVISION,
            };
            if let Some(db) = &db {
                let _ = db.save_lyrics(&track.title, &track.artist, &content);
            }
            found_or_missing(Lyrics {
                document: document_from(
                    fetched.synced.as_deref(),
                    fetched.plain.as_deref(),
                    fetched.lyricsfile.as_deref(),
                    fetched.instrumental,
                ),
                offset_ms,
            })
        }
        Remote::Missing => match stale {
            Some(row) => {
                if let Some(db) = &db {
                    let _ = db.set_lyrics_revision(&track.title, &track.artist, REVISION);
                }
                found_or_missing(lyrics_from_row(row))
            }
            None => {
                if let Some(db) = &db {
                    let _ = db.save_lyrics(
                        &track.title,
                        &track.artist,
                        &LyricsContent {
                            synced: None,
                            plain: None,
                            lyricsfile: None,
                            instrumental: false,
                            revision: REVISION,
                        },
                    );
                }
                if let Some(db) = &db {
                    let _ = db.age_lyrics(
                        &track.title,
                        &track.artist,
                        rand::random::<f64>() * MISS_JITTER_DAYS,
                    );
                }
                crate::logger::info(
                    "lyrics",
                    &format!(
                        "no lyrics for {} — {} (cached miss)",
                        track.title, track.artist
                    ),
                );
                LyricsResult::Missing
            }
        },
        Remote::Failed(failure) => match stale {
            Some(row) => found_or_missing(lyrics_from_row(row)),
            None => LyricsResult::Failed(failure),
        },
    })
}

/// How long a track has to stay the wanted one before lrclib is asked about it,
/// so skipping through a queue costs the cache reads and nothing on the
/// network.
const SETTLE_DELAY: Duration = Duration::from_millis(300);

/// Whether a lookup may go to the network right away or only once the track
/// has stayed wanted for `SETTLE_DELAY`.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Pace {
    Settled,
    Immediate,
}

/// The track the player is on, as far as lookups are concerned.
static WANTED: Mutex<Option<String>> = Mutex::new(None);

/// One lookup running on behalf of every caller that asks for the same track.
struct Flight {
    key: String,
    outcome: Mutex<Option<Option<LyricsResult>>>,
    done: Condvar,
}

static FLIGHTS: Mutex<Vec<Arc<Flight>>> = Mutex::new(Vec::new());

fn flight_key(track: &Track) -> String {
    format!("{}\u{1f}{}\u{1f}{}", track.rel_path, track.title, track.artist)
}

/// Records which track is current, so a lookup that waits out `SETTLE_DELAY`
/// can tell whether it is still wanted.
pub fn want(track: &Track) {
    if let Ok(mut wanted) = WANTED.lock() {
        *wanted = Some(flight_key(track));
    }
}

fn is_wanted(key: &str) -> bool {
    WANTED
        .lock()
        .map(|wanted| wanted.as_deref() == Some(key))
        .unwrap_or(true)
}

/// Publishes a flight's outcome and retires it, also when the leader panics.
struct Leader {
    flight: Arc<Flight>,
}

impl Leader {
    fn finish(&self, outcome: Option<LyricsResult>) {
        if let Ok(mut flights) = FLIGHTS.lock() {
            flights.retain(|flight| !Arc::ptr_eq(flight, &self.flight));
        }
        if let Ok(mut slot) = self.flight.outcome.lock() {
            if slot.is_none() {
                *slot = Some(outcome);
            }
        }
        self.flight.done.notify_all();
    }
}

impl Drop for Leader {
    fn drop(&mut self) {
        self.finish(None);
    }
}

/// Joins the lookup already running for `key`, or starts one: `Ok` is the
/// flight to wait on, `Err` the leader that has to run it.
fn join_or_lead(key: &str) -> Result<Arc<Flight>, Leader> {
    let Ok(mut flights) = FLIGHTS.lock() else {
        return Err(Leader {
            flight: Arc::new(Flight {
                key: key.to_string(),
                outcome: Mutex::new(None),
                done: Condvar::new(),
            }),
        });
    };
    if let Some(flight) = flights.iter().find(|flight| flight.key == key) {
        return Ok(Arc::clone(flight));
    }
    let flight = Arc::new(Flight {
        key: key.to_string(),
        outcome: Mutex::new(None),
        done: Condvar::new(),
    });
    flights.push(Arc::clone(&flight));
    Err(Leader { flight })
}

/// `fetch_blocking` for callers that may overlap: while one thread is looking
/// a track up, another asking for the same track waits for that answer instead
/// of repeating the request and the database write. Cache and local-file reads
/// are immediate; with `Pace::Settled` the network is only used once the track
/// has stayed wanted for `SETTLE_DELAY`, and `None` means it was skipped away
/// from first.
pub fn fetch_shared(
    db_path: &Path,
    music_root: &Path,
    track: &Track,
    pace: Pace,
) -> Option<LyricsResult> {
    let key = flight_key(track);
    match join_or_lead(&key) {
        Ok(flight) => {
            let mut outcome = flight.outcome.lock().ok()?;
            while outcome.is_none() {
                outcome = flight.done.wait(outcome).ok()?;
            }
            (*outcome).clone().flatten()
        }
        Err(leader) => {
            let settle = || {
                std::thread::sleep(SETTLE_DELAY);
                is_wanted(&key)
            };
            let gate: Option<&dyn Fn() -> bool> = match pace {
                Pace::Settled => Some(&settle),
                Pace::Immediate => None,
            };
            let result = resolve(db_path, music_root, track, gate);
            leader.finish(result.clone());
            result
        }
    }
}

/// How often a wait between retries looks at whether anyone still wants the
/// answer.
const WAIT_SLICE: Duration = Duration::from_millis(250);

/// Sleeps for `seconds` in slices and says whether the answer is still wanted
/// afterwards: not once the listener moved to another track, `stop` was raised
/// or the receiving end went away.
fn keep_waiting(
    seconds: f64,
    still_wanted: &dyn Fn() -> bool,
    stop: &AtomicBool,
    tx: &async_channel::Sender<Option<LyricsResult>>,
) -> bool {
    let until = Instant::now() + Duration::from_secs_f64(seconds);
    loop {
        if stop.load(Ordering::Relaxed) || tx.is_closed() || !still_wanted() {
            return false;
        }
        let left = until.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return true;
        }
        std::thread::sleep(left.min(WAIT_SLICE));
    }
}

/// `fetch_shared` for the lyrics a listener is waiting on: a lookup lrclib
/// could not answer is asked again with growing pauses, out of sight, instead
/// of being reported at once. The answer goes to `tx` (`None` when the track
/// was skipped away from first); a failure that outlasts the quiet window is
/// sent once, and the pauses go on at a slow pace so the lyrics still arrive
/// when lrclib returns. The lookup ends with `stop`, with the track no longer
/// being the wanted one, or with `tx` closing.
pub fn fetch_patient(
    db_path: &Path,
    music_root: &Path,
    track: &Track,
    pace: Pace,
    stop: &AtomicBool,
    tx: &async_channel::Sender<Option<LyricsResult>>,
) {
    let key = flight_key(track);
    let mut pace = pace;
    let mut failures = 0;
    loop {
        let outcome = fetch_shared(db_path, music_root, track, pace);
        pace = Pace::Immediate;
        let Some(LyricsResult::Failed(failure)) = outcome else {
            let _ = tx.send_blocking(outcome);
            return;
        };
        failures += 1;
        let cooldown = crate::precache::LRCLIB.cooldown_left().as_secs_f64();
        let pause = match next_retry(failure, failures, cooldown) {
            Retry::GiveUp => {
                let _ = tx.send_blocking(Some(LyricsResult::Failed(failure)));
                return;
            }
            Retry::Show(pause) => {
                if tx
                    .send_blocking(Some(LyricsResult::Failed(failure)))
                    .is_err()
                {
                    return;
                }
                pause
            }
            Retry::Quietly(pause) => pause,
        };
        if !keep_waiting(pause, &|| is_wanted(&key), stop, tx) {
            return;
        }
    }
}

/// Remembers the listener's timing correction for a track's lyrics.
pub fn save_offset(db_path: &Path, track: &Track, offset_ms: i64) {
    if let Ok(db) = Db::open(db_path) {
        let _ = db.save_lyrics_offset(&track.title, &track.artist, offset_ms);
    }
}

/// Asks the Flaccy Server a remote song comes from, which looks lyrics up once
/// for every device, and LRCLIB otherwise or when the server could not say,
/// through the gate the lyrics panel and the background lane share.
fn lookup_remote(track: &Track) -> Remote {
    if let Some(answer) = crate::remote::handle().and_then(|remote| remote.server_lyrics(&track.rel_path)) {
        return from_server(answer);
    }
    Lrclib::new(user_agent(), &crate::precache::LRCLIB).lookup(&SongQuery {
        title: &track.title,
        artist: &track.artist,
        album: &track.album,
        duration: track.duration,
    })
}

/// A Flaccy Server's `found` or `missing` answer as an LRCLIB lookup would
/// have given it, so it is kept and aged the same way.
fn from_server(answer: ServerLyrics) -> Remote {
    if answer.status != "found" {
        return Remote::Missing;
    }
    Remote::Found(Fetched {
        synced: answer.synced,
        plain: answer.plain,
        lyricsfile: answer.lyricsfile,
        instrumental: answer.instrumental,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use flaccy_library::lrclib::MISS_TTL_DAYS;
    use flaccy_shared::lyrics::parse_lrc;

    #[test]
    fn a_servers_answer_is_kept_like_an_lrclib_one() {
        let found = from_server(ServerLyrics {
            status: "found".into(),
            synced: Some("[00:01.00]Rise".into()),
            lyricsfile: Some("version: 1.0".into()),
            ..ServerLyrics::default()
        });
        let Remote::Found(fetched) = found else { panic!("a found answer is lyrics") };
        assert_eq!(fetched.synced.as_deref(), Some("[00:01.00]Rise"));
        assert_eq!(fetched.lyricsfile.as_deref(), Some("version: 1.0"));
        assert!(matches!(from_server(ServerLyrics { status: "missing".into(), ..ServerLyrics::default() }), Remote::Missing));
    }

    #[test]
    fn the_offset_moves_the_song_time_opposite_to_the_position() {
        let lyrics = Lyrics {
            document: parse_lrc("[00:10.00]a\n[00:20.00]b"),
            offset_ms: 500,
        };
        assert_eq!(lyrics.text_at(10.4), None);
        assert_eq!(lyrics.text_at(10.6), Some("a"));
        let earlier = Lyrics {
            offset_ms: -500,
            ..lyrics
        };
        assert_eq!(earlier.text_at(9.6), Some("a"));
    }

    fn scratch_dir(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("flaccy-lyrics-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn track(rel_path: &str) -> Track {
        Track {
            id: 1,
            rel_path: rel_path.to_string(),
            title: "Song".to_string(),
            artist: "Artist".to_string(),
            album: "Album".to_string(),
            album_artist: None,
            track_number: 1,
            duration: 100.0,
            codec: None,
            bit_depth: None,
            sample_rate: None,
            channels: None,
            loved: false,
            play_count: 0,
            date_added: 0,
            last_played: None,
            revision: 1,
            revised_at: None,
            file_modified_ms: None,
            disc_number: None,
            tagged: Default::default(),
        }
    }

    #[test]
    fn a_cached_miss_does_not_hide_a_lrc_file_added_since() {
        let dir = scratch_dir("miss-then-sidecar");
        let db_path = dir.join("library.sqlite");
        let db = Db::open(&db_path).unwrap();
        db.save_lyrics(
            "Song",
            "Artist",
            &LyricsContent {
                synced: None,
                plain: None,
                lyricsfile: None,
                instrumental: false,
                revision: REVISION,
            },
        )
        .unwrap();
        drop(db);
        assert!(matches!(
            fetch_blocking(&db_path, &dir, &track("missing.flac")),
            LyricsResult::Missing
        ));
        std::fs::write(dir.join("song.lrc"), "[00:05.00]Hello there").unwrap();
        match fetch_blocking(&db_path, &dir, &track("song.flac")) {
            LyricsResult::Found(lyrics) => {
                assert_eq!(lyrics.document.lines.last().unwrap().text, "Hello there");
            }
            _ => panic!("the sidecar should have been read past the cached miss"),
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn cache_found(db_path: &Path) {
        let db = Db::open(db_path).unwrap();
        db.save_lyrics(
            "Song",
            "Artist",
            &LyricsContent {
                synced: Some("[00:05.00]Cached".to_string()),
                plain: None,
                lyricsfile: None,
                instrumental: false,
                revision: REVISION,
            },
        )
        .unwrap();
    }

    #[test]
    fn a_lookup_skipped_away_from_never_reaches_the_network() {
        let dir = scratch_dir("skipped");
        let db_path = dir.join("library.sqlite");
        drop(Db::open(&db_path).unwrap());
        let result = resolve(&db_path, &dir, &track("gone.flac"), Some(&|| false));
        assert!(result.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_cached_answer_is_read_without_waiting_to_settle() {
        let dir = scratch_dir("cache-hit");
        let db_path = dir.join("library.sqlite");
        cache_found(&db_path);
        let result = resolve(&db_path, &dir, &track("song.flac"), Some(&|| false));
        assert!(matches!(result, Some(LyricsResult::Found(_))));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn overlapping_lookups_for_one_track_all_get_the_answer() {
        let dir = scratch_dir("overlap");
        let db_path = dir.join("library.sqlite");
        cache_found(&db_path);
        want(&track("song.flac"));
        let handles: Vec<_> = (0..4)
            .map(|_| {
                let (db_path, dir) = (db_path.clone(), dir.clone());
                std::thread::spawn(move || {
                    fetch_shared(&db_path, &dir, &track("song.flac"), Pace::Settled)
                })
            })
            .collect();
        for handle in handles {
            assert!(matches!(
                handle.join().unwrap(),
                Some(LyricsResult::Found(_))
            ));
        }
        let key = flight_key(&track("song.flac"));
        assert!(!FLIGHTS.lock().unwrap().iter().any(|flight| flight.key == key));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_patient_lookup_that_finds_the_answer_sends_it_once_and_ends() {
        let dir = scratch_dir("patient-hit");
        let db_path = dir.join("library.sqlite");
        cache_found(&db_path);
        let (tx, rx) = async_channel::unbounded();
        fetch_patient(&db_path, &dir, &track("patient.flac"), Pace::Immediate, &AtomicBool::new(false), &tx);
        drop(tx);
        assert!(matches!(rx.try_recv(), Ok(Some(LyricsResult::Found(_)))));
        assert!(rx.try_recv().is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_patient_lookup_skipped_away_from_says_so_and_ends() {
        let dir = scratch_dir("patient-skipped");
        let db_path = dir.join("library.sqlite");
        drop(Db::open(&db_path).unwrap());
        let (tx, rx) = async_channel::unbounded();
        fetch_patient(&db_path, &dir, &track("gone.flac"), Pace::Settled, &AtomicBool::new(false), &tx);
        drop(tx);
        assert!(matches!(rx.try_recv(), Ok(None)));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn waiting_between_retries_ends_for_a_stop_a_closed_listener_or_another_track() {
        let (tx, rx) = async_channel::unbounded();
        let wanted = || true;
        assert!(keep_waiting(0.0, &wanted, &AtomicBool::new(false), &tx));
        assert!(!keep_waiting(5.0, &wanted, &AtomicBool::new(true), &tx));
        assert!(!keep_waiting(5.0, &|| false, &AtomicBool::new(false), &tx));
        drop(rx);
        assert!(!keep_waiting(5.0, &wanted, &AtomicBool::new(false), &tx));
    }

    #[test]
    fn a_miss_is_stored_up_to_a_week_old_and_a_found_answer_is_not_aged() {
        let dir = scratch_dir("aged");
        let db = Db::open(&dir.join("library.sqlite")).unwrap();
        let miss = LyricsContent {
            synced: None,
            plain: None,
            lyricsfile: None,
            instrumental: false,
            revision: REVISION,
        };
        db.save_lyrics("Song", "Artist", &miss).unwrap();
        db.age_lyrics("Song", "Artist", 7.0).unwrap();
        let aged = db.fetch_lyrics("Song", "Artist").unwrap();
        assert!(aged.age_days > 6.99 && aged.age_days < 7.1, "{}", aged.age_days);
        assert!(is_current(&aged));
        db.age_lyrics("Song", "Artist", MISS_TTL_DAYS).unwrap();
        assert!(!is_current(&db.fetch_lyrics("Song", "Artist").unwrap()));
        assert!(!is_cached(&db, &track("x.flac")));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
