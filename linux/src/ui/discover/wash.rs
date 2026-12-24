//! The colours of an album behind the top of a page. They go as the page is
//! scrolled, so its words never stand on them for long, and are fainter for a
//! cover the page's words would not stand out from.

use crate::ui::home_backdrop::HomeBackdrop;
use flaccy_shared::discover::covers;
use gtk::gdk;
use gtk::prelude::*;
use std::cell::Cell;
use std::rc::Rc;

const TALL: i32 = 460;
/// Over how many pixels of scrolling they go.
const GOES_OVER: f64 = 400.0;

#[derive(Clone)]
pub struct Wash {
    backdrop: HomeBackdrop,
    light: Rc<Cell<f64>>,
    place: Rc<Cell<f64>>,
}

impl Wash {
    pub fn new() -> Self {
        let backdrop = HomeBackdrop::new();
        backdrop.set_height_request(TALL);
        backdrop.set_valign(gtk::Align::Start);
        backdrop.set_can_target(false);
        let wash = Self { backdrop, light: Rc::default(), place: Rc::default() };
        wash.settle();
        wash
    }

    pub fn widget(&self) -> &HomeBackdrop {
        &self.backdrop
    }

    pub fn show(&self, colours: &gdk::Texture) {
        self.backdrop.set_paintable(Some(colours.upcast_ref()));
        self.light.set(light(colours));
        self.settle();
    }

    /// Fades them for a page scrolled down to `place`.
    pub fn scrolled(&self, place: f64) {
        self.place.set(place);
        self.settle();
    }

    fn settle(&self) {
        let strength = covers::strength(self.light.get(), adw::StyleManager::default().is_dark());
        self.backdrop.set_opacity(strength * (1.0 - self.place.get() / GOES_OVER).clamp(0.0, 1.0));
    }
}

/// How light a cover's colours are.
pub fn light(colours: &gdk::Texture) -> f64 {
    let (width, height) = (colours.width() as usize, colours.height() as usize);
    let mut bytes = vec![0; width * height * 4];
    colours.download(&mut bytes, width * 4);
    covers::light(bytes.chunks_exact(4).map(|pixel| [pixel[2], pixel[1], pixel[0]]))
}
