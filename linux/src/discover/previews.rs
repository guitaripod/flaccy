//! Plays half a minute of songs the library does not have. The queue is paused
//! and otherwise left alone, and the player stops by itself after the last
//! clip. While a clip is on it stands where the playing song stands, in the
//! transport bar and in the desktop's own controls, so it can be paused from
//! anywhere. Mirrors `PreviewPlayer` of the Apple clients.

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::library::Track;
use crate::logger;
use flaccy_shared::discover::album::Album;
use flaccy_shared::play_on::Song;
use gst::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};

/// How long a clip is taken to be until its player knows.
const HALF_A_MINUTE: f64 = 30.0;
/// How far into a clip Previous still means the clip before it.
const STARTS_AGAIN_AFTER: f64 = 3.0;

/// Half a minute of a song: the name whoever asks for it knows it by, and what
/// is said of it while it plays.
#[derive(Clone, Debug, PartialEq)]
pub struct Clip {
    pub key: String,
    pub address: String,
    pub title: String,
    pub artist: String,
    pub album: Rc<Album>,
}

impl Clip {
    /// The clip as a track that is `seconds` long, which the transport draws
    /// like one of the library's.
    pub fn stand_in(&self, seconds: f64) -> Track {
        crate::play_on::stand_in(&Song {
            song_key: self.key.clone(),
            title: self.title.clone(),
            artist: self.artist.clone(),
            album: self.album.title.clone(),
            duration_ms: (seconds * 1000.0) as i64,
            ..Song::default()
        })
    }
}

/// What a play button, a key or the desktop may ask of the clip that is on.
#[derive(Clone, Copy, Debug)]
pub enum Command {
    Toggle,
    Next,
    Previous,
    /// Goes on from this many seconds into the clip.
    Seek(f64),
    /// Moves so many seconds on, or back when negative.
    Skip(f64),
}

pub struct Previews {
    core: Weak<AppCore>,
    playbin: RefCell<Option<(gst::Element, gst::bus::BusWatchGuard)>>,
    clips: RefCell<Vec<Clip>>,
    place: Cell<usize>,
    is_paused: Cell<bool>,
    /// Whether any of the clips has been heard.
    has_sounded: Cell<bool>,
}

impl Previews {
    pub fn new(core: &Rc<AppCore>) -> Rc<Self> {
        let previews = Rc::new(Self {
            core: Rc::downgrade(core),
            playbin: RefCell::default(),
            clips: RefCell::default(),
            place: Cell::new(0),
            is_paused: Cell::new(false),
            has_sounded: Cell::new(false),
        });
        let weak = Rc::downgrade(&previews);
        core.hub.subscribe(move |event| {
            let Some(previews) = weak.upgrade() else { return false };
            match event {
                AppEvent::PlayingChanged(true) => previews.stop(),
                AppEvent::VolumeChanged(volume) => previews.set_volume(*volume),
                _ => {}
            }
            true
        });
        previews
    }

    /// The clip that is on, paused or not.
    pub fn clip(&self) -> Option<Clip> {
        self.clips.borrow().get(self.place.get()).cloned()
    }

    /// The key of the clip that is on.
    pub fn current(&self) -> Option<String> {
        self.clips.borrow().get(self.place.get()).map(|clip| clip.key.clone())
    }

    pub fn is_on(&self) -> bool {
        self.place.get() < self.clips.borrow().len()
    }

    pub fn is_playing(&self) -> bool {
        self.is_on() && !self.is_paused.get()
    }

    fn has_next(&self) -> bool {
        self.place.get() + 1 < self.clips.borrow().len()
    }

    /// Whether one of the clips of the album `id` is on.
    pub fn is_of(&self, id: &str) -> bool {
        self.clips.borrow().get(self.place.get()).is_some_and(|clip| clip.album.id == id)
    }

    /// How many seconds of the clip have been heard.
    pub fn position(&self) -> f64 {
        self.asked(|playbin| playbin.query_position::<gst::ClockTime>()).unwrap_or(0.0)
    }

    /// How many seconds long the clip is.
    pub fn duration(&self) -> f64 {
        self.asked(|playbin| playbin.query_duration::<gst::ClockTime>()).filter(|seconds| *seconds > 0.0).unwrap_or(HALF_A_MINUTE)
    }

    fn asked(&self, ask: impl Fn(&gst::Element) -> Option<gst::ClockTime>) -> Option<f64> {
        let playbin = self.playbin.borrow();
        playbin.as_ref().and_then(|(playbin, _)| ask(playbin)).map(|time| time.nseconds() as f64 / 1_000_000_000.0)
    }

    /// How much of the clip that is on has been heard, from 0 to 1.
    pub fn progress(&self) -> f64 {
        (self.position() / self.duration()).clamp(0.0, 1.0)
    }

    /// Plays `clips` one after the other in place of whatever clip was on.
    pub fn play(self: &Rc<Self>, clips: impl IntoIterator<Item = Clip>) {
        self.let_go();
        if let Some(core) = self.core.upgrade().filter(|core| core.player.is_playing()) {
            core.player.toggle_play_pause();
        }
        *self.clips.borrow_mut() = clips.into_iter().collect();
        self.has_sounded.set(false);
        self.start(0);
    }

    /// Pauses `clip` or goes on with it when it is the one that is on, and
    /// plays it otherwise.
    pub fn toggle(self: &Rc<Self>, clip: Clip) {
        if self.current().as_deref() == Some(&clip.key) {
            self.obey(Command::Toggle);
        } else {
            self.play([clip]);
        }
    }

    pub fn stop(&self) {
        if self.is_on() {
            self.let_go();
            self.changed();
        }
    }

    /// Does what is asked of the clip that is on, and answers whether there was
    /// one to ask.
    pub fn obey(self: &Rc<Self>, command: Command) -> bool {
        if !self.is_on() {
            return false;
        }
        match command {
            Command::Toggle => self.set_paused(!self.is_paused.get()),
            Command::Next => self.go_on(),
            Command::Previous if self.position() < STARTS_AGAIN_AFTER && self.place.get() > 0 => self.start(self.place.get() - 1),
            Command::Previous => self.seek(0.0),
            Command::Seek(seconds) => self.seek(seconds),
            Command::Skip(seconds) => self.seek(self.position() + seconds),
        }
        true
    }

    fn set_paused(&self, pauses: bool) {
        self.is_paused.set(pauses);
        if let Some((playbin, _)) = &*self.playbin.borrow() {
            let _ = playbin.set_state(if pauses { gst::State::Paused } else { gst::State::Playing });
        }
        self.changed();
    }

    fn seek(&self, seconds: f64) {
        let target = gst::ClockTime::from_nseconds((seconds.clamp(0.0, self.duration()) * 1_000_000_000.0) as u64);
        if let Some((playbin, _)) = &*self.playbin.borrow() {
            let _ = playbin.seek_simple(gst::SeekFlags::FLUSH | gst::SeekFlags::ACCURATE, target);
        }
    }

    fn go_on(self: &Rc<Self>) {
        if self.has_next() { self.start(self.place.get() + 1) } else { self.stop() }
    }

    fn start(self: &Rc<Self>, place: usize) {
        self.quiet();
        self.place.set(place);
        self.is_paused.set(false);
        let Some(clip) = self.clip() else { return self.stop() };
        let Some(made) = self.made(&clip) else { return self.stop() };
        logger::info("discover", &format!("preview started: {}", clip.key));
        *self.playbin.borrow_mut() = Some(made);
        self.changed();
    }

    /// A player of its own for `clip`, already running at the app's volume.
    fn made(self: &Rc<Self>, clip: &Clip) -> Option<(gst::Element, gst::bus::BusWatchGuard)> {
        let volume = self.core.upgrade().map_or(1.0, |core| core.config.borrow().volume);
        let playbin = gst::ElementFactory::make("playbin3").property("uri", &clip.address).property("volume", volume).build().ok()?;
        let weak = Rc::downgrade(self);
        let watch = playbin
            .bus()?
            .add_watch_local(move |_, message| {
                let Some(previews) = weak.upgrade() else { return gtk::glib::ControlFlow::Break };
                previews.heed(message);
                gtk::glib::ControlFlow::Continue
            })
            .ok()?;
        playbin.set_state(gst::State::Playing).ok()?;
        Some((playbin, watch))
    }

    fn heed(self: &Rc<Self>, message: &gst::Message) {
        match message.view() {
            gst::MessageView::Eos(_) => self.soon(Self::go_on),
            gst::MessageView::AsyncDone(_) => {
                self.has_sounded.set(true);
                self.changed();
            }
            gst::MessageView::Error(error) => {
                logger::error("discover", &format!("preview failed: {}", error.error()));
                self.soon(Self::pass_over);
            }
            _ => {}
        }
    }

    /// Leaves a clip that cannot be played for the next one, and says so when
    /// it was the last and none was heard.
    fn pass_over(self: &Rc<Self>) {
        let is_lost = !self.has_next() && !self.has_sounded.get();
        self.go_on();
        if let Some(core) = self.core.upgrade().filter(|_| is_lost) {
            core.toast(&unplayable());
        }
    }

    /// Goes on once the player has done with the message it is handing over:
    /// its watch cannot be let go of from inside itself. A clip that has given
    /// way to another by then is left alone.
    fn soon(self: &Rc<Self>, act: fn(&Rc<Self>)) {
        let (weak, key) = (Rc::downgrade(self), self.current());
        gtk::glib::idle_add_local_once(move || {
            if let Some(previews) = weak.upgrade().filter(|previews| previews.current() == key) {
                act(&previews);
            }
        });
    }

    fn set_volume(&self, volume: f64) {
        if let Some((playbin, _)) = &*self.playbin.borrow() {
            playbin.set_property("volume", volume.clamp(0.0, 1.0));
        }
    }

    fn quiet(&self) {
        if let Some((playbin, _watch)) = self.playbin.borrow_mut().take() {
            let _ = playbin.set_state(gst::State::Null);
        }
    }

    fn let_go(&self) {
        self.quiet();
        self.clips.borrow_mut().clear();
        self.place.set(0);
        self.is_paused.set(false);
    }

    fn changed(&self) {
        if let Some(core) = self.core.upgrade() {
            core.hub.emit(&AppEvent::PreviewChanged);
        }
    }
}

/// Why a preview did not play: previews are AAC, which a system may lack.
fn unplayable() -> String {
    if crate::codecs::missing().contains(&crate::codecs::Part::Libav) {
        format!("This computer can't play previews yet. {}", crate::codecs::remedy())
    } else {
        "The preview couldn't be played. Check the connection and try again.".into()
    }
}
