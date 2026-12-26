use gtk::prelude::*;
use gtk::subclass::prelude::ObjectSubclassIsExt;
use gtk::{gdk, glib, graphene};

/// How far in from the top and the foot a line has come up to its full strength.
pub const EDGE: f32 = 24.0;
/// The same for the way out from the buttons. A line fades along its own length first, so that takes longer.
const BESIDE: f32 = 32.0;
pub const BELOW: f32 = 16.0;
/// The pixels one sample of the mask stands for. Every edge in it is soft, so a finer one looks the same.
const STEP: f32 = 4.0;

/// How much of a page of lyrics shows at each place: all of it but at its top and its foot, where the lines come and go, and
/// around the buttons in its corner, which the lines pass behind on their way up. Number for number what the Apple clients
/// do in `LyricsEdgeFade.swift`.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Fade {
    width: f32,
    height: f32,
    /// How far something else reaches over the page's top and its foot, where no line shows.
    top: f32,
    foot: f32,
    buttons: Option<Corner>,
}

/// Where the buttons sit on the page.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Corner {
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
}

impl Corner {
    fn around(buttons: &graphene::Rect) -> Option<Self> {
        (buttons.width() > 0.0 && buttons.height() > 0.0).then(|| Self {
            left: buttons.x(),
            top: buttons.y(),
            right: buttons.x() + buttons.width(),
            bottom: buttons.y() + buttons.height(),
        })
    }

    /// Nothing over the buttons and one where they no longer matter.
    fn distance(&self, x: f32, y: f32) -> f32 {
        let across = (self.left - x).max(x - self.right).max(0.0) / BESIDE;
        let down = (self.top - y).max(y - self.bottom).max(0.0) / BELOW;
        across.hypot(down)
    }
}

impl Fade {
    fn strength(&self, x: f32, y: f32) -> f32 {
        let ends = (y - self.top).min(self.height - self.foot - y) / EDGE;
        eased(ends) * eased(self.buttons.map_or(1.0, |buttons| buttons.distance(x, y)))
    }

    /// The page as a picture whose opacity is the strength of the words at each place: its columns, its rows and its pixels.
    fn samples(&self) -> Option<(usize, usize, Vec<u8>)> {
        if self.width <= 1.0 || self.height <= 1.0 {
            return None;
        }
        let (columns, rows) = ((self.width / STEP).ceil() as usize, (self.height / STEP).ceil() as usize);
        let mut pixels = vec![0; columns * rows * 4];
        for (index, pixel) in pixels.chunks_exact_mut(4).enumerate() {
            let x = ((index % columns) as f32 + 0.5) / columns as f32 * self.width;
            let y = ((index / columns) as f32 + 0.5) / rows as f32 * self.height;
            pixel[3] = (self.strength(x, y) * 255.0).round() as u8;
        }
        Some((columns, rows, pixels))
    }

    fn mask(&self) -> Option<gdk::Texture> {
        let (columns, rows, pixels) = self.samples()?;
        let format = gdk::MemoryFormat::R8g8b8a8Premultiplied;
        let bytes = glib::Bytes::from_owned(pixels);
        Some(gdk::MemoryTexture::new(columns as i32, rows as i32, format, &bytes, columns * 4).upcast())
    }
}

fn eased(share: f32) -> f32 {
    let share = share.clamp(0.0, 1.0);
    share * share * (3.0 - 2.0 * share)
}

mod imp {
    use super::{Corner, Fade};
    use gtk::prelude::*;
    use gtk::subclass::prelude::*;
    use gtk::{gdk, glib, graphene, gsk};
    use std::cell::{Cell, OnceCell, RefCell};

    #[derive(Default)]
    pub struct LyricsFade {
        pub page: OnceCell<gtk::ScrolledWindow>,
        pub buttons: glib::WeakRef<gtk::Box>,
        pub buttons_rest: Cell<bool>,
        pub covered: Cell<(f32, f32)>,
        mask: RefCell<Option<(Fade, gdk::Texture)>>,
    }

    impl LyricsFade {
        /// The mask of the page as it is now, drawn again only when the page or the buttons over it have another size.
        fn mask(&self) -> Option<gdk::Texture> {
            let page = self.obj();
            let buttons = self.buttons.upgrade().filter(|buttons| buttons.is_mapped() && !self.buttons_rest.get());
            let (top, foot) = self.covered.get();
            let fade = Fade {
                width: page.width() as f32,
                height: page.height() as f32,
                top,
                foot,
                buttons: buttons.and_then(|buttons| buttons.compute_bounds(&*page)).and_then(|bounds| Corner::around(&bounds)),
            };
            if let Some((_, mask)) = self.mask.borrow().as_ref().filter(|(drawn, _)| *drawn == fade) {
                return Some(mask.clone());
            }
            let mask = fade.mask()?;
            self.mask.replace(Some((fade, mask.clone())));
            Some(mask)
        }
    }

    #[glib::object_subclass]
    impl ObjectSubclass for LyricsFade {
        const NAME: &'static str = "FlaccyLyricsFade";
        type Type = super::LyricsFade;
        type ParentType = gtk::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_layout_manager_type::<gtk::BinLayout>();
        }
    }

    impl ObjectImpl for LyricsFade {
        fn dispose(&self) {
            if let Some(page) = self.page.get() {
                page.unparent();
            }
        }
    }

    impl WidgetImpl for LyricsFade {
        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let Some(mask) = self.mask() else { return self.parent_snapshot(snapshot) };
            let bounds = graphene::Rect::new(0.0, 0.0, self.obj().width() as f32, self.obj().height() as f32);
            snapshot.push_mask(gsk::MaskMode::Alpha);
            snapshot.append_scaled_texture(&mask, gsk::ScalingFilter::Linear, &bounds);
            snapshot.pop();
            self.parent_snapshot(snapshot);
            snapshot.pop();
        }
    }
}

glib::wrapper! {
    /// A page of lyrics, or a list that scrolls the way they do, whose lines come and go softly at its top and its foot, and never show through the buttons that lie
    /// over its corner.
    pub struct LyricsFade(ObjectSubclass<imp::LyricsFade>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl LyricsFade {
    /// A page with nothing over its corner.
    pub fn over(page: &gtk::ScrolledWindow) -> Self {
        let fade: Self = glib::Object::new();
        page.set_parent(&fade);
        let _ = fade.imp().page.set(page.clone());
        fade.set_vexpand(true);
        fade
    }

    /// Says how far a header and a dock reach over the page right now.
    pub fn set_covered(&self, top: f64, foot: f64) {
        let covered = (top as f32, foot as f32);
        if self.imp().covered.replace(covered) != covered {
            self.queue_draw();
        }
    }

    /// Whether the buttons are out of the way for now, so that the words show where they were.
    pub fn set_buttons_rest(&self, rest: bool) {
        if self.imp().buttons_rest.replace(rest) != rest {
            self.queue_draw();
        }
    }

    pub fn new(page: &gtk::ScrolledWindow, buttons: &gtk::Box) -> Self {
        let fade = Self::over(page);
        fade.imp().buttons.set(Some(buttons));
        for watch in [crate::ui::resize::watch_width, crate::ui::resize::watch_height] {
            let fade = fade.downgrade();
            watch(buttons, move |_, _| {
                if let Some(fade) = fade.upgrade() {
                    fade.queue_draw();
                }
            });
        }
        fade
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CORNER: Corner = Corner { left: 230.0, top: 8.0, right: 359.0, bottom: 46.0 };

    fn page(buttons: Option<Corner>) -> Fade {
        Fade { width: 375.0, height: 400.0, top: 0.0, foot: 0.0, buttons }
    }

    #[test]
    fn lines_come_and_go_at_the_top_and_the_foot() {
        let fade = page(None);
        for x in [0.0, 180.0, 375.0] {
            let strengths = [0.0, 12.0, 24.0, 376.0, 400.0].map(|y| fade.strength(x, y));
            assert_eq!(strengths, [0.0, 0.5, 1.0, 1.0, 0.0]);
        }
    }

    #[test]
    fn no_line_shows_under_a_header_or_a_dock() {
        let fade = Fade { top: 40.0, foot: 100.0, ..page(None) };
        let strengths = [20.0, 40.0, 52.0, 64.0, 276.0, 288.0, 300.0, 390.0].map(|y| fade.strength(20.0, y));
        assert_eq!(strengths, [0.0, 0.0, 0.5, 1.0, 1.0, 0.5, 0.0, 0.0]);
    }

    #[test]
    fn a_line_is_gone_before_it_reaches_the_buttons() {
        let fade = page(Some(CORNER));
        let line = 27.0;
        assert_eq!(fade.strength(28.0, line), 1.0, "the line's beginning still reads");
        assert_eq!(fade.strength(CORNER.left - 33.0, line), 1.0);
        assert_eq!(fade.strength(CORNER.left - 16.0, line), 0.5);
        for x in [CORNER.left, 300.0, CORNER.right] {
            assert_eq!(fade.strength(x, line), 0.0);
        }
        assert_eq!(fade.strength(300.0, CORNER.bottom + BELOW), 1.0, "words that begin below them are whole");
    }

    #[test]
    fn a_page_lower_than_its_two_edges_never_shows_a_line_stronger_than_it_is() {
        let fade = Fade { height: 30.0, ..page(Some(CORNER)) };
        assert!((0..=30).all(|y| (0.0..=1.0).contains(&fade.strength(20.0, y as f32))));
    }

    #[test]
    fn the_picture_stands_upright_and_is_small() {
        let (columns, rows, pixels) = page(Some(CORNER)).samples().unwrap();
        assert_eq!((columns, rows), (94, 100));
        let opacity = |x: f32, y: f32| {
            pixels[((y / 400.0 * rows as f32) as usize * columns + (x / 375.0 * columns as f32) as usize) * 4 + 3]
        };
        assert_eq!((opacity(300.0, 27.0), opacity(300.0, 373.0), opacity(28.0, 27.0)), (0, 255, 255));
        assert!(opacity(28.0, 1.0) < 10);
    }

    #[test]
    fn a_page_without_a_size_has_no_picture() {
        assert!(Fade { width: 0.0, height: 0.0, ..page(None) }.samples().is_none());
    }

    #[test]
    fn buttons_that_take_no_room_hide_nothing() {
        assert_eq!(Corner::around(&graphene::Rect::new(300.0, 6.0, 0.0, 34.0)), None);
    }
}
