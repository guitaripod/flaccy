//! A place on a page of Discover's that is drawn by hand and only looked at: a
//! cover, or what the critics gave an album.

use super::art::Art;
use super::ink::{Frame, Ink};
use crate::discover::Covers;
use gtk::glib;
use gtk::prelude::*;
use gtk::subclass::prelude::*;
use std::rc::Rc;

mod imp {
    use super::*;
    use std::cell::{Cell, RefCell};

    type Paint = Box<dyn Fn(&Ink)>;

    #[derive(Default)]
    pub struct Canvas {
        pub size: Cell<(i32, i32)>,
        pub paint: RefCell<Option<Paint>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Canvas {
        const NAME: &'static str = "FlaccyDiscoverCanvas";
        type Type = super::Canvas;
        type ParentType = gtk::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_accessible_role(gtk::AccessibleRole::Img);
        }
    }

    impl ObjectImpl for Canvas {}

    impl WidgetImpl for Canvas {
        fn measure(&self, orientation: gtk::Orientation, _for_size: i32) -> (i32, i32, i32, i32) {
            let (width, height) = self.size.get();
            let size = if orientation == gtk::Orientation::Horizontal { width } else { height };
            (size, size, -1, -1)
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let canvas = self.obj();
            if let Some(paint) = &*self.paint.borrow() {
                paint(&Ink::new(snapshot, canvas.upcast_ref()));
            }
        }
    }
}

glib::wrapper! {
    pub struct Canvas(ObjectSubclass<imp::Canvas>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Default for Canvas {
    fn default() -> Self {
        glib::Object::new()
    }
}

impl Canvas {
    /// Draws `paint` in a place of `size` pixels.
    pub fn show(&self, size: (i32, i32), paint: impl Fn(&Ink) + 'static) {
        self.imp().size.set(size);
        *self.imp().paint.borrow_mut() = Some(Box::new(paint));
        self.queue_resize();
        self.queue_draw();
    }

    /// Shows a cover `side` pixels wide; `cast` is how deep its shadow falls.
    pub fn show_cover(&self, art: &Rc<Art>, covers: &Covers, side: i32, radius: f64, cast: Option<f64>) {
        art.wake(covers, self, side);
        let art = Rc::clone(art);
        self.show((side, side), move |ink| art.paint(ink, Frame::square(0, 0, side), radius, cast));
    }
}
