//! The album's songs, each with its length, half a minute of it to hear, and a
//! tick on those the library has.

use super::deeds::{clip, key, Deeds};
use super::ink::px;
use super::parts::{headed, parted, Room};
use super::states::paragraph;
use flaccy_library::discover::tracks::Line;
use flaccy_library::listen_history::title_key;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::copy;
use gtk::prelude::*;
use std::cell::RefCell;
use std::collections::HashSet;
use std::rc::Rc;

pub struct Songs {
    deeds: Rc<Deeds>,
    album: Rc<Album>,
    root: gtk::Box,
    body: gtk::Box,
    note: gtk::Label,
    lines: RefCell<Rc<Vec<Line>>>,
    room: RefCell<Room>,
    /// The songs that can be heard: where each stands among the lines, its row
    /// and the mark at its end.
    heard: RefCell<Vec<(String, gtk::Button, gtk::Image)>>,
}

/// What a line of the list is: the name of a disc, or a song by its place.
enum Row {
    Disc(u32),
    Song(usize),
}

impl Songs {
    pub fn new(deeds: &Rc<Deeds>, album: &Rc<Album>) -> Rc<Self> {
        let (root, heading, body) = headed();
        heading.set_label("Songs");
        body.set_spacing(0);
        let note = paragraph("discover-note");
        note.set_label(copy::PREVIEWS_NOTE);
        root.append(&note);
        root.set_visible(false);
        Rc::new(Self { deeds: Rc::clone(deeds), album: Rc::clone(album), root, body, note, lines: RefCell::default(), room: RefCell::default(), heard: RefCell::default() })
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    pub fn show(self: &Rc<Self>, lines: &Rc<Vec<Line>>, room: Room) {
        self.root.set_visible(!lines.is_empty());
        self.note.set_visible(lines.iter().any(|line| !line.sample.is_empty()));
        if *self.lines.borrow() != *lines || *self.room.borrow() != room {
            *self.lines.borrow_mut() = Rc::clone(lines);
            *self.room.borrow_mut() = room;
            self.fill();
        }
        self.follow_preview();
    }

    /// Lights the song whose half minute is on.
    pub fn follow_preview(&self) {
        let previews = &self.deeds.discover.previews;
        let (current, is_playing) = (previews.current(), previews.is_playing());
        for (key, row, mark) in &*self.heard.borrow() {
            let is_on = current.as_deref() == Some(key);
            if is_on { row.add_css_class("playing") } else { row.remove_css_class("playing") }
            mark.set_icon_name(Some(if is_on && is_playing { "flaccy-pause-symbolic" } else { "flaccy-play-symbolic" }));
            row.set_tooltip_text(Some(copy::hear(is_on && is_playing)));
        }
    }

    fn fill(self: &Rc<Self>) {
        while let Some(old) = self.body.first_child() {
            self.body.remove(&old);
        }
        self.heard.borrow_mut().clear();
        let lines = Rc::clone(&self.lines.borrow());
        let lanes = self.room.borrow().lanes.max(1);
        let rows = rows(&lines);
        let both = gtk::Box::builder().homogeneous(true).spacing(px(36.0)).build();
        let (first, second) = parted(&rows, lanes, |row| matches!(row, Row::Disc(_)));
        for lane in [first, second].into_iter().take(lanes) {
            let list = gtk::Box::builder().orientation(gtk::Orientation::Vertical).valign(gtk::Align::Start).build();
            for row in lane {
                match row {
                    Row::Disc(disc) => list.append(&gtk::Label::builder().label(format!("Disc {disc}")).xalign(0.0).css_classes(["discover-group", "discover-disc"]).build()),
                    Row::Song(at) => list.append(&self.row(*at, &lines[*at])),
                }
            }
            both.append(&list);
        }
        self.body.append(&both);
    }

    /// A song: its number, its name over who else is on it, its length and the
    /// mark of what a press of it does.
    fn row(self: &Rc<Self>, at: usize, line: &Line) -> gtk::Widget {
        let song = &line.song;
        let number = gtk::Label::builder().label((if song.number > 0 { song.number as usize } else { at + 1 }).to_string()).width_request(px(26.0)).css_classes(["discover-number"]).build();
        let names = gtk::Box::builder().orientation(gtk::Orientation::Vertical).hexpand(true).valign(gtk::Align::Center).build();
        let name = |words: &str, class: &str| gtk::Label::builder().label(words).xalign(0.0).ellipsize(gtk::pango::EllipsizeMode::End).css_classes([class]);
        names.append(&name(&song.title, "discover-song-title").build());
        if !line.under.is_empty() {
            names.append(&name(&line.under, "discover-under").wrap(true).lines(3).tooltip_text(&line.under).build());
        }
        let row = gtk::Box::builder().spacing(px(12.0)).build();
        row.append(&number);
        row.append(&names);
        if song.seconds > 0 {
            row.append(&gtk::Label::builder().label(copy::clock(song.seconds)).css_classes(["discover-number"]).build());
        }
        let can_be_pressed = line.is_owned || !line.sample.is_empty();
        if !can_be_pressed {
            row.append(&gtk::Box::builder().width_request(px(16.0)).build());
            row.add_css_class("discover-song");
            return row.upcast();
        }
        let mark = mark(if line.is_owned { "flaccy-check-symbolic" } else { "flaccy-play-symbolic" });
        let marks = gtk::Overlay::builder().child(&mark).build();
        if line.is_owned {
            mark.add_css_class("owned");
            let play = self::mark("flaccy-play-symbolic");
            play.add_css_class("over");
            marks.add_overlay(&play);
        }
        row.append(&marks);
        let button = gtk::Button::builder().child(&row).css_classes(["flat", "discover-song"]).build();
        let length = if song.seconds > 0 { copy::clock(song.seconds) } else { String::new() };
        let spoken = [song.title.clone(), song.credit.clone(), length, if line.is_owned { copy::IN_YOUR_LIBRARY.into() } else { String::new() }];
        button.update_property(&[gtk::accessible::Property::Label(&spoken.into_iter().filter(|part| !part.is_empty()).collect::<Vec<_>>().join(", "))]);
        let songs = Rc::downgrade(self);
        button.connect_clicked(move |_| {
            if let Some(songs) = songs.upgrade() {
                songs.press(at);
            }
        });
        if !line.is_owned {
            self.heard.borrow_mut().push((key(&self.album, at), button.clone(), mark));
        }
        button.upcast()
    }

    /// Plays a song from the library when it has it, and half a minute of it
    /// when it does not.
    fn press(&self, at: usize) {
        let lines = Rc::clone(&self.lines.borrow());
        let Some(line) = lines.get(at) else { return };
        if !line.is_owned {
            return self.deeds.discover.previews.toggle(clip(&self.album, at, &line.song.title, line.sample.clone()));
        }
        let Some(own) = self.deeds.discover.store.shelved(&self.album) else { return };
        let key = title_key(&line.song.title);
        let start = own.tracks.iter().position(|track| title_key(&track.title) == key).unwrap_or(0);
        self.deeds.discover.previews.stop();
        self.deeds.ui.core.play_tracks(own.tracks, start);
    }
}

fn mark(icon: &str) -> gtk::Image {
    gtk::Image::builder().icon_name(icon).pixel_size(px(14.0)).css_classes(["discover-mark"]).build()
}

/// The songs in their order, under the name of their disc where there are
/// several.
fn rows(lines: &[Line]) -> Vec<Row> {
    let has_discs = lines.iter().map(|line| line.song.disc).collect::<HashSet<_>>().len() > 1;
    let mut disc = None;
    let mut rows = Vec::new();
    for (at, line) in lines.iter().enumerate() {
        if has_discs && disc != Some(line.song.disc) {
            disc = Some(line.song.disc);
            rows.push(Row::Disc(line.song.disc));
        }
        rows.push(Row::Song(at));
    }
    rows
}
