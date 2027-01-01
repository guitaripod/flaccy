//! The daily housekeeping task `serve` runs: prune old mutation results, empty the write-ahead logs, refresh statistics
//! and drop the resized covers nobody asks for any more.

use std::time::{Duration, SystemTime};

use flaccy_library::disk_cache::CacheFolder;
use flaccy_library::logger;
use tokio::time::{interval, MissedTickBehavior};

use crate::state::AppState;

const CATEGORY: &str = "maintenance";

/// How often the housekeeping runs.
pub const INTERVAL: Duration = Duration::from_secs(24 * 60 * 60);

/// How long a resized cover stays after it was last asked for, and how much room they take together.
const RESIZED_COVER_DAYS: u32 = 90;
const RESIZED_COVER_BYTES: u64 = 1_000_000_000;

/// Runs one pass over `state.sqlite`, `security.sqlite` and the resized covers; failures are logged and never stop the
/// server.
pub async fn tidy_once(state: &AppState) {
    match state.0.sync.tidy().await {
        Ok(tidied) => logger::info(
            CATEGORY,
            &format!(
                "state.sqlite tidied: {} old mutation results and {} unused cover images removed",
                tidied.results_pruned, tidied.blobs_removed
            ),
        ),
        Err(error) => logger::warn(CATEGORY, &format!("could not tidy state.sqlite: {error}; the next pass runs in a day")),
    }
    if let Err(error) = state.0.security.tidy().await {
        logger::warn(CATEGORY, &format!("could not tidy security.sqlite: {error}; the next pass runs in a day"));
    }
    let covers = CacheFolder::new(state.0.config.covers_dir(), RESIZED_COVER_DAYS, RESIZED_COVER_BYTES);
    match tokio::task::spawn_blocking(move || covers.prune(SystemTime::now())).await {
        Ok(pruned) if pruned.files > 0 => {
            logger::info(CATEGORY, &format!("{} resized covers nobody asked for lately removed", pruned.files));
        }
        Ok(_) => {}
        Err(error) => logger::warn(CATEGORY, &format!("could not tidy the resized covers: {error}; the next pass runs in a day")),
    }
    #[cfg(feature = "music-videos")]
    crate::videos::tidy(state).await;
}

/// Tidies once at start and then every day, until the task is dropped.
pub async fn keep_tidy(state: AppState) {
    let mut timer = interval(INTERVAL);
    timer.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        timer.tick().await;
        tidy_once(&state).await;
    }
}
