//! The Play On engine: the roster of the person's devices, the device this one controls, the commands it obeys and the music
//! it moves, with every timer as a deadline the caller sleeps until. It does no input or output: frames to send and work for
//! the player come out of [`Engine::take_effects`], and lookups in the library go through a [`Shelf`].

use super::copy;
use super::held::Held;
use super::local::Local;
use super::moves::{Follow, Incoming, Outgoing, Rest};
use super::outbox::{Outbox, Riding};
use super::publisher::Publisher;
use crate::library::Track;
use crate::logger;
use flaccy_shared::play_on::{Choice, Command, Context, Kind, Offer, Place, Presence, Received, Repeat, Roster, Song, State};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

pub(super) const LOG: &str = "play-on";
const LOST_TOUCH_MS: i64 = 15_000;
const NAMES_AGAIN_MS: i64 = 30_000;

/// This device's clock in Unix milliseconds.
pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

/// Finds songs in this computer's library.
pub trait Shelf {
    /// The Play On song for each track, in order; `None` for a track that cannot be named.
    fn songs(&mut self, tracks: &[Track]) -> Vec<Option<Song>>;
    /// The library track each song names here, `None` for one this library lacks. `refresh` first brings the song key index
    /// level with the library, which a move needs.
    fn tracks(&mut self, songs: &[Song], refresh: bool) -> Vec<Option<Track>>;
}

/// How a platform shows a notice.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoticeStyle {
    Info,
    Success,
    Error,
}

/// Something Play On has to tell the person.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Notice {
    pub text: String,
    pub style: NoticeStyle,
}

/// A queue another device moved here, for this computer's player to take.
#[derive(Clone, Debug)]
pub struct Adoption {
    /// The move it belongs to; the player answers with [`Engine::adopted`].
    pub transfer: String,
    /// The songs found here, in their played order.
    pub tracks: Vec<Track>,
    /// The entry to start.
    pub index: usize,
    /// Where in it.
    pub position_ms: i64,
    /// Whether to play, or load paused.
    pub play: bool,
    pub shuffle: bool,
    pub repeat: Repeat,
    pub context: Option<Context>,
    /// Whether more of the queue is on its way, so no similar songs are added before it is in.
    pub rest_follows: bool,
}

/// What the engine asks of the world.
#[derive(Clone, Debug)]
pub enum Effect {
    /// A frame for the live channel.
    Send(String),
    /// A command for this computer's player, from another device.
    Obey(Command),
    /// Play a queue another device moved here.
    Adopt(Adoption),
    /// Append a part of the rest of a moved queue, if the player still plays the queue named `queue_id`; the last one, which
    /// may hold no song, has no `more`.
    Append { tracks: Vec<Track>, queue_id: String, more: bool },
    /// Add songs another device sent to this computer's queue.
    Enqueue { tracks: Vec<Track>, place: Place },
    /// Play music the person chose here after all, since no device is controlled any more.
    PlayHere { tracks: Vec<Track>, index: usize, offset_ms: i64 },
    /// Queue music the person chose here after all.
    QueueHere { tracks: Vec<Track>, place: Place },
    /// The music moved away: pause here, quietly.
    PauseHere,
    /// Tell the person something.
    Notice(Notice),
    /// Read the names the server keeps for the person's devices, and hand them to [`Engine::names`].
    AskNames,
}

/// A move of the music this device started or asked for, until the music plays where it went.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Moving {
    pub to: String,
    pub from: Option<String>,
}

#[derive(Clone, Debug, Default)]
pub(super) struct Named {
    pub name: String,
    pub platform: String,
}

pub struct Engine {
    pub(super) clock: Clock,
    pub(super) kind: Kind,
    pub(super) me: Option<String>,
    pub(super) fallback_name: String,
    pub(super) online: bool,
    pub(super) roster: Roster,
    pub(super) named: BTreeMap<String, Named>,
    names_asked: BTreeSet<String>,
    names_asked_at: Option<i64>,
    pub(super) target: Option<String>,
    pub(super) moving: Option<Moving>,
    pub(super) held: Held,
    pub(super) offer: Offer,
    pub(super) outgoing: Option<Outgoing>,
    pub(super) rest: Option<Rest>,
    pub(super) follow: Option<Follow>,
    pub(super) incoming: Option<Incoming>,
    lost_touch: Option<(String, i64)>,
    pub(super) seek_due: Option<(i64, i64)>,
    pub(super) volume_due: Option<(f64, i64)>,
    pub(super) volume_sent: Option<i64>,
    pub(super) outbox: Outbox,
    pub(super) publisher: Publisher,
    pub(super) local: Local,
    pub(super) effects: Vec<Effect>,
    pub(super) changed: bool,
    held_checked: Option<i64>,
}

impl Engine {
    /// A new engine for a device of `kind`, reading the time from `clock`.
    pub fn new(kind: Kind, clock: Clock) -> Engine {
        Engine {
            clock,
            kind,
            me: None,
            fallback_name: String::new(),
            online: false,
            roster: Roster::default(),
            named: BTreeMap::new(),
            names_asked: BTreeSet::new(),
            names_asked_at: None,
            target: None,
            moving: None,
            held: Held::default(),
            offer: Offer::default(),
            outgoing: None,
            rest: None,
            follow: None,
            incoming: None,
            lost_touch: None,
            seek_due: None,
            volume_due: None,
            volume_sent: None,
            outbox: Outbox::default(),
            publisher: Publisher::default(),
            local: Local::default(),
            effects: Vec::new(),
            changed: false,
            held_checked: None,
        }
    }

    pub(super) fn now(&self) -> i64 {
        (self.clock)()
    }

    pub(super) fn server_now(&self) -> i64 {
        self.roster.clock.server_now(self.now())
    }

    /// This device is enrolled as `me`, and calls itself `name` until the server says otherwise.
    pub fn enrolled(&mut self, me: &str, name: &str) {
        if self.me.as_deref() != Some(me) {
            self.forget_everything();
        }
        self.me = Some(me.to_owned());
        self.fallback_name = name.to_owned();
        self.changed = true;
    }

    /// This device left its server.
    pub fn unenrolled(&mut self) {
        self.closed();
        self.forget_everything();
        self.me = None;
        self.changed = true;
    }

    fn forget_everything(&mut self) {
        self.set_target(None);
        self.named.clear();
        self.names_asked.clear();
        self.names_asked_at = None;
        self.lost_touch = None;
        self.offer = Offer::default();
    }

    /// The live channel opened.
    pub fn opened(&mut self) {
        self.online = true;
        self.lost_touch = None;
        logger::info(LOG, "online");
        self.publisher.publish(true, self.now());
        self.ask_names(true);
        if let Some(target) = self.target.clone() {
            self.outbox.push(&target, Command::Refresh, None);
        }
        self.changed = true;
    }

    /// The live channel closed.
    pub fn closed(&mut self) {
        if !self.online && self.roster.is_empty() {
            return;
        }
        self.online = false;
        self.roster.clear();
        for letter in self.outbox.clear() {
            self.undelivered(letter.riding);
        }
        self.publisher.forget();
        logger::info(LOG, "offline");
        if let Some(target) = self.target.clone() {
            self.lost_touch = Some((target, self.now() + LOST_TOUCH_MS));
        }
        if let Some(outgoing) = self.outgoing.clone() {
            self.finish(&outgoing.transfer, copy::Refusal::NoAnswer);
        }
        self.rest = None;
        self.changed = true;
    }

    /// A frame the live channel received.
    pub fn frame(&mut self, text: &str, shelf: &mut dyn Shelf) {
        let Ok(frame) = serde_json::from_str::<serde_json::Value>(text) else {
            return;
        };
        match frame["t"].as_str() {
            Some("presence") => {
                if let Some(presence) = Presence::from_frame(&frame).filter(|presence| Some(&presence.device) != self.me.as_ref()) {
                    self.arrived(presence);
                }
            }
            Some("command") => {
                if let Some(received) = Received::from_frame(&frame).filter(|received| Some(&received.from) != self.me.as_ref()) {
                    self.run(received, shelf);
                }
            }
            Some("error") => self.refused(frame["code"].as_str().unwrap_or_default(), frame["message"].as_str().unwrap_or_default()),
            _ => {}
        }
    }

    fn arrived(&mut self, presence: Presence) {
        let device = presence.device.clone();
        let known_name = self.name_of(&device);
        let at = presence.at;
        let offline = presence.state == State::Offline;
        if !self.roster.apply(presence.clone(), self.now()) {
            return;
        }
        if !self.named.contains_key(&device) && self.names_asked.insert(device.clone()) {
            self.ask_names(true);
        }
        if self.target.as_deref() == Some(device.as_str()) {
            self.held.settle(at);
            if offline {
                self.target_went_away(&known_name);
            }
        }
        self.follow_if_landed(&presence);
        self.offer.settle(&self.roster.ordered());
        self.changed = true;
    }

    fn target_went_away(&mut self, name: &str) {
        self.set_target(None);
        self.notify(copy::went_offline(name), super::NoticeStyle::Info);
    }

    fn refused(&mut self, code: &str, message: &str) {
        logger::info(LOG, &format!("the live channel refused a frame: {code} {message}"));
        if code != "target_offline" {
            return;
        }
        if let Some(outgoing) = self.outgoing.clone() {
            self.finish(&outgoing.transfer, copy::Refusal::Offline);
        } else if let Some(follow) = self.follow.clone() {
            self.give_up(&follow.from);
        } else if let Some(target) = self.target.clone() {
            let name = self.name_of(&target);
            self.target_went_away(&name);
        }
    }

    fn ask_names(&mut self, force: bool) {
        let now = self.now();
        if !force && self.names_asked_at.is_some_and(|asked| now - asked < NAMES_AGAIN_MS) {
            return;
        }
        self.names_asked_at = Some(now);
        self.effects.push(Effect::AskNames);
    }

    /// The names the server keeps for the person's devices: `(id, name, platform, is this device)`.
    pub fn names(&mut self, devices: Vec<(String, String, String, bool)>) {
        self.named = devices
            .into_iter()
            .map(|(id, name, platform, current)| {
                if current && self.me.is_none() {
                    self.me = Some(id.clone());
                }
                (id, Named { name, platform })
            })
            .collect();
        self.publisher.publish(false, self.now());
        self.changed = true;
    }

    /// The name a list shows for `device`.
    pub fn name_of(&self, device: &str) -> String {
        if let Some(named) = self.roster.get(device).map(|device| device.name()).filter(|name| !name.is_empty()) {
            return named.to_owned();
        }
        if let Some(named) = self.named.get(device).map(|named| named.name.as_str()).filter(|name| !name.is_empty()) {
            return named.to_owned();
        }
        copy::ANOTHER_DEVICE.to_owned()
    }

    pub(super) fn kind_of(&self, device: &str) -> Kind {
        if let Some(kind) = self.roster.get(device).and_then(|device| device.now.as_ref()).and_then(|now| now.kind) {
            return kind;
        }
        match self.named.get(device).map(|named| named.platform.as_str()) {
            Some("macos") => Kind::Mac,
            Some("linux") => Kind::Linux,
            Some("ios") => Kind::Iphone,
            Some("tvos") => Kind::Tv,
            _ => Kind::Other,
        }
    }

    /// What this device calls itself on the others' lists.
    pub fn own_name(&self) -> String {
        self.me
            .as_ref()
            .and_then(|me| self.named.get(me))
            .map(|named| named.name.clone())
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| self.fallback_name.clone())
    }

    /// This computer's player changed.
    pub fn local(&mut self, local: Local) {
        let now = self.now();
        let started = local.state == State::Playing && self.local.state != State::Playing;
        let sought = self.publisher.sought(&local, now);
        self.local = local;
        if started && self.target.is_some() && self.outgoing.is_none() {
            logger::info(LOG, "this computer started playing, so Play On stops controlling another device");
            self.set_target(None);
        }
        self.publisher.publish(sought, now);
        self.changed = true;
    }

    pub(super) fn local_state(&self) -> State {
        self.local.state
    }

    /// What choosing `device` (`None` for this one) would do, for a list to say so before the person chooses.
    pub fn choice_for(&self, device: Option<&str>) -> Choice {
        let state_of = |device: Option<&str>| match device {
            Some(device) => self.roster.get(device).map(|device| device.state).unwrap_or(State::Offline),
            None => self.local_state(),
        };
        Choice::of(state_of(self.target.as_deref()), state_of(device), self.target.as_deref() == device)
    }

    /// The person chose `device` in the list, `None` for this one: the music moves there or the person takes control of it.
    pub fn choose(&mut self, device: Option<&str>, shelf: &mut dyn Shelf) {
        if self.moving.is_some() {
            return;
        }
        match self.choice_for(device) {
            Choice::Stay => {}
            Choice::Control => self.set_target(device.map(str::to_owned)),
            Choice::Move => match (self.target.clone(), device) {
                (Some(target), _) => {
                    let destination = device.map(str::to_owned).or_else(|| self.me.clone()).unwrap_or_default();
                    self.ask_to_move(&target, &destination);
                }
                (None, Some(device)) => self.send_music(device, shelf),
                (None, None) => {}
            },
        }
    }

    /// Takes control of `device` as it is, leaving its music and this computer's alone.
    pub fn control(&mut self, device: Option<&str>) {
        if self.moving.is_none() {
            self.set_target(device.map(str::to_owned));
        }
    }

    /// Asks `device` to move its music to this computer.
    pub fn bring_here(&mut self, device: &str) {
        if self.moving.is_some() {
            return;
        }
        if let Some(me) = self.me.clone() {
            self.ask_to_move(device, &me);
        }
    }

    pub(super) fn set_target(&mut self, device: Option<String>) {
        if self.target == device {
            return;
        }
        if let Some(old) = &self.target {
            logger::info(LOG, &format!("let go of {}", self.name_of(old)));
        }
        self.target = device.clone();
        self.held = Held::default();
        self.lost_touch = None;
        self.seek_due = None;
        self.volume_due = None;
        self.volume_sent = None;
        if let Some(device) = device {
            logger::info(LOG, &format!("controls {}", self.name_of(&device)));
            self.outbox.push(&device, Command::Refresh, None);
        }
        self.changed = true;
    }

    pub(super) fn notify(&mut self, text: String, style: NoticeStyle) {
        logger::info(LOG, &format!("says: {text}"));
        self.effects.push(Effect::Notice(Notice { text, style }));
    }

    pub(super) fn begin_move(&mut self, moving: Option<Moving>) {
        self.moving = moving;
        self.changed = true;
    }

    /// Runs every timer that is due and sends what may leave.
    pub fn tick(&mut self, shelf: &mut dyn Shelf) {
        let now = self.now();
        if let Some((device, at)) = self.lost_touch.clone() {
            if now >= at {
                self.lost_touch = None;
                if !self.online && self.target.as_deref() == Some(device.as_str()) {
                    let name = self.name_of(&device);
                    self.set_target(None);
                    self.notify(copy::lost_touch(&name), NoticeStyle::Error);
                }
            }
        }
        self.moves_due(now);
        self.remote_due(now);
        if let Some(expiry) = self.held.next_expiry(self.held_checked.unwrap_or(i64::MIN)) {
            if now >= expiry {
                self.changed = true;
            }
        }
        self.held_checked = Some(now);
        self.publish_due(now, shelf);
        self.pump(now);
    }

    fn pump(&mut self, now: i64) {
        for letter in self.outbox.ready(now) {
            if !self.online {
                self.undelivered(letter.riding);
                continue;
            }
            self.effects.push(Effect::Send(letter.command.frame(&letter.to).to_string()));
        }
    }

    fn undelivered(&mut self, riding: Option<Riding>) {
        match riding {
            Some(Riding::Outgoing(transfer)) => self.finish(&transfer, copy::Refusal::Offline),
            Some(Riding::Follow(from)) => self.give_up(&from),
            None => {}
        }
    }

    /// When [`Engine::tick`] next has something to do.
    pub fn next_deadline(&self) -> Option<i64> {
        let now = self.now();
        [
            self.lost_touch.as_ref().map(|(_, at)| *at),
            self.outgoing.as_ref().map(|outgoing| outgoing.deadline),
            self.rest.as_ref().map(|rest| rest.next_at),
            self.follow.as_ref().map(|follow| follow.deadline),
            self.seek_due.map(|(_, at)| at),
            self.volume_due.map(|(_, at)| at),
            self.held.next_expiry(now),
            self.publisher.next_deadline(self.online, self.local.state == State::Playing),
            self.outbox.next_slot(),
        ]
        .into_iter()
        .flatten()
        .min()
    }

    /// What the engine asked of the world since the last call.
    pub fn take_effects(&mut self) -> Vec<Effect> {
        std::mem::take(&mut self.effects)
    }

    /// Whether what the person sees changed since the last call.
    pub fn take_changed(&mut self) -> bool {
        std::mem::take(&mut self.changed)
    }

    /// The device this one controls.
    pub fn target(&self) -> Option<&str> {
        self.target.as_deref()
    }

    /// Whether this device can see and reach its others.
    pub fn is_available(&self) -> bool {
        self.online && self.me.is_some()
    }
}
