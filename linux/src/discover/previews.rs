//! Plays half a minute of songs the library does not have. The queue is paused
//! and otherwise left alone, and the player stops by itself after the last
//! clip. Mirrors `PreviewPlayer` of the Apple clients.

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::logger;
use gst::prelude::*;
use std::cell::RefCell;
use std::collections::VecDeque;
use std::rc::{Rc, Weak};

/// Half a minute of a song and the name whoever asks for it knows it by.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Clip {
    pub key: String,
    pub address: String,
}

pub struct Previews {
    core: Weak<AppCore>,
    playbin: RefCell<Option<(gst::Element, gst::bus::BusWatchGuard)>>,
    waiting: RefCell<VecDeque<Clip>>,
    current: RefCell<Option<String>>,
}

impl Previews {
    pub fn new(core: &Rc<AppCore>) -> Rc<Self> {
        let previews = Rc::new(Self {
            core: Rc::downgrade(core),
            playbin: RefCell::default(),
            waiting: RefCell::default(),
            current: RefCell::default(),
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

    /// The key of the clip that is on.
    pub fn current(&self) -> Option<String> {
        self.current.borrow().clone()
    }

    /// Whether one of the clips of the album `id` is on.
    pub fn is_of(&self, id: &str) -> bool {
        self.current.borrow().as_deref().is_some_and(|key| key.strip_prefix(id).is_some_and(|rest| rest.starts_with(' ')))
    }

    /// How much of the clip that is on has been heard, from 0 to 1.
    pub fn progress(&self) -> f64 {
        let playbin = self.playbin.borrow();
        let Some((playbin, _)) = &*playbin else { return 0.0 };
        let (heard, whole) = (playbin.query_position::<gst::ClockTime>(), playbin.query_duration::<gst::ClockTime>());
        match (heard, whole) {
            (Some(heard), Some(whole)) if !whole.is_zero() => heard.nseconds() as f64 / whole.nseconds() as f64,
            _ => 0.0,
        }
    }

    /// Plays `clips` one after the other in place of whatever clip was on.
    pub fn play(self: &Rc<Self>, clips: impl IntoIterator<Item = Clip>) {
        self.let_go();
        *self.waiting.borrow_mut() = clips.into_iter().collect();
        if let Some(core) = self.core.upgrade().filter(|core| core.player.is_playing()) {
            core.player.toggle_play_pause();
        }
        self.play_next();
    }

    pub fn toggle(self: &Rc<Self>, clip: Clip) {
        if self.current.borrow().as_deref() == Some(&clip.key) {
            self.stop();
        } else {
            self.play([clip]);
        }
    }

    pub fn stop(&self) {
        if self.current.borrow().is_none() {
            return;
        }
        self.let_go();
        self.changed();
    }

    fn play_next(self: &Rc<Self>) {
        self.quiet();
        let Some(clip) = self.waiting.borrow_mut().pop_front() else { return self.stop() };
        let Some((playbin, watch)) = self.made(&clip) else { return self.stop() };
        logger::info("discover", &format!("preview started: {}", clip.key));
        *self.playbin.borrow_mut() = Some((playbin, watch));
        *self.current.borrow_mut() = Some(clip.key);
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
            gst::MessageView::Eos(_) => self.play_next_soon(),
            gst::MessageView::Error(error) => {
                logger::error("discover", &format!("preview failed: {}", error.error()));
                if let Some(core) = self.core.upgrade() {
                    core.toast(&unplayable());
                }
                self.stop_soon();
            }
            _ => {}
        }
    }

    /// Goes on once the player has done with the message it is handing over:
    /// its watch cannot be let go of from inside itself.
    fn play_next_soon(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        gtk::glib::idle_add_local_once(move || {
            if let Some(previews) = weak.upgrade() {
                previews.play_next();
            }
        });
    }

    fn stop_soon(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        gtk::glib::idle_add_local_once(move || {
            if let Some(previews) = weak.upgrade() {
                previews.stop();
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
        self.waiting.borrow_mut().clear();
        self.quiet();
        *self.current.borrow_mut() = None;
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
