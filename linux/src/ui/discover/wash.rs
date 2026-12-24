//! The colours of an album behind the top of a page. They go as the page is
//! scrolled, so its words never stand on them for long.

use crate::ui::home_backdrop::HomeBackdrop;
use gtk::gdk;
use gtk::prelude::*;

const TALL: i32 = 460;
/// How strong they are, and over how many pixels of scrolling they go.
const STRENGTH: f64 = 0.55;
const GOES_OVER: f64 = 400.0;

#[derive(Clone)]
pub struct Wash(HomeBackdrop);

impl Wash {
    pub fn new() -> Self {
        let backdrop = HomeBackdrop::new();
        backdrop.set_height_request(TALL);
        backdrop.set_valign(gtk::Align::Start);
        backdrop.set_can_target(false);
        backdrop.set_opacity(STRENGTH);
        Self(backdrop)
    }

    pub fn widget(&self) -> &HomeBackdrop {
        &self.0
    }

    pub fn show(&self, colours: &gdk::Texture) {
        self.0.set_paintable(Some(colours.upcast_ref()));
    }

    /// Fades them for a page scrolled down to `place`.
    pub fn scrolled(&self, place: f64) {
        self.0.set_opacity(STRENGTH * (1.0 - place / GOES_OVER).clamp(0.0, 1.0));
    }
}
