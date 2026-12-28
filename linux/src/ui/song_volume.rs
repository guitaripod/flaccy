//! A song's and an album's own volume: the dialog that sets them and the pill
//! beside the volume slider that shows what the song playing is moved by.
//! Mirrors the Apple clients' Song Volume sheet. A song's level lives in
//! `songGains` and syncs through Flaccy Server as `gain/<songKey>`; an album's
//! lives in `albumGains`, syncs as `pref/albumgain/<key>` and adds to the song's.

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::library::{Album, Track};
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_shared::equalizer::song_gain::{self, MAX_TENTHS, STEP_TENTHS};
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::Duration;

const SAVE_DELAY: Duration = Duration::from_millis(350);

const SONG_EXPLANATION: &str = "Plays this song louder or quieter on every Flaccy you sync with your Flaccy Server. A raised song is held back from clipping.";
const ALBUM_EXPLANATION: &str = "Plays every song on this album louder or quieter, on top of each song's own volume, on every Flaccy you sync with your Flaccy Server.";

const SONG: &str = "song";
const ALBUM: &str = "album";

/// What the dialog turns up or down.
#[derive(Clone)]
enum Subject {
    Song(Box<Track>),
    Album(Album),
}

impl Subject {
    fn heading(&self) -> &'static str {
        match self {
            Subject::Song(_) => "Song Volume",
            Subject::Album(_) => "Album Volume",
        }
    }

    fn explanation(&self) -> &'static str {
        match self {
            Subject::Song(_) => SONG_EXPLANATION,
            Subject::Album(_) => ALBUM_EXPLANATION,
        }
    }

    fn names(&self) -> (&str, &str) {
        match self {
            Subject::Song(track) => (&track.title, &track.artist),
            Subject::Album(album) => (&album.title, &album.artist),
        }
    }

    fn level(&self, core: &AppCore) -> i32 {
        match self {
            Subject::Song(track) => core.song_gain(track),
            Subject::Album(album) => core.album_gain(album),
        }
    }

    fn preview(&self, core: &AppCore, tenths: i32) {
        match self {
            Subject::Song(track) => core.preview_song_gain(track, tenths),
            Subject::Album(album) => core.preview_album_gain(album, tenths),
        }
    }

    fn save(&self, core: &AppCore, tenths: i32) -> i32 {
        match self {
            Subject::Song(track) => core.set_song_gain(track, tenths),
            Subject::Album(album) => core.set_album_gain(album, tenths),
        }
    }
}

/// Opens the dialog for `track`, with a switch to its album's volume.
pub fn present(ui: &Rc<Ui>, track: &Track) {
    open(ui, Some(track), album_of(ui, track), false);
}

/// Opens the dialog for a whole album.
pub fn present_album(ui: &Rc<Ui>, album: &Album) {
    open(ui, None, Some(album.clone()), true);
}

/// Opens the dialog for the song playing, on its album when only the album has a volume.
pub fn present_playing(ui: &Rc<Ui>) {
    if let Some(track) = ui.core.player.current_track() {
        let only_album = ui.core.song_gain(&track) == 0 && ui.core.album_gain_of(&track) != 0;
        open(ui, Some(&track), album_of(ui, &track), only_album);
    }
}

fn album_of(ui: &Rc<Ui>, track: &Track) -> Option<Album> {
    crate::ui::behind_the_song::read::album_of(&ui.core.library.borrow(), track).cloned()
}

/// What stands behind the dialog. Its widgets hold the panel through their
/// handlers, so the panel holds none of them.
struct Panel {
    ui: Rc<Ui>,
    subject: RefCell<Subject>,
    level: Cell<i32>,
    pending_save: RefCell<Option<glib::SourceId>>,
    /// Set while the panel itself moves the slider to another subject's level.
    is_showing: Cell<bool>,
    dialog: glib::WeakRef<adw::Dialog>,
    title: glib::WeakRef<gtk::Label>,
    artist: glib::WeakRef<gtk::Label>,
    readout: glib::WeakRef<gtk::Label>,
    scale: glib::WeakRef<gtk::Scale>,
    explanation: glib::WeakRef<gtk::Label>,
    reset: glib::WeakRef<gtk::Button>,
}

impl Panel {
    /// Saves what the last subject was moved to and shows `subject` instead.
    fn show(&self, subject: Subject) {
        self.save_now();
        self.level.set(subject.level(&self.ui.core));
        let (title, artist) = subject.names();
        for (label, text) in [(&self.title, title), (&self.artist, artist), (&self.explanation, subject.explanation())] {
            if let Some(label) = label.upgrade() {
                label.set_label(text);
            }
        }
        if let Some(dialog) = self.dialog.upgrade() {
            dialog.set_title(subject.heading());
        }
        if let Some(scale) = self.scale.upgrade() {
            self.is_showing.set(true);
            scale.set_value(song_gain::decibels(self.level.get()));
            self.is_showing.set(false);
            scale.update_property(&[gtk::accessible::Property::Label(subject.heading())]);
        }
        *self.subject.borrow_mut() = subject;
        self.render();
    }

    fn render(&self) {
        let level = self.level.get();
        if let Some(readout) = self.readout.upgrade() {
            readout.set_label(&song_gain::label(level));
        }
        if let Some(reset) = self.reset.upgrade() {
            reset.set_sensitive(level != 0);
        }
    }

    /// Follows the slider: heard at once, saved when it rests.
    fn moved(self: &Rc<Self>, tenths: i32) {
        if self.is_showing.get() || self.level.replace(tenths) == tenths {
            return;
        }
        self.render();
        self.subject.borrow().preview(&self.ui.core, tenths);
        if let Some(source) = self.pending_save.borrow_mut().take() {
            source.remove();
        }
        let panel = Rc::clone(self);
        *self.pending_save.borrow_mut() = Some(glib::timeout_add_local_once(SAVE_DELAY, move || {
            panel.pending_save.borrow_mut().take();
            panel.save_now();
        }));
    }

    fn save_now(&self) {
        if let Some(source) = self.pending_save.borrow_mut().take() {
            source.remove();
        }
        let subject = self.subject.borrow().clone();
        if subject.level(&self.ui.core) != self.level.get() {
            self.level.set(subject.save(&self.ui.core, self.level.get()));
        }
    }

    fn slide_to(&self, tenths: i32) {
        if let Some(scale) = self.scale.upgrade() {
            scale.set_value(song_gain::decibels(tenths));
        }
    }
}

/// While the slider moves the music plays at the new level at once; the level
/// is saved when the slider rests.
fn open(ui: &Rc<Ui>, track: Option<&Track>, album: Option<Album>, on_album: bool) {
    let song = track.map(|track| Subject::Song(Box::new(track.clone())));
    let album = album.map(Subject::Album);
    let Some(initial) = (if on_album { album.clone().or(song.clone()) } else { song.clone().or(album.clone()) }) else {
        return;
    };
    let dialog = adw::Dialog::builder().content_width(420).build();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::new());

    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(14)
        .margin_top(6)
        .margin_bottom(24)
        .margin_start(24)
        .margin_end(24)
        .build();

    let title = gtk::Label::builder().wrap(true).justify(gtk::Justification::Center).build();
    title.add_css_class("title-3");
    let artist = gtk::Label::builder().wrap(true).justify(gtk::Justification::Center).build();
    artist.add_css_class("dim-label");
    let heading = gtk::Box::new(gtk::Orientation::Vertical, 2);
    heading.append(&title);
    heading.append(&artist);

    let readout = gtk::Label::new(None);
    readout.add_css_class("title-1");
    readout.add_css_class("numeric");
    readout.add_css_class("song-volume-readout");

    let limit = song_gain::decibels(MAX_TENTHS);
    let scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, -limit, limit, song_gain::decibels(STEP_TENTHS));
    scale.set_hexpand(true);
    scale.set_has_origin(false);
    scale.set_draw_value(false);
    scale.set_round_digits(1);
    for mark in [-limit, -limit / 2.0, 0.0, limit / 2.0, limit] {
        scale.add_mark(mark, gtk::PositionType::Bottom, Some(&song_gain::label((mark * 10.0) as i32)));
    }

    let lower = step_button("flaccy-remove-symbolic", "Quieter by 0.5 dB");
    let raise = step_button("flaccy-add-symbolic", "Louder by 0.5 dB");
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    row.append(&lower);
    row.append(&scale);
    row.append(&raise);

    let explanation = gtk::Label::builder().wrap(true).justify(gtk::Justification::Center).build();
    explanation.add_css_class("dim-label");
    explanation.add_css_class("caption");

    let reset = gtk::Button::with_label("Reset to 0 dB");
    reset.add_css_class("pill");
    reset.set_halign(gtk::Align::Center);

    let panel = Rc::new(Panel {
        ui: Rc::clone(ui),
        level: Cell::new(initial.level(&ui.core)),
        subject: RefCell::new(initial.clone()),
        pending_save: RefCell::new(None),
        is_showing: Cell::new(false),
        dialog: dialog.downgrade(),
        title: title.downgrade(),
        artist: artist.downgrade(),
        readout: readout.downgrade(),
        scale: scale.downgrade(),
        explanation: explanation.downgrade(),
        reset: reset.downgrade(),
    });
    panel.show(initial.clone());

    if let (Some(song), Some(album)) = (song, album) {
        content.append(&subject_switch(&panel, song, album, &initial));
    }
    content.append(&heading);
    content.append(&readout);
    content.append(&row);
    content.append(&explanation);
    content.append(&reset);

    {
        let panel = Rc::clone(&panel);
        scale.connect_value_changed(move |scale| panel.moved(song_gain::snapped(scale.value())));
    }
    for (button, steps) in [(&lower, -1), (&raise, 1)] {
        let panel = Rc::clone(&panel);
        button.connect_clicked(move |_| panel.slide_to(song_gain::stepped(panel.level.get(), steps)));
    }
    {
        let panel = Rc::clone(&panel);
        reset.connect_clicked(move |_| panel.slide_to(0));
    }
    dialog.connect_closed(move |_| panel.save_now());

    toolbar.set_content(Some(&content));
    dialog.set_child(Some(&toolbar));
    dialog.present(Some(&ui.window));
}

/// The switch between the song and the album it is on.
fn subject_switch(panel: &Rc<Panel>, song: Subject, album: Subject, initial: &Subject) -> adw::ToggleGroup {
    let switch = adw::ToggleGroup::builder().halign(gtk::Align::Center).homogeneous(true).build();
    for (name, label) in [(SONG, "Song"), (ALBUM, "Album")] {
        switch.add(adw::Toggle::builder().name(name).label(label).build());
    }
    switch.set_active_name(Some(if matches!(initial, Subject::Album(_)) { ALBUM } else { SONG }));
    let panel = Rc::clone(panel);
    switch.connect_active_name_notify(move |switch| {
        let is_album = switch.active_name().as_deref() == Some(ALBUM);
        panel.show(if is_album { album.clone() } else { song.clone() });
    });
    switch
}

fn step_button(icon: &str, label: &str) -> gtk::Button {
    let button = gtk::Button::from_icon_name(icon);
    button.add_css_class("circular");
    button.add_css_class("flat");
    button.set_valign(gtk::Align::Center);
    button.set_tooltip_text(Some(label));
    button.update_property(&[gtk::accessible::Property::Label(label)]);
    button
}

/// What moves the song playing, in words: "Song volume −2 dB · Album volume +3 dB".
pub fn description(song: i32, album: i32) -> String {
    [("Song", song), ("Album", album)]
        .iter()
        .filter(|(_, tenths)| *tenths != 0)
        .map(|(name, tenths)| format!("{name} volume {}", song_gain::label(*tenths)))
        .collect::<Vec<_>>()
        .join(" · ")
}

/// The pill beside the volume slider: hidden while neither the song playing nor
/// its album has a volume of its own, otherwise both together, which opens the dialog.
pub fn level_pill(ui: &Rc<Ui>) -> gtk::Button {
    let pill = gtk::Button::new();
    pill.add_css_class("song-volume-pill");
    pill.set_valign(gtk::Align::Center);
    pill.set_visible(false);
    {
        let ui = Rc::clone(ui);
        pill.connect_clicked(move |_| present_playing(&ui));
    }
    let refresh = {
        let ui = Rc::clone(ui);
        let pill = pill.downgrade();
        move || {
            let Some(pill) = pill.upgrade() else { return };
            let (song, album) = ui
                .core
                .player
                .current_track()
                .map_or((0, 0), |track| (ui.core.song_gain(&track), ui.core.album_gain_of(&track)));
            pill.set_visible(song != 0 || album != 0);
            pill.set_label(&song_gain::label(song + album));
            let description = description(song, album);
            pill.set_tooltip_text(Some(&description));
            pill.update_property(&[gtk::accessible::Property::Label(&description)]);
        }
    };
    refresh();
    ui.core.hub.subscribe_widget(&pill, move |_, event| {
        if matches!(event, AppEvent::SongGainChanged | AppEvent::TrackChanged(_) | AppEvent::LibraryReloaded) {
            refresh();
        }
    });
    pill
}

/// The album page's button that opens the album's volume and names the level it has.
pub fn album_button(ui: &Rc<Ui>, album: &Album) -> gtk::Button {
    let face = adw::ButtonContent::builder().icon_name("flaccy-volume-high-symbolic").build();
    let button = gtk::Button::builder().child(&face).build();
    button.add_css_class("pill");
    let refresh = {
        let (ui, album, face) = (Rc::clone(ui), album.clone(), face.downgrade());
        move |button: &gtk::Button| {
            let Some(face) = face.upgrade() else { return };
            let level = ui.core.album_gain(&album);
            let label = if level == 0 { "Volume".to_owned() } else { song_gain::label(level) };
            face.set_label(&label);
            button.set_tooltip_text(Some("Album Volume"));
            button.update_property(&[gtk::accessible::Property::Label(&format!("Album volume {}", song_gain::label(level)))]);
        }
    };
    refresh(&button);
    ui.core.hub.subscribe_widget(&button, move |button, event| {
        if matches!(event, AppEvent::SongGainChanged) {
            refresh(button);
        }
    });
    let (ui, album) = (Rc::clone(ui), album.clone());
    button.connect_clicked(move |_| present_album(&ui, &album));
    button
}

#[cfg(test)]
mod tests {
    use super::description;

    #[test]
    fn the_pill_names_only_what_moves_the_song() {
        assert_eq!(description(-20, 30), "Song volume \u{2212}2 dB · Album volume +3 dB");
        assert_eq!(description(0, 5), "Album volume +0.5 dB");
        assert_eq!(description(0, 0), "");
    }
}
