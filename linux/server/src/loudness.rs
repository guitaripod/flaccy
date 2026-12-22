//! Sound Check for everyone the server plays to: every song's integrated
//! loudness and sample peak, measured once by decoding it through ffmpeg into
//! the same BS.1770 meter the Flaccy clients run
//! (`flaccy_shared::equalizer::loudness`), kept in the library database's
//! `soundCheck` table under the song's path with its size and modification
//! time, and answered on every song as OpenSubsonic `replayGain`. Flaccy
//! clients play a streamed song at the right level from its first second, and
//! any OpenSubsonic player that reads `replayGain` gets the same. Without
//! ffmpeg nothing is measured and songs carry no `replayGain`.

use crate::state::AppState;
use flaccy_library::db::SoundCheckMeasurement;
use flaccy_library::{logger, os};
use flaccy_shared::equalizer::loudness::{LoudnessMeter, LoudnessResult};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::time::{Duration, Instant, UNIX_EPOCH};

/// How long the task rests after a pass before it looks again when no rescan wakes it sooner.
const IDLE: Duration = Duration::from_secs(600);

/// How many new measurements move `lastScan` mid-pass, so clients pick up a long first pass in steps.
const ANNOUNCE_EVERY: usize = 2000;

/// The rate and channel count asked of ffmpeg for a song whose scan did not record them.
const FALLBACK_RATE: u32 = 48_000;
const FALLBACK_CHANNELS: u32 = 2;

/// One song waiting to be measured.
#[derive(Clone, Debug)]
pub struct Job {
    pub row_id: i64,
    pub rel_path: String,
    pub path: PathBuf,
    pub rate: u32,
    pub channels: u32,
    pub stamp: (i64, i64),
}

/// Measures every song that has no measurement, or one taken of an older
/// file, one at a time and at the lowest priority, then rests until the
/// catalog is rebuilt or [`IDLE`] passes. Runs for the life of the server.
pub async fn keep_measured(state: AppState) {
    let Some(program) = state.0.ffmpeg.clone() else {
        return;
    };
    let mut announced = false;
    let mut rebuilt = state.catalog_watch();
    loop {
        rebuilt.borrow_and_update();
        let scan_state = state.clone();
        let jobs = tokio::task::spawn_blocking(move || pending(&scan_state)).await.unwrap_or_default();
        if !jobs.is_empty() && !announced {
            logger::info("loudness", &format!("measuring the loudness of {} songs for Sound Check", jobs.len()));
            announced = true;
        }
        let started = Instant::now();
        let mut measured = 0usize;
        for job in jobs {
            let program = program.clone();
            let work_state = state.clone();
            let outcome = tokio::task::spawn_blocking(move || {
                let result = measure(&program, &job.path, job.rate, job.channels);
                (job, result, work_state)
            })
            .await;
            let Ok((job, result, work_state)) = outcome else { continue };
            match result {
                Ok(result) => {
                    keep(&work_state, &job, &result);
                    measured += 1;
                    if measured % ANNOUNCE_EVERY == 0 {
                        crate::refresh::mark_library_changed(&work_state);
                    }
                }
                Err(MeasureError::MissingProgram) => {
                    logger::warn(
                        "loudness",
                        "ffmpeg is not installed, so songs carry no loudness for Sound Check; install ffmpeg and restart the server",
                    );
                    return;
                }
                Err(MeasureError::Failed(reason)) => {
                    logger::warn("loudness", &format!("could not measure {}: {reason}", job.rel_path));
                    keep(&work_state, &job, &LoudnessResult { lufs: None, peak: 0.0 });
                }
            }
        }
        if measured > 0 {
            crate::refresh::mark_library_changed(&state);
            logger::info(
                "loudness",
                &format!("measured {measured} songs for Sound Check in {:.0} s", started.elapsed().as_secs_f64()),
            );
            announced = false;
        }
        tokio::select! {
            _ = rebuilt.changed() => {}
            () = tokio::time::sleep(IDLE) => {}
        }
    }
}

/// Every song in the catalog whose file has no measurement for its current size and modification time.
pub fn pending(state: &AppState) -> Vec<Job> {
    let known = state.db().sound_check_measurements().unwrap_or_default();
    let root = state.music_root().to_path_buf();
    let catalog = state.catalog();
    catalog
        .songs_in_order()
        .filter_map(|song| {
            let row = &song.row;
            let path = root.join(&row.rel_path);
            let stamp = stamp(&path)?;
            if known.get(&row.rel_path).is_some_and(|m| m.matches(stamp.0, stamp.1)) {
                return None;
            }
            Some(Job {
                row_id: row.id,
                rel_path: row.rel_path.clone(),
                path,
                rate: row.sample_rate.filter(|rate| *rate > 0).map_or(FALLBACK_RATE, |rate| rate as u32),
                channels: row.channels.filter(|count| *count > 0).map_or(FALLBACK_CHANNELS, |count| count as u32),
                stamp,
            })
        })
        .collect()
}

/// Keeps a measurement in the database and the catalog; a failed or silent
/// song is kept too, so it is not decoded again until its file changes.
pub fn keep(state: &AppState, job: &Job, result: &LoudnessResult) {
    let measurement = SoundCheckMeasurement {
        size_bytes: job.stamp.0,
        modified_ms: job.stamp.1,
        lufs: result.lufs,
        peak: result.peak,
    };
    if let Err(err) = state.db().record_sound_check(&job.rel_path, &measurement) {
        logger::error("loudness", &format!("could not keep the loudness of {}: {err}", job.rel_path));
    }
    state
        .catalog_mut()
        .set_loudness(job.row_id, result.lufs.map(|lufs| (lufs, result.peak)));
}

/// The file's size and modification time in milliseconds.
pub fn stamp(path: &Path) -> Option<(i64, i64)> {
    let metadata = std::fs::metadata(path).ok()?;
    let modified = metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .map_or(0, |since| since.as_millis() as i64);
    Some((metadata.len() as i64, modified))
}

#[derive(Debug)]
pub enum MeasureError {
    MissingProgram,
    Failed(String),
}

/// Decodes `path` to 32-bit float at `rate` and `channels` through `program`
/// and measures every sample.
pub fn measure(program: &str, path: &Path, rate: u32, channels: u32) -> Result<LoudnessResult, MeasureError> {
    let mut child = os::background_command(program)
        .args(["-nostdin", "-v", "error", "-i"])
        .arg(path)
        .args(["-map", "0:a:0", "-vn", "-f", "f32le", "-c:a", "pcm_f32le"])
        .args(["-ar", &rate.to_string(), "-ac", &channels.to_string(), "pipe:1"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|err| match err.kind() {
            std::io::ErrorKind::NotFound => MeasureError::MissingProgram,
            _ => MeasureError::Failed(err.to_string()),
        })?;
    lower_priority(&child);
    let mut stdout = child.stdout.take().ok_or_else(|| MeasureError::Failed("no output pipe".into()))?;
    let mut meter = LoudnessMeter::new(f64::from(rate), channels as usize);
    let frame_bytes = 4 * channels as usize;
    let mut buffer = vec![0u8; 256 * 1024];
    let mut carried = 0usize;
    let mut samples: Vec<f32> = Vec::with_capacity(buffer.len() / 4);
    loop {
        let read = stdout
            .read(&mut buffer[carried..])
            .map_err(|err| MeasureError::Failed(err.to_string()))?;
        if read == 0 {
            break;
        }
        let filled = carried + read;
        let whole = filled - filled % frame_bytes;
        samples.clear();
        samples.extend(
            buffer[..whole]
                .chunks_exact(4)
                .map(|bytes| f32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])),
        );
        meter.feed(&samples);
        buffer.copy_within(whole..filled, 0);
        carried = filled - whole;
    }
    let mut errors = String::new();
    if let Some(mut stderr) = child.stderr.take() {
        let _ = stderr.read_to_string(&mut errors);
    }
    let status = child.wait().map_err(|err| MeasureError::Failed(err.to_string()))?;
    if !status.success() {
        let reason = errors.lines().next().unwrap_or("ffmpeg failed").trim().to_string();
        return Err(MeasureError::Failed(reason));
    }
    Ok(meter.result())
}

/// Puts the decoder at the lowest scheduling priority, so measuring never competes with streaming.
fn lower_priority(child: &Child) {
    #[cfg(unix)]
    unsafe {
        libc::setpriority(libc::PRIO_PROCESS, child.id() as libc::id_t, 19);
    }
    #[cfg(windows)]
    unsafe {
        use windows_sys::Win32::System::Threading::{SetPriorityClass, IDLE_PRIORITY_CLASS};
        SetPriorityClass(std::os::windows::io::AsRawHandle::as_raw_handle(child), IDLE_PRIORITY_CLASS);
    }
}
