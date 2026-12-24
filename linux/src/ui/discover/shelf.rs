//! A shelf of Discover's: its name over what it means, and its albums in a row
//! that scrolls sideways by a finger, by the keys and by the arrows that come
//! with the pointer.

use super::deeds::Deeds;
use super::ink::{is_reversed, px};
use super::strip::{Lay, Leave, Make, Strip, OVER};
use super::titled::Titled;
use crate::ui::{controls, Ui};
use adw::prelude::*;
use flaccy_shared::discover::wall::Wall;
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// The least there is between two covers, in points.
pub const GAP: f64 = 18.0;
const ARROW: f64 = 36.0;
/// How near to the window a shelf has to be for its albums to be made, in
/// windows.
const NEAR: f64 = 1.5;
const TURN_MS: u32 = 380;

/// What a shelf shows.
pub struct Content {
    pub title: String,
    /// The line under its name, empty for a shelf that needs none.
    pub subtitle: String,
    /// Where the way to all of it leads.
    pub wall: Option<Wall>,
    pub count: usize,
    pub holds_doors: bool,
    pub make: Make,
}

pub struct Shelf {
    deeds: Rc<Deeds>,
    root: gtk::Box,
    name: Titled,
    scroll: gtk::ScrolledWindow,
    strip: Strip,
    back: gtk::Button,
    on: gtk::Button,
    lay: Cell<Lay>,
    is_near: Cell<bool>,
    /// Whether the row waits for the end of the layout to look where it stands.
    is_waiting: Cell<bool>,
    turning: RefCell<Option<adw::TimedAnimation>>,
}

impl Shelf {
    /// An empty shelf on `page`, which the wheel goes on scrolling over it.
    pub fn new(deeds: &Rc<Deeds>, page: &gtk::ScrolledWindow) -> Rc<Self> {
        let (name, strip) = (Titled::new(deeds), Strip::default());
        let scroll = gtk::ScrolledWindow::builder()
            .hscrollbar_policy(gtk::PolicyType::External)
            .vscrollbar_policy(gtk::PolicyType::Never)
            .propagate_natural_height(true)
            .child(&strip)
            .build();
        controls::let_the_wheel_through(&scroll, page);
        let (back, on) = (arrow(true, "Previous", gtk::Align::Start), arrow(false, "Next", gtk::Align::End));
        let row = gtk::Overlay::builder().child(&scroll).build();
        row.add_overlay(&back);
        row.add_overlay(&on);
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(8.0) - px(OVER)).css_classes(["discover-shelf"]).build();
        root.append(name.widget());
        root.append(&row);
        let shelf = Rc::new(Self {
            deeds: Rc::clone(deeds),
            root,
            name,
            scroll,
            strip,
            back,
            on,
            lay: Cell::default(),
            is_near: Cell::new(false),
            is_waiting: Cell::new(false),
            turning: RefCell::default(),
        });
        shelf.listen();
        shelf
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    pub fn on_leave(&self, leave: Leave) {
        self.strip.on_leave(leave);
    }

    /// Takes the keys to the album nearest to `x` in the window.
    pub fn enter(&self, x: f64) -> bool {
        self.strip.enter(x)
    }

    pub fn show(&self, content: Content) {
        if self.name.title() != content.title {
            self.scroll.hadjustment().set_value(if is_reversed(&self.root) { f64::MAX } else { 0.0 });
        }
        self.name.show(&content.title, &content.subtitle, content.wall);
        self.strip.update_property(&[gtk::accessible::Property::Label(&content.title)]);
        self.strip.show(content.count, content.holds_doors, &self.deeds, content.make);
        self.fill();
    }

    /// Stands the shelf as `lay` says.
    pub fn lay(&self, lay: Lay) {
        if self.lay.replace(lay) == lay {
            return;
        }
        self.name.widget().set_margin_start(lay.leading);
        self.name.widget().set_margin_end(lay.trailing);
        self.strip.lay(lay);
        for (arrow, side) in [(&self.back, lay.leading), (&self.on, lay.trailing)] {
            arrow.set_size_request(px(ARROW), px(ARROW));
            arrow.set_margin_top(px(OVER) + (lay.side - px(ARROW)) / 2);
            let edge = (side - px(ARROW) / 2).max(px(4.0));
            arrow.set_margin_start(edge);
            arrow.set_margin_end(edge);
        }
        self.fill();
    }

    /// Makes the shelf's first tiles once `page` is about to scroll it into
    /// sight. Where it stands is read on the sheet that scrolls there and held
    /// against how far that has been scrolled: a page that has just jumped to
    /// its end still has everything where it was.
    pub fn come_near_in(&self, page: &gtk::ScrolledWindow) {
        let sheet = page.child().map(|child| child.downcast_ref::<gtk::Viewport>().and_then(gtk::Viewport::child).unwrap_or(child));
        let Some(bounds) = sheet.and_then(|sheet| self.root.compute_bounds(&sheet)) else { return };
        let (near, top) = (f64::from(page.height().max(400)) * NEAR, f64::from(bounds.y()) - page.vadjustment().value());
        if top < near && top + f64::from(bounds.height()) > -near {
            self.come_near();
        }
    }

    /// Makes the shelf's first tiles, now that it is about to be scrolled into
    /// sight.
    pub fn come_near(&self) {
        if !self.is_near.replace(true) {
            self.fill();
        }
    }

    pub fn follow_preview(&self) {
        self.strip.follow_preview();
    }

    fn listen(self: &Rc<Self>) {
        for (arrow, by) in [(&self.back, -1.0), (&self.on, 1.0)] {
            let shelf = Rc::downgrade(self);
            arrow.connect_clicked(move |_| {
                if let Some(shelf) = shelf.upgrade() {
                    shelf.turn(by);
                }
            });
        }
        let adjustment = self.scroll.hadjustment();
        let shelf = Rc::downgrade(self);
        adjustment.connect_value_changed({
            let shelf = shelf.clone();
            move |_| {
                if let Some(shelf) = shelf.upgrade() {
                    shelf.moved();
                }
            }
        });
        adjustment.connect_changed(move |_| {
            if let Some(shelf) = shelf.upgrade() {
                shelf.moved_soon();
            }
        });
    }

    /// Looks where the row stands once the layout is done. The scroller says
    /// that it has other room while it is being laid out, right after the row
    /// got its own, and a tile that is added then leaves the row marked as one
    /// that has already asked for a new size: what it asks for next goes unheard.
    fn moved_soon(self: &Rc<Self>) {
        if self.is_waiting.replace(true) {
            return;
        }
        let shelf = Rc::downgrade(self);
        glib::idle_add_local_once(move || {
            if let Some(shelf) = shelf.upgrade() {
                shelf.is_waiting.set(false);
                shelf.moved();
            }
        });
    }

    fn moved(&self) {
        let farthest = self.farthest();
        self.back.set_visible(self.distance() > 1.0);
        self.on.set_visible(self.distance() < farthest - 1.0);
        self.fill();
    }

    fn farthest(&self) -> f64 {
        let adjustment = self.scroll.hadjustment();
        (adjustment.upper() - adjustment.page_size()).max(0.0)
    }

    /// How far the row has been scrolled from where it starts.
    fn distance(&self) -> f64 {
        let value = self.scroll.hadjustment().value();
        if is_reversed(&self.root) { self.farthest() - value } else { value }
    }

    /// Makes the tiles in sight and a quarter of a page more.
    fn fill(&self) {
        if self.is_near.get() {
            let room = self.scroll.hadjustment().page_size().max(f64::from(self.scroll.width())).max(1.0);
            self.strip.reach(self.distance() + room * 1.25);
        }
    }

    /// Moves on by as many albums as are in sight, to where one begins.
    fn turn(&self, by: f64) {
        let (adjustment, farthest) = (self.scroll.hadjustment(), self.farthest());
        let target = self.lay.get().turned(self.distance(), adjustment.page_size(), by).clamp(0.0, farthest);
        self.strip.reach(target + adjustment.page_size());
        let to = if is_reversed(&self.root) { farthest - target } else { target };
        let moving = adw::CallbackAnimationTarget::new({
            let adjustment = adjustment.clone();
            move |value| adjustment.set_value(value)
        });
        let turning = adw::TimedAnimation::new(&self.scroll, adjustment.value(), to, TURN_MS, moving);
        turning.set_easing(adw::Easing::EaseInOutCubic);
        turning.play();
        *self.turning.borrow_mut() = Some(turning);
    }
}

/// Does `act` once what has just changed in `page` has been laid out. A frame's
/// tick comes before its layout, so it is the next one's that sees it.
pub fn once_laid_out(page: &gtk::ScrolledWindow, act: impl Fn() + 'static) {
    let is_next = Cell::new(false);
    page.add_tick_callback(move |_, _| {
        if !is_next.replace(true) {
            return glib::ControlFlow::Continue;
        }
        act();
        glib::ControlFlow::Break
    });
}

/// A line of a heading, which takes the width it is given and ends in "…". The
/// pointer that waits on one that is cut is told all of it.
pub fn heading(class: &str) -> gtk::Label {
    let line = gtk::Label::builder().xalign(0.0).ellipsize(gtk::pango::EllipsizeMode::End).css_classes([class]).has_tooltip(true).build();
    line.connect_query_tooltip(|line, _, _, _, tooltip| {
        tooltip.set_text(Some(&line.text()));
        line.layout().is_ellipsized()
    });
    line
}

/// The way back to where a page or a row was read from, which is on the left
/// only where it is read from there.
pub fn chevron(is_back: bool) -> &'static str {
    if is_back == (gtk::Widget::default_direction() == gtk::TextDirection::Rtl) { "flaccy-chevron-right-symbolic" } else { "flaccy-chevron-left-symbolic" }
}

/// The way back from a page that was opened from another.
pub fn back(ui: &Rc<Ui>) -> gtk::Button {
    let back = gtk::Button::builder().icon_name(chevron(true)).tooltip_text("Back").valign(gtk::Align::Center).css_classes(["circular", "discover-back"]).build();
    let ui = Rc::downgrade(ui);
    back.connect_clicked(move |_| {
        if let Some(ui) = ui.upgrade() {
            ui.nav.pop();
        }
    });
    back
}

fn arrow(is_back: bool, words: &str, side: gtk::Align) -> gtk::Button {
    gtk::Button::builder().icon_name(chevron(is_back)).tooltip_text(words).halign(side).valign(gtk::Align::Start).focusable(false).visible(false).css_classes(["circular", "osd", "discover-arrow"]).build()
}
