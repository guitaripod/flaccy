//! A tile of Discover's: an album on a shelf, on a wall or in a list, or a door
//! to many of them. It is one widget that draws itself, answers the pointer and
//! the keys, and grows the buttons in its corners when the pointer first comes.

use super::deeds::{Deeds, Heard, Leads};
use super::ink::{Frame, Ink};
use crate::discover::Covers;
use crate::ui::ui_scale;
use adw::prelude::*;
use adw::subclass::prelude::*;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::person::Place;
use gtk::{glib, graphene};
use std::rc::Rc;

const LIFT_MS: u32 = 160;

/// What the round button in a tile's corner does.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Job {
    Want,
    Wanted,
    Held,
    Play,
    Hear,
    Pause,
}

impl From<Place> for Job {
    fn from(place: Place) -> Self {
        match place {
            Place::Owned => Job::Play,
            Place::Held => Job::Held,
            Place::Wanted => Job::Wanted,
            Place::Part(_) | Place::None => Job::Want,
        }
    }
}

impl Job {
    /// Whether it says how an album stands, which stays in sight without the
    /// pointer.
    pub fn is_a_mark(self) -> bool {
        matches!(self, Job::Wanted | Job::Held)
    }

    pub fn icon(self) -> &'static str {
        match self {
            Job::Want => "flaccy-add-symbolic",
            Job::Wanted => "flaccy-check-symbolic",
            Job::Held => "flaccy-disc-symbolic",
            Job::Play => "flaccy-play-symbolic",
            Job::Hear => "flaccy-headphones-symbolic",
            Job::Pause => "flaccy-pause-symbolic",
        }
    }

    pub fn words(self) -> &'static str {
        match self {
            Job::Want => copy::want(false),
            Job::Wanted => copy::want(true),
            Job::Held => copy::own(true),
            Job::Play => copy::PLAY,
            Job::Hear => copy::hear(false),
            Job::Pause => copy::hear(true),
        }
    }
}

/// A button in a tile's corner as it stands now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Corner {
    pub job: Job,
    pub frame: Frame,
    /// Whether it stands on the page itself and not on a cover, where it has to
    /// be seen over any picture.
    pub is_on_page: bool,
}

/// How a tile stands while it is drawn.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct State {
    pub width: i32,
    pub height: i32,
    /// How far the pointer has lifted it, from 0 to 1.
    pub hover: f64,
    pub is_hovered: bool,
    /// Whether half a minute of its album is on.
    pub heard: Heard,
}

/// What a tile shows.
pub trait Face {
    /// How tall it is when it is `width` pixels wide.
    fn height(&self, tile: &gtk::Widget, width: i32) -> i32;
    fn paint(&self, ink: &Ink, state: &State);
    /// The button for the album and the one for half a minute of it, each when
    /// it is to be seen.
    fn corners(&self, _tile: &gtk::Widget, _state: &State) -> [Option<Corner>; 2] {
        [None, None]
    }
    /// How far it rises under the pointer, in points.
    fn lift(&self) -> f64 {
        0.0
    }
    /// Gets its pictures, now that it is about to be seen.
    fn wake(&self, covers: &Covers, tile: &Tile, width: i32);
    /// Gives up on the pictures that are not there yet.
    fn rest(&self);
    /// All of it in one sentence, for a screen reader.
    fn spoken(&self) -> String;
    /// What it has no room to say, for the pointer that waits on it.
    fn cut(&self, _tile: &gtk::Widget, _width: i32) -> Option<String> {
        None
    }
}

mod imp {
    use super::*;
    use std::cell::{Cell, RefCell};

    #[derive(Default)]
    pub struct Tile {
        pub face: RefCell<Option<Rc<dyn Face>>>,
        pub leads: RefCell<Option<(Rc<Deeds>, Leads)>>,
        /// How wide it is in pixels, 0 when it follows the width it is given.
        pub side: Cell<i32>,
        pub hover: Cell<f64>,
        pub is_hovered: Cell<bool>,
        pub is_pressed: Cell<bool>,
        pub heard: Cell<Heard>,
        pub buttons: RefCell<[Option<gtk::Button>; 2]>,
        pub rising: RefCell<Option<adw::TimedAnimation>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Tile {
        const NAME: &'static str = "FlaccyDiscoverTile";
        type Type = super::Tile;
        type ParentType = gtk::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_css_name("discover-tile");
            class.set_accessible_role(gtk::AccessibleRole::Button);
        }
    }

    impl ObjectImpl for Tile {
        fn constructed(&self) {
            self.parent_constructed();
            self.obj().listen();
        }

        fn dispose(&self) {
            for button in self.buttons.take().into_iter().flatten() {
                button.unparent();
            }
        }
    }

    impl WidgetImpl for Tile {
        fn request_mode(&self) -> gtk::SizeRequestMode {
            if self.side.get() > 0 { gtk::SizeRequestMode::ConstantSize } else { gtk::SizeRequestMode::HeightForWidth }
        }

        fn measure(&self, orientation: gtk::Orientation, for_size: i32) -> (i32, i32, i32, i32) {
            let side = self.side.get();
            if orientation == gtk::Orientation::Horizontal {
                return if side > 0 { (side, side, -1, -1) } else { (0, 0, -1, -1) };
            }
            let width = if side > 0 { side } else { for_size.max(0) };
            let height = self.face.borrow().as_ref().map_or(0, |face| face.height(self.obj().upcast_ref(), width));
            (height, height, -1, -1)
        }

        fn size_allocate(&self, width: i32, _height: i32, _baseline: i32) {
            let tile = self.obj();
            let is_reversed = super::super::ink::is_reversed(&*tile);
            for (button, corner) in self.buttons.borrow().iter().zip(tile.corners()) {
                let (Some(button), Some(corner)) = (button, corner) else { continue };
                let frame = corner.frame.mirrored(width, is_reversed);
                let least = |orientation| button.measure(orientation, -1).0;
                let (wide, tall) = (frame.width.max(least(gtk::Orientation::Horizontal)), frame.height.max(least(gtk::Orientation::Vertical)));
                button.size_allocate(&gtk::Allocation::new(frame.x, frame.y, wide, tall), -1);
            }
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let tile = self.obj();
            let Some(face) = self.face.borrow().clone() else { return };
            let state = tile.state();
            let rise = face.lift() * state.hover * ui_scale::current();
            snapshot.push_opacity(if self.is_pressed.get() { 0.86 } else { 1.0 });
            snapshot.save();
            snapshot.translate(&graphene::Point::new(0.0, -rise as f32));
            face.paint(&Ink::new(snapshot, tile.upcast_ref()), &state);
            for button in self.buttons.borrow().iter().flatten() {
                tile.snapshot_child(button, snapshot);
            }
            snapshot.restore();
            snapshot.pop();
        }

        fn query_tooltip(&self, _x: i32, _y: i32, _is_keyboard: bool, tooltip: &gtk::Tooltip) -> bool {
            let tile = self.obj();
            let cut = self.face.borrow().as_ref().and_then(|face| face.cut(tile.upcast_ref(), tile.width()));
            tooltip.set_text(cut.as_deref());
            cut.is_some()
        }
    }
}

glib::wrapper! {
    pub struct Tile(ObjectSubclass<imp::Tile>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Default for Tile {
    fn default() -> Self {
        Self::new()
    }
}

impl Tile {
    pub fn new() -> Self {
        glib::Object::new()
    }

    /// Shows `face`, whose press goes where `leads` does.
    pub fn show(&self, face: Rc<dyn Face>, deeds: &Rc<Deeds>, leads: Leads) {
        self.update_property(&[gtk::accessible::Property::Label(&face.spoken())]);
        let imp = self.imp();
        imp.heard.set(if let Leads::Album(album) = &leads { deeds.heard(album) } else { Heard::No });
        *imp.leads.borrow_mut() = Some((Rc::clone(deeds), leads));
        *imp.face.borrow_mut() = Some(face);
        self.dress();
        self.queue_resize();
    }

    /// Pins the tile to `side` pixels; 0 lets it follow the width it is given.
    pub fn set_side(&self, side: i32) {
        if self.imp().side.replace(side) != side {
            self.queue_resize();
        }
    }

    /// Gets the tile's pictures, `width` pixels being how wide it is about to
    /// stand.
    pub fn wake(&self, covers: &Covers, width: i32) {
        if let Some(face) = self.imp().face.borrow().as_ref() {
            face.wake(covers, self, width);
        }
    }

    pub fn rest(&self) {
        if let Some(face) = self.imp().face.borrow().as_ref() {
            face.rest();
        }
    }

    /// Looks again whether half a minute of its album is on.
    pub fn follow_preview(&self) {
        let imp = self.imp();
        let heard = if let Some((deeds, Leads::Album(album))) = &*imp.leads.borrow() { deeds.heard(album) } else { Heard::No };
        if imp.heard.replace(heard) != heard {
            self.dress();
            self.queue_draw();
        }
    }

    fn state(&self) -> State {
        let imp = self.imp();
        State {
            width: self.width(),
            height: self.height(),
            hover: imp.hover.get(),
            is_hovered: imp.is_hovered.get() || self.is_focus() && self.state_flags().contains(gtk::StateFlags::FOCUS_VISIBLE),
            heard: imp.heard.get(),
        }
    }

    fn corners(&self) -> [Option<Corner>; 2] {
        self.imp().face.borrow().as_ref().map_or([None, None], |face| face.corners(self.upcast_ref(), &self.state()))
    }

    /// Shows the buttons its state calls for. Each is made when it is first
    /// needed and stays, out of sight, after that.
    fn dress(&self) {
        let corners = self.corners();
        let mut buttons = self.imp().buttons.borrow_mut();
        for (at, corner) in corners.into_iter().enumerate() {
            let Some(corner) = corner else {
                if let Some(button) = &buttons[at] {
                    button.set_child_visible(false);
                }
                continue;
            };
            let button = buttons[at].get_or_insert_with(|| self.button(at));
            button.set_icon_name(corner.job.icon());
            button.set_tooltip_text(Some(corner.job.words()));
            for (class, is_worn) in [("on-page", corner.is_on_page), ("wanted", corner.job.is_a_mark())] {
                if is_worn { button.add_css_class(class) } else { button.remove_css_class(class) }
            }
            button.set_child_visible(true);
        }
        drop(buttons);
        self.queue_allocate();
    }

    /// The button in one of the corners: the first is for the album, the second
    /// for half a minute of it. The keys reach the same deeds by the menu, so
    /// they are not stopped at every button on their way along a shelf.
    fn button(&self, at: usize) -> gtk::Button {
        let button = gtk::Button::builder().focusable(false).css_classes(["discover-corner"]).build();
        button.set_parent(self);
        let tile = self.downgrade();
        button.connect_clicked(move |_| {
            let Some((deeds, Leads::Album(album))) = tile.upgrade().and_then(|tile| tile.imp().leads.borrow().clone()) else { return };
            if at == 0 { deeds.press(&album) } else { deeds.hear(&album) }
        });
        button
    }

    fn listen(&self) {
        self.set_focusable(true);
        self.set_has_tooltip(true);
        self.set_cursor_from_name(Some("pointer"));
        super::touch::listen(self, super::touch::Touch {
            press: Box::new(|tile: &Tile| tile.open()),
            menu: Box::new(|tile: &Tile, at| tile.show_menu(at)),
            pressed: Box::new(|tile: &Tile, is_pressed| {
                tile.imp().is_pressed.set(is_pressed);
                tile.queue_draw();
            }),
            hovered: Box::new(|tile: &Tile, is_hovered| tile.hover(is_hovered)),
        });
        self.connect_state_flags_changed(|tile, before| {
            if before.contains(gtk::StateFlags::FOCUS_VISIBLE) != tile.state_flags().contains(gtk::StateFlags::FOCUS_VISIBLE) {
                tile.dress();
            }
        });
    }

    fn hover(&self, is_hovered: bool) {
        let imp = self.imp();
        if imp.is_hovered.replace(is_hovered) == is_hovered {
            return;
        }
        self.dress();
        let tile = self.downgrade();
        let target = adw::CallbackAnimationTarget::new(move |hover| {
            if let Some(tile) = tile.upgrade() {
                tile.imp().hover.set(hover);
                tile.queue_draw();
            }
        });
        let rising = adw::TimedAnimation::new(self, imp.hover.get(), if is_hovered { 1.0 } else { 0.0 }, LIFT_MS, target);
        rising.set_easing(adw::Easing::EaseOutCubic);
        rising.play();
        *imp.rising.borrow_mut() = Some(rising);
    }

    fn open(&self) {
        let leads = self.imp().leads.borrow().clone();
        if let Some((deeds, leads)) = leads {
            deeds.follow(&leads);
        }
    }

    fn show_menu(&self, at: Option<(f64, f64)>) {
        let leads = self.imp().leads.borrow().clone();
        if let Some((deeds, Leads::Album(album))) = leads {
            let (x, y) = at.unwrap_or((f64::from(self.width()) / 2.0, f64::from(self.width().min(self.height())) / 2.0));
            deeds.show_menu(&album, false, self, x, y);
        }
    }
}
