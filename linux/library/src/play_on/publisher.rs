//! Tells the person's other devices what this one plays: when the channel opens, on every change of state, song, queue, shuffle,
//! repeat, sleep timer or volume, after a seek, and every thirty seconds while it plays. Changes that land together go out as one
//! frame, and a frame that says nothing new is not sent. Mirrors `PlayOnPresencePublisher`.

use super::engine::{Effect, Engine, Shelf};
use super::local::{Local, LocalSleep};
use flaccy_shared::play_on::presence::{presence_frame, HEARTBEAT_MS, NEXT_LIMIT};
use flaccy_shared::play_on::{Now, Sleep, Song, State};
use serde_json::Value;
use std::collections::HashMap;

const COALESCE_MS: i64 = 120;
const SEEK_TOLERANCE_MS: i64 = 1_500;
const SLEEP_STEADY_MS: i64 = 2_500;
const NAME_CAPACITY: usize = 2_000;
const CAPS: [&str; 3] = ["volume", "queue", "sleep"];

#[derive(Default)]
pub(super) struct Publisher {
    names: HashMap<String, Song>,
    last_frame: Option<Value>,
    last_position: Option<(i64, i64, bool)>,
    sleep_ends_at: Option<i64>,
    due: Option<i64>,
    force: bool,
    heartbeat_at: Option<i64>,
    local_at: i64,
}

impl Publisher {
    /// Sends a presence soon, with `force` even if it says nothing new.
    pub fn publish(&mut self, force: bool, now: i64) {
        self.force |= force;
        if self.due.is_none() {
            self.due = Some(now + COALESCE_MS);
        }
    }

    /// Forgets what was last said, for a channel that closed: the next one hears everything again.
    pub fn forget(&mut self) {
        self.last_frame = None;
        self.last_position = None;
        self.heartbeat_at = None;
    }

    /// Whether `local` is far from where the last frame said the player would be: a seek, a skip, or a song started over.
    pub fn sought(&mut self, local: &Local, now: i64) -> bool {
        self.local_at = now;
        let Some((ms, at, playing)) = self.last_position else { return false };
        let expected = ms + if playing { now - at } else { 0 };
        (local.position_ms - expected).abs() > SEEK_TOLERANCE_MS
    }

    /// Where the player is now, moving on from what it last said while it plays.
    pub fn position_now(&self, local: &Local, now: i64) -> i64 {
        let moved = local.position_ms + if local.state == State::Playing { (now - self.local_at).max(0) } else { 0 };
        if local.duration_ms > 0 {
            moved.clamp(0, local.duration_ms)
        } else {
            moved.max(0)
        }
    }

    pub fn next_deadline(&self, online: bool, playing: bool) -> Option<i64> {
        if !online {
            return None;
        }
        let heartbeat = self.heartbeat_at.filter(|_| playing);
        [self.due, heartbeat].into_iter().flatten().min()
    }

    fn name(&mut self, tracks: &[crate::library::Track], shelf: &mut dyn Shelf) {
        let unnamed: Vec<crate::library::Track> =
            tracks.iter().filter(|track| !self.names.contains_key(&track.rel_path)).cloned().collect();
        if unnamed.is_empty() {
            return;
        }
        if self.names.len() > NAME_CAPACITY {
            self.names.clear();
        }
        for (track, song) in unnamed.iter().zip(shelf.songs(&unnamed)) {
            if let Some(song) = song {
                self.names.insert(track.rel_path.clone(), song);
            }
        }
    }

    /// When the sleep timer ends, fixed at the moment it was set, so a frame does not change with every tick of the countdown.
    fn sleep(&mut self, local: &Local, server_now: i64) -> Option<Sleep> {
        match local.sleep {
            Some(LocalSleep::EndOfSong) => {
                self.sleep_ends_at = None;
                Some(Sleep::EndOfSong)
            }
            Some(LocalSleep::RemainingMs(remaining)) => {
                let ends = server_now + remaining;
                if let Some(known) = self.sleep_ends_at.filter(|known| (known - ends).abs() < SLEEP_STEADY_MS) {
                    return Some(Sleep::EndsAt(known));
                }
                self.sleep_ends_at = Some(ends);
                Some(Sleep::EndsAt(ends))
            }
            None => {
                self.sleep_ends_at = None;
                None
            }
        }
    }
}

impl Engine {
    pub(super) fn publish_due(&mut self, now: i64, shelf: &mut dyn Shelf) {
        let playing = self.local.state == State::Playing;
        if self.online && playing && self.publisher.heartbeat_at.is_some_and(|at| now >= at) {
            self.publisher.publish(true, now);
            self.publisher.heartbeat_at = None;
        }
        if !self.publisher.due.is_some_and(|due| now >= due) {
            return;
        }
        self.publisher.due = None;
        if !self.online {
            return;
        }
        let force = std::mem::take(&mut self.publisher.force);
        let local = self.local.clone();
        let mut wanted: Vec<crate::library::Track> = local.current().into_iter().cloned().collect();
        wanted.extend(local.upcoming(NEXT_LIMIT).iter().cloned());
        self.publisher.name(&wanted, shelf);
        let server_now = self.server_now();
        let sleep = self.publisher.sleep(&local, server_now);
        let current = local.current().and_then(|track| self.publisher.names.get(&track.rel_path).cloned());
        let now_value = Now {
            name: self.own_name(),
            kind: Some(self.kind),
            duration_ms: if local.current().is_some() { local.duration_ms } else { 0 },
            volume: local.volume,
            shuffle: local.shuffle,
            repeat: local.repeat,
            queue_id: local.queue_id.clone(),
            rev: local.rev,
            index: local.index as i64,
            count: local.queue.len() as i64,
            next: local
                .upcoming(NEXT_LIMIT)
                .iter()
                .filter_map(|track| self.publisher.names.get(&track.rel_path).cloned())
                .collect(),
            context: local.context.clone(),
            format: local.format.clone(),
            sleep,
            caps: CAPS.iter().map(|cap| (*cap).to_owned()).collect(),
        };
        let frame = presence_frame(local.state, current.as_ref(), 0, &now_value);
        if !force && self.publisher.last_frame.as_ref() == Some(&frame) {
            return;
        }
        let position = self.publisher.position_now(&local, now);
        let mut sent = frame.clone();
        sent["positionMs"] = Value::from(position);
        self.effects.push(Effect::Send(sent.to_string()));
        self.publisher.last_frame = Some(frame);
        self.publisher.last_position = Some((position, now, playing));
        self.publisher.heartbeat_at = playing.then_some(now + HEARTBEAT_MS);
    }
}
