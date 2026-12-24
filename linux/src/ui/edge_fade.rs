use gtk::glib;
use gtk::prelude::*;
use gtk::subclass::prelude::ObjectSubclassIsExt;

/// How far from an edge the fade reaches.
pub const REACH: f32 = 40.0;

/// How much shows along a strip, as places from 0 to 1 with their alpha, when that much of it is hidden past its left and its
/// right edge. A strip that shows all of itself needs no fade, and one scrolled by a hair has a fade no longer than that.
fn fade(width: f32, hidden_left: f32, hidden_right: f32) -> Option<[(f32, f32); 4]> {
    let reach = |hidden: f32| hidden.clamp(0.0, REACH.min(width / 2.0));
    let (left, right) = (reach(hidden_left), reach(hidden_right));
    if width <= 0.0 || (left < 1.0 && right < 1.0) {
        return None;
    }
    let edge = |reach: f32| if reach < 1.0 { 1.0 } else { 0.0 };
    Some([(0.0, edge(left)), (left / width, 1.0), (1.0 - right / width, 1.0), (1.0, edge(right))])
}

mod imp {
    use gtk::prelude::*;
    use gtk::subclass::prelude::*;
    use gtk::{gdk, glib, graphene, gsk};
    use std::cell::OnceCell;

    #[derive(Default)]
    pub struct EdgeFade {
        pub strip: OnceCell<gtk::ScrolledWindow>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for EdgeFade {
        const NAME: &'static str = "FlaccyEdgeFade";
        type Type = super::EdgeFade;
        type ParentType = gtk::Widget;

        fn class_init(class: &mut Self::Class) {
            class.set_layout_manager_type::<gtk::BinLayout>();
        }
    }

    impl ObjectImpl for EdgeFade {
        fn dispose(&self) {
            if let Some(strip) = self.strip.get() {
                strip.unparent();
            }
        }
    }

    impl WidgetImpl for EdgeFade {
        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let Some(strip) = self.strip.get() else { return };
            let (width, height) = (self.obj().width() as f32, self.obj().height() as f32);
            let place = strip.hadjustment();
            let before = place.value() - place.lower();
            let after = place.upper() - place.page_size() - place.value();
            let Some(stops) = super::fade(width, before as f32, after as f32) else {
                return self.parent_snapshot(snapshot);
            };
            let stops = stops.map(|(at, alpha)| gsk::ColorStop::new(at, gdk::RGBA::new(0.0, 0.0, 0.0, alpha)));
            snapshot.push_mask(gsk::MaskMode::Alpha);
            snapshot.append_linear_gradient(
                &graphene::Rect::new(0.0, 0.0, width, height),
                &graphene::Point::new(0.0, 0.0),
                &graphene::Point::new(width, 0.0),
                &stops,
            );
            snapshot.pop();
            self.parent_snapshot(snapshot);
            snapshot.pop();
        }
    }
}

glib::wrapper! {
    /// A strip that scrolls sideways and fades out at an edge that hides part of it. What fades is the strip itself: a veil in
    /// the page's colour would show as a pale block, since a page wears the colour of the song that plays.
    pub struct EdgeFade(ObjectSubclass<imp::EdgeFade>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl EdgeFade {
    pub fn new(strip: &gtk::ScrolledWindow) -> Self {
        let fade: Self = glib::Object::new();
        strip.set_parent(&fade);
        let _ = fade.imp().strip.set(strip.clone());
        fade
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_strip_that_shows_all_of_itself_does_not_fade() {
        assert_eq!(fade(600.0, 0.0, 0.0), None);
        assert_eq!(fade(0.0, 100.0, 100.0), None);
    }

    #[test]
    fn only_an_edge_that_hides_something_fades() {
        let [start, from, to, end] = fade(400.0, 0.0, 300.0).unwrap();
        assert_eq!((start, from), ((0.0, 1.0), (0.0, 1.0)));
        assert_eq!((to, end), ((0.9, 1.0), (1.0, 0.0)));
        let [start, from, to, end] = fade(400.0, 300.0, 0.0).unwrap();
        assert_eq!((start, from), ((0.0, 0.0), (0.1, 1.0)));
        assert_eq!((to, end), ((1.0, 1.0), (1.0, 1.0)));
    }

    #[test]
    fn the_fade_grows_with_what_is_hidden() {
        let [_, from, ..] = fade(400.0, 10.0, 0.0).unwrap();
        assert_eq!(from, (0.025, 1.0));
    }

    #[test]
    fn two_fades_never_cross_in_a_narrow_strip() {
        let [_, from, to, _] = fade(50.0, 300.0, 300.0).unwrap();
        assert!(from.0 <= to.0);
    }
}
