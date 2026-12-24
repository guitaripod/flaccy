//! The wash of the hero's colors behind the top of Home. It paints the baked
//! backdrop texture (`ArtworkCache::request_backdrop`, a few dozen texels
//! already blurred off the main thread) as one textured rectangle, faded
//! toward the bottom with a gradient mask. A light page gets the picture as a
//! pastel (`CoverWash`), since a dark cover laid over it turns it grey. There
//! is no CSS `filter` and no animation: the node is built when the picture,
//! the size or the look changes and the frame clock is not involved.

use crate::theme::{builtin, ThemeController};
use flaccy_shared::cover_wash::CoverWash;
use flaccy_shared::discover::covers;
use gtk::prelude::*;
use gtk::subclass::prelude::ObjectSubclassIsExt;
use gtk::{gdk, glib};

mod imp {
    use gtk::prelude::*;
    use gtk::subclass::prelude::*;
    use gtk::{gdk, glib, graphene, gsk};
    use std::cell::{Cell, RefCell};

    #[derive(Default)]
    pub struct HomeBackdrop {
        pub paintable: RefCell<Option<gdk::Paintable>>,
        /// The picture as a light page wears it, made when one first asks.
        pub pastel: RefCell<Option<gdk::Paintable>>,
        /// How light the picture is.
        pub light: Cell<f64>,
    }

    impl HomeBackdrop {
        /// The picture that belongs to the page's look.
        fn worn(&self, dark: bool) -> Option<gdk::Paintable> {
            let paintable = self.paintable.borrow().clone()?;
            if dark {
                return Some(paintable);
            }
            let made = self.pastel.borrow().clone();
            Some(made.unwrap_or_else(|| {
                let pastel = super::pastel_of(&paintable);
                *self.pastel.borrow_mut() = Some(pastel.clone());
                pastel
            }))
        }
    }

    #[glib::object_subclass]
    impl ObjectSubclass for HomeBackdrop {
        const NAME: &'static str = "FlaccyHomeBackdrop";
        type Type = super::HomeBackdrop;
        type ParentType = gtk::Widget;
    }

    impl ObjectImpl for HomeBackdrop {}

    impl WidgetImpl for HomeBackdrop {
        fn measure(&self, _orientation: gtk::Orientation, _for_size: i32) -> (i32, i32, i32, i32) {
            (0, 0, -1, -1)
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let widget = self.obj();
            let (width, height) = (widget.width() as f32, widget.height() as f32);
            let dark = adw::StyleManager::default().is_dark();
            let Some(paintable) = self.worn(dark) else {
                return;
            };
            if width <= 0.0 || height <= 0.0 {
                return;
            }
            let bounds = graphene::Rect::new(0.0, 0.0, width, height);
            snapshot.push_opacity(super::strength(dark, self.light.get()));
            snapshot.push_mask(gsk::MaskMode::Alpha);
            snapshot.append_linear_gradient(
                &bounds,
                &graphene::Point::new(0.0, 0.0),
                &graphene::Point::new(0.0, height),
                &[
                    gsk::ColorStop::new(0.0, gdk::RGBA::new(0.0, 0.0, 0.0, 1.0)),
                    gsk::ColorStop::new(0.45, gdk::RGBA::new(0.0, 0.0, 0.0, 0.7)),
                    gsk::ColorStop::new(1.0, gdk::RGBA::new(0.0, 0.0, 0.0, 0.0)),
                ],
            );
            snapshot.pop();
            let intrinsic_w = paintable.intrinsic_width().max(1) as f32;
            let intrinsic_h = paintable.intrinsic_height().max(1) as f32;
            let scale = (width / intrinsic_w).max(height / intrinsic_h);
            let (drawn_w, drawn_h) = (intrinsic_w * scale, intrinsic_h * scale);
            snapshot.push_clip(&bounds);
            snapshot.save();
            snapshot.translate(&graphene::Point::new(
                (width - drawn_w) / 2.0,
                (height - drawn_h) / 2.0,
            ));
            paintable.snapshot(snapshot, drawn_w as f64, drawn_h as f64);
            snapshot.restore();
            snapshot.pop();
            snapshot.pop();
            snapshot.pop();
        }
    }
}

glib::wrapper! {
    pub struct HomeBackdrop(ObjectSubclass<imp::HomeBackdrop>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Default for HomeBackdrop {
    fn default() -> Self {
        Self::new()
    }
}

impl HomeBackdrop {
    pub fn new() -> Self {
        let backdrop: Self = glib::Object::new();
        crate::ui::controls::redraw_on_theme_change(&backdrop);
        backdrop
    }

    pub fn set_paintable(&self, paintable: Option<&gdk::Paintable>) {
        self.imp().light.set(paintable.and_then(|picture| picture.downcast_ref()).map_or(0.0, light));
        *self.imp().paintable.borrow_mut() = paintable.cloned();
        *self.imp().pastel.borrow_mut() = None;
        self.queue_draw();
    }
}

/// How thickly the wash of a picture that light lies over the page: over a dark
/// one no thicker than its words can be read on. The pastel nearly covers
/// Flaccy's own light page and lies thinner on one a theme has colored.
fn strength(dark: bool, light: f64) -> f64 {
    if dark {
        return covers::strength(light).min(0.55);
    }
    let own_page = ThemeController::current()
        .is_none_or(|controller| controller.look().pack.id == builtin::DEFAULT_ID);
    if own_page {
        0.9
    } else {
        0.5
    }
}

/// How light a picture is that is already down to a few dozen texels.
pub fn light(texture: &gdk::Texture) -> f64 {
    covers::light(texels(texture).chunks_exact(4).map(|texel| [texel[0], texel[1], texel[2]]))
}

/// Such a picture as a light page wears it, or the picture itself where its
/// texels cannot be had.
fn pastel_of(paintable: &gdk::Paintable) -> gdk::Paintable {
    let Some(texture) = paintable.downcast_ref::<gdk::Texture>() else {
        return paintable.clone();
    };
    gdk::MemoryTexture::new(
        texture.width(),
        texture.height(),
        gdk::MemoryFormat::R8g8b8a8,
        &glib::Bytes::from_owned(CoverWash::picture(&texels(texture))),
        texture.width() as usize * 4,
    )
    .upcast()
}

/// Red, green, blue and alpha of each texel.
fn texels(texture: &gdk::Texture) -> Vec<u8> {
    let row = texture.width() as usize * 4;
    let mut downloader = gdk::TextureDownloader::new(texture);
    downloader.set_format(gdk::MemoryFormat::R8g8b8a8);
    let (bytes, stride) = downloader.download_bytes();
    bytes.chunks(stride).flat_map(|line| &line[..row]).copied().collect()
}
