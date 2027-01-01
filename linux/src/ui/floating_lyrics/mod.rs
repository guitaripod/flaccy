//! The lyrics in a small window over every other app. It opens when it is asked
//! for, and by itself only for a person who chose that in Preferences, while
//! they are in another app and the song has words to follow. Mirrors
//! `Platforms/mac/UI/FloatingLyrics/MacFloatingLyrics.swift`.

mod paint;
mod window;

use crate::events::AppEvent;
use crate::library::Track;
use crate::lyric_share::Cover;
use crate::lyrics::{LyricsResult, Pace};
use crate::ui::{lyrics_panel, Ui};
use adw::prelude::*;
use flaccy_shared::dominant::dominant_color;
use flaccy_shared::lyrics::{
    failure_status, instrumental_status, missing_status, searching_status, FloatingPresence, FloatingTimeline, FloatingWords,
};
use gtk::{gio, glib};
use paint::{toned, Film};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};
use window::{Clock, Deed, Handle, Manner, Place};

pub const TITLE: &str = "Floating Lyrics";
pub const OPENS_WHEN_LEAVING: &str = "Open When I Leave Flaccy";
pub const OPENS_WHEN_LEAVING_DETAIL: &str = "Only for songs with timed lyrics. Once you close it, it stays closed until you open it yourself";
pub const LETS_CLICKS_THROUGH: &str = "Let Clicks Through";
pub const LETS_CLICKS_THROUGH_DETAIL: &str = "Clicks reach what is behind the words";
pub const GROUND: &str = "Background";
pub const DESCRIPTION: &str = "The words in a small window over other apps. Open it from the lyrics or with Ctrl+Alt+L";
/// The window action behind every button and key that floats the words.
pub const ACTION: &str = "win.floating-lyrics";

const NAME: &str = "floating-lyrics";
const KEYS: &str = "<Control><Alt>l";
const COVER_SIZE: u32 = 300;
/// A window of Flaccy's own that takes the focus from another is active a
/// moment after the other is not.
const SETTLES: Duration = Duration::from_millis(150);
/// How long after the last move the window's new place is written down.
const PLACE_SETTLES: Duration = Duration::from_millis(800);

/// Whether this desktop can keep a window over the others: every X11 one can,
/// and every Wayland one that runs X11 apps.
pub fn is_available() -> bool {
    std::env::var_os("DISPLAY").is_some_and(|display| !display.is_empty())
}

pub struct FloatingLyrics {
    ui: Rc<Ui>,
    action: gio::SimpleAction,
    presence: RefCell<FloatingPresence>,
    handle: RefCell<Option<Handle>>,
    film: RefCell<Option<Film>>,
    read: RefCell<Option<Track>>,
    words: Cell<FloatingWords>,
    songs: Cell<u64>,
    stop: RefCell<Arc<AtomicBool>>,
    started: Instant,
    saves_place: RefCell<Option<glib::SourceId>>,
}

/// Adds the action and follows the music for as long as the window lives.
pub fn install(app: &adw::Application, ui: &Rc<Ui>) {
    if !is_available() {
        return;
    }
    let action = gio::SimpleAction::new_stateful(NAME, None, &false.to_variant());
    let floating = Rc::new(FloatingLyrics {
        ui: Rc::clone(ui),
        action: action.clone(),
        presence: RefCell::default(),
        handle: RefCell::default(),
        film: RefCell::default(),
        read: RefCell::default(),
        words: Cell::new(FloatingWords::None),
        songs: Cell::new(0),
        stop: RefCell::default(),
        started: Instant::now(),
        saves_place: RefCell::default(),
    });
    let toggled = Rc::clone(&floating);
    action.connect_activate(move |_, _| toggled.toggle());
    ui.window.add_action(&action);
    app.set_accels_for_action(ACTION, &[KEYS]);
    let left = Rc::clone(&floating);
    ui.window.connect_is_active_notify(move |_| {
        let left = Rc::clone(&left);
        glib::timeout_add_local_once(SETTLES, move || left.look());
    });
    ui.core.hub.subscribe_widget(&ui.window, move |_, event| floating.take(event));
}

impl FloatingLyrics {
    fn toggle(self: &Rc<Self>) {
        if self.handle.borrow().is_some() {
            self.presence.borrow_mut().close();
        } else if self.ui.core.player.current_track().is_some() {
            self.presence.borrow_mut().open();
        }
        self.look();
    }

    fn take(self: &Rc<Self>, event: &AppEvent) {
        match event {
            AppEvent::TrackChanged(_)
            | AppEvent::PlayingDetailsChanged(_)
            | AppEvent::PlayingChanged(_)
            | AppEvent::Seeked(_)
            | AppEvent::Tick { .. } => self.look(),
            AppEvent::FloatingLyricsChanged => {
                self.look();
                if let Some(handle) = self.handle.borrow().as_ref() {
                    handle.set_manner(self.manner());
                }
            }
            AppEvent::LyricOffsetChanged(offset_ms) => self.change(|film| film.timeline.offset = *offset_ms as f64 / 1000.0),
            AppEvent::AlbumArtworkChanged { title, .. } => {
                let track = self.read.borrow().clone().filter(|track| track.album == *title);
                if let Some(track) = track {
                    self.read_cover(&track, self.songs.get());
                }
            }
            _ => {}
        }
    }

    /// Takes in everything that decides whether the window is there, and shows
    /// or hides it.
    fn look(self: &Rc<Self>) {
        let player = &self.ui.core.player;
        let track = player.current_track();
        let now = self.started.elapsed().as_secs_f64();
        let opens_when_away = self.ui.core.config.borrow().floating_lyrics_when_away;
        {
            let mut presence = self.presence.borrow_mut();
            presence.opens_when_away = opens_when_away;
            presence.set_away(!gtk::Window::list_toplevels().iter().any(|window| window.downcast_ref::<gtk::Window>().is_some_and(|window| window.is_active())));
            presence.set_playing(player.is_playing(), now);
        }
        let is_wanted = opens_when_away || self.presence.borrow().shows(now);
        match &track {
            Some(track) if is_wanted => self.read(track),
            _ => self.forget(),
        }
        self.presence.borrow_mut().set_words(self.words.get());
        self.show(track.is_some() && self.presence.borrow().shows(now));
        self.wait_out_a_pause(now);
    }

    /// The music ticks no more while it pauses, so the window that came by
    /// itself is looked at once more when its time is over.
    fn wait_out_a_pause(self: &Rc<Self>, now: f64) {
        if self.handle.borrow().is_none() || self.ui.core.player.is_playing() || !self.presence.borrow().shows(now) {
            return;
        }
        if self.presence.borrow().shows(now + FloatingPresence::PATIENCE) {
            return;
        }
        let floating = Rc::clone(self);
        glib::timeout_add_local_once(Duration::from_secs_f64(FloatingPresence::PATIENCE), move || floating.look());
    }

    fn show(self: &Rc<Self>, shows: bool) {
        let is_open = self.handle.borrow().is_some();
        if is_open && shows {
            if let Some(handle) = self.handle.borrow().as_ref() {
                handle.set_clock(self.clock());
            }
        } else if is_open {
            self.handle.replace(None);
            self.action.set_state(&false.to_variant());
            crate::logger::info("ui", "floating lyrics closed");
        } else if shows {
            self.open();
        }
    }

    fn open(self: &Rc<Self>) {
        let Some(film) = self.film.borrow().clone() else { return };
        let place = Place::decode(&self.ui.core.config.borrow().floating_lyrics_place);
        let (deeds, inbox) = async_channel::unbounded();
        match Handle::open(film, self.clock(), self.manner(), place, deeds) {
            Ok(handle) => self.handle.replace(Some(handle)),
            Err(error) => return crate::logger::warn("ui", &format!("the floating lyrics have no thread: {error}")),
        };
        self.action.set_state(&true.to_variant());
        crate::logger::info("ui", "floating lyrics opened");
        let floating = Rc::clone(self);
        glib::spawn_future_local(async move {
            while let Ok(deed) = inbox.recv().await {
                floating.answer(deed);
            }
        });
    }

    fn answer(self: &Rc<Self>, deed: Deed) {
        match deed {
            Deed::Close => {
                self.presence.borrow_mut().close();
                self.look();
            }
            Deed::PlayPause => self.ui.core.player.toggle_play_pause(),
            Deed::Open => self.ui.window.present(),
            Deed::Moved(place) => self.remember(place),
            Deed::Failed => {
                self.presence.borrow_mut().close();
                self.look();
                self.ui.core.toast("This desktop has no room for a floating window");
            }
        }
    }

    /// Writes the window's place down once it has stopped moving.
    fn remember(self: &Rc<Self>, place: Place) {
        self.ui.core.config.borrow_mut().floating_lyrics_place = place.encode();
        if let Some(waiting) = self.saves_place.take() {
            waiting.remove();
        }
        let floating = Rc::clone(self);
        self.saves_place.replace(Some(glib::timeout_add_local_once(PLACE_SETTLES, move || {
            floating.saves_place.take();
            floating.ui.core.save_config();
        })));
    }

    fn clock(&self) -> Clock {
        let player = &self.ui.core.player;
        Clock { position: player.position().unwrap_or(0.0), at: Instant::now(), plays: player.is_playing() }
    }

    fn manner(&self) -> Manner {
        let config = self.ui.core.config.borrow();
        Manner { ground: config.floating_lyrics_ground.clamp(0.0, 1.0), lets_clicks_through: config.floating_lyrics_click_through }
    }

    fn change(&self, edit: impl FnOnce(&mut Film)) {
        let mut film = self.film.borrow_mut();
        let Some(film) = film.as_mut() else { return };
        edit(film);
        if let Some(handle) = self.handle.borrow().as_ref() {
            handle.show(film.clone());
        }
    }

    fn forget(&self) {
        if self.read.take().is_some() {
            self.stop.borrow().store(true, Ordering::Relaxed);
            self.songs.set(self.songs.get() + 1);
            self.film.replace(None);
            self.words.set(FloatingWords::None);
        }
    }

    /// Reads the words and the cover of `track`, unless they are already read.
    fn read(self: &Rc<Self>, track: &Track) {
        let is_known = self.read.borrow().as_ref().is_some_and(|read| read.rel_path == track.rel_path && read.title == track.title && read.artist == track.artist);
        if is_known {
            return;
        }
        self.stop.borrow().store(true, Ordering::Relaxed);
        let stop = Arc::new(AtomicBool::new(false));
        self.stop.replace(Arc::clone(&stop));
        self.read.replace(Some(track.clone()));
        let song = self.songs.get() + 1;
        self.songs.set(song);
        self.words.set(FloatingWords::Looking);
        let lights = self.film.borrow().as_ref().map_or([toned((94, 92, 230)), toned((48, 48, 140))], |film| film.lights);
        self.film.replace(Some(Film {
            title: track.title.clone(),
            artist: track.artist.clone(),
            note: Some(searching_status().title),
            cover: None,
            lights,
            timeline: FloatingTimeline::default(),
        }));
        self.change(|_| {});
        self.read_cover(track, song);
        crate::lyrics::want(track);
        let floating = Rc::clone(self);
        let track = track.clone();
        glib::spawn_future_local(async move {
            let mut answers = lyrics_panel::lookup_channel(&floating.ui, &track, Pace::Settled, Arc::clone(&stop));
            while let Ok(answer) = answers.recv().await {
                if floating.songs.get() != song {
                    return;
                }
                match answer {
                    Some(result) => floating.take_words(&result, &track.title),
                    None if floating.ui.core.player.is_current_path(&track.rel_path) => {
                        answers = lyrics_panel::lookup_channel(&floating.ui, &track, Pace::Immediate, Arc::clone(&stop));
                    }
                    None => return,
                }
            }
        });
    }

    fn take_words(self: &Rc<Self>, result: &LyricsResult, song: &str) {
        let (timeline, note) = match result {
            LyricsResult::Found(lyrics) if lyrics.document.instrumental => (None, Some(instrumental_status().title)),
            LyricsResult::Found(lyrics) if lyrics.document.has_synced() => {
                (Some(FloatingTimeline { document: Some(lyrics.document.clone()), offset: lyrics.offset_seconds() }), None)
            }
            LyricsResult::Found(lyrics) if !lyrics.document.is_empty() => (None, Some("These lyrics aren't timed".to_string())),
            LyricsResult::Found(_) | LyricsResult::Missing => (None, Some(missing_status(song).title)),
            LyricsResult::Failed(failure) => (None, Some(failure_status(*failure).title)),
        };
        self.words.set(if timeline.is_some() { FloatingWords::Timed } else { FloatingWords::None });
        self.change(|film| {
            film.timeline = timeline.unwrap_or_default();
            film.note = note;
        });
        self.look();
    }

    fn read_cover(self: &Rc<Self>, track: &Track, song: u64) {
        let weak = Rc::downgrade(self);
        self.ui.core.artwork.request(&track.album, &track.artist, COVER_SIZE, move |texture, _| {
            let (Some(floating), Some(texture)) = (weak.upgrade(), texture) else { return };
            if floating.songs.get() != song {
                return;
            }
            let (width, height) = (texture.width(), texture.height());
            let stride = width as usize * 4;
            let mut data = vec![0u8; stride * height as usize];
            texture.download(&mut data, stride);
            let lights = lights_of(&data, width as u32, height as u32);
            let cover = Arc::new(Cover { data, width, height, stride: stride as i32 });
            floating.change(|film| {
                film.cover = Some(cover);
                film.lights = lights;
            });
        });
    }
}

/// The cover's strongest colour, and that of its lower half, which the picture
/// of a cover is rarely the same in.
fn lights_of(bgra: &[u8], width: u32, height: u32) -> [paint::Light; 2] {
    let rgba: Vec<u8> = bgra.chunks_exact(4).flat_map(|pixel| [pixel[2], pixel[1], pixel[0], pixel[3]]).collect();
    let half = height / 2;
    let lower = &rgba[(half * width * 4) as usize..];
    [toned(dominant_color(&rgba, width, height)), toned(dominant_color(lower, width, height - half))]
}

/// The corner button over the lyrics that floats them.
pub fn button() -> gtk::ToggleButton {
    let button = gtk::ToggleButton::builder()
        .icon_name("flaccy-float-symbolic")
        .tooltip_text(TITLE)
        .valign(gtk::Align::Center)
        .visible(false)
        .action_name(ACTION)
        .build();
    for class in ["flat", "circular", "lyrics-timing"] {
        button.add_css_class(class);
    }
    button
}

/// Whether the words float by themselves, and how much of what is behind them
/// they leave to see and to click.
pub fn preferences(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title(TITLE).description(DESCRIPTION).build();
    let config = ui.core.config.borrow();
    let away = adw::SwitchRow::builder()
        .title(OPENS_WHEN_LEAVING)
        .subtitle(OPENS_WHEN_LEAVING_DETAIL)
        .active(config.floating_lyrics_when_away)
        .build();
    let clicks = adw::SwitchRow::builder()
        .title(LETS_CLICKS_THROUGH)
        .subtitle(LETS_CLICKS_THROUGH_DETAIL)
        .active(config.floating_lyrics_click_through)
        .build();
    let ground = gtk::Scale::with_range(gtk::Orientation::Horizontal, 0.0, 100.0, 5.0);
    ground.set_value(config.floating_lyrics_ground * 100.0);
    ground.set_size_request(180, -1);
    ground.set_valign(gtk::Align::Center);
    ground.update_property(&[gtk::accessible::Property::Label(GROUND)]);
    drop(config);
    let shade = adw::ActionRow::builder().title(GROUND).build();
    shade.add_suffix(&ground);
    for row in [away.upcast_ref::<gtk::Widget>(), clicks.upcast_ref(), shade.upcast_ref()] {
        group.add(row);
    }
    {
        let ui = Rc::clone(ui);
        away.connect_active_notify(move |row| settle(&ui, |config| config.floating_lyrics_when_away = row.is_active()));
    }
    {
        let ui = Rc::clone(ui);
        clicks.connect_active_notify(move |row| settle(&ui, |config| config.floating_lyrics_click_through = row.is_active()));
    }
    let ui = Rc::clone(ui);
    ground.connect_value_changed(move |scale| settle(&ui, |config| config.floating_lyrics_ground = scale.value() / 100.0));
    group
}

fn settle(ui: &Ui, edit: impl FnOnce(&mut crate::config::Config)) {
    edit(&mut ui.core.config.borrow_mut());
    ui.core.save_config();
    ui.core.hub.emit(&AppEvent::FloatingLyricsChanged);
}
