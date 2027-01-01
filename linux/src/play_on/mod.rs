//! Play On on the Linux client (`docs/server/PROTOCOL.md` section 9.1, `docs/server/UX.md`): the engine in
//! `flaccy_library::play_on` runs on its own thread beside the live channel, and this side tells it what the player does,
//! carries out what it asks of the player, and routes the transport to the device this computer controls. The person's other
//! devices and the music moving between them are shown by [`popover`]; the transport shows the device controlled.

pub mod demo;
pub mod offer;
pub mod popover;

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::library::Track;
use crate::player::{Redirected, RepeatMode};
use flaccy_library::play_on::{worker, Adoption, Effect, Input, Local, LocalSleep, Named, Output, PlayOnHandle, RemoteView, View};
use flaccy_shared::home::PlaybackContext;
use flaccy_shared::play_on::{Command, Context, Kind, Place, Repeat, SleepRequest, Song, State};
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};
use std::sync::Arc;

const LOG: &str = "play-on";
/// Two levels closer than this are the same one: a slider moved to show the other device's level asks for nothing.
const SAME_LEVEL: f64 = 0.004;

/// The main-thread side of Play On.
pub struct PlayOn {
    core: Weak<AppCore>,
    handle: PlayOnHandle,
    view: RefCell<View>,
    queue: RefCell<(String, i64, Arc<Vec<Track>>)>,
    report_queued: Cell<bool>,
}

/// Starts the engine's thread and wires it to the player. `None` when the thread could not start.
pub fn start(core: &Rc<AppCore>) -> Option<PlayOnHandle> {
    let (sink, inbox) = async_channel::unbounded::<Output>();
    let handle = worker::spawn(core.db_path.clone(), Kind::Linux, move |output| {
        let _ = sink.send_blocking(output);
    })?;
    let play_on = Rc::new(PlayOn {
        core: Rc::downgrade(core),
        handle: handle.clone(),
        view: RefCell::new(View::default()),
        queue: RefCell::new((String::new(), -1, Arc::new(Vec::new()))),
        report_queued: Cell::new(false),
    });
    drain(&play_on, inbox);
    watch_player(core, &play_on);
    let weak = Rc::downgrade(&play_on);
    core.player.set_redirect(move |request| weak.upgrade().is_some_and(|play_on| play_on.queues_elsewhere(request)));
    play_on.report_local();
    let _ = core.play_on.set(play_on);
    Some(handle)
}

fn drain(play_on: &Rc<PlayOn>, inbox: async_channel::Receiver<Output>) {
    let weak = Rc::downgrade(play_on);
    glib::spawn_future_local(async move {
        while let Ok(output) = inbox.recv().await {
            let Some(play_on) = weak.upgrade() else { return };
            match output {
                Output::View(view) => play_on.show(*view),
                Output::Effect(effect) => play_on.carry_out(effect),
            }
        }
    });
}

/// Tells the engine whenever the player changes, once per turn of the main loop however many things changed together.
fn watch_player(core: &Rc<AppCore>, play_on: &Rc<PlayOn>) {
    let weak = Rc::downgrade(play_on);
    core.hub.subscribe(move |event| {
        let Some(play_on) = weak.upgrade() else { return false };
        if matches!(
            event,
            AppEvent::TrackChanged(_)
                | AppEvent::PlayingChanged(_)
                | AppEvent::QueueChanged
                | AppEvent::ShuffleChanged(_)
                | AppEvent::RepeatChanged(_)
                | AppEvent::VolumeChanged(_)
                | AppEvent::SleepTimerChanged { .. }
                | AppEvent::Seeked(_)
                | AppEvent::PlayingDetailsChanged(_)
        ) {
            play_on.report_soon();
        }
        true
    });
}

impl PlayOn {
    fn send(&self, input: Input) {
        if !self.handle.send(input) {
            crate::logger::warn(LOG, "the Play On thread has ended");
        }
    }

    fn report_soon(self: &Rc<Self>) {
        if self.report_queued.replace(true) {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::idle_add_local_once(move || {
            if let Some(play_on) = weak.upgrade() {
                play_on.report_queued.set(false);
                play_on.report_local();
            }
        });
    }

    fn report_local(&self) {
        let Some(core) = self.core.upgrade() else { return };
        let player = &core.player;
        let (queue_id, rev) = player.queue_identity();
        let queue = self.queue_for(&core, &queue_id, rev);
        let current = player.current_track();
        let state = match (&current, player.is_playing()) {
            (None, _) => State::Idle,
            (Some(_), true) => State::Playing,
            (Some(_), false) => State::Paused,
        };
        let sleep = if core.sleep_end_of_track.get() {
            Some(LocalSleep::EndOfSong)
        } else {
            core.sleep_remaining.get().map(|seconds| LocalSleep::RemainingMs(seconds * 1000))
        };
        let duration = player.duration().or_else(|| current.as_ref().map(|track| track.duration)).unwrap_or(0.0);
        self.send(Input::Local(Local {
            state,
            index: player.current_index_and_len().0,
            queue,
            queue_id,
            rev,
            position_ms: (player.position().unwrap_or(0.0) * 1000.0).round() as i64,
            duration_ms: (duration * 1000.0).round() as i64,
            shuffle: player.shuffle_enabled(),
            repeat: repeat_of(player.repeat_mode()),
            volume: Some(core.config.borrow().volume),
            sleep,
            context: Context::from_playback(&core.playing_context()),
            format: current.as_ref().and_then(Track::quality_badge),
        }));
    }

    /// The queue as the engine is handed it, copied only when it changed.
    fn queue_for(&self, core: &AppCore, queue_id: &str, rev: i64) -> Arc<Vec<Track>> {
        let mut cached = self.queue.borrow_mut();
        if cached.0 != queue_id || cached.1 != rev {
            *cached = (queue_id.to_owned(), rev, Arc::new(core.player.queue_snapshot().queue));
        }
        Arc::clone(&cached.2)
    }

    fn show(&self, view: View) {
        *self.view.borrow_mut() = view;
        if let Some(core) = self.core.upgrade() {
            core.hub.emit(&AppEvent::PlayOnChanged);
        }
    }

    fn carry_out(self: &Rc<Self>, effect: Effect) {
        let Some(core) = self.core.upgrade() else { return };
        match effect {
            Effect::Send(_) => {}
            Effect::Obey(command) => obey(&core, command),
            Effect::Adopt(adoption) => self.adopt(&core, adoption),
            Effect::Append { tracks, queue_id, more } => {
                if core.player.queue_identity().0 == queue_id {
                    core.player.append_tracks(tracks);
                }
                if !more {
                    core.rest_of_moved_queue_arrived();
                }
            }
            Effect::Enqueue { tracks, place } | Effect::QueueHere { tracks, place } => enqueue(&core, tracks, place),
            Effect::PlayHere { tracks, index, offset_ms } => {
                core.play_tracks_here(tracks, index, offset_ms as f64 / 1000.0, None);
            }
            Effect::PauseHere => {
                if core.player.is_playing() {
                    core.player.toggle_play_pause();
                }
            }
            Effect::Notice(notice) => core.hub.emit(&AppEvent::Toast(notice.text)),
            Effect::AskNames => self.load_names(&core),
        }
    }

    fn adopt(&self, core: &Rc<AppCore>, adoption: Adoption) {
        let context = adoption.context.as_ref().and_then(Context::playback);
        let taken = core.adopt_moved_queue(
            adoption.tracks,
            adoption.index,
            adoption.position_ms as f64 / 1000.0,
            adoption.play,
            adoption.shuffle,
            mode_of(adoption.repeat),
            context,
            adoption.rest_follows,
        );
        let result = taken.ok_or_else(|| "failed".to_owned());
        self.send(Input::Adopted { transfer: adoption.transfer, result });
    }

    fn load_names(self: &Rc<Self>, core: &Rc<AppCore>) {
        let Some(service) = core.server_sync.get().cloned() else { return };
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Ok(devices) = service.devices().await else { return };
            let Some(play_on) = weak.upgrade() else { return };
            let named = devices
                .into_iter()
                .filter(|device| device.revoked_at.is_none())
                .map(|device| Named { id: device.id, name: device.name, platform: device.platform, current: device.current })
                .collect();
            play_on.send(Input::Names(named));
        });
    }

    /// What the lists and the transport show.
    pub fn view(&self) -> View {
        self.view.borrow().clone()
    }

    /// The device this computer controls, once it said what it plays.
    pub fn remote(&self) -> Option<RemoteView> {
        let view = self.view.borrow();
        view.target.as_ref()?;
        view.remote.clone()
    }

    /// Whether the transport drives another device.
    pub fn controls_another(&self) -> bool {
        self.view.borrow().target.is_some()
    }

    /// The name of the device this computer controls.
    pub fn target_name(&self) -> Option<String> {
        let view = self.view.borrow();
        let target = view.target.as_ref()?;
        Some(view.name_of(target).map(str::to_owned).unwrap_or_else(|| "Another Device".to_owned()))
    }

    pub fn send_to(&self, device: Option<String>) {
        self.send(Input::SendTo(device));
    }

    pub fn control(&self, device: Option<String>) {
        self.send(Input::Control(device));
    }

    pub fn bring_here(&self, device: String) {
        self.send(Input::BringHere(device));
    }

    /// Puts away the offer to take over the music of `device`, until that music stops.
    pub fn decline_offer(&self, device: String) {
        self.send(Input::DeclineOffer(device));
    }

    /// Sets shuffle on the device this computer controls.
    pub fn set_shuffle(&self, on: bool) -> bool {
        self.controls_another() && {
            self.ask(Command::Shuffle { on });
            true
        }
    }

    /// Sets the repeat mode of the device this computer controls.
    pub fn set_repeat(&self, mode: RepeatMode) -> bool {
        self.controls_another() && {
            self.ask(Command::Repeat { mode: repeat_of(mode) });
            true
        }
    }

    fn ask(&self, command: Command) {
        self.send(Input::Ask(command));
    }

    /// Play or pause on the device this computer controls; false when it controls none.
    pub fn toggle_play_pause(&self) -> bool {
        if !self.controls_another() {
            return false;
        }
        let playing = self.remote().is_some_and(|remote| remote.playing());
        self.ask(if playing { Command::Pause } else { Command::Play });
        true
    }

    pub fn next(&self) -> bool {
        self.controls_another() && {
            self.ask(Command::Next);
            true
        }
    }

    pub fn previous(&self) -> bool {
        self.controls_another() && {
            self.ask(Command::Previous);
            true
        }
    }

    /// Moves the playhead of the device this computer controls once a scrub rests there.
    pub fn seek(&self, seconds: f64) -> bool {
        self.controls_another() && {
            self.send(Input::SeekRemote((seconds.max(0.0) * 1000.0).round() as i64));
            true
        }
    }

    /// Moves the playhead of the device this computer controls by `seconds`.
    pub fn skip(&self, seconds: f64) -> bool {
        self.controls_another() && {
            self.ask(Command::Skip { ms: (seconds * 1000.0).round() as i64 });
            true
        }
    }

    /// Sets the level of the device this computer controls; a device with no level of its own to set takes nothing.
    pub fn set_volume(&self, level: f64) -> bool {
        if !self.controls_another() {
            return false;
        }
        let shown = self.remote().and_then(|remote| remote.volume);
        if shown.is_some_and(|shown| (shown - level).abs() > SAME_LEVEL) {
            self.send(Input::RemoteVolume(level));
        }
        true
    }

    pub fn toggle_shuffle(&self) -> bool {
        self.controls_another() && {
            let on = self.remote().is_some_and(|remote| remote.shuffle);
            self.ask(Command::Shuffle { on: !on });
            true
        }
    }

    pub fn cycle_repeat(&self) -> bool {
        self.controls_another() && {
            let mode = self.remote().map(|remote| remote.repeat).unwrap_or_default();
            self.ask(Command::Repeat { mode: repeat_of(mode_of(mode).cycled()) });
            true
        }
    }

    pub fn sleep(&self, request: SleepRequest) -> bool {
        self.controls_another() && {
            self.ask(Command::Sleep(request));
            true
        }
    }

    /// Plays entry `offset` after the current song of the device this computer controls.
    pub fn jump(&self, offset: i64) {
        if let Some(remote) = self.remote() {
            self.ask(Command::Jump { index: remote.index + offset, queue_id: remote.queue_id });
        }
    }

    /// Takes entry `offset` after the current song out of the queue of the device this computer controls.
    pub fn remove(&self, offset: i64) {
        if let Some(remote) = self.remote() {
            self.ask(Command::Remove { index: remote.index + offset, queue_id: remote.queue_id });
        }
    }

    pub fn clear_up_next(&self) {
        if self.controls_another() {
            self.ask(Command::ClearUpNext);
        }
    }

    /// Starts `tracks` on the device this computer controls; false when it controls none.
    pub fn plays_elsewhere(&self, tracks: &[Track], start: usize, offset: f64, context: Option<&PlaybackContext>) -> bool {
        if !self.controls_another() {
            return false;
        }
        self.send(Input::PlayElsewhere {
            tracks: tracks.to_vec(),
            index: start,
            offset_ms: (offset.max(0.0) * 1000.0).round() as i64,
            context: context.and_then(Context::from_playback),
        });
        true
    }

    fn queues_elsewhere(&self, request: Redirected) -> bool {
        if !self.controls_another() {
            return false;
        }
        let (track, place) = match request {
            Redirected::Next(track) => (track, Place::Next),
            Redirected::Last(track) => (track, Place::Last),
        };
        self.send(Input::QueueElsewhere { tracks: vec![track], place });
        true
    }
}

fn obey(core: &Rc<AppCore>, command: Command) {
    let player = &core.player;
    match command {
        Command::Play => {
            if !player.is_playing() && player.current_track().is_some() {
                player.toggle_play_pause();
            }
        }
        Command::Pause => {
            if player.is_playing() {
                player.toggle_play_pause();
            }
        }
        Command::Next => core.next_here(),
        Command::Previous => core.previous_here(),
        Command::Seek { ms } => {
            if player.current_track().is_some() {
                player.seek(ms as f64 / 1000.0);
            }
        }
        Command::Skip { ms } => {
            if let Some(position) = player.position() {
                player.seek((position + ms as f64 / 1000.0).max(0.0));
            }
        }
        Command::Volume { value } => core.glide_volume_here(value),
        Command::Shuffle { on } => {
            if player.shuffle_enabled() != on {
                player.toggle_shuffle();
            }
        }
        Command::Repeat { mode } => player.set_repeat(mode_of(mode)),
        Command::Jump { index, .. } => player.jump_to(index.max(0) as usize),
        Command::Remove { index, .. } => player.remove_at(index.max(0) as usize),
        Command::Move { from, to, .. } => player.move_queue_entry(from.max(0) as usize, to.max(0) as usize),
        Command::ClearUpNext => player.clear_up_next(),
        Command::Sleep(SleepRequest::Minutes(minutes)) => core.set_sleep_timer_minutes(minutes),
        Command::Sleep(SleepRequest::EndOfSong) => core.set_sleep_timer_end_of_track(),
        Command::Sleep(SleepRequest::Cancel) => core.cancel_sleep_timer(),
        _ => {}
    }
}

fn enqueue(core: &Rc<AppCore>, tracks: Vec<Track>, place: Place) {
    core.player.unredirected(|| match place {
        Place::Next => {
            for track in tracks.into_iter().rev() {
                core.player.insert_next(track);
            }
        }
        Place::Last => {
            for track in tracks {
                core.player.add_to_queue(track);
            }
        }
    });
}

fn repeat_of(mode: RepeatMode) -> Repeat {
    match mode {
        RepeatMode::Off => Repeat::Off,
        RepeatMode::All => Repeat::All,
        RepeatMode::One => Repeat::One,
    }
}

pub fn mode_of(repeat: Repeat) -> RepeatMode {
    match repeat {
        Repeat::Off => RepeatMode::Off,
        Repeat::All => RepeatMode::All,
        Repeat::One => RepeatMode::One,
    }
}

/// How the path of a stand-in track begins, which no file in a library does.
pub const STAND_IN: &str = "playon://song/";

/// A stand-in track for a song another device plays, which the transport draws like one of this library's.
pub fn stand_in(song: &Song) -> Track {
    Track {
        id: 0,
        rel_path: format!("{STAND_IN}{}", song.song_key),
        title: song.title.clone(),
        artist: song.artist.clone(),
        album: song.album.clone(),
        album_artist: None,
        track_number: 0,
        duration: song.duration_ms as f64 / 1000.0,
        codec: None,
        bit_depth: None,
        sample_rate: None,
        channels: None,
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

/// What a device is doing now, as a list says it: its song and artist, or that it is quiet.
pub fn summary(state: State, song: Option<&Song>) -> String {
    let Some(song) = song.filter(|_| state != State::Idle) else {
        return "Not playing".to_owned();
    };
    let line = if song.artist.is_empty() { song.title.clone() } else { format!("{} · {}", song.title, song.artist) };
    if state == State::Paused {
        format!("Paused: {line}")
    } else {
        line
    }
}
