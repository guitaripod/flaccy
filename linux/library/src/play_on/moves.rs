//! Moving music between devices: a queue this device sends with `load` and `extend`, a move it asks another device to make,
//! and a queue another device moves here. Mirrors `PlayOnService+Moves.swift` and `PlayOnService+Inbox.swift`.

use super::copy::{self, Refusal};
use super::engine::{Adoption, Effect, Engine, Moving, NoticeStyle, Shelf, LOG};
use super::outbox::Riding;
use crate::library::Track;
use crate::logger;
use crate::server_sync::ids::new_uuid_v7;
use flaccy_shared::play_on::window::{self, ANSWER_TIMEOUT_MS, EXTEND_INTERVAL_MS, LOAD_BUDGET};
use flaccy_shared::play_on::{Ack, Command, Context, Load, Place, Presence, Received, Repeat, Song, State};
use std::collections::VecDeque;

const FOLLOW_TIMEOUT_MS: i64 = 12_000;
const CATCH_UP_LIMIT_MS: i64 = 10_000;

/// Whether a queue this device sends is its own music moving, or music the person chose for the device it controls.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Sends {
    Move,
    Play,
}

/// A queue this device sent with `load`, until the other device answers.
#[derive(Clone, Debug)]
pub(super) struct Outgoing {
    pub transfer: String,
    pub to: String,
    pub sends: Sends,
    pub rest: Vec<Vec<Song>>,
    pub deadline: i64,
}

/// The rest of a queue that was taken, leaving in `extend` frames.
#[derive(Clone, Debug)]
pub(super) struct Rest {
    pub transfer: String,
    pub to: String,
    pub parts: VecDeque<Vec<Song>>,
    pub next_at: i64,
}

/// A move this device asked another to make, until the music plays where it went.
#[derive(Clone, Debug)]
pub(super) struct Follow {
    pub from: String,
    pub to: String,
    pub asked_at: i64,
    pub queue_before: Option<String>,
    pub deadline: i64,
}

/// A queue another device is moving here: the parts that come while the player still takes the first wait here.
#[derive(Clone, Debug)]
pub(super) struct Incoming {
    pub transfer: String,
    pub from: String,
    pub missing: i64,
    pub queue_id: Option<String>,
    pub waiting: Vec<Vec<Track>>,
    pub finished: bool,
}

/// What a queue is sent as: its tracks in played order, where it is, and how it plays.
struct Sending {
    tracks: Vec<Track>,
    index: usize,
    position_ms: i64,
    play: bool,
    shuffle: bool,
    repeat: Repeat,
    context: Option<Context>,
}

impl Engine {
    /// Moves this computer's music to `device`: it keeps playing here until the other device answers, then pauses here and
    /// this computer controls the other.
    pub(super) fn send_music(&mut self, device: &str, shelf: &mut dyn Shelf) {
        if self.outgoing.is_some() || self.local.current().is_none() {
            return;
        }
        let local = &self.local;
        let sending = Sending {
            tracks: local.queue.as_ref().clone(),
            index: local.index,
            position_ms: self.publisher.position_now(local, self.now()),
            play: local.state == State::Playing,
            shuffle: local.shuffle,
            repeat: local.repeat,
            context: local.context.clone(),
        };
        self.begin_move(Some(Moving { to: device.to_owned(), from: None }));
        self.send(sending, device, Sends::Move, shelf);
    }

    /// Starts `tracks` on the device this one controls, the way choosing them starts them here. With no device controlled
    /// any more, the music plays here.
    pub fn play_elsewhere(
        &mut self,
        tracks: Vec<Track>,
        index: usize,
        offset_ms: i64,
        context: Option<Context>,
        shelf: &mut dyn Shelf,
    ) {
        let Some(target) = self.target.clone().filter(|_| index < tracks.len()) else {
            self.effects.push(Effect::PlayHere { tracks, index, offset_ms });
            return;
        };
        if self.outgoing.as_ref().is_some_and(|outgoing| outgoing.sends == Sends::Move) {
            return;
        }
        let shuffle = self.remote_shuffle();
        let (tracks, index) = if shuffle { shuffled_from(tracks, index) } else { (tracks, index) };
        let sending = Sending {
            tracks,
            index,
            position_ms: offset_ms.max(0),
            play: true,
            shuffle,
            repeat: self.remote_repeat(),
            context,
        };
        self.send(sending, &target, Sends::Play, shelf);
    }

    /// Adds `tracks` to the queue of the device this one controls, or to this computer's when it controls none.
    pub fn queue_elsewhere(&mut self, tracks: Vec<Track>, place: Place, shelf: &mut dyn Shelf) {
        let Some(target) = self.target.clone() else {
            self.effects.push(Effect::QueueHere { tracks, place });
            return;
        };
        let songs: Vec<Song> = shelf.songs(&tracks).into_iter().flatten().collect();
        if !songs.is_empty() {
            self.outbox.push(&target, Command::Enqueue { songs, place }, None);
        }
    }

    fn send(&mut self, sending: Sending, device: &str, sends: Sends, shelf: &mut dyn Shelf) {
        let transfer = new_uuid_v7();
        let named = shelf.songs(&sending.tracks);
        let mut songs = Vec::new();
        let mut index = 0;
        for (at, song) in named.into_iter().enumerate() {
            if at == sending.index {
                index = songs.len();
            }
            songs.extend(song);
        }
        self.outgoing = Some(Outgoing {
            transfer: transfer.clone(),
            to: device.to_owned(),
            sends,
            rest: Vec::new(),
            deadline: self.now() + ANSWER_TIMEOUT_MS as i64,
        });
        if songs.is_empty() {
            return self.finish(&transfer, Refusal::Failed);
        }
        let index = index.min(songs.len() - 1);
        let weights: Vec<usize> = songs.iter().map(Song::weight).collect();
        let first = window::first_window(&weights, index, LOAD_BUDGET);
        let rest: Vec<Vec<Song>> =
            window::chunks(&weights, first.end, LOAD_BUDGET).into_iter().map(|range| songs[range].to_vec()).collect();
        logger::info(
            LOG,
            &format!(
                "sends {} songs to {}, {} at once, {} parts after",
                songs.len(),
                self.name_of(device),
                first.len(),
                rest.len()
            ),
        );
        let load = Load {
            transfer: transfer.clone(),
            songs: songs[first.clone()].to_vec(),
            index: (index - first.start) as i64,
            position_ms: sending.position_ms,
            play: sending.play,
            shuffle: sending.shuffle,
            repeat: sending.repeat,
            context: sending.context,
            more: !rest.is_empty(),
        };
        if let Some(outgoing) = self.outgoing.as_mut() {
            outgoing.rest = rest;
        }
        self.outbox.push(device, Command::Load(load), Some(Riding::Outgoing(transfer)));
    }

    /// The other device answered a `load` this one sent.
    pub(super) fn answered(&mut self, ack: Ack, from: &str) {
        let Some(outgoing) = self.outgoing.clone().filter(|outgoing| outgoing.transfer == ack.transfer && outgoing.to == from)
        else {
            return;
        };
        if !ack.ok {
            return self.finish(&outgoing.transfer, Refusal::from_reason(ack.reason.as_deref()));
        }
        self.outgoing = None;
        let name = self.name_of(from);
        if outgoing.sends == Sends::Move {
            if self.local.state == State::Playing {
                self.effects.push(Effect::PauseHere);
            }
            self.begin_move(None);
            self.set_target(Some(from.to_owned()));
            self.notify(copy::now_playing_on(&name), NoticeStyle::Success);
        }
        logger::info(LOG, &format!("{name} took the music, {} songs missing there", ack.missing));
        if ack.missing > 0 {
            self.notify(copy::left_out(ack.missing, &name), NoticeStyle::Info);
        }
        if !outgoing.rest.is_empty() {
            self.rest = Some(Rest {
                transfer: outgoing.transfer,
                to: from.to_owned(),
                parts: outgoing.rest.into(),
                next_at: self.now() + EXTEND_INTERVAL_MS as i64,
            });
        }
    }

    pub(super) fn finish(&mut self, transfer: &str, refusal: Refusal) {
        let Some(outgoing) = self.outgoing.clone().filter(|outgoing| outgoing.transfer == transfer) else {
            return;
        };
        self.outgoing = None;
        if self.moving.as_ref().is_some_and(|moving| moving.from.is_none()) {
            self.begin_move(None);
        }
        let name = self.name_of(&outgoing.to);
        logger::info(LOG, &format!("could not reach {name}: {refusal:?}"));
        let reason = refusal.sentence(&name);
        let keeps = outgoing.sends == Sends::Move && self.local.current().is_some();
        let text = if keeps { format!("{reason} {}", copy::STAYS_HERE) } else { reason };
        self.notify(text, NoticeStyle::Error);
    }

    /// Asks `source` to move its music to `destination`, this device or a third one, and follows the music there.
    pub(super) fn ask_to_move(&mut self, source: &str, destination: &str) {
        if destination.is_empty() || source == destination {
            return;
        }
        let queue_before = if Some(destination) == self.me.as_deref() {
            None
        } else {
            self.roster.get(destination).and_then(|device| device.now.as_ref()).map(|now| now.queue_id.clone())
        };
        self.follow = Some(Follow {
            from: source.to_owned(),
            to: destination.to_owned(),
            asked_at: self.server_now(),
            queue_before,
            deadline: self.now() + FOLLOW_TIMEOUT_MS,
        });
        self.begin_move(Some(Moving { to: destination.to_owned(), from: Some(source.to_owned()) }));
        self.outbox.push(source, Command::Handoff { to: destination.to_owned() }, Some(Riding::Follow(source.to_owned())));
        logger::info(
            LOG,
            &format!("asked {} to move its music to {}", self.name_of(source), self.name_of(destination)),
        );
    }

    /// A move this device asked for landed on another device once that device plays a queue it did not have before.
    pub(super) fn follow_if_landed(&mut self, presence: &Presence) {
        let Some(follow) = self.follow.clone() else { return };
        let plays = matches!(presence.state, State::Playing | State::Paused);
        let new_queue = presence.now.as_ref().is_none_or(|now| Some(&now.queue_id) != follow.queue_before.as_ref());
        if presence.device != follow.to || presence.at < follow.asked_at || !plays || !new_queue {
            return;
        }
        self.follow = None;
        self.begin_move(None);
        self.set_target(Some(follow.to.clone()));
        let name = self.name_of(&follow.to);
        self.notify(copy::now_playing_on(&name), NoticeStyle::Success);
    }

    /// A move this device asked for landed here.
    fn arrived_here(&mut self) {
        if self.follow.as_ref().is_some_and(|follow| Some(&follow.to) == self.me.as_ref()) {
            self.follow = None;
            self.begin_move(None);
        }
    }

    pub(super) fn give_up(&mut self, from: &str) {
        let Some(follow) = self.follow.clone().filter(|follow| follow.from == from) else {
            return;
        };
        self.follow = None;
        self.begin_move(None);
        let name = self.name_of(&follow.from);
        self.notify(copy::did_not_move(&name), NoticeStyle::Error);
    }

    pub(super) fn moves_due(&mut self, now: i64) {
        if let Some(outgoing) = self.outgoing.clone().filter(|outgoing| now >= outgoing.deadline) {
            self.finish(&outgoing.transfer, Refusal::NoAnswer);
        }
        if let Some(follow) = self.follow.clone().filter(|follow| now >= follow.deadline) {
            self.give_up(&follow.from);
        }
        let due = self.rest.as_ref().is_some_and(|rest| now >= rest.next_at);
        if !due {
            return;
        }
        if !self.online {
            self.rest = None;
            return;
        }
        let Some(rest) = self.rest.as_mut() else { return };
        let Some(part) = rest.parts.pop_front() else {
            self.rest = None;
            return;
        };
        let command = Command::Extend { transfer: rest.transfer.clone(), songs: part, more: !rest.parts.is_empty() };
        let to = rest.to.clone();
        rest.next_at = now + EXTEND_INTERVAL_MS as i64;
        if rest.parts.is_empty() {
            self.rest = None;
        }
        self.outbox.push(&to, command, None);
    }

    /// Carries out a command another device sent this one.
    pub(super) fn run(&mut self, received: Received, shelf: &mut dyn Shelf) {
        let from = received.from.clone();
        if received.command != Command::Refresh {
            logger::info(LOG, &format!("heard {} from {}", received.command.name(), self.name_of(&from)));
        }
        match received.command {
            Command::Refresh => self.publisher.publish(true, self.now()),
            Command::Load(load) => self.take(load, &from, received.sent_at, shelf),
            Command::Extend { transfer, songs, more } => self.extend(&transfer, &songs, more, shelf),
            Command::Ack(ack) => self.answered(ack, &from),
            Command::Handoff { to } => self.hand_off(&to, shelf),
            Command::Enqueue { songs, place } => {
                let tracks: Vec<Track> = shelf.tracks(&songs, true).into_iter().flatten().collect();
                if !tracks.is_empty() {
                    self.effects.push(Effect::Enqueue { tracks, place });
                }
            }
            command => self.obey(command),
        }
    }

    fn obey(&mut self, command: Command) {
        let stale = match &command {
            Command::Jump { queue_id, .. } | Command::Remove { queue_id, .. } | Command::Move { queue_id, .. } => {
                *queue_id != self.local.queue_id
            }
            _ => false,
        };
        if stale {
            logger::info(LOG, &format!("dropped {} for a queue that was replaced", command.name()));
            self.publisher.publish(true, self.now());
            return;
        }
        self.effects.push(Effect::Obey(command));
    }

    /// Plays the queue another device moved here, once the player has taken it, and answers which songs were found.
    fn take(&mut self, load: Load, from: &str, sent_at: i64, shelf: &mut dyn Shelf) {
        let heard = self.now();
        let transit = (self.roster.clock.server_now(heard) - sent_at).max(0);
        self.incoming = None;
        let found = shelf.tracks(&load.songs, true);
        let waited = transit + (self.now() - heard);
        let present: Vec<bool> = found.iter().map(Option::is_some).collect();
        let missing = present.iter().filter(|present| !**present).count() as i64;
        let index = load.index.max(0) as usize;
        let Some(start) = window::start_index(&present, index) else {
            logger::info(LOG, &format!("had none of the {} songs {} sent", found.len(), self.name_of(from)));
            return self.answer(&load.transfer, from, false, Some("none"), missing);
        };
        let starts_on_the_song = present.get(index).copied().unwrap_or(false);
        let catch_up = if load.play { waited.min(CATCH_UP_LIMIT_MS) } else { 0 };
        self.incoming = Some(Incoming {
            transfer: load.transfer.clone(),
            from: from.to_owned(),
            missing,
            queue_id: None,
            waiting: Vec::new(),
            finished: !load.more,
        });
        self.effects.push(Effect::Adopt(Adoption {
            transfer: load.transfer,
            tracks: found.into_iter().flatten().collect(),
            index: start,
            position_ms: if starts_on_the_song { load.position_ms + catch_up } else { 0 },
            play: load.play,
            shuffle: load.shuffle,
            repeat: load.repeat,
            context: load.context,
            rest_follows: load.more,
        }));
    }

    /// The player took the queue of move `transfer` as the queue named `queue_id`, or could not, for `reason`.
    pub fn adopted(&mut self, transfer: &str, result: Result<String, String>) {
        let Some(incoming) = self.incoming.clone().filter(|incoming| incoming.transfer == transfer) else {
            return;
        };
        let queue_id = match result {
            Ok(queue_id) => queue_id,
            Err(reason) => {
                self.incoming = None;
                logger::info(LOG, &format!("could not take the music from {}: {reason}", self.name_of(&incoming.from)));
                return self.answer(transfer, &incoming.from, false, Some(&reason), incoming.missing);
            }
        };
        self.set_target(None);
        self.arrived_here();
        self.answer(transfer, &incoming.from, true, None, incoming.missing);
        let name = self.name_of(&incoming.from);
        self.notify(copy::now_playing_here(&name), NoticeStyle::Success);
        let parts = incoming.waiting.len();
        for (at, tracks) in incoming.waiting.into_iter().enumerate() {
            let more = !incoming.finished || at + 1 < parts;
            self.effects.push(Effect::Append { tracks, queue_id: queue_id.clone(), more });
        }
        if incoming.finished {
            self.incoming = None;
        } else if let Some(incoming) = self.incoming.as_mut() {
            incoming.queue_id = Some(queue_id);
            incoming.waiting.clear();
        }
    }

    fn extend(&mut self, transfer: &str, songs: &[Song], more: bool, shelf: &mut dyn Shelf) {
        if !self.incoming.as_ref().is_some_and(|incoming| incoming.transfer == transfer) {
            return;
        }
        let tracks: Vec<Track> = shelf.tracks(songs, false).into_iter().flatten().collect();
        let Some(incoming) = self.incoming.as_mut() else { return };
        match incoming.queue_id.clone() {
            Some(queue_id) => {
                self.effects.push(Effect::Append { tracks, queue_id, more });
                if !more {
                    self.incoming = None;
                }
            }
            None => {
                incoming.waiting.push(tracks);
                incoming.finished = !more;
            }
        }
    }

    fn answer(&mut self, transfer: &str, to: &str, ok: bool, reason: Option<&str>, missing: i64) {
        let ack = Ack { transfer: transfer.to_owned(), ok, reason: reason.map(str::to_owned), missing };
        self.outbox.push(to, Command::Ack(ack), None);
    }

    /// Another device asked this one to move its music to `destination`.
    fn hand_off(&mut self, destination: &str, shelf: &mut dyn Shelf) {
        if Some(destination) == self.me.as_deref() || self.local.current().is_none() {
            logger::info(LOG, "was asked to move music this computer does not have");
            return;
        }
        self.send_music(destination, shelf);
    }
}

/// The chosen song first and the rest in a random order, as a device that shuffles starts a list.
fn shuffled_from(tracks: Vec<Track>, index: usize) -> (Vec<Track>, usize) {
    use rand::seq::SliceRandom;
    let mut rest = tracks;
    let chosen = rest.remove(index);
    rest.shuffle(&mut rand::rng());
    let mut ordered = vec![chosen];
    ordered.extend(rest);
    (ordered, 0)
}
