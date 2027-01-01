//! Play On between engines through a relay that behaves like the server's live channel, each engine driving a player that does
//! what the effects ask, on one clock the tests move.

use super::engine::{Clock, Effect, Engine, Shelf};
use super::local::Local;
use super::remote::View;
use super::NoticeStyle;
use crate::library::Track;
use flaccy_shared::play_on::{Board, Command, Kind, Lead, Place, Repeat, Song, State};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

const START: i64 = 1_800_000_000_000;

fn track(title: &str) -> Track {
    Track {
        id: 0,
        rel_path: format!("Meridian Wolde/Parallax Hours/{title}.flac"),
        title: title.to_owned(),
        artist: "Meridian Wolde".to_owned(),
        album: "Parallax Hours".to_owned(),
        album_artist: None,
        track_number: 1,
        duration: 240.0,
        codec: Some("FLAC".into()),
        bit_depth: Some(24),
        sample_rate: Some(96_000),
        channels: Some(2),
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

fn titles(count: usize) -> Vec<String> {
    (0..count).map(|at| format!("Song {at:04}")).collect()
}

/// A library that names a song by its title and finds one by the same.
struct FakeShelf {
    tracks: BTreeMap<String, Track>,
}

impl FakeShelf {
    fn with(titles: &[String]) -> FakeShelf {
        FakeShelf { tracks: titles.iter().map(|title| (title.clone(), track(title))).collect() }
    }
}

impl Shelf for FakeShelf {
    fn songs(&mut self, tracks: &[Track]) -> Vec<Option<Song>> {
        tracks
            .iter()
            .map(|track| {
                Some(Song {
                    song_key: track.title.clone(),
                    title: track.title.clone(),
                    artist: track.artist.clone(),
                    album: track.album.clone(),
                    duration_ms: 240_000,
                    rel_path: Some(track.rel_path.clone()),
                    ..Song::default()
                })
            })
            .collect()
    }

    fn tracks(&mut self, songs: &[Song], _refresh: bool) -> Vec<Option<Track>> {
        songs.iter().map(|song| self.tracks.get(&song.song_key).cloned()).collect()
    }
}

/// A player that does at once whatever it is told.
#[derive(Default)]
struct FakePlayer {
    queue: Vec<Track>,
    index: usize,
    playing: bool,
    position_ms: i64,
    position_at: i64,
    shuffle: bool,
    repeat: Repeat,
    volume: f64,
    queue_id: String,
    rev: i64,
    minted: u32,
}

impl FakePlayer {
    fn position(&self, now: i64) -> i64 {
        self.position_ms + if self.playing { now - self.position_at } else { 0 }
    }

    fn anchor(&mut self, ms: i64, now: i64) {
        self.position_ms = ms;
        self.position_at = now;
    }

    fn replace(&mut self, queue: Vec<Track>, index: usize, name: &str) {
        self.minted += 1;
        self.queue = queue;
        self.index = index;
        self.queue_id = format!("{name}-queue-{}", self.minted);
        self.rev = 0;
    }

    fn local(&self, now: i64) -> Local {
        let state = match (self.queue.is_empty(), self.playing) {
            (true, _) => State::Idle,
            (false, true) => State::Playing,
            (false, false) => State::Paused,
        };
        Local {
            state,
            queue: Arc::new(self.queue.clone()),
            queue_id: self.queue_id.clone(),
            rev: self.rev,
            index: self.index,
            position_ms: self.position(now),
            duration_ms: 240_000,
            shuffle: self.shuffle,
            repeat: self.repeat,
            volume: Some(self.volume),
            sleep: None,
            context: None,
            format: Some("FLAC · 24/96".into()),
        }
    }

    fn title(&self) -> Option<&str> {
        self.queue.get(self.index).map(|track| track.title.as_str())
    }
}

struct Device {
    id: String,
    name: String,
    engine: Engine,
    shelf: FakeShelf,
    player: FakePlayer,
    online: bool,
    deaf: bool,
    notices: Vec<(String, NoticeStyle)>,
    sent_commands: Vec<(i64, String)>,
    awaits_rest: bool,
}

/// The server's live channel: stamps and relays presence, relays commands to a device that is there, and refuses them when it
/// is not.
struct Relay {
    clock: Arc<AtomicI64>,
    devices: Vec<Device>,
    presences: BTreeMap<String, Value>,
    next_id: u64,
}

impl Relay {
    fn new(devices: &[(&str, &str, &[String])]) -> Relay {
        let clock = Arc::new(AtomicI64::new(START));
        let reading = Arc::clone(&clock);
        let clock_fn: Clock = Arc::new(move || reading.load(Ordering::SeqCst));
        let devices = devices
            .iter()
            .map(|(id, name, library)| {
                let mut engine = Engine::new(Kind::Linux, Arc::clone(&clock_fn));
                engine.enrolled(id, name);
                Device {
                    id: (*id).to_owned(),
                    name: (*name).to_owned(),
                    engine,
                    shelf: FakeShelf::with(library),
                    player: FakePlayer { volume: 0.8, ..FakePlayer::default() },
                    online: false,
                    deaf: false,
                    notices: Vec::new(),
                    sent_commands: Vec::new(),
                    awaits_rest: false,
                }
            })
            .collect();
        let mut relay = Relay { clock, devices, presences: BTreeMap::new(), next_id: 0 };
        for at in 0..relay.devices.len() {
            relay.open(at);
        }
        relay.settle();
        relay
    }

    fn now(&self) -> i64 {
        self.clock.load(Ordering::SeqCst)
    }

    fn at(&self, id: &str) -> usize {
        self.devices.iter().position(|device| device.id == id).expect("a device")
    }

    fn device(&mut self, id: &str) -> &mut Device {
        let at = self.at(id);
        &mut self.devices[at]
    }

    fn open(&mut self, at: usize) {
        self.devices[at].online = true;
        self.devices[at].engine.opened();
        let others: Vec<Value> = self
            .presences
            .iter()
            .filter(|(id, _)| **id != self.devices[at].id)
            .map(|(_, frame)| frame.clone())
            .collect();
        for frame in others {
            self.deliver(at, &frame);
        }
    }

    fn close(&mut self, id: &str) {
        let at = self.at(id);
        self.devices[at].online = false;
        self.devices[at].engine.closed();
        self.presences.remove(id);
        let offline = json!({ "t": "presence", "device": id, "state": "offline", "positionMs": 0, "at": self.now() });
        for other in 0..self.devices.len() {
            if other != at && self.devices[other].online {
                self.deliver(other, &offline);
            }
        }
    }

    fn deliver(&mut self, at: usize, frame: &Value) {
        let device = &mut self.devices[at];
        if device.deaf {
            return;
        }
        device.engine.frame(&frame.to_string(), &mut device.shelf);
    }

    fn play(&mut self, id: &str, songs: &[String], index: usize) {
        let now = self.now();
        let device = self.device(id);
        let queue = songs.iter().map(|title| track(title)).collect();
        device.player.replace(queue, index, id);
        device.player.playing = true;
        device.player.anchor(0, now);
        let local = device.player.local(now);
        device.engine.local(local);
    }

    fn pause(&mut self, id: &str) {
        let now = self.now();
        let device = self.device(id);
        let position = device.player.position(now);
        device.player.playing = false;
        device.player.anchor(position, now);
        let local = device.player.local(now);
        device.engine.local(local);
    }

    /// Runs every engine until nothing more happens at this moment.
    fn settle(&mut self) {
        for _ in 0..64 {
            let mut busy = false;
            for at in 0..self.devices.len() {
                let device = &mut self.devices[at];
                device.engine.tick(&mut device.shelf);
                let effects = device.engine.take_effects();
                busy |= !effects.is_empty();
                for effect in effects {
                    self.apply(at, effect);
                }
            }
            if !busy {
                return;
            }
        }
        panic!("the engines never came to rest");
    }

    /// Moves the clock on in steps, settling at each.
    fn wait(&mut self, ms: i64) {
        let end = self.now() + ms;
        while self.now() < end {
            self.clock.fetch_add(10.min(end - self.now()), Ordering::SeqCst);
            self.settle();
        }
    }

    fn apply(&mut self, at: usize, effect: Effect) {
        let now = self.now();
        let name = self.devices[at].id.clone();
        match effect {
            Effect::Send(text) => self.relay(at, &text),
            Effect::Notice(notice) => self.devices[at].notices.push((notice.text, notice.style)),
            Effect::AskNames => {
                let named = self
                    .devices
                    .iter()
                    .map(|device| (device.id.clone(), device.name.clone(), "linux".to_owned(), device.id == name))
                    .collect();
                self.devices[at].engine.names(named);
            }
            Effect::Adopt(adoption) => {
                let device = &mut self.devices[at];
                device.player.replace(adoption.tracks, adoption.index, &name);
                device.player.playing = adoption.play;
                device.player.shuffle = adoption.shuffle;
                device.player.repeat = adoption.repeat;
                device.awaits_rest = adoption.rest_follows;
                device.player.anchor(adoption.position_ms, now);
                let queue_id = device.player.queue_id.clone();
                device.engine.adopted(&adoption.transfer, Ok(queue_id));
                self.report(at);
            }
            Effect::Append { tracks, queue_id, more } => {
                let device = &mut self.devices[at];
                device.awaits_rest = more;
                if device.player.queue_id == queue_id {
                    device.player.queue.extend(tracks);
                    device.player.rev += 1;
                    self.report(at);
                }
            }
            Effect::Enqueue { tracks, place } => {
                let device = &mut self.devices[at];
                match place {
                    Place::Next => {
                        let at_next = device.player.index + 1;
                        for (offset, track) in tracks.into_iter().enumerate() {
                            device.player.queue.insert(at_next + offset, track);
                        }
                    }
                    Place::Last => device.player.queue.extend(tracks),
                }
                device.player.rev += 1;
                self.report(at);
            }
            Effect::PauseHere => {
                let player = &mut self.devices[at].player;
                let position = player.position(now);
                player.playing = false;
                player.anchor(position, now);
                self.report(at);
            }
            Effect::PlayHere { tracks, index, offset_ms } => {
                let player = &mut self.devices[at].player;
                player.replace(tracks, index, &name);
                player.playing = true;
                player.anchor(offset_ms, now);
                self.report(at);
            }
            Effect::QueueHere { tracks, .. } => {
                self.devices[at].player.queue.extend(tracks);
                self.report(at);
            }
            Effect::Obey(command) => {
                self.obey(at, command);
                self.report(at);
            }
        }
    }

    fn obey(&mut self, at: usize, command: Command) {
        let now = self.now();
        let player = &mut self.devices[at].player;
        let position = player.position(now);
        match command {
            Command::Play => {
                player.playing = true;
                player.anchor(position, now);
            }
            Command::Pause => {
                player.playing = false;
                player.anchor(position, now);
            }
            Command::Next => {
                player.index = (player.index + 1).min(player.queue.len().saturating_sub(1));
                player.anchor(0, now);
            }
            Command::Previous => player.anchor(0, now),
            Command::Seek { ms } => player.anchor(ms, now),
            Command::Skip { ms } => player.anchor((position + ms).max(0), now),
            Command::Volume { value } => player.volume = value,
            Command::Shuffle { on } => player.shuffle = on,
            Command::Repeat { mode } => player.repeat = mode,
            Command::Jump { index, .. } => {
                player.index = index as usize;
                player.anchor(0, now);
            }
            Command::Remove { index, .. } => {
                player.queue.remove(index as usize);
                player.rev += 1;
            }
            Command::Move { from, to, .. } => {
                let moved = player.queue.remove(from as usize);
                player.queue.insert(to as usize, moved);
                player.rev += 1;
            }
            Command::ClearUpNext => {
                player.queue.truncate(player.index + 1);
                player.rev += 1;
            }
            _ => {}
        }
    }

    fn report(&mut self, at: usize) {
        let now = self.now();
        let device = &mut self.devices[at];
        let local = device.player.local(now);
        device.engine.local(local);
    }

    fn relay(&mut self, from: usize, text: &str) {
        let now = self.now();
        let sender = self.devices[from].id.clone();
        if !self.devices[from].online {
            return;
        }
        let mut frame: Value = serde_json::from_str(text).expect("json");
        match frame["t"].as_str() {
            Some("presence") => {
                frame["device"] = json!(sender);
                frame["at"] = json!(now);
                self.presences.insert(sender.clone(), frame.clone());
                for other in 0..self.devices.len() {
                    if other != from && self.devices[other].online {
                        self.deliver(other, &frame);
                    }
                }
            }
            Some("command") => {
                self.devices[from].sent_commands.push((now, frame["name"].as_str().unwrap_or_default().to_owned()));
                let to = frame["to"].as_str().unwrap_or_default().to_owned();
                let Some(target) = self.devices.iter().position(|device| device.id == to && device.online) else {
                    let refusal = json!({ "t": "error", "code": "target_offline", "message": "not connected" });
                    self.deliver(from, &refusal);
                    return;
                };
                self.next_id += 1;
                frame["id"] = json!(format!("c{}", self.next_id));
                frame["from"] = json!(sender);
                frame["sentAt"] = json!(now);
                self.deliver(target, &frame);
            }
            _ => {}
        }
    }

    fn view(&self, id: &str) -> View {
        self.devices[self.at(id)].engine.view()
    }

    fn notices(&self, id: &str) -> Vec<String> {
        self.devices[self.at(id)].notices.iter().map(|(text, _)| text.clone()).collect()
    }
}

fn library(count: usize) -> Vec<String> {
    titles(count)
}

#[test]
fn each_device_sees_what_the_other_plays_and_where() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("a", &songs, 1);
    relay.wait(2_000);
    let seen = relay.view("b");
    let studio = seen.devices.iter().find(|device| device.id == "a").expect("the studio is listed");
    assert_eq!(studio.name, "Studio");
    assert_eq!(studio.state, State::Playing);
    assert_eq!(studio.song.as_ref().map(|song| song.title.as_str()), Some("Song 0001"));
    let at_rest = Board { lead: Lead::Start, places: vec![], elsewhere: vec!["a".to_owned()] };
    assert_eq!(seen.board, at_rest, "music elsewhere is controlled or brought here, never sent");
    let with_music = Board { lead: Lead::Send, places: vec![Some("b".to_owned())], elsewhere: vec![] };
    assert_eq!(relay.view("a").board, with_music);
}

#[test]
fn sending_replaces_what_the_other_device_plays() {
    let songs = library(5);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("a", &songs, 2);
    relay.play("b", &songs, 4);
    relay.wait(500);
    relay.pause("a");
    relay.wait(500);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(1_000);
    assert_eq!(relay.devices[1].player.title(), Some("Song 0002"), "paused music is sent too, over what played there");
    assert_eq!(relay.view("a").target.as_deref(), Some("b"));
}

#[test]
fn with_no_music_in_hand_a_quiet_device_is_taken_to_start_on() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.wait(500);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(500);
    let view = relay.view("a");
    assert_eq!(view.target.as_deref(), Some("b"));
    assert_eq!(view.moving, None);
    assert_eq!(view.board.places, vec![None], "this computer is the way back");
}

#[test]
fn music_moves_with_its_queue_and_place_and_this_device_then_controls_it() {
    let songs = library(5);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("a", &songs, 2);
    relay.wait(30_000);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(1_000);
    let kitchen = &relay.devices[1].player;
    assert_eq!(kitchen.title(), Some("Song 0002"));
    assert_eq!(kitchen.queue.len(), 5);
    assert!(kitchen.playing);
    let landed = kitchen.position(relay.now());
    assert!((30_000..32_000).contains(&landed), "landed at {landed} ms");
    assert!(!relay.devices[0].player.playing);
    let view = relay.view("a");
    assert_eq!(view.target.as_deref(), Some("b"));
    assert_eq!(view.moving, None);
    let remote = view.remote.expect("the kitchen as the transport shows it");
    assert_eq!(remote.song.as_ref().map(|song| song.title.as_str()), Some("Song 0002"));
    assert!(remote.playing());
    assert_eq!(relay.notices("a"), vec!["Now playing on Kitchen.".to_owned()]);
    assert_eq!(relay.notices("b"), vec!["Now playing here, from Studio.".to_owned()]);
}

#[test]
fn a_long_queue_arrives_whole_and_in_order_in_parts() {
    let songs = library(3_000);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("a", &songs, 1_500);
    relay.wait(500);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(20_000);
    let kitchen = &relay.devices[1].player;
    let arrived: Vec<String> = kitchen.queue.iter().map(|track| track.title.clone()).collect();
    assert_eq!(arrived, songs[1_475..].to_vec(), "25 songs of history, the current one and every song after it");
    assert_eq!(kitchen.title(), Some("Song 1500"));
    assert_eq!(kitchen.index, 25);
    assert!(!relay.devices[1].awaits_rest, "the last part says that it is the last");
    let commands = &relay.devices[0].sent_commands;
    assert!(commands.iter().filter(|(_, name)| name == "playon.extend").count() > 3);
    for window in commands.windows(6) {
        assert!(window[5].0 - window[0].0 >= 1_100, "six commands inside 1.1 s: {window:?}");
    }
}

#[test]
fn the_last_part_of_a_queue_ends_the_wait_even_when_none_of_its_songs_are_here() {
    let songs = library(3_000);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs[..20])]);
    relay.play("a", &songs, 0);
    relay.wait(500);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(300);
    assert!(relay.devices[1].awaits_rest, "more parts are on their way");
    relay.wait(20_000);
    assert_eq!(relay.devices[1].player.queue.len(), 20);
    assert!(!relay.devices[1].awaits_rest);
}

#[test]
fn songs_the_other_device_lacks_are_left_out_and_named() {
    let songs = library(4);
    let fewer: Vec<String> = songs.iter().filter(|title| *title != "Song 0002").cloned().collect();
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &fewer)]);
    relay.play("a", &songs, 2);
    relay.wait(10_000);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(1_000);
    let kitchen = &relay.devices[1].player;
    assert_eq!(kitchen.title(), Some("Song 0003"));
    assert!(kitchen.position(relay.now()) < 2_000, "a song it did not have starts from its top");
    assert_eq!(relay.notices("a").last().map(String::as_str), Some("1 song isn't on Kitchen, so it was left out."));
}

#[test]
fn a_volume_drag_is_heard_at_once_and_at_most_four_times_a_second() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 0);
    relay.wait(1_000);
    relay.device("a").engine.control(Some("b"));
    relay.wait(2_000);
    let began = relay.now();
    relay.device("a").engine.set_remote_volume(0.7);
    relay.settle();
    assert_eq!(relay.devices[1].player.volume, 0.7, "the first level waits for nothing");
    for step in 1..=60 {
        relay.wait(16);
        relay.device("a").engine.set_remote_volume(0.7 - f64::from(step) * 0.01);
    }
    relay.wait(300);
    assert!((relay.devices[1].player.volume - 0.1).abs() < 1e-9, "the last level always arrives");
    let sent: Vec<i64> = relay.devices[0]
        .sent_commands
        .iter()
        .filter(|(at, name)| name == "playon.volume" && *at >= began)
        .map(|(at, _)| *at)
        .collect();
    assert!((4..=6).contains(&sent.len()), "a second of dragging sent {} levels", sent.len());
    assert!(sent.windows(2).all(|pair| pair[1] - pair[0] >= 250), "levels too close together: {sent:?}");
}

#[test]
fn every_control_reaches_the_device_and_shows_at_once() {
    let songs = library(6);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 0);
    relay.wait(1_000);
    relay.device("a").engine.control(Some("b"));
    relay.wait(500);
    relay.device("a").engine.ask(Command::Pause);
    assert_eq!(relay.view("a").remote.map(|remote| remote.state), Some(State::Paused));
    relay.wait(300);
    assert!(!relay.devices[1].player.playing);
    for command in [Command::Play, Command::Next, Command::Shuffle { on: true }, Command::Repeat { mode: Repeat::One }] {
        relay.device("a").engine.ask(command);
    }
    relay.device("a").engine.set_remote_volume(0.25);
    relay.device("a").engine.seek_remote(90_000);
    relay.wait(1_500);
    let kitchen = &relay.devices[1].player;
    assert!(kitchen.playing);
    assert_eq!(kitchen.title(), Some("Song 0001"));
    assert!(kitchen.shuffle);
    assert_eq!(kitchen.repeat, Repeat::One);
    assert_eq!(kitchen.volume, 0.25);
    assert!((90_000..92_000).contains(&kitchen.position(relay.now())));
    let remove = relay.device("a").engine.queue_command(1, |index, queue_id| Command::Remove { index, queue_id });
    relay.device("a").engine.ask(remove.expect("a queue to edit"));
    let shown: Vec<String> = relay.view("a").remote.expect("a remote").next.iter().map(|song| song.title.clone()).collect();
    assert_eq!(shown.first().map(String::as_str), Some("Song 0003"), "the removal shows before the device answers");
    relay.wait(500);
    let jump = relay.device("a").engine.queue_command(2, |index, queue_id| Command::Jump { index, queue_id });
    relay.device("a").engine.ask(jump.expect("a queue to jump in"));
    relay.wait(500);
    let kitchen = &relay.devices[1].player;
    assert_eq!(kitchen.queue.len(), 5);
    assert_eq!(kitchen.title(), Some("Song 0004"));
    let stale = Command::Jump { index: 0, queue_id: "a-queue-that-is-gone".into() };
    relay.device("a").engine.ask(stale);
    relay.wait(500);
    assert_eq!(relay.devices[1].player.title(), Some("Song 0004"), "a command for a replaced queue is dropped");
}

#[test]
fn the_music_comes_here_when_asked_for() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 1);
    relay.wait(5_000);
    relay.device("a").engine.control(Some("b"));
    relay.wait(300);
    relay.device("a").engine.bring_here("b");
    relay.wait(2_000);
    assert_eq!(relay.devices[0].player.title(), Some("Song 0001"));
    assert!(relay.devices[0].player.playing);
    assert!(!relay.devices[1].player.playing);
    assert_eq!(relay.view("a").target, None);
    assert_eq!(relay.view("b").target.as_deref(), Some("a"));
}

#[test]
fn a_quiet_device_offers_the_music_that_plays_elsewhere_until_it_comes_here() {
    let songs = library(4);
    let mut relay = Relay::new(&[("desk", "Desk", &songs), ("den", "Den", &songs)]);
    assert_eq!(relay.device("den").engine.view().offer, None);
    relay.play("desk", &songs, 1);
    relay.wait(1_000);
    assert_eq!(relay.device("desk").engine.view().offer, None, "the device that plays offers nothing");
    let view = relay.device("den").engine.view();
    assert_eq!(view.offered().map(|device| device.name.as_str()), Some("Desk"));
    relay.device("den").engine.bring_here("desk");
    assert_eq!(relay.device("den").engine.view().offer.as_deref(), Some("desk"), "the offer stays while the music comes");
    relay.wait(1_000);
    let den = relay.device("den");
    assert!(den.player.playing);
    assert_eq!(den.player.title(), Some(songs[1].as_str()));
    assert_eq!(den.engine.view().offer, None);
    assert!(!relay.device("desk").player.playing);
}

#[test]
fn an_offer_put_away_stays_away_while_that_music_plays() {
    let songs = library(3);
    let mut relay = Relay::new(&[("desk", "Desk", &songs), ("den", "Den", &songs)]);
    relay.play("desk", &songs, 0);
    relay.wait(1_000);
    relay.device("den").engine.decline_offer("desk");
    assert_eq!(relay.device("den").engine.view().offer, None);
    relay.close("den");
    let den = relay.at("den");
    relay.open(den);
    relay.wait(1_000);
    assert_eq!(relay.device("den").engine.view().offer, None);
}

#[test]
fn controlling_a_device_ends_its_offer() {
    let songs = library(3);
    let mut relay = Relay::new(&[("desk", "Desk", &songs), ("den", "Den", &songs)]);
    relay.play("desk", &songs, 0);
    relay.wait(1_000);
    relay.device("den").engine.control(Some("desk"));
    relay.wait(1_000);
    assert_eq!(relay.device("den").engine.view().offer, None);
    relay.device("den").engine.control(None);
    relay.wait(1_000);
    assert_eq!(relay.device("den").engine.view().offer.as_deref(), Some("desk"));
}

#[test]
fn a_refused_or_unanswered_move_leaves_the_music_here() {
    let songs = library(3);
    let none: Vec<String> = Vec::new();
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &none), ("c", "Attic", &songs)]);
    relay.play("a", &songs, 0);
    relay.wait(500);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("b"), &mut device.shelf);
    relay.wait(1_000);
    assert!(relay.devices[0].player.playing);
    assert_eq!(relay.notices("a").last().map(String::as_str), Some("Kitchen doesn't have these songs. The music stays here."));
    relay.device("c").deaf = true;
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("c"), &mut device.shelf);
    relay.wait(9_000);
    assert!(relay.devices[0].player.playing);
    assert_eq!(relay.notices("a").last().map(String::as_str), Some("Attic didn't answer. The music stays here."));
    assert_eq!(relay.view("a").moving, None);
}

#[test]
fn a_device_that_goes_away_is_let_go() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 0);
    relay.wait(500);
    relay.device("a").engine.control(Some("b"));
    relay.wait(300);
    relay.close("b");
    relay.wait(100);
    assert_eq!(relay.view("a").target, None);
    assert_eq!(relay.notices("a").last().map(String::as_str), Some("Kitchen went offline. This device plays its own music again."));
}

#[test]
fn a_dropped_channel_keeps_control_for_a_while_then_lets_go() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 0);
    relay.wait(500);
    relay.device("a").engine.control(Some("b"));
    relay.wait(300);
    let a = relay.at("a");
    relay.devices[a].online = false;
    relay.devices[a].engine.closed();
    relay.wait(10_000);
    assert_eq!(relay.view("a").target.as_deref(), Some("b"));
    relay.open(a);
    relay.wait(10_000);
    assert_eq!(relay.view("a").target.as_deref(), Some("b"));
    relay.devices[a].online = false;
    relay.devices[a].engine.closed();
    relay.wait(16_000);
    assert_eq!(relay.view("a").target, None);
    assert_eq!(relay.notices("a").last().map(String::as_str), Some("Lost touch with Kitchen. This device plays its own music again."));
}

#[test]
fn playing_here_stops_controlling_the_other_device() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 0);
    relay.wait(500);
    relay.device("a").engine.control(Some("b"));
    relay.wait(300);
    relay.play("a", &songs, 2);
    relay.wait(300);
    assert_eq!(relay.view("a").target, None);
    assert!(relay.devices[1].player.playing);
}

#[test]
fn music_chosen_while_controlling_starts_on_the_other_device() {
    let songs = library(8);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("b", &songs, 0);
    relay.wait(500);
    relay.device("a").engine.control(Some("b"));
    relay.wait(300);
    let chosen: Vec<Track> = songs[4..].iter().map(|title| track(title)).collect();
    let device = &mut relay.devices[0];
    device.engine.play_elsewhere(chosen.clone(), 1, 0, None, &mut device.shelf);
    relay.wait(1_000);
    assert_eq!(relay.devices[1].player.title(), Some("Song 0005"));
    assert_eq!(relay.devices[1].player.queue.len(), 4);
    assert!(relay.devices[0].player.queue.is_empty());
    let device = &mut relay.devices[0];
    device.engine.queue_elsewhere(vec![track("Song 0000")], Place::Next, &mut device.shelf);
    relay.wait(500);
    assert_eq!(relay.devices[1].player.queue[2].title, "Song 0000");
    relay.device("a").engine.control(None);
    let device = &mut relay.devices[0];
    device.engine.play_elsewhere(chosen, 0, 0, None, &mut device.shelf);
    relay.wait(100);
    assert_eq!(relay.devices[0].player.title(), Some("Song 0004"));
}

#[test]
fn a_move_can_be_asked_of_one_device_for_another() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs), ("c", "Attic", &songs)]);
    relay.play("b", &songs, 1);
    relay.wait(500);
    relay.device("a").engine.control(Some("b"));
    relay.wait(300);
    let device = &mut relay.devices[0];
    device.engine.send_to(Some("c"), &mut device.shelf);
    assert_eq!(relay.view("a").moving, Some(("c".to_owned(), Some("b".to_owned()))));
    relay.wait(2_000);
    assert_eq!(relay.devices[2].player.title(), Some("Song 0001"));
    assert!(!relay.devices[1].player.playing);
    assert_eq!(relay.view("a").target.as_deref(), Some("c"));
    assert_eq!(relay.view("a").moving, None);
    assert_eq!(relay.notices("a").last().map(String::as_str), Some("Now playing on Attic."));
}

#[test]
fn a_presence_says_nothing_new_only_on_the_heartbeat() {
    let songs = library(3);
    let mut relay = Relay::new(&[("a", "Studio", &songs), ("b", "Kitchen", &songs)]);
    relay.play("a", &songs, 0);
    relay.wait(1_000);
    let before = relay.presences["a"]["at"].as_i64().expect("a presence");
    relay.report(0);
    relay.wait(20_000);
    assert_eq!(relay.presences["a"]["at"].as_i64(), Some(before), "an unchanged player is not repeated");
    relay.wait(12_000);
    assert!(relay.presences["a"]["at"].as_i64().expect("a presence") > before, "a playing device repeats itself every 30 s");
    let device = &mut relay.devices[0];
    device.player.anchor(200_000, relay.clock.load(Ordering::SeqCst));
    relay.report(0);
    relay.wait(300);
    assert!(relay.presences["a"]["positionMs"].as_i64().expect("a position") >= 200_000, "a seek is said at once");
}
