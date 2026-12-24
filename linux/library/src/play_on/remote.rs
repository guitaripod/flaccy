//! The device this one controls as the person sees it, with what they asked it to change shown at once, and the view of every
//! device a list draws. Mirrors `PlayOnService+Remote.swift`.

use super::engine::{Engine, Moving};
use super::held::{self, Value};
use flaccy_shared::play_on::{Choice, Command, Context, Device, Kind, Repeat, Sleep, Song, State};

const SEEK_REST_MS: i64 = 150;
const VOLUME_SPACING_MS: i64 = 250;

/// One of the person's other devices, as a list shows it.
#[derive(Clone, Debug, PartialEq)]
pub struct DeviceView {
    pub id: String,
    pub name: String,
    pub kind: Kind,
    pub state: State,
    pub song: Option<Song>,
    /// What choosing it does.
    pub choice: Choice,
}

/// The device this one controls, as the transport shows it.
#[derive(Clone, Debug, PartialEq)]
pub struct RemoteView {
    pub device: String,
    pub name: String,
    pub kind: Kind,
    pub state: State,
    pub song: Option<Song>,
    /// Where it is in the song at `read_at`.
    pub position_ms: i64,
    /// This device's clock when the position was read.
    pub read_at: i64,
    pub duration_ms: i64,
    pub shuffle: bool,
    pub repeat: Repeat,
    /// Its own level, `None` for a device that has none to set, such as an iPhone.
    pub volume: Option<f64>,
    /// When its sleep timer stops it, on this device's clock, or at the end of the song.
    pub sleep: Option<Sleep>,
    /// The songs after the current one.
    pub next: Vec<Song>,
    /// The current song's place in its queue.
    pub index: i64,
    /// Names its queue, for the queue commands.
    pub queue_id: String,
    pub can_queue: bool,
    pub can_sleep: bool,
    pub format: Option<String>,
    pub context: Option<Context>,
}

impl RemoteView {
    /// Whether it plays.
    pub fn playing(&self) -> bool {
        self.state == State::Playing
    }

    /// Where it is in the song when this device's clock reads `now`.
    pub fn position_at(&self, now: i64) -> i64 {
        let moved = self.position_ms + if self.playing() { (now - self.read_at).max(0) } else { 0 };
        if self.duration_ms > 0 {
            moved.clamp(0, self.duration_ms)
        } else {
            moved.max(0)
        }
    }

    /// Milliseconds until its sleep timer stops it, when it stops at a moment.
    pub fn sleep_remaining(&self, now: i64) -> Option<i64> {
        match self.sleep {
            Some(Sleep::EndsAt(at)) => Some((at - now).max(0)),
            _ => None,
        }
    }
}

/// Everything a Play On list and the transport show.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct View {
    /// Whether this device can see and reach its others.
    pub available: bool,
    /// What this device calls itself.
    pub own_name: String,
    /// What choosing this device does.
    pub own_choice: Option<Choice>,
    /// The other devices that are online, playing first.
    pub devices: Vec<DeviceView>,
    /// The device this one controls.
    pub target: Option<String>,
    /// A move under way.
    pub moving: Option<(String, Option<String>)>,
    /// The device this one controls, once it said what it plays.
    pub remote: Option<RemoteView>,
    /// The device whose music this one offers to take over while it is quiet itself.
    pub offer: Option<String>,
}

impl View {
    /// The device whose music this one offers to take over, as the list shows it.
    pub fn offered(&self) -> Option<&DeviceView> {
        let offer = self.offer.as_deref()?;
        self.devices.iter().find(|device| device.id == offer)
    }

    /// The name of `device` on this list.
    pub fn name_of(&self, device: &str) -> Option<&str> {
        if let Some(remote) = self.remote.as_ref().filter(|remote| remote.device == device) {
            return Some(&remote.name);
        }
        self.devices.iter().find(|shown| shown.id == device).map(|shown| shown.name.as_str())
    }
}

impl Engine {
    fn remote_device(&self) -> Option<&Device> {
        self.target.as_deref().and_then(|target| self.roster.get(target))
    }

    pub(super) fn remote_state(&self) -> State {
        held::live(&self.held.state, self.now())
            .copied()
            .or_else(|| self.remote_device().map(|device| device.state))
            .unwrap_or(State::Idle)
    }

    fn remote_duration(&self) -> i64 {
        self.remote_device().map(Device::duration_ms).unwrap_or(0)
    }

    pub(super) fn remote_position(&self) -> i64 {
        let now = self.now();
        if let Some((ms, anchor)) = held::live(&self.held.position, now).copied() {
            let moved = ms + if self.remote_state() == State::Playing { (now - anchor).max(0) } else { 0 };
            let duration = self.remote_duration();
            return if duration > 0 { moved.clamp(0, duration) } else { moved.max(0) };
        }
        let Some(device) = self.remote_device() else { return 0 };
        if held::live(&self.held.state, now) == Some(&State::Paused) {
            return device.position_at(device.at);
        }
        device.position_at(self.server_now())
    }

    pub(super) fn remote_shuffle(&self) -> bool {
        held::live(&self.held.shuffle, self.now())
            .copied()
            .or_else(|| self.remote_device().and_then(|device| device.now.as_ref()).map(|now| now.shuffle))
            .unwrap_or(false)
    }

    pub(super) fn remote_repeat(&self) -> Repeat {
        held::live(&self.held.repeat, self.now())
            .copied()
            .or_else(|| self.remote_device().and_then(|device| device.now.as_ref()).map(|now| now.repeat))
            .unwrap_or_default()
    }

    fn remote_volume(&self) -> Option<f64> {
        let now = self.remote_device()?.now.as_ref().filter(|now| now.can("volume"))?;
        held::live(&self.held.volume, self.now()).copied().or(now.volume)
    }

    fn remote_sleep(&self) -> Option<Sleep> {
        match held::live(&self.held.sleep, self.now()) {
            Some(held) => *held,
            None => self.remote_device().and_then(|device| device.now.as_ref()).and_then(|now| now.sleep),
        }
    }

    fn remote_next(&self) -> Vec<Song> {
        held::live(&self.held.next, self.now())
            .cloned()
            .or_else(|| self.remote_device().and_then(|device| device.now.as_ref()).map(|now| now.next.clone()))
            .unwrap_or_default()
    }

    fn remote_index(&self, offset: i64) -> i64 {
        self.remote_device().and_then(|device| device.now.as_ref()).map(|now| now.index).unwrap_or(0) + offset
    }

    /// Sends `command` to the device this one controls and shows its effect at once.
    pub fn ask(&mut self, command: Command) {
        let Some(target) = self.target.clone() else { return };
        self.hold(&command);
        if matches!(command, Command::Seek { .. }) {
            self.seek_due = None;
        }
        self.outbox.push(&target, command, None);
        self.changed = true;
    }

    /// Moves the playhead of the device this one controls once the scrub rests, showing the new place at once.
    pub fn seek_remote(&mut self, ms: i64) {
        if self.target.is_none() {
            return;
        }
        let ms = ms.max(0);
        self.hold(&Command::Seek { ms });
        self.seek_due = Some((ms, self.now() + SEEK_REST_MS));
        self.changed = true;
    }

    /// Sets the level of the device this one controls: the first change goes at once, the rest at most four times a second
    /// while a slider moves, and the last one always.
    pub fn set_remote_volume(&mut self, level: f64) {
        if self.target.is_none() {
            return;
        }
        let level = level.clamp(0.0, 1.0);
        self.hold(&Command::Volume { value: level });
        let at = self.volume_sent.map_or(self.now(), |sent| self.now().max(sent + VOLUME_SPACING_MS));
        self.volume_due = Some((level, at));
        self.changed = true;
    }

    pub(super) fn remote_due(&mut self, now: i64) {
        let Some(target) = self.target.clone() else { return };
        if let Some((ms, _)) = self.seek_due.filter(|(_, at)| now >= *at) {
            self.seek_due = None;
            self.hold(&Command::Seek { ms });
            self.outbox.push(&target, Command::Seek { ms }, None);
        }
        if let Some((value, _)) = self.volume_due.filter(|(_, at)| now >= *at) {
            self.volume_due = None;
            self.volume_sent = Some(now);
            self.hold(&Command::Volume { value });
            self.outbox.push(&target, Command::Volume { value }, None);
        }
    }

    fn hold(&mut self, command: &Command) {
        let asked_at = self.server_now();
        let now = self.now();
        let position = self.remote_position();
        let held = |value| Value::new(value, asked_at, now);
        match command {
            Command::Play => {
                self.held.position = Some(held((position, now)));
                self.held.state = Some(Value::new(State::Playing, asked_at, now));
            }
            Command::Pause => {
                self.held.position = Some(held((position, now)));
                self.held.state = Some(Value::new(State::Paused, asked_at, now));
            }
            Command::Seek { ms } => self.held.position = Some(held((*ms, now))),
            Command::Skip { ms } => {
                let duration = self.remote_duration();
                let moved = (position + ms).max(0);
                self.held.position = Some(held((if duration > 0 { moved.min(duration) } else { moved }, now)));
            }
            Command::Shuffle { on } => self.held.shuffle = Some(Value::new(*on, asked_at, now)),
            Command::Repeat { mode } => self.held.repeat = Some(Value::new(*mode, asked_at, now)),
            Command::Volume { value } => self.held.volume = Some(Value::new(*value, asked_at, now)),
            Command::Sleep(request) => {
                let sleep = match request {
                    flaccy_shared::play_on::SleepRequest::Minutes(minutes) => Some(Sleep::EndsAt(asked_at + minutes * 60_000)),
                    flaccy_shared::play_on::SleepRequest::EndOfSong => Some(Sleep::EndOfSong),
                    flaccy_shared::play_on::SleepRequest::Cancel => None,
                };
                self.held.sleep = Some(Value::new(sleep, asked_at, now));
            }
            Command::Remove { index, .. } => {
                let mut next = self.remote_next();
                let at = index - self.remote_index(1);
                if at >= 0 && (at as usize) < next.len() {
                    next.remove(at as usize);
                    self.held.next = Some(Value::new(next, asked_at, now));
                }
            }
            Command::Move { from, to, .. } => {
                let mut next = self.remote_next();
                let (source, destination) = (from - self.remote_index(1), to - self.remote_index(1));
                let fits = |at: i64| at >= 0 && (at as usize) < next.len();
                if fits(source) && fits(destination) {
                    let song = next.remove(source as usize);
                    next.insert(destination as usize, song);
                    self.held.next = Some(Value::new(next, asked_at, now));
                }
            }
            Command::ClearUpNext => self.held.next = Some(Value::new(Vec::new(), asked_at, now)),
            _ => {}
        }
    }

    /// The queue command for entry `offset` after the current song of the device this one controls.
    pub fn queue_command(&self, offset: i64, make: impl FnOnce(i64, String) -> Command) -> Option<Command> {
        let device = self.remote_device()?;
        let now = device.now.as_ref()?;
        Some(make(now.index + offset, now.queue_id.clone()))
    }

    /// Everything a list and the transport show, as of now.
    pub fn view(&self) -> View {
        let me = self.me.as_deref();
        let devices = self
            .roster
            .ordered()
            .into_iter()
            .filter(|device| Some(device.id.as_str()) != me && device.state != State::Offline)
            .map(|device| DeviceView {
                id: device.id.clone(),
                name: self.name_of(&device.id),
                kind: self.kind_of(&device.id),
                state: device.state,
                song: device.song.clone().filter(|_| device.state != State::Idle),
                choice: self.choice_for(Some(&device.id)),
            })
            .collect();
        View {
            available: self.is_available(),
            own_name: self.own_name(),
            own_choice: Some(self.choice_for(None)),
            devices,
            target: self.target.clone(),
            moving: self.moving.clone().map(|Moving { to, from }| (to, from)),
            remote: self.remote_view(),
            offer: self.offered(),
        }
    }

    /// The device whose music this one offers to take over; while that music is on its way here the offer stays, so what the
    /// person pressed can show it coming.
    fn offered(&self) -> Option<String> {
        if let Some(moving) = &self.moving {
            return moving.from.clone().filter(|_| Some(&moving.to) == self.me.as_ref() && self.target.is_none());
        }
        self.offer.device(&self.roster.ordered(), self.local_state(), self.target.is_some()).map(str::to_owned)
    }

    /// The person put the offer of `device` away.
    pub fn decline_offer(&mut self, device: &str) {
        self.offer.decline(device);
        self.changed = true;
    }

    fn remote_view(&self) -> Option<RemoteView> {
        let target = self.target.clone()?;
        let device = self.remote_device()?;
        let now = device.now.as_ref();
        let state = self.remote_state();
        let clock_gap = self.server_now() - self.now();
        Some(RemoteView {
            name: self.name_of(&target),
            kind: self.kind_of(&target),
            device: target,
            state,
            song: device.song.clone().filter(|_| device.state != State::Idle),
            position_ms: self.remote_position(),
            read_at: self.now(),
            duration_ms: self.remote_duration(),
            shuffle: self.remote_shuffle(),
            repeat: self.remote_repeat(),
            volume: self.remote_volume(),
            sleep: self.remote_sleep().map(|sleep| match sleep {
                Sleep::EndsAt(at) => Sleep::EndsAt(at - clock_gap),
                other => other,
            }),
            next: self.remote_next(),
            index: now.map(|now| now.index).unwrap_or(0),
            queue_id: now.map(|now| now.queue_id.clone()).unwrap_or_default(),
            can_queue: now.is_some_and(|now| now.can("queue")),
            can_sleep: now.is_some_and(|now| now.can("sleep")),
            format: now.and_then(|now| now.format.clone()),
            context: now.and_then(|now| now.context.clone()),
        })
    }
}
