//! The person's other devices as presence frames describe them, the server's clock as this device can tell it, and where in its
//! song each device is now.

use std::collections::BTreeMap;

use super::presence::{Kind, Now, Presence, State};
use super::song::Song;

/// The server's clock as this device can tell it: its own clock plus the largest `at − received` seen since the channel opened.
/// A frame can only arrive after the server stamped it, so the largest difference is the closest to the truth.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Clock {
    offset_ms: Option<i64>,
}

impl Clock {
    /// Learns from a frame stamped `at` by the server and received at `received_ms` on this device's clock.
    pub fn observe(&mut self, at: i64, received_ms: i64) {
        if at <= 0 {
            return;
        }
        let sample = at - received_ms;
        self.offset_ms = Some(self.offset_ms.map_or(sample, |offset| offset.max(sample)));
    }

    /// The server's time when this device's clock reads `local_ms`.
    pub fn server_now(&self, local_ms: i64) -> i64 {
        local_ms + self.offset_ms.unwrap_or(0)
    }

    /// Forgets what it learned, for a new connection.
    pub fn reset(&mut self) {
        self.offset_ms = None;
    }
}

/// One of the person's other devices.
#[derive(Clone, Debug, PartialEq)]
pub struct Device {
    /// Its id.
    pub id: String,
    /// What it is doing.
    pub state: State,
    /// The song loaded.
    pub song: Option<Song>,
    /// Where it was in the song at `at`.
    pub position_ms: i64,
    /// When the server relayed its last presence.
    pub at: i64,
    /// The rest of what it said, from a server that relays it.
    pub now: Option<Now>,
}

impl Device {
    /// The song's length, from `now` or else the song itself.
    pub fn duration_ms(&self) -> i64 {
        self.now
            .as_ref()
            .map(|now| now.duration_ms)
            .filter(|duration| *duration > 0)
            .or_else(|| self.song.as_ref().map(|song| song.duration_ms))
            .unwrap_or(0)
    }

    /// Where it is in its song when the server's clock reads `server_now`: moving on from the last report while it plays,
    /// never past the end of the song.
    pub fn position_at(&self, server_now: i64) -> i64 {
        let moved = if self.state == State::Playing {
            self.position_ms + (server_now - self.at).max(0)
        } else {
            self.position_ms
        };
        let duration = self.duration_ms();
        if duration > 0 {
            moved.clamp(0, duration)
        } else {
            moved.max(0)
        }
    }

    /// The name it gave, empty from a server that does not relay `now`.
    pub fn name(&self) -> &str {
        self.now.as_ref().map(|now| now.name.as_str()).unwrap_or("")
    }

    /// What sort of device it is.
    pub fn kind(&self) -> Kind {
        self.now.as_ref().and_then(|now| now.kind).unwrap_or(Kind::Other)
    }

    fn rank(&self) -> u8 {
        match self.state {
            State::Playing => 0,
            State::Paused => 1,
            State::Idle | State::Offline => 2,
        }
    }
}

/// The person's other devices that have a channel open.
#[derive(Clone, Debug, Default)]
pub struct Roster {
    devices: BTreeMap<String, Device>,
    /// The server's clock.
    pub clock: Clock,
}

impl Roster {
    /// Takes in a presence frame received at `received_ms`. An offline device leaves the roster, and a frame older than the one
    /// already held (a replay arriving after a live frame) changes nothing. True when the roster changed.
    pub fn apply(&mut self, presence: Presence, received_ms: i64) -> bool {
        self.clock.observe(presence.at, received_ms);
        if presence.state == State::Offline {
            return self.devices.remove(&presence.device).is_some();
        }
        if self.devices.get(&presence.device).is_some_and(|held| presence.at < held.at) {
            return false;
        }
        let device = Device {
            id: presence.device.clone(),
            state: presence.state,
            song: presence.song,
            position_ms: presence.position_ms,
            at: presence.at,
            now: presence.now,
        };
        self.devices.insert(presence.device, device);
        true
    }

    /// The devices in the order a list shows them: playing first, then paused, then the quiet ones, each by name.
    pub fn ordered(&self) -> Vec<&Device> {
        let mut devices: Vec<&Device> = self.devices.values().collect();
        devices.sort_by(|a, b| {
            (a.rank(), a.name().to_lowercase(), &a.id).cmp(&(b.rank(), b.name().to_lowercase(), &b.id))
        });
        devices
    }

    /// The device with this id.
    pub fn get(&self, id: &str) -> Option<&Device> {
        self.devices.get(id)
    }

    /// Whether no other device is there.
    pub fn is_empty(&self) -> bool {
        self.devices.is_empty()
    }

    /// Forgets every device and the clock, for a channel that closed.
    pub fn clear(&mut self) {
        self.devices.clear();
        self.clock.reset();
    }
}

/// What choosing a device in the Play On list does. `driven` is the device whose music the person sees, this one or the one it
/// controls, and `chosen` the device they picked: music that plays moves, paused music moves only to a device that has none, and
/// otherwise the person takes control of the chosen device as it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Choice {
    /// Moves the driven device's music to the chosen one.
    Move,
    /// Controls the chosen device, leaving the music of both alone.
    Control,
    /// The chosen device is the driven one.
    Stay,
}

impl Choice {
    pub fn of(driven: State, chosen: State, same_device: bool) -> Choice {
        if same_device {
            return Choice::Stay;
        }
        match driven {
            State::Playing => Choice::Move,
            State::Paused if chosen == State::Idle => Choice::Move,
            _ => Choice::Control,
        }
    }

    pub fn word(self) -> &'static str {
        match self {
            Choice::Move => "move",
            Choice::Control => "control",
            Choice::Stay => "stay",
        }
    }
}
