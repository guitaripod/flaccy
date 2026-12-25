//! What can be done with an album, side by side: put it on the Wantlist or play
//! it, get it, and hear half a minute of each of its songs.

use super::deeds::{Deeds, Heard};
use super::ink::px;
use super::tile::Job;
use crate::discover::Previews;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::person::Place;
use gtk::prelude::*;
use gtk::{cairo, glib};
use std::cell::RefCell;
use std::f64::consts::PI;
use std::rc::Rc;
use std::time::Duration;

/// How tall the buttons are, in points.
pub const HEIGHT: f64 = 36.0;
/// How often the ring around a preview is drawn while one plays.
const RING_EVERY: Duration = Duration::from_millis(100);

pub struct Actions {
    root: gtk::Box,
    main: gtk::Button,
    get: gtk::Button,
    ring: Rc<Ring>,
    album: RefCell<Option<Rc<Album>>>,
    hear: RefCell<Option<Rc<dyn Fn()>>>,
}

impl Actions {
    /// The buttons over a dark ground, or as `on_page` on the page's own.
    pub fn new(deeds: &Rc<Deeds>, on_page: bool) -> Rc<Self> {
        let root = gtk::Box::builder().spacing(px(8.0)).css_classes(["discover-actions"]).build();
        if !on_page {
            root.add_css_class("discover-dark");
        }
        let main = capsule(&["discover-capsule", "main"]);
        let get = capsule(&["discover-capsule"]);
        say(&get, copy::GET_IT, "flaccy-download-symbolic");
        let ring = Ring::new(&deeds.discover.previews);
        for button in [&main, &get, &ring.button] {
            root.append(button);
        }
        let actions = Rc::new(Self { root, main, get, ring, album: RefCell::default(), hear: RefCell::default() });
        actions.connect(&actions.main, deeds, |deeds, album| deeds.press(album));
        actions.connect(&actions.get, deeds, |deeds, album| deeds.get(album));
        let (own, deeds) = (Rc::downgrade(&actions), Rc::clone(deeds));
        actions.ring.button.connect_clicked(move |_| {
            let Some(actions) = own.upgrade() else { return };
            let (album, hear) = (actions.album.borrow().clone(), actions.hear.borrow().clone());
            match (hear, album) {
                (Some(hear), _) => hear(),
                (None, Some(album)) => deeds.hear(&album),
                (None, None) => {}
            }
        });
        actions
    }

    /// Hears the album another way than song by song as Apple has them.
    pub fn on_hear(&self, hear: impl Fn() + 'static) {
        *self.hear.borrow_mut() = Some(Rc::new(hear));
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    fn connect(self: &Rc<Self>, button: &gtk::Button, deeds: &Rc<Deeds>, act: fn(&Rc<Deeds>, &Rc<Album>)) {
        let (actions, deeds) = (Rc::downgrade(self), Rc::clone(deeds));
        button.connect_clicked(move |_| {
            let album = actions.upgrade().and_then(|actions| actions.album.borrow().clone());
            if let Some(album) = album {
                act(&deeds, &album);
            }
        });
    }

    /// Offers what can be done with an album: to play one the library has, and
    /// to want, get or hear one it has not. `can_get` keeps Get It beside one
    /// it has, for a copy that lacks songs or is a lossy one.
    pub fn show(&self, album: &Rc<Album>, place: Place, heard: Heard, can_get: bool) {
        *self.album.borrow_mut() = Some(Rc::clone(album));
        let job = Job::from(place);
        let name = match job {
            Job::Play => copy::PLAY,
            Job::Held => copy::OWNED,
            _ => copy::WANTLIST,
        };
        say(&self.main, name, job.icon());
        self.main.set_tooltip_text(Some(job.words()));
        self.main.update_property(&[gtk::accessible::Property::Label(job.words())]);
        self.get.set_visible(place != Place::Owned || can_get);
        self.ring.button.set_visible(place != Place::Owned && album.apple > 0);
        self.main.set_height_request(px(HEIGHT));
        self.ring.button.set_size_request(px(HEIGHT), px(HEIGHT));
        self.ring.show(heard);
    }
}

fn capsule(classes: &[&str]) -> gtk::Button {
    let content = gtk::Box::builder().spacing(px(7.0)).build();
    content.append(&gtk::Image::new());
    content.append(&gtk::Label::new(None));
    gtk::Button::builder().child(&content).css_classes(classes).build()
}

fn say(button: &gtk::Button, words: &str, icon: &str) {
    let content = button.child();
    if let Some(image) = content.as_ref().and_then(|content| content.first_child()).and_downcast::<gtk::Image>() {
        image.set_icon_name(Some(icon));
    }
    if let Some(label) = content.and_then(|content| content.last_child()).and_downcast::<gtk::Label>() {
        label.set_label(words);
    }
}

/// Plays half a minute and shows how much of it has been heard, by a line that
/// closes around its symbol.
struct Ring {
    button: gtk::Button,
    icon: gtk::Image,
    line: gtk::DrawingArea,
    previews: Rc<Previews>,
    following: RefCell<Option<glib::SourceId>>,
}

impl Drop for Ring {
    fn drop(&mut self) {
        if let Some(following) = self.following.take() {
            following.remove();
        }
    }
}

impl Ring {
    fn new(previews: &Rc<Previews>) -> Rc<Self> {
        let (icon, line) = (gtk::Image::new(), gtk::DrawingArea::builder().can_target(false).visible(false).build());
        let stack = gtk::Overlay::builder().child(&icon).build();
        stack.add_overlay(&line);
        let button = gtk::Button::builder().child(&stack).css_classes(["discover-ring"]).build();
        let heard = Rc::clone(previews);
        line.set_draw_func(move |line, context, width, height| paint(line, context, f64::from(width.min(height)), heard.progress()));
        let ring = Rc::new(Self { button, icon, line, previews: Rc::clone(previews), following: RefCell::default() });
        ring.show(Heard::No);
        ring
    }

    fn show(self: &Rc<Self>, heard: Heard) {
        let (is_heard, is_playing) = (heard != Heard::No, heard == Heard::Playing);
        let job = if is_playing { Job::Pause } else { Job::Hear };
        self.icon.set_icon_name(Some(if is_playing { job.icon() } else { "flaccy-play-symbolic" }));
        self.button.set_tooltip_text(Some(job.words()));
        self.line.set_visible(is_heard);
        let was = self.following.borrow().is_some();
        if is_playing && !was {
            let ring = Rc::downgrade(self);
            *self.following.borrow_mut() = Some(glib::timeout_add_local(RING_EVERY, move || {
                let Some(ring) = ring.upgrade() else { return glib::ControlFlow::Break };
                if ring.line.is_mapped() && ring.previews.current().is_some() {
                    ring.line.queue_draw();
                }
                glib::ControlFlow::Continue
            }));
        } else if !is_playing {
            if let Some(following) = self.following.take() {
                following.remove();
            }
        }
    }
}

fn paint(line: &gtk::DrawingArea, context: &cairo::Context, side: f64, heard: f64) {
    let (ink, middle) = (line.color(), side / 2.0);
    let radius = middle - f64::from(px(2.5));
    context.set_line_width(f64::from(px(2.5)));
    context.set_line_cap(cairo::LineCap::Round);
    for (share, alpha) in [(1.0, 0.25), (heard.clamp(0.0, 1.0), 1.0)] {
        context.set_source_rgba(f64::from(ink.red()), f64::from(ink.green()), f64::from(ink.blue()), alpha);
        context.new_path();
        if share > 0.0 {
            context.arc(middle, middle, radius, -PI / 2.0, 2.0 * PI * share - PI / 2.0);
            let _ = context.stroke();
        }
    }
}
