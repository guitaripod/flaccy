//! What Discover's tiles are drawn with: words set by hand, glyphs and shapes.
//! A tile is one widget and not a dozen, so a page of a few hundred of them
//! opens and scrolls like a page of ten. Lengths are given in points, grow with
//! the interface's zoom and are mirrored where a page is read from the right.

use crate::ui::ui_scale;
use gtk::prelude::*;
use gtk::{gdk, graphene, gsk, pango};
use std::cell::RefCell;
use std::collections::HashMap;

pub const WHITE: gdk::RGBA = gdk::RGBA::WHITE;
pub const BLACK: gdk::RGBA = gdk::RGBA::BLACK;
/// The star beside a score.
pub const YELLOW: gdk::RGBA = gdk::RGBA::new(1.0, 0.8, 0.04, 1.0);

/// `points` in whole pixels of the interface's zoom.
pub fn px(points: f64) -> i32 {
    (points * ui_scale::current()).round() as i32
}

/// A size and a weight of the interface's own typeface.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Font {
    size: f64,
    weight: pango::Weight,
    /// Whether every digit is as wide as the next, for numbers in a column.
    is_tabular: bool,
}

impl Font {
    pub const fn new(size: f64, weight: pango::Weight) -> Self {
        Self { size, weight, is_tabular: false }
    }

    pub const fn digits(size: f64, weight: pango::Weight) -> Self {
        Self { size, weight, is_tabular: true }
    }

    fn description(self, widget: &impl IsA<gtk::Widget>) -> pango::FontDescription {
        let mut description = widget.pango_context().font_description().unwrap_or_default();
        description.set_weight(self.weight);
        description.set_absolute_size(self.size * ui_scale::current() * f64::from(pango::SCALE));
        description
    }

    /// How tall a line of it is, in pixels.
    pub fn height(self, widget: &impl IsA<gtk::Widget>) -> i32 {
        let description = self.description(widget);
        if let Some(height) = HEIGHTS.with_borrow(|heights| heights.get(&description).copied()) {
            return height;
        }
        let layout = widget.create_pango_layout(Some("Ág"));
        layout.set_font_description(Some(&description));
        let height = layout.pixel_size().1;
        HEIGHTS.with_borrow_mut(|heights| heights.insert(description, height));
        height
    }
}

thread_local! {
    static HEIGHTS: RefCell<HashMap<pango::FontDescription, i32>> = RefCell::default();
    static GLYPHS: RefCell<HashMap<(&'static str, i32, i32), gtk::IconPaintable>> = RefCell::default();
}

/// `words` as they are set in `font`, on one line as long as they need.
pub fn line(widget: &impl IsA<gtk::Widget>, words: &str, font: Font) -> pango::Layout {
    let layout = widget.create_pango_layout(Some(words));
    layout.set_font_description(Some(&font.description(widget)));
    if font.is_tabular {
        let attributes = pango::AttrList::new();
        attributes.insert(pango::AttrFontFeatures::new("tnum"));
        layout.set_attributes(Some(&attributes));
    }
    layout
}

/// `words` in capitals set apart, for the small name over a heading.
pub fn spaced(widget: &impl IsA<gtk::Widget>, words: &str, font: Font) -> pango::Layout {
    let layout = line(widget, &words.to_uppercase(), font);
    let attributes = pango::AttrList::new();
    attributes.insert(pango::AttrInt::new_letter_spacing((0.8 * ui_scale::current() * f64::from(pango::SCALE)) as i32));
    layout.set_attributes(Some(&attributes));
    layout
}

/// `words` set in `width` pixels and on as many whole lines as fit in `height`,
/// none when not one does or when they would break off in the first.
pub fn poured(widget: &impl IsA<gtk::Widget>, words: &str, font: Font, width: i32, height: i32) -> Option<pango::Layout> {
    let lines = height / font.height(widget).max(1);
    let poured = (lines > 0 && !words.is_empty()).then(|| set(widget, &words.replace('\n', " "), font, width, lines))?;
    (lines > 1 || !poured.is_ellipsized()).then_some(poured)
}

/// Facts on a line that may go on in another, none of them broken in two.
pub fn unbroken(facts: &str) -> String {
    facts.split(" \u{b7} ").map(|fact| fact.replace(' ', "\u{a0}")).collect::<Vec<_>>().join(" \u{b7} ")
}

/// `words` set in `width` pixels and on `lines` lines at most, the last of them
/// ending in "…" when there is more to say. They stand at the page's leading
/// edge, whatever way their own letters are read.
pub fn set(widget: &impl IsA<gtk::Widget>, words: &str, font: Font, width: i32, lines: i32) -> pango::Layout {
    let layout = line(widget, words, font);
    layout.set_auto_dir(false);
    layout.set_alignment(if is_reversed(widget) { pango::Alignment::Right } else { pango::Alignment::Left });
    layout.set_width(width.max(0) * pango::SCALE);
    layout.set_ellipsize(pango::EllipsizeMode::End);
    layout.set_wrap(pango::WrapMode::WordChar);
    layout.set_height(-lines.max(1));
    layout
}

pub fn is_reversed(widget: &impl IsA<gtk::Widget>) -> bool {
    widget.direction() == gtk::TextDirection::Rtl
}

/// The accent as it is read on the page, for words a tile draws itself.
pub fn accent() -> gdk::RGBA {
    let (red, green, blue) = crate::theme::accent_tint();
    gdk::RGBA::new(red as f32, green as f32, blue as f32, 1.0)
}

/// Whether `ink`, the colour of the page's words, is a light one: then the page
/// under it is dark.
pub fn is_light(ink: &gdk::RGBA) -> bool {
    ink.red() + ink.green() + ink.blue() > 1.5
}

/// Places won in a ranking: green, deep enough on a light page to be read at
/// the size of the mark.
pub fn gain(ink: &gdk::RGBA) -> gdk::RGBA {
    if is_light(ink) { gdk::RGBA::new(0.2, 0.84, 0.36, 1.0) } else { gdk::RGBA::new(0.0, 0.36, 0.12, 1.0) }
}

/// Places lost in a ranking, and the month on a leaf of the calendar.
pub fn loss(ink: &gdk::RGBA) -> gdk::RGBA {
    if is_light(ink) { gdk::RGBA::new(1.0, 0.36, 0.34, 1.0) } else { gdk::RGBA::new(0.7, 0.06, 0.06, 1.0) }
}

/// A frame in whole pixels, measured from the leading edge.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Frame {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl Frame {
    pub fn new(x: i32, y: i32, width: i32, height: i32) -> Self {
        Self { x, y, width, height }
    }

    pub fn square(x: i32, y: i32, side: i32) -> Self {
        Self::new(x, y, side, side)
    }

    /// The same frame from the left edge of a widget `width` wide.
    pub fn mirrored(self, width: i32, is_reversed: bool) -> Self {
        if is_reversed { Self { x: width - self.x - self.width, ..self } } else { self }
    }
}

/// A widget's drawing under way.
pub struct Ink<'a> {
    pub snapshot: &'a gtk::Snapshot,
    pub widget: &'a gtk::Widget,
    width: i32,
    is_reversed: bool,
}

impl<'a> Ink<'a> {
    pub fn new(snapshot: &'a gtk::Snapshot, widget: &'a gtk::Widget) -> Self {
        Self { snapshot, widget, width: widget.width(), is_reversed: is_reversed(widget) }
    }

    pub fn rect(&self, frame: Frame) -> graphene::Rect {
        let frame = frame.mirrored(self.width, self.is_reversed);
        graphene::Rect::new(frame.x as f32, frame.y as f32, frame.width as f32, frame.height as f32)
    }

    /// `frame` with corners of `radius` points, as round as the theme has them.
    pub fn rounded(&self, frame: Frame, radius: f64) -> gsk::RoundedRect {
        let most = f64::from(frame.width.min(frame.height)) / 2.0;
        gsk::RoundedRect::from_rect(self.rect(frame), (radius * ui_scale::corners() * ui_scale::current()).min(most) as f32)
    }

    pub fn fill(&self, frame: Frame, radius: f64, colour: &gdk::RGBA) {
        self.snapshot.push_rounded_clip(&self.rounded(frame, radius));
        self.snapshot.append_color(colour, &self.rect(frame));
        self.snapshot.pop();
    }

    /// Puts words down with their top at `y`, in the `width` pixels from `x`
    /// they were set in.
    pub fn words(&self, layout: &pango::Layout, x: i32, y: i32, width: i32, colour: &gdk::RGBA) {
        let at = Frame::new(x, y, width, 0).mirrored(self.width, self.is_reversed);
        self.at(at.x as f32, at.y as f32, |snapshot| snapshot.append_layout(layout, colour));
    }

    /// Puts a line of its own length down, `x` being where it begins.
    pub fn plain(&self, layout: &pango::Layout, x: i32, y: i32, colour: &gdk::RGBA) {
        self.words(layout, x, y, layout.pixel_size().0, colour);
    }

    /// Puts a line of its own length in the middle of `width` pixels from `x`.
    pub fn centred(&self, layout: &pango::Layout, x: i32, y: i32, width: i32, colour: &gdk::RGBA) {
        let own = layout.pixel_size().0;
        self.words(layout, x + (width - own) / 2, y, own, colour);
    }

    /// Puts one of Flaccy's glyphs into a square of `side` pixels.
    pub fn glyph(&self, name: &'static str, x: i32, y: i32, side: i32, colour: &gdk::RGBA) {
        let at = Frame::square(x, y, side).mirrored(self.width, self.is_reversed);
        let glyph = self.glyph_of(name, side);
        self.at(at.x as f32, at.y as f32, |snapshot| glyph.snapshot_symbolic(snapshot, f64::from(side), f64::from(side), &[*colour]));
    }

    fn glyph_of(&self, name: &'static str, side: i32) -> gtk::IconPaintable {
        let scale = self.widget.scale_factor();
        GLYPHS.with_borrow_mut(|glyphs| {
            glyphs
                .entry((name, side, scale))
                .or_insert_with(|| {
                    gtk::IconTheme::for_display(&self.widget.display()).lookup_icon(name, &[], side, scale, gtk::TextDirection::Ltr, gtk::IconLookupFlags::empty())
                })
                .clone()
        })
    }

    fn at(&self, x: f32, y: f32, draw: impl FnOnce(&gtk::Snapshot)) {
        self.snapshot.save();
        self.snapshot.translate(&graphene::Point::new(x, y));
        draw(self.snapshot);
        self.snapshot.restore();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_frame_stands_as_far_from_the_right_edge_as_it_did_from_the_left() {
        let frame = Frame::new(10, 4, 30, 20);
        assert_eq!(frame.mirrored(100, false), frame);
        assert_eq!(frame.mirrored(100, true), Frame::new(60, 4, 30, 20));
        assert_eq!(frame.mirrored(100, true).mirrored(100, true), frame);
    }

    #[test]
    fn marks_are_deeper_on_a_light_page() {
        assert!(is_light(&WHITE) && !is_light(&BLACK));
        assert!(gain(&BLACK).green() < gain(&WHITE).green());
        assert!(loss(&BLACK).red() < loss(&WHITE).red());
    }
}
