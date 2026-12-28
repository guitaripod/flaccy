//! Sound Check on Linux: every file's measured loudness, one background thread
//! that measures what is missing, and the levels handed to the equalizer
//! element. The playing song and the next two always come first, then the rest
//! of the library. Files are decoded by GStreamer to 32-bit float at their own
//! rate and measured by `flaccy_shared::equalizer::loudness`, the same meter
//! the Apple clients run. A server song is never decoded here: its level is
//! the loudness its Flaccy Server measured, which the catalog sync files in
//! the same table (`remote::sync::server_loudness`). Mirrors `Features/SoundCheck/SoundCheckStore.swift`.

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::library::Track;
use flaccy_library::db::{Db, SoundCheckMeasurement};
use flaccy_library::server_sync::{record_scalar, song_key_of};
use flaccy_shared::equalizer::loudness::LoudnessMeter;
use flaccy_shared::remote::remote_path;
use flaccy_shared::synced_settings::SOUND_CHECK;
use gst::prelude::*;
use gtk::glib;
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, UNIX_EPOCH};

/// How many songs from the playing one on are measured before the rest of the library.
const AHEAD: usize = 3;

pub struct SoundCheckHandle {
    tx: RefCell<Option<async_channel::Sender<Plan>>>,
    measured: RefCell<HashMap<String, SoundCheckMeasurement>>,
    loaded: Cell<bool>,
    measured_this_session: Cell<usize>,
    planned: Cell<bool>,
}

impl SoundCheckHandle {
    pub fn new() -> Self {
        Self {
            tx: RefCell::new(None),
            measured: RefCell::new(HashMap::new()),
            loaded: Cell::new(false),
            measured_this_session: Cell::new(0),
            planned: Cell::new(false),
        }
    }

    /// How many of `tracks` are measured.
    pub fn measured_count(&self, tracks: &[Track]) -> usize {
        let measured = self.measured.borrow();
        tracks.iter().filter(|t| measured.contains_key(&t.rel_path)).count()
    }

    pub fn measurement(&self, rel_path: &str) -> Option<SoundCheckMeasurement> {
        self.measured.borrow().get(rel_path).copied()
    }

}

#[derive(Clone)]
struct Job {
    rel_path: String,
    path: PathBuf,
    title: String,
    artist: String,
    known: Option<SoundCheckMeasurement>,
}

struct Plan {
    jobs: Vec<Job>,
}

enum Outcome {
    Measured { job: Job, measurement: SoundCheckMeasurement, took: Duration },
    Failed { job: Job, reason: String },
}

/// Starts the worker and follows the player and the library. Called once at launch.
pub fn start(core: &Rc<AppCore>) {
    load(core);
    let (tx, rx) = async_channel::unbounded::<Plan>();
    let (done_tx, done_rx) = async_channel::unbounded::<Outcome>();
    let db_path = core.db_path.clone();
    std::thread::Builder::new()
        .name("flaccy-sound-check".into())
        .spawn(move || run(&db_path, &rx, &done_tx))
        .ok();
    *core.sound_check.tx.borrow_mut() = Some(tx);

    let weak = Rc::downgrade(core);
    glib::spawn_future_local(async move {
        while let Ok(outcome) = done_rx.recv().await {
            let Some(core) = weak.upgrade() else {
                return;
            };
            receive(&core, outcome);
        }
    });

    let weak = Rc::downgrade(core);
    core.hub.subscribe(move |event| {
        let Some(core) = weak.upgrade() else {
            return false;
        };
        if matches!(
            event,
            AppEvent::TrackChanged(_) | AppEvent::QueueChanged | AppEvent::LibraryReloaded | AppEvent::ScanFinished { .. }
        ) {
            if matches!(event, AppEvent::LibraryReloaded) {
                core.sound_check.loaded.set(false);
                load(&core);
                publish_levels(&core);
            }
            plan_soon(&core);
        }
        true
    });
    publish_levels(core);
    plan_soon(core);
}

/// Turns Sound Check on or off: the setting is kept, every song moves to its new level at once,
/// and through Flaccy Server every other Flaccy follows.
pub fn set_enabled(core: &Rc<AppCore>, on: bool) {
    if !store(core, on) {
        return;
    }
    if let Err(error) = record_scalar(&core.db, SOUND_CHECK, Value::Bool(on)) {
        crate::logger::error("server-sync", &format!("Sound Check not queued for Flaccy Server: {error}"));
        return;
    }
    if let Some(sync) = core.server_sync.get() {
        sync.poke();
    }
}

/// Takes the Sound Check setting another device chose, without sending it back.
pub fn adopt_synced(core: &Rc<AppCore>, on: bool) {
    if store(core, on) {
        crate::logger::info("server-sync", "Sound Check follows Flaccy Server");
    }
}

/// Keeps the setting and moves every song to its new level. Answers whether anything changed.
fn store(core: &Rc<AppCore>, on: bool) -> bool {
    if core.config.borrow().sound_check == on {
        return false;
    }
    core.config.borrow_mut().sound_check = on;
    core.save_config();
    crate::logger::info("playback", &format!("Sound Check {}", if on { "on" } else { "off" }));
    publish_levels(core);
    plan_soon(core);
    core.hub.emit(&AppEvent::SoundCheckChanged);
    true
}

pub fn is_enabled(core: &AppCore) -> bool {
    core.config.borrow().sound_check
}

/// The Sound Check level the song plays at: 0 while Sound Check is off or the song is unmeasured.
pub fn tenths_for(core: &AppCore, track: &Track) -> i32 {
    if !is_enabled(core) {
        return 0;
    }
    core.sound_check.measurement(&track.rel_path).map_or(0, |m| m.tenths())
}

/// What the switch's row says under its name: what it does while off, how far the measuring got while on.
pub fn detail(core: &AppCore) -> String {
    if !is_enabled(core) {
        return HINT.to_string();
    }
    let library = core.library.borrow();
    let local: Vec<Track> = library
        .tracks
        .iter()
        .filter(|t| !remote_path::is_remote(&t.rel_path))
        .cloned()
        .collect();
    let measured = core.sound_check.measured_count(&local);
    if measured >= local.len() {
        "Every song measured".to_string()
    } else {
        format!(
            "{} of {} songs measured",
            crate::history_sync::group_thousands(measured as i64),
            crate::history_sync::group_thousands(local.len() as i64)
        )
    }
}

pub const HINT: &str = "Plays every song at the same loudness";

fn load(core: &AppCore) {
    if core.sound_check.loaded.replace(true) {
        return;
    }
    match core.db.sound_check_measurements() {
        Ok(measured) => *core.sound_check.measured.borrow_mut() = measured,
        Err(err) => crate::logger::error("database", &format!("Sound Check measurements could not be read: {err}")),
    }
}

/// Hands the element every measured song's level by song key, and whether Sound Check is on.
fn publish_levels(core: &AppCore) {
    let measured = core.sound_check.measured.borrow();
    let library = core.library.borrow();
    let mut levels = HashMap::new();
    for track in &library.tracks {
        if let Some(measurement) = measured.get(&track.rel_path) {
            levels.insert(song_key_of(&track.title, &track.artist), measurement.tenths());
        }
    }
    core.eq.shared().set_sound_check(is_enabled(core), levels);
}

/// Sends the worker a new plan once the queue and library have settled.
fn plan_soon(core: &Rc<AppCore>) {
    if core.sound_check.planned.replace(true) {
        return;
    }
    let weak = Rc::downgrade(core);
    glib::timeout_add_local_once(Duration::from_millis(400), move || {
        if let Some(core) = weak.upgrade() {
            core.sound_check.planned.set(false);
            send_plan(&core);
        }
    });
}

fn send_plan(core: &AppCore) {
    let jobs = if is_enabled(core) { plan(core) } else { Vec::new() };
    if let Some(tx) = core.sound_check.tx.borrow().as_ref() {
        let _ = tx.send_blocking(Plan { jobs });
    }
}

/// The songs to measure, in order: the playing one and the next two, then
/// every other song of the library on this computer.
fn plan(core: &AppCore) -> Vec<Job> {
    let root = core.music_root();
    let measured = core.sound_check.measured.borrow();
    let snapshot = core.player.queue_snapshot();
    let library = core.library.borrow();
    let ahead = snapshot.queue.iter().skip(snapshot.current).take(AHEAD);
    let mut seen = std::collections::HashSet::new();
    let mut jobs = Vec::new();
    for track in ahead.chain(library.tracks.iter()) {
        if remote_path::is_remote(&track.rel_path) || !seen.insert(track.rel_path.clone()) {
            continue;
        }
        jobs.push(Job {
            rel_path: track.rel_path.clone(),
            path: track.abs_path(&root),
            title: track.title.clone(),
            artist: track.artist.clone(),
            known: measured.get(&track.rel_path).copied(),
        });
    }
    jobs
}

fn receive(core: &Rc<AppCore>, outcome: Outcome) {
    match outcome {
        Outcome::Measured { job, measurement, took } => {
            core.sound_check
                .measured
                .borrow_mut()
                .insert(job.rel_path.clone(), measurement);
            core.eq
                .shared()
                .set_sound_check_level(&job.title, &job.artist, measurement.tenths());
            let count = core.sound_check.measured_this_session.get() + 1;
            core.sound_check.measured_this_session.set(count);
            if count <= 3 || count % 100 == 0 {
                crate::logger::info(
                    "playback",
                    &format!(
                        "Sound Check measured {}: {} LUFS, peak {:.3}, level {} tenths in {} ms ({count} this session)",
                        job.title,
                        measurement.lufs.map_or("silent".to_string(), |l| format!("{l:.1}")),
                        measurement.peak,
                        measurement.tenths(),
                        took.as_millis()
                    ),
                );
            }
            core.hub.emit(&AppEvent::SoundCheckChanged);
        }
        Outcome::Failed { job, reason } => {
            crate::logger::warn("playback", &format!("Sound Check could not measure {}: {reason}", job.rel_path));
        }
    }
}

fn run(db_path: &Path, rx: &async_channel::Receiver<Plan>, done: &async_channel::Sender<Outcome>) {
    let db = match Db::open(db_path) {
        Ok(db) => db,
        Err(err) => {
            crate::logger::error("database", &format!("Sound Check worker could not open the library: {err}"));
            return;
        }
    };
    let mut failed = std::collections::HashSet::new();
    let mut current: Option<Plan> = None;
    loop {
        if current.as_ref().is_none_or(|plan| plan.jobs.is_empty()) {
            match rx.recv_blocking() {
                Ok(plan) => current = Some(plan),
                Err(_) => return,
            }
        }
        while let Ok(newer) = rx.try_recv() {
            current = Some(newer);
        }
        let Some(plan) = current.as_mut() else { continue };
        if plan.jobs.is_empty() {
            continue;
        }
        let job = plan.jobs.remove(0);
        if failed.contains(&job.rel_path) {
            continue;
        }
        let Some(stamp) = stamp(&job.path) else {
            continue;
        };
        if job.known.is_some_and(|known| known.matches(stamp.0, stamp.1)) {
            continue;
        }
        let started = Instant::now();
        match measure(&job.path) {
            Ok(result) => {
                let measurement = SoundCheckMeasurement {
                    size_bytes: stamp.0,
                    modified_ms: stamp.1,
                    lufs: result.lufs,
                    peak: result.peak,
                };
                if let Err(err) = db.record_sound_check(&job.rel_path, &measurement) {
                    crate::logger::error("database", &format!("Sound Check could not keep a measurement: {err}"));
                }
                let _ = done.send_blocking(Outcome::Measured { job, measurement, took: started.elapsed() });
            }
            Err(reason) => {
                failed.insert(job.rel_path.clone());
                let _ = done.send_blocking(Outcome::Failed { job, reason });
            }
        }
    }
}

/// The file's size and modification time in milliseconds, which say whether a measurement still holds.
pub fn stamp(path: &Path) -> Option<(i64, i64)> {
    let metadata = std::fs::metadata(path).ok()?;
    let modified = metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .map_or(0, |since| since.as_millis() as i64);
    Some((metadata.len() as i64, modified))
}

/// Decodes the whole file through GStreamer and measures every sample.
pub fn measure(path: &Path) -> Result<flaccy_shared::equalizer::loudness::LoudnessResult, String> {
    let pipeline = gst::parse::launch(
        "filesrc name=src ! decodebin ! audioconvert ! audio/x-raw,format=F32LE,layout=interleaved ! fakesink name=sink signal-handoffs=true sync=false",
    )
    .map_err(|err| err.to_string())?
    .downcast::<gst::Pipeline>()
    .map_err(|_| "not a pipeline".to_string())?;
    let source = pipeline.by_name("src").ok_or("no source")?;
    source.set_property("location", path.to_string_lossy().to_string());
    let sink = pipeline.by_name("sink").ok_or("no sink")?;
    let meter: Arc<Mutex<Option<LoudnessMeter>>> = Arc::new(Mutex::new(None));
    let feed = Arc::clone(&meter);
    sink.connect("handoff", false, move |values| {
        let buffer = values.get(1).and_then(|v| v.get::<gst::Buffer>().ok());
        let pad = values.get(2).and_then(|v| v.get::<gst::Pad>().ok());
        if let (Some(buffer), Some(pad), Ok(mut slot)) = (buffer, pad, feed.lock()) {
            if slot.is_none() {
                if let Some(info) = pad.current_caps().and_then(|caps| gst_audio::AudioInfo::from_caps(&caps).ok()) {
                    *slot = Some(LoudnessMeter::new(f64::from(info.rate()), info.channels() as usize));
                }
            }
            if let (Some(meter), Ok(map)) = (slot.as_mut(), buffer.map_readable()) {
                let bytes = map.as_slice();
                let samples: Vec<f32> = bytes
                    .chunks_exact(4)
                    .map(|chunk| f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]))
                    .collect();
                meter.feed(&samples);
            }
        }
        None
    });
    pipeline.set_state(gst::State::Playing).map_err(|err| err.to_string())?;
    let bus = pipeline.bus().ok_or("no bus")?;
    let outcome = match bus.timed_pop_filtered(
        gst::ClockTime::from_seconds(600),
        &[gst::MessageType::Eos, gst::MessageType::Error],
    ) {
        Some(message) => match message.view() {
            gst::MessageView::Eos(_) => Ok(()),
            gst::MessageView::Error(err) => Err(err.error().to_string()),
            _ => Err("unexpected message".to_string()),
        },
        None => Err("timed out".to_string()),
    };
    let _ = pipeline.set_state(gst::State::Null);
    outcome?;
    let slot = meter.lock().map_err(|_| "meter poisoned".to_string())?;
    slot.as_ref().map(|m| m.result()).ok_or_else(|| "no audio".to_string())
}

/// `FLACCY_DEMO_SOUND_CHECK=drill`: measures six songs of the library on this
/// computer off the main thread, checks every one reads as a loudness or as
/// silence, a second measurement agrees exactly, the database keeps it, and
/// turning Sound Check on and off moves the element's level for the song.
/// Sound Check is left as it was found. Logs SOUND CHECK DRILL PASSED.
pub fn drill(core: &Rc<AppCore>) {
    let root = core.music_root();
    let library = core.library.borrow();
    let local: Vec<Track> = library
        .tracks
        .iter()
        .filter(|t| !remote_path::is_remote(&t.rel_path) && t.abs_path(&root).exists())
        .cloned()
        .collect();
    drop(library);
    let failures = Rc::new(Cell::new(0u32));
    check(&failures, !local.is_empty(), &format!("the library has songs on this computer ({})", local.len()));
    if local.is_empty() {
        return finish(&failures);
    }
    let step = (local.len() / 6).max(1);
    let picks: Vec<Track> = local.iter().step_by(step).take(6).cloned().collect();
    let paths: Vec<PathBuf> = picks.iter().map(|t| t.abs_path(&root)).collect();
    let (tx, rx) = async_channel::bounded(1);
    std::thread::spawn(move || {
        let mut results = Vec::new();
        for path in &paths {
            let started = Instant::now();
            results.push((measure(path), started.elapsed(), stamp(path)));
        }
        let again = paths.first().map(|path| measure(path));
        let _ = tx.send_blocking((results, again));
    });
    let core = Rc::clone(core);
    glib::spawn_future_local(async move {
        let Ok((results, again)) = rx.recv().await else {
            return;
        };
        let mut audio = 0.0;
        let mut seconds = 0.0;
        let mut first: Option<(Track, SoundCheckMeasurement)> = None;
        for (track, (result, took, stamp)) in picks.iter().zip(results) {
            audio += track.duration;
            seconds += took.as_secs_f64();
            match result {
                Ok(result) => {
                    let sane = result.lufs.is_none_or(|l| l > -70.0 && l < 3.0) && result.peak <= 4.0;
                    let measurement = SoundCheckMeasurement {
                        size_bytes: stamp.map_or(0, |s| s.0),
                        modified_ms: stamp.map_or(0, |s| s.1),
                        lufs: result.lufs,
                        peak: result.peak,
                    };
                    check(
                        &failures,
                        sane,
                        &format!(
                            "{} [{} {} Hz]: {} LUFS, peak {:.3}, level {}, {} ms for {} s",
                            track.title,
                            track.codec.clone().unwrap_or_default(),
                            track.sample_rate.unwrap_or(0),
                            result.lufs.map_or("silent".to_string(), |l| format!("{l:.2}")),
                            result.peak,
                            measurement.tenths(),
                            took.as_millis(),
                            track.duration as i64
                        ),
                    );
                    if first.is_none() {
                        first = Some((track.clone(), measurement));
                    }
                }
                Err(reason) => check(&failures, false, &format!("{} could be measured: {reason}", track.title)),
            }
        }
        crate::logger::info(
            "playback",
            &format!(
                "SoundCheckDrill: measured {} s of music in {seconds:.1} s, {}x real time",
                audio as i64,
                (audio / seconds.max(0.001)) as i64
            ),
        );
        let Some((track, measurement)) = first else {
            return finish(&failures);
        };
        let agrees = again
            .and_then(|r| r.ok())
            .is_some_and(|r| r.lufs == measurement.lufs && r.peak == measurement.peak);
        check(&failures, agrees, &format!("measuring {} again agrees", track.title));
        let kept = core.db.record_sound_check(&track.rel_path, &measurement).is_ok()
            && core.db.sound_check_measurements().ok().and_then(|m| m.get(&track.rel_path).copied()) == Some(measurement);
        check(&failures, kept, "the measurement is kept in the library database");
        core.sound_check
            .measured
            .borrow_mut()
            .insert(track.rel_path.clone(), measurement);

        let was_on = is_enabled(&core);
        let own = flaccy_shared::equalizer::sound_check::combined(core.song_gain(&track), core.album_gain_of(&track), 0);
        let shared = core.eq.shared();
        set_enabled(&core, false);
        check(
            &failures,
            shared.level_for(&track.title, &track.artist, &track.rel_path) == own,
            &format!("with Sound Check off the song runs its own volume and its album's ({own})"),
        );
        set_enabled(&core, true);
        let combined = flaccy_shared::equalizer::sound_check::combined(own, 0, measurement.tenths());
        check(
            &failures,
            shared.level_for(&track.title, &track.artist, &track.rel_path) == combined && tenths_for(&core, &track) == measurement.tenths(),
            &format!("turning Sound Check on moves the song to {combined}"),
        );
        set_enabled(&core, false);
        check(
            &failures,
            shared.level_for(&track.title, &track.artist, &track.rel_path) == own,
            "turning it off takes the level away",
        );
        set_enabled(&core, was_on);
        finish(&failures);
    });
}

fn check(failures: &Cell<u32>, passed: bool, what: &str) {
    if passed {
        crate::logger::info("playback", &format!("SoundCheckDrill PASS: {what}"));
    } else {
        failures.set(failures.get() + 1);
        crate::logger::error("playback", &format!("SoundCheckDrill FAIL: {what}"));
    }
}

fn finish(failures: &Cell<u32>) {
    if failures.get() == 0 {
        crate::logger::info("playback", "SOUND CHECK DRILL PASSED");
    } else {
        crate::logger::error("playback", &format!("SOUND CHECK DRILL FAILED ({})", failures.get()));
    }
}
