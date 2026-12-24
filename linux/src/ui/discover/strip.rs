//! The row of tiles on a shelf. It is as wide as all of them together from the
//! start, and a tile is made when the row is scrolled near to where it stands,
//! so a page of a dozen shelves opens as fast as a page of one.

use super::deeds::{Deeds, Leads};
use super::faces::{CardFace, DoorFace};
use super::ink::{is_reversed, px};
use super::tile::{Face, Tile};
use gtk::prelude::*;
use gtk::subclass::prelude::*;
use gtk::{glib, graphene};
use std::rc::Rc;

/// What is over and under the tiles, for them to lift and cast a shadow in, in
/// points.
pub const OVER: f64 = 6.0;
pub const UNDER: f64 = 18.0;

/// Makes what the tile at a place shows, and where a press of it leads.
pub type Make = Box<dyn Fn(usize) -> (Rc<dyn Face>, Leads)>;
/// Takes the keys on, up or down, from a place in the window.
pub type Leave = Box<dyn Fn(gtk::DirectionType, f64) -> bool>;

/// How a row stands, in pixels.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Lay {
    pub side: i32,
    pub gap: f64,
    pub leading: i32,
    pub trailing: i32,
}

impl Lay {
    fn step(&self) -> f64 {
        f64::from(self.side) + self.gap
    }

    /// How far in the tile at `at` begins.
    fn start(&self, at: usize) -> i32 {
        self.leading + (at as f64 * self.step()).round() as i32
    }

    fn width(&self, count: usize) -> i32 {
        if count == 0 { self.leading + self.trailing } else { self.start(count - 1) + self.side + self.trailing }
    }

    /// How many tiles begin before `edge` pixels from the start.
    fn before(&self, edge: f64) -> usize {
        ((edge - f64::from(self.leading)) / self.step()).ceil().max(0.0) as usize
    }

    /// Where a row that shows `room` pixels and stands at `value` goes when it
    /// is turned by a page: on by as many whole tiles as are in sight, to where
    /// one begins.
    pub fn turned(&self, value: f64, room: f64, by: f64) -> f64 {
        let seen = ((room - f64::from(self.leading + self.trailing)) / self.step()).floor().max(1.0);
        ((value + by * seen * self.step()) / self.step()).round() * self.step()
    }
}

mod imp {
    use super::*;
    use std::cell::{Cell, RefCell};

    #[derive(Default)]
    pub struct Strip {
        pub lay: Cell<Lay>,
        pub count: Cell<usize>,
        pub holds_doors: Cell<bool>,
        pub make: RefCell<Option<(Rc<Deeds>, Make)>>,
        pub tiles: RefCell<Vec<Tile>>,
        pub leave: RefCell<Option<Leave>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Strip {
        const NAME: &'static str = "FlaccyDiscoverStrip";
        type Type = super::Strip;
        type ParentType = gtk::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_css_name("discover-strip");
            class.set_accessible_role(gtk::AccessibleRole::Group);
        }
    }

    impl ObjectImpl for Strip {
        fn dispose(&self) {
            for tile in self.tiles.take() {
                tile.unparent();
            }
        }
    }

    impl WidgetImpl for Strip {
        fn measure(&self, orientation: gtk::Orientation, _for_size: i32) -> (i32, i32, i32, i32) {
            let size = if orientation == gtk::Orientation::Horizontal { self.lay.get().width(self.count.get()) } else { self.obj().tall() };
            (size, size, -1, -1)
        }

        fn size_allocate(&self, width: i32, _height: i32, _baseline: i32) {
            let (lay, is_reversed) = (self.lay.get(), is_reversed(&*self.obj()));
            let height = self.obj().tile_height();
            for (at, tile) in self.tiles.borrow().iter().enumerate() {
                let x = lay.start(at);
                let x = if is_reversed { width - x - lay.side } else { x };
                tile.size_allocate(&gtk::Allocation::new(x, px(OVER), lay.side, height), -1);
            }
        }

        fn focus(&self, direction: gtk::DirectionType) -> bool {
            self.obj().take_focus(direction)
        }
    }
}

glib::wrapper! {
    pub struct Strip(ObjectSubclass<imp::Strip>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Default for Strip {
    fn default() -> Self {
        glib::Object::new()
    }
}

impl Strip {
    /// Fills the row anew with `count` tiles, each made by `make` when it is
    /// needed. The tiles that are there stay where they are and show the new.
    pub fn show(&self, count: usize, holds_doors: bool, deeds: &Rc<Deeds>, make: Make) {
        let imp = self.imp();
        imp.count.set(count);
        imp.holds_doors.set(holds_doors);
        let gone = {
            let mut tiles = imp.tiles.borrow_mut();
            let kept = tiles.len().min(count);
            tiles.split_off(kept)
        };
        gone.into_iter().for_each(|tile| tile.unparent());
        *imp.make.borrow_mut() = Some((Rc::clone(deeds), make));
        for at in 0..self.made() {
            self.fill(at);
        }
        self.queue_resize();
    }

    /// Stands the row as `lay` says.
    pub fn lay(&self, lay: Lay) {
        if self.imp().lay.replace(lay) == lay {
            return;
        }
        let covers = self.imp().make.borrow().as_ref().map(|(deeds, _)| Rc::clone(&deeds.discover.covers));
        for tile in &*self.imp().tiles.borrow() {
            tile.set_side(lay.side);
            if let Some(covers) = &covers {
                tile.wake(covers, lay.side);
            }
        }
        self.queue_resize();
    }

    /// Says where the keys go when they leave the row up or down.
    pub fn on_leave(&self, leave: Leave) {
        *self.imp().leave.borrow_mut() = Some(leave);
    }

    /// Makes every tile that begins before `edge` pixels from the start.
    pub fn reach(&self, edge: f64) {
        let wanted = self.imp().lay.get().before(edge).min(self.imp().count.get());
        if self.imp().lay.get().side == 0 {
            return;
        }
        for at in self.made()..wanted {
            let tile = Tile::new();
            tile.set_side(self.imp().lay.get().side);
            tile.set_parent(self);
            self.imp().tiles.borrow_mut().push(tile);
            self.fill(at);
        }
    }

    pub fn follow_preview(&self) {
        self.imp().tiles.borrow().iter().for_each(Tile::follow_preview);
    }

    /// Takes the keys to the tile nearest to `x` in the window, of those in
    /// sight.
    pub fn enter(&self, x: f64) -> bool {
        let Some(at) = self.nearest(x) else { return false };
        self.go(at)
    }

    pub fn count(&self) -> usize {
        self.imp().count.get()
    }

    fn made(&self) -> usize {
        self.imp().tiles.borrow().len()
    }

    fn fill(&self, at: usize) {
        let tile = self.imp().tiles.borrow()[at].clone();
        if let Some((deeds, make)) = &*self.imp().make.borrow() {
            let (face, leads) = make(at);
            tile.show(face, deeds, leads);
            tile.wake(&deeds.discover.covers, self.imp().lay.get().side);
        }
    }

    fn tile_height(&self) -> i32 {
        let side = self.imp().lay.get().side;
        if self.imp().holds_doors.get() { DoorFace::tall(self.upcast_ref(), side) } else { CardFace::tall(self.upcast_ref(), side) }
    }

    fn tall(&self) -> i32 {
        px(OVER) + self.tile_height() + px(UNDER)
    }

    fn held(&self) -> Option<usize> {
        self.imp().tiles.borrow().iter().position(|tile| tile.is_focus())
    }

    fn take_focus(&self, direction: gtk::DirectionType) -> bool {
        use gtk::DirectionType::{Down, Left, Right, Up};
        let Some(at) = self.held() else {
            let from = self.root().and_then(|root| root.focus()).filter(|_| matches!(direction, Up | Down)).and_then(|widget| middle_in_window(&widget));
            return match from {
                Some(x) => self.enter(x),
                None => self.first_in_sight().is_some_and(|at| self.go(at)),
            };
        };
        let is_back = (direction == Left) != is_reversed(self);
        match direction {
            Left | Right if is_back => at > 0 && self.go(at - 1),
            Left | Right => at + 1 < self.count() && self.go(at + 1),
            Up | Down => {
                let x = self.imp().tiles.borrow().get(at).and_then(|tile| middle_in_window(tile.upcast_ref())).unwrap_or(0.0);
                self.imp().leave.borrow().as_ref().is_some_and(|leave| leave(direction, x))
            }
            _ => false,
        }
    }

    fn go(&self, at: usize) -> bool {
        self.reach(f64::from(self.imp().lay.get().start(at) + 1));
        let tile = self.imp().tiles.borrow().get(at).cloned();
        tile.is_some_and(|tile| tile.grab_focus())
    }

    /// The part of the row in sight, from its start.
    fn sight(&self) -> Option<(f64, f64)> {
        let port = self.parent()?;
        let bounds = self.compute_bounds(&port)?;
        let (left, width) = (f64::from(-bounds.x()), f64::from(port.width()));
        let start = if is_reversed(self) { f64::from(self.width()) - left - width } else { left };
        Some((start.max(0.0), start + width))
    }

    fn first_in_sight(&self) -> Option<usize> {
        let (start, _) = self.sight()?;
        let lay = self.imp().lay.get();
        (0..self.count()).find(|at| f64::from(lay.start(*at)) >= start).or_else(|| self.count().checked_sub(1))
    }

    fn nearest(&self, x: f64) -> Option<usize> {
        let window = self.root()?;
        let here = window.compute_point(self, &graphene::Point::new(x as f32, 0.0))?;
        let along = if is_reversed(self) { f64::from(self.width()) - f64::from(here.x()) } else { f64::from(here.x()) };
        let lay = self.imp().lay.get();
        let at = ((along - f64::from(lay.leading) - f64::from(lay.side) / 2.0) / lay.step()).round().max(0.0) as usize;
        Some(at.min(self.count().checked_sub(1)?))
    }
}

/// Where the middle of `widget` is across its window.
pub fn middle_in_window(widget: &gtk::Widget) -> Option<f64> {
    let window = widget.root()?;
    let point = widget.compute_point(&window, &graphene::Point::new(widget.width() as f32 / 2.0, 0.0))?;
    Some(f64::from(point.x()))
}

#[cfg(test)]
mod tests {
    use super::*;

    const LAY: Lay = Lay { side: 172, gap: 18.0, leading: 24, trailing: 24 };

    #[test]
    fn a_row_is_as_wide_as_all_of_its_tiles() {
        assert_eq!(LAY.width(0), 48);
        assert_eq!(LAY.width(1), 24 + 172 + 24);
        assert_eq!(LAY.width(30), 24 + 29 * 190 + 172 + 24);
    }

    #[test]
    fn a_fractional_gap_does_not_drift() {
        let lay = Lay { side: 165, gap: 18.4, leading: 0, trailing: 0 };
        assert_eq!(lay.start(10), 1834);
        assert_eq!(lay.width(11), 1834 + 165);
    }

    #[test]
    fn tiles_are_made_up_to_the_edge_and_not_past_it() {
        assert_eq!(LAY.before(0.0), 0);
        assert_eq!(LAY.before(25.0), 1);
        assert_eq!(LAY.before(24.0 + 190.0), 1);
        assert_eq!(LAY.before(24.0 + 191.0), 2);
    }

    #[test]
    fn a_page_is_turned_by_whole_tiles_to_where_one_begins() {
        assert_eq!(LAY.turned(0.0, 1000.0, 1.0), 5.0 * 190.0);
        assert_eq!(LAY.turned(1000.0, 1000.0, -1.0), 0.0);
        assert_eq!(LAY.turned(0.0, 120.0, 1.0), 190.0);
    }
}
