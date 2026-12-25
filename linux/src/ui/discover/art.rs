//! An album's cover as Discover draws it: the colour it is mostly in until the
//! picture comes, then the picture, decoded to the pixels it takes. An album
//! nobody has a picture of shows its name on a colour of its own, so a wall of
//! albums has no holes.

use super::ink::{self, Font, Frame, Ink, BLACK, WHITE};
use crate::discover::{Ask, Covers, Look};
use crate::palette;
use crate::ui::{artwork, ui_scale};
use adw::prelude::*;
use flaccy_shared::discover::album::Album;
use gtk::{gdk, graphene, gsk, pango};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// The narrowest cover words are read on, in points.
const LEAST_FOR_WORDS: f64 = 96.0;
const FADE_MS: u32 = 200;
/// Covers are asked for in steps of this many pixels, so a window being resized
/// does not fetch every one of them again.
const STEP: u32 = 64;

/// How many pixels wide the cover is asked for that is shown `side` wide.
pub fn pixels(side: i32) -> u32 {
    (side.max(1) as u32 * artwork::display_scale()).next_multiple_of(STEP)
}

pub struct Art {
    album: Rc<Album>,
    texture: RefCell<Option<gdk::Texture>>,
    /// How far the picture has come in over the colour.
    strength: Cell<f64>,
    fading: RefCell<Option<adw::TimedAnimation>>,
    ask: RefCell<Option<Ask>>,
    /// How many pixels wide the picture that is there or on its way is, and the
    /// one that is there.
    asked_for: Cell<u32>,
    has: Cell<u32>,
    /// Called once the picture is there.
    on_come: RefCell<Option<Box<dyn Fn()>>>,
}

impl Art {
    pub fn new(album: Rc<Album>) -> Rc<Self> {
        Rc::new(Self {
            album,
            texture: RefCell::default(),
            strength: Cell::new(0.0),
            fading: RefCell::default(),
            ask: RefCell::default(),
            asked_for: Cell::new(0),
            has: Cell::new(0),
            on_come: RefCell::default(),
        })
    }

    pub fn album(&self) -> &Rc<Album> {
        &self.album
    }

    /// Whether it is drawn as it will stay: with its picture, or without one it does not have.
    pub fn has_come(&self) -> bool {
        self.album.art.is_empty() || self.texture.borrow().is_some()
    }

    pub fn on_come(&self, then: impl Fn() + 'static) {
        *self.on_come.borrow_mut() = Some(Box::new(then));
    }

    fn came(&self) {
        if let Some(then) = &*self.on_come.borrow() {
            then();
        }
    }

    /// Gets the picture for a place `side` pixels wide on `widget`, unless one
    /// as large is there or on its way.
    pub fn wake(self: &Rc<Self>, covers: &Covers, widget: &impl IsA<gtk::Widget>, side: i32) {
        let pixels = pixels(side);
        if self.album.art.is_empty() || self.asked_for.get() >= pixels {
            return;
        }
        self.asked_for.set(pixels);
        let look = Look::Cover(pixels);
        if let Some(texture) = covers.held(&self.album.art, look) {
            *self.texture.borrow_mut() = Some(texture);
            self.has.set(pixels);
            self.strength.set(1.0);
            self.came();
            widget.queue_draw();
            return;
        }
        let (art, on) = (Rc::downgrade(self), widget.as_ref().downgrade());
        *self.ask.borrow_mut() = Some(covers.ask(&self.album.art, look, move |texture| {
            if let (Some(art), Some(widget)) = (art.upgrade(), on.upgrade()) {
                art.has.set(pixels);
                art.take(texture, &widget);
            }
        }));
    }

    /// Gives up on a picture that is not there yet.
    pub fn rest(&self) {
        self.ask.borrow_mut().take();
        self.asked_for.set(self.has.get());
    }

    fn take(self: &Rc<Self>, texture: &gdk::Texture, widget: &gtk::Widget) {
        let is_first = self.texture.replace(Some(texture.clone())).is_none();
        self.came();
        if !is_first || !widget.is_mapped() {
            self.strength.set(1.0);
            return widget.queue_draw();
        }
        let (art, on) = (Rc::downgrade(self), widget.downgrade());
        let target = adw::CallbackAnimationTarget::new(move |strength| {
            if let (Some(art), Some(widget)) = (art.upgrade(), on.upgrade()) {
                art.strength.set(strength);
                widget.queue_draw();
            }
        });
        let fading = adw::TimedAnimation::new(widget, 0.0, 1.0, FADE_MS, target);
        fading.set_easing(adw::Easing::EaseOutCubic);
        fading.play();
        *self.fading.borrow_mut() = Some(fading);
    }

    /// Draws the cover into `frame`; `cast` is how deep its shadow falls, from
    /// 0 at rest to 1 lifted under the pointer, and nothing for a cover that
    /// lies flat.
    pub fn paint(&self, ink: &Ink, frame: Frame, radius: f64, cast: Option<f64>) {
        let rounded = ink.rounded(frame, radius);
        if let Some(cast) = cast {
            let zoom = ui_scale::current() as f32;
            let cast = cast as f32;
            ink.snapshot.append_outset_shadow(&rounded, &BLACK.with_alpha(0.22 + 0.2 * cast), 0.0, (2.0 + 6.0 * cast) * zoom, 0.0, (9.0 + 13.0 * cast) * zoom);
        }
        ink.snapshot.push_rounded_clip(&rounded);
        if self.album.art.is_empty() {
            self.paint_sleeve(ink, frame);
        } else {
            self.paint_picture(ink, ink.rect(frame));
        }
        ink.snapshot.pop();
    }

    fn paint_picture(&self, ink: &Ink, rect: graphene::Rect) {
        let strength = self.strength.get();
        let texture = self.texture.borrow();
        if texture.is_none() || strength < 1.0 {
            let colour = if self.album.colour == 0 { ink.widget.color().with_alpha(0.12) } else { colour(self.album.colour) };
            ink.snapshot.append_color(&colour, &rect);
        }
        let Some(texture) = texture.as_ref().filter(|_| strength > 0.0) else { return };
        let is_shrunk = f64::from(texture.width()) > 1.5 * f64::from(rect.width()) * f64::from(ink.widget.scale_factor());
        ink.snapshot.push_opacity(strength);
        ink.snapshot.append_scaled_texture(texture, if is_shrunk { gsk::ScalingFilter::Trilinear } else { gsk::ScalingFilter::Linear }, &rect);
        ink.snapshot.pop();
    }

    /// The name and the artist on a colour of the album's own, or a note where
    /// there is no room for words.
    fn paint_sleeve(&self, ink: &Ink, frame: Frame) {
        let (from, to) = sleeve_colours(&self.album.id);
        let rect = ink.rect(frame);
        let end = graphene::Point::new(rect.x() + rect.width(), rect.y() + rect.height());
        ink.snapshot.append_linear_gradient(&rect, &graphene::Point::new(rect.x(), rect.y()), &end, &[gsk::ColorStop::new(0.0, from), gsk::ColorStop::new(1.0, to)]);
        let side = f64::from(frame.width) / ui_scale::current();
        if side < LEAST_FOR_WORDS {
            let note = (f64::from(frame.width) * 0.36).round() as i32;
            return ink.glyph("flaccy-song-symbolic", frame.x + (frame.width - note) / 2, frame.y + (frame.height - note) / 2, note, &WHITE.with_alpha(0.5));
        }
        let (inset, room) = (ink::px(12.0), frame.width - 2 * ink::px(12.0));
        let title = ink::set(ink.widget, &self.album.title, Font::new((side * 0.105).round(), pango::Weight::Bold), room, 3);
        ink.words(&title, frame.x + inset, frame.y + inset, room, &WHITE);
        let artist = ink::set(ink.widget, &self.album.credit, Font::new((side * 0.08).round(), pango::Weight::Medium), room, 2);
        ink.words(&artist, frame.x + inset, frame.y + inset + title.pixel_size().1 + ink::px(2.0), room, &WHITE.with_alpha(0.72));
    }
}

/// A colour of the catalogue's, which writes it as 0xRRGGBB.
pub fn colour(packed: u32) -> gdk::RGBA {
    let part = |shift: u32| (packed >> shift & 0xFF) as f32 / 255.0;
    gdk::RGBA::new(part(16), part(8), part(0), 1.0)
}

/// The two colours a sleeve runs between, the same for an album on every
/// client.
fn sleeve_colours(id: &str) -> (gdk::RGBA, gdk::RGBA) {
    let hue = (palette::fnv1a_64(id) % 360) as f64 / 360.0;
    let of = |(red, green, blue): (u8, u8, u8)| colour(u32::from(red) << 16 | u32::from(green) << 8 | u32::from(blue));
    (of(palette::hsb_to_rgb(hue, 0.5, 0.52)), of(palette::hsb_to_rgb((hue + 0.08) % 1.0, 0.58, 0.26)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_packed_colour_is_read_channel_by_channel() {
        let colour = colour(0xFF8000);
        assert_eq!((colour.red(), (colour.green() * 255.0).round(), colour.blue(), colour.alpha()), (1.0, 128.0, 0.0, 1.0));
    }

    #[test]
    fn a_sleeve_keeps_its_colours_and_darkens_towards_its_foot() {
        let (from, to) = sleeve_colours("Q46529");
        assert_eq!(sleeve_colours("Q46529"), (from, to));
        assert!(from.red() + from.green() + from.blue() > to.red() + to.green() + to.blue());
    }
}
