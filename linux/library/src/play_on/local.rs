//! This computer's player as Play On sees it.

use crate::library::Track;
use flaccy_shared::play_on::{Context, Repeat, State};
use std::sync::Arc;

/// The sleep timer of this computer's player.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LocalSleep {
    /// It stops after this many more milliseconds.
    RemainingMs(i64),
    /// It stops when the song ends.
    EndOfSong,
}

/// What this computer's player is doing, handed to Play On whenever it changes. The queue is shared, so handing it over again
/// costs nothing until the queue itself changes.
#[derive(Clone, Debug)]
pub struct Local {
    /// Playing, paused or idle.
    pub state: State,
    /// The queue in its played order.
    pub queue: Arc<Vec<Track>>,
    /// Names the queue; a new one means the queue was replaced.
    pub queue_id: String,
    /// The edits to the queue since it was replaced.
    pub rev: i64,
    /// The current song's place in the queue.
    pub index: usize,
    /// Where the player is in the song.
    pub position_ms: i64,
    /// The song's length.
    pub duration_ms: i64,
    /// Whether shuffle is on.
    pub shuffle: bool,
    /// How the queue repeats.
    pub repeat: Repeat,
    /// The player's own level from 0 to 1.
    pub volume: Option<f64>,
    /// The sleep timer.
    pub sleep: Option<LocalSleep>,
    /// Where the queue came from.
    pub context: Option<Context>,
    /// The file's format as the player shows it, such as "FLAC · 24/96".
    pub format: Option<String>,
}

impl Default for Local {
    fn default() -> Self {
        Local {
            state: State::Idle,
            queue: Arc::new(Vec::new()),
            queue_id: String::new(),
            rev: 0,
            index: 0,
            position_ms: 0,
            duration_ms: 0,
            shuffle: false,
            repeat: Repeat::Off,
            volume: None,
            sleep: None,
            context: None,
            format: None,
        }
    }
}

impl Local {
    /// The song loaded, unless the player is idle.
    pub fn current(&self) -> Option<&Track> {
        if self.state == State::Idle {
            return None;
        }
        self.queue.get(self.index)
    }

    /// The songs after the current one, at most `limit`.
    pub fn upcoming(&self, limit: usize) -> &[Track] {
        let start = (self.index + 1).min(self.queue.len());
        let end = (start + limit).min(self.queue.len());
        &self.queue[start..end]
    }
}
