//! Paints one moment of the floating lyrics with Cairo and Pango. Mirrors
//! `Features/FloatingLyrics/FloatingLyricsPainter.swift`: the same layout, sizes
//! and strengths, measured in the layout's own pixels.

use crate::lyric_share::Cover;
use cairo::{Context, Format, ImageSurface, RadialGradient};
use flaccy_shared::lyrics::{FloatingLayout, FloatingMoment, FloatingScene, FloatingTimeline};
use gtk::pango;
use std::collections::HashMap;
use std::f64::consts::{FRAC_PI_2, PI};
use std::sync::Arc;

const FAMILY: &str = "Inter Display, Inter, Cantarell, Adwaita Sans, Noto Sans, sans-serif";
const ROOM: f64 = FloatingLayout::WIDTH - FloatingLayout::SIDE * 2.0;
const LINE_GAP: f64 = 12.0;
/// A window flatter than this shows a song's name beside its cover.
const FLAT: f64 = 480.0;
/// How faint the ground may get before the words need a shadow of their own.
const SHADOW_BELOW: f64 = 0.75;

pub type Light = (f64, f64, f64);

/// Everything the floating lyrics show over one song.
#[derive(Clone)]
pub struct Film {
    pub title: String,
    pub artist: String,
    /// Why there are no words to follow.
    pub note: Option<String>,
    pub cover: Option<Arc<Cover>>,
    /// The two lights of the cover.
    pub lights: [Light; 2],
    pub timeline: FloatingTimeline,
}

struct Text {
    layout: pango::Layout,
    height: f64,
}

/// Draws one film into a window of one size.
pub struct Painter {
    film: Film,
    height: f64,
    scale: f64,
    context: pango::Context,
    lines: Vec<Text>,
    quiet: Vec<bool>,
    layout: FloatingLayout,
    pictures: HashMap<usize, ImageSurface>,
    card: Option<ImageSurface>,
    shadow: bool,
}

impl Painter {
    /// A painter for a window of `width` by `height` real pixels over a ground
    /// this solid.
    pub fn new(film: Film, width: i32, height: i32, ground: f64) -> Self {
        let scale = f64::from(width.max(1)) / FloatingLayout::WIDTH;
        let height = f64::from(height.max(1)) / scale;
        let context = pango::prelude::FontMapExt::create_context(&pangocairo::FontMap::new());
        let mut painter = Self {
            height,
            scale,
            context,
            lines: Vec::new(),
            quiet: Vec::new(),
            layout: FloatingLayout::default(),
            pictures: HashMap::new(),
            card: None,
            shadow: ground < SHADOW_BELOW,
            film,
        };
        painter.measure();
        painter
    }

    pub fn film(&self) -> &Film {
        &self.film
    }

    fn measure(&mut self) {
        let Some(document) = self.film.timeline.document.as_ref() else { return };
        let tallest = FloatingLayout::tallest(self.height);
        self.lines = document
            .lines
            .iter()
            .map(|line| {
                let words = if line.is_interlude() { "• • •" } else { &line.text };
                self.fitted(words, &FloatingLayout::SIZES, tallest, ROOM, pango::Alignment::Center)
            })
            .collect();
        self.quiet = document.lines.iter().map(|line| line.background).collect();
        self.layout = FloatingLayout::new(self.lines.iter().map(|line| line.height).collect(), self.height);
    }

    /// Draws `moment` over the whole window, its ground `ground` solid.
    pub fn paint(&mut self, cr: &Context, moment: &FloatingMoment, ground: f64) {
        cr.set_operator(cairo::Operator::Source);
        cr.set_source_rgba(0.0, 0.0, 0.0, 0.0);
        let _ = cr.paint();
        cr.set_operator(cairo::Operator::Over);
        let _ = cr.save();
        cr.scale(self.scale, self.scale);
        rounded(cr, 0.0, 0.0, FloatingLayout::WIDTH, self.height, self.corner());
        cr.clip();
        self.paint_ground(cr, ground);
        self.paint_moment(cr, moment);
        let _ = cr.restore();
    }

    fn corner(&self) -> f64 {
        (14.0 / self.scale).min(self.height / 4.0).min(40.0)
    }

    fn paint_ground(&self, cr: &Context, ground: f64) {
        if ground <= 0.0 {
            return;
        }
        cr.push_group();
        cr.set_source_rgb(0.035, 0.035, 0.055);
        let _ = cr.paint();
        let spots = [(0.55, 0.2, 0.05), (0.4, 0.85, 1.0)];
        for ((red, green, blue), (share, x, y)) in self.film.lights.iter().copied().zip(spots) {
            let (x, y) = (FloatingLayout::WIDTH * x, self.height * y);
            let fade = RadialGradient::new(x, y, 0.0, x, y, FloatingLayout::WIDTH * 0.7);
            fade.add_color_stop_rgba(0.0, red, green, blue, share);
            fade.add_color_stop_rgba(0.45, red, green, blue, share * 0.35);
            fade.add_color_stop_rgba(1.0, red, green, blue, 0.0);
            let _ = cr.set_source(&fade);
            let _ = cr.paint();
        }
        let _ = cr.pop_group_to_source();
        let _ = cr.paint_with_alpha(ground);
    }

    fn paint_moment(&mut self, cr: &Context, moment: &FloatingMoment) {
        let share = FloatingLayout::eased(moment.share);
        match (&moment.before, &moment.now) {
            (None | Some(FloatingScene::Card), FloatingScene::Card) => self.paint_card(cr, 1.0),
            (None, now) => self.paint_words(cr, now, now, 1.0, 1.0),
            (Some(FloatingScene::Card), now) => {
                self.paint_card(cr, 1.0 - share);
                self.paint_words(cr, now, now, 1.0, share);
            }
            (Some(before), FloatingScene::Card) => {
                self.paint_words(cr, before, before, 1.0, 1.0 - share);
                self.paint_card(cr, share);
            }
            (Some(before), now) => self.paint_words(cr, before, now, share, 1.0),
        }
    }

    fn paint_words(&mut self, cr: &Context, before: &FloatingScene, now: &FloatingScene, share: f64, strength: f64) {
        let (FloatingScene::Words { primary: old_primary, sung: old_sung }, FloatingScene::Words { primary, sung }) = (before, now) else {
            return;
        };
        let (start, end) = (self.layout.offset(*old_primary), self.layout.offset(*primary));
        let offset = start + (end - start) * share;
        let seen = self.layout.visible(offset);
        for index in seen.clone() {
            let old = self.layout.strength(index, old_sung, *old_primary, offset);
            let new = self.layout.strength(index, sung, *primary, offset);
            let quiet = if self.quiet[index] { 0.8 } else { 1.0 };
            let alpha = (old + (new - old) * share) * strength * quiet;
            if alpha <= 0.01 {
                continue;
            }
            let top = ((self.layout.tops[index] - offset) * self.scale).round() / self.scale;
            if let Some(picture) = self.picture(index) {
                put(cr, &picture, FloatingLayout::SIDE, top, self.scale, alpha);
            }
        }
        self.pictures.retain(|index, _| seen.contains(index));
    }

    /// A line's own picture, kept for as long as the line is in sight.
    fn picture(&mut self, index: usize) -> Option<ImageSurface> {
        if let Some(made) = self.pictures.get(&index) {
            return Some(made.clone());
        }
        let line = self.lines.get(index)?;
        let made = self.drawn(ROOM, line.height, |cr| self.write(cr, line, 0.0, 0.0, 1.0))?;
        self.pictures.insert(index, made.clone());
        Some(made)
    }

    fn paint_card(&mut self, cr: &Context, strength: f64) {
        if self.card.is_none() {
            self.card = self.drawn(FloatingLayout::WIDTH, self.height, |cr| {
                if self.height < FLAT {
                    self.draw_flat_card(cr);
                } else {
                    self.draw_tall_card(cr);
                }
            });
        }
        if let Some(card) = &self.card {
            put(cr, card, 0.0, 0.0, self.scale, strength);
        }
    }

    fn draw_tall_card(&self, cr: &Context) {
        let side = if self.film.cover.is_some() { self.height * 0.375 } else { 0.0 };
        let gap = if side > 0.0 { 30.0 } else { 0.0 };
        let center = pango::Alignment::Center;
        let mut lines = vec![
            (self.fitted(&self.film.title, &[84.0, 68.0, 54.0], self.height / 4.0, ROOM, center), 1.0),
            (self.written(&self.film.artist, 56.0, pango::Weight::Medium, ROOM, center, Some(1)), 0.72),
        ];
        if let Some(note) = &self.film.note {
            lines.push((self.written(note, 44.0, pango::Weight::Medium, ROOM, center, Some(2)), 0.6));
        }
        let mut top = ((self.height - side - gap - stacked(&lines)) / 2.0).max(24.0);
        if let Some(cover) = &self.film.cover {
            draw_cover(cr, cover, (FloatingLayout::WIDTH - side) / 2.0, top, side);
            top += side + gap;
        }
        self.write_all(cr, &lines, FloatingLayout::SIDE, top);
    }

    fn draw_flat_card(&self, cr: &Context) {
        let side = if self.film.cover.is_some() { self.height * 0.7 } else { 0.0 };
        let start = FloatingLayout::SIDE + side + if side > 0.0 { 44.0 } else { 0.0 };
        let width = FloatingLayout::WIDTH - start - FloatingLayout::SIDE;
        let left = pango::Alignment::Left;
        let roomy = self.height > 260.0;
        let mut lines = vec![
            (self.fitted(&self.film.title, &[72.0, 56.0, 44.0], self.height * 0.45, width, left), 1.0),
            (self.written(&self.film.artist, if roomy { 48.0 } else { 38.0 }, pango::Weight::Medium, width, left, Some(1)), 0.72),
        ];
        if let Some(note) = self.film.note.as_ref().filter(|_| roomy) {
            lines.push((self.written(note, 36.0, pango::Weight::Medium, width, left, Some(1)), 0.6));
        }
        if let Some(cover) = &self.film.cover {
            draw_cover(cr, cover, FloatingLayout::SIDE, (self.height - side) / 2.0, side);
        }
        self.write_all(cr, &lines, start, ((self.height - stacked(&lines)) / 2.0).max(8.0));
    }

    fn write_all(&self, cr: &Context, lines: &[(Text, f64)], x: f64, top: f64) {
        let mut top = top;
        for (text, strength) in lines {
            self.write(cr, text, x, top, *strength);
            top += text.height + LINE_GAP;
        }
    }

    fn write(&self, cr: &Context, text: &Text, x: f64, y: f64, strength: f64) {
        pangocairo::functions::update_layout(cr, &text.layout);
        if self.shadow {
            for (dx, dy) in [(-2.0, 0.0), (2.0, 0.0), (0.0, -2.0), (0.0, 2.0), (3.0, 3.0)] {
                cr.move_to(x + dx, y + dy);
                cr.set_source_rgba(0.0, 0.0, 0.0, 0.45 * strength);
                pangocairo::functions::show_layout(cr, &text.layout);
            }
        }
        cr.move_to(x, y);
        cr.set_source_rgba(1.0, 1.0, 1.0, strength);
        pangocairo::functions::show_layout(cr, &text.layout);
    }

    /// `text` in the largest of `sizes` that keeps it within `height`.
    fn fitted(&self, text: &str, sizes: &[f64], height: f64, width: f64, alignment: pango::Alignment) -> Text {
        let smallest = sizes.last().copied().unwrap_or(50.0);
        sizes
            .iter()
            .map(|size| self.written(text, *size, pango::Weight::Bold, width, alignment, None))
            .find(|made| made.height <= height)
            .unwrap_or_else(|| {
                let rows = (height / (smallest * 1.3)).floor().max(1.0) as i32;
                self.written(text, smallest, pango::Weight::Bold, width, alignment, Some(rows))
            })
    }

    /// `text` on at most `rows` rows, or on as many as it takes.
    fn written(&self, text: &str, size: f64, weight: pango::Weight, width: f64, alignment: pango::Alignment, rows: Option<i32>) -> Text {
        let mut description = pango::FontDescription::new();
        description.set_family(FAMILY);
        description.set_weight(weight);
        description.set_absolute_size(size * f64::from(pango::SCALE));
        let layout = pango::Layout::new(&self.context);
        layout.set_font_description(Some(&description));
        layout.set_auto_dir(true);
        layout.set_wrap(pango::WrapMode::WordChar);
        layout.set_width((width * f64::from(pango::SCALE)) as i32);
        layout.set_alignment(alignment);
        if let Some(rows) = rows {
            layout.set_height(-rows);
            layout.set_ellipsize(pango::EllipsizeMode::End);
        }
        layout.set_text(text);
        crate::korean_lines::keep_words_whole(&layout);
        let height = (f64::from(layout.size().1) / f64::from(pango::SCALE)).ceil();
        Text { layout, height }
    }

    /// A picture of a part of the window, at the window's own sharpness.
    fn drawn(&self, width: f64, height: f64, draw: impl FnOnce(&Context)) -> Option<ImageSurface> {
        let (across, down) = ((width * self.scale).ceil().max(1.0), (height * self.scale).ceil().max(1.0));
        let surface = ImageSurface::create(Format::ARgb32, across as i32, down as i32).ok()?;
        let cr = Context::new(&surface).ok()?;
        cr.scale(self.scale, self.scale);
        draw(&cr);
        drop(cr);
        Some(surface)
    }
}

fn stacked(lines: &[(Text, f64)]) -> f64 {
    lines.iter().map(|(text, _)| text.height).sum::<f64>() + LINE_GAP * (lines.len().saturating_sub(1)) as f64
}

/// Puts a picture made at `scale` at a place in the layout's pixels.
fn put(cr: &Context, picture: &ImageSurface, x: f64, y: f64, scale: f64, strength: f64) {
    let _ = cr.save();
    cr.translate(x, y);
    cr.scale(1.0 / scale, 1.0 / scale);
    if cr.set_source_surface(picture, 0.0, 0.0).is_ok() {
        let _ = cr.paint_with_alpha(strength);
    }
    let _ = cr.restore();
}

pub fn rounded(cr: &Context, x: f64, y: f64, width: f64, height: f64, radius: f64) {
    cr.new_sub_path();
    cr.arc(x + width - radius, y + radius, radius, -FRAC_PI_2, 0.0);
    cr.arc(x + width - radius, y + height - radius, radius, 0.0, FRAC_PI_2);
    cr.arc(x + radius, y + height - radius, radius, FRAC_PI_2, PI);
    cr.arc(x + radius, y + radius, radius, PI, PI + FRAC_PI_2);
    cr.close_path();
}

/// Fills a square with the middle of the cover, whatever its shape.
fn draw_cover(cr: &Context, cover: &Cover, x: f64, y: f64, side: f64) {
    let Ok(picture) = ImageSurface::create_for_data(cover.data.clone(), Format::ARgb32, cover.width, cover.height, cover.stride) else {
        return;
    };
    let _ = cr.save();
    rounded(cr, x, y, side, side, side * 0.075);
    cr.clip();
    let (width, height) = (f64::from(cover.width.max(1)), f64::from(cover.height.max(1)));
    let scale = (side / width).max(side / height);
    cr.translate(x + (side - width * scale) / 2.0, y + (side - height * scale) / 2.0);
    cr.scale(scale, scale);
    if cr.set_source_surface(&picture, 0.0, 0.0).is_ok() {
        let _ = cr.paint();
    }
    let _ = cr.restore();
}

/// A colour strong enough to be seen behind white words and never so bright
/// that they are lost on it.
pub fn toned((red, green, blue): (u8, u8, u8)) -> Light {
    let (red, green, blue) = (f64::from(red) / 255.0, f64::from(green) / 255.0, f64::from(blue) / 255.0);
    let most = red.max(green).max(blue);
    let span = most - red.min(green).min(blue);
    let hue = if span <= 0.0 {
        0.0
    } else if most == red {
        ((green - blue) / span).rem_euclid(6.0) / 6.0
    } else if most == green {
        ((blue - red) / span + 2.0) / 6.0
    } else {
        ((red - green) / span + 4.0) / 6.0
    };
    let saturation = if most > 0.0 { span / most } else { 0.0 };
    let (red, green, blue) = crate::palette::hsb_to_rgb(hue, saturation.min(0.85), most.clamp(0.35, 0.7));
    (f64::from(red) / 255.0, f64::from(green) / 255.0, f64::from(blue) / 255.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use flaccy_shared::lyrics::{Document, RawLine};

    fn film(words: &[(f64, &str)]) -> Film {
        let lines = words
            .iter()
            .map(|(start, text)| RawLine { start: *start, end: None, text: (*text).into(), words: Vec::new() })
            .collect();
        Film {
            title: "Harbour Lights".into(),
            artist: "Meridian Wolde".into(),
            note: None,
            cover: None,
            lights: [toned((200, 60, 40)), toned((30, 60, 220))],
            timeline: FloatingTimeline { document: Some(Document::resolve(lines, None, false)), offset: 0.0 },
        }
    }

    /// The picture of a moment, also written to the folder
    /// `FLACCY_SNAPSHOT_DIR` names for whoever wants to look.
    fn shot(film: Film, width: i32, height: i32, ground: f64, at: f64, name: &str) -> Vec<u8> {
        let moment = film.timeline.moment(at);
        let mut painter = Painter::new(film, width, height, ground);
        let mut surface = ImageSurface::create(Format::ARgb32, width, height).unwrap();
        painter.paint(&Context::new(&surface).unwrap(), &moment, ground);
        if let Ok(folder) = std::env::var("FLACCY_SNAPSHOT_DIR") {
            let mut file = std::fs::File::create(format!("{folder}/floating-{name}.png")).unwrap();
            surface.write_to_png(&mut file).unwrap();
        }
        let picture = surface.data().unwrap().to_vec();
        picture
    }

    fn brightest(picture: &[u8], rows: std::ops::Range<usize>, width: usize) -> u8 {
        picture[rows.start * width * 4..rows.end * width * 4].chunks_exact(4).map(|pixel| pixel[1]).max().unwrap_or(0)
    }

    #[test]
    fn the_sung_line_is_the_brightest() {
        let song = film(&[(1.0, "The harbour lights are calling"), (5.0, "And every boat is home"), (9.0, "We sing until the morning")]);
        let picture = shot(song, 920, 300, 0.9, 6.0, "words");
        assert!(brightest(&picture, 110..190, 920) > 240);
        assert!(brightest(&picture, 240..300, 920) < 190);
    }

    #[test]
    fn a_song_without_words_shows_its_name_in_every_shape() {
        for (width, height, name) in [(920, 300, "card-flat"), (640, 360, "card-tall"), (440, 128, "card-small")] {
            let mut song = film(&[]);
            song.note = Some("No lyrics for this one".into());
            let picture = shot(song, width, height, 0.9, 0.0, name);
            assert!(brightest(&picture, 0..height as usize, width as usize) > 240, "{name}");
        }
    }

    #[test]
    fn without_a_ground_only_the_words_are_there() {
        let picture = shot(film(&[(1.0, "Home")]), 920, 300, 0.0, 2.0, "bare");
        assert_eq!(&picture[(20 * 920 + 20) * 4..(20 * 920 + 21) * 4], &[0, 0, 0, 0]);
        assert!(brightest(&picture, 0..300, 920) > 240);
    }

    #[test]
    fn a_long_line_stays_in_the_window() {
        let words = "A line that goes on and on for as long as anybody could possibly sing it without drawing another breath, and then some more";
        for height in [64, 150, 400] {
            let song = film(&[(1.0, words), (9.0, "Short")]);
            let painter = Painter::new(song, 460, height, 0.9);
            assert!(painter.lines[0].height <= painter.height, "{height}");
        }
    }

    #[test]
    fn colours_stay_dark_enough_for_white_words() {
        for colour in [(255, 255, 255), (0, 0, 0), (255, 240, 0), (20, 200, 120)] {
            let (red, green, blue) = toned(colour);
            let most = red.max(green).max(blue);
            assert!((0.34..=0.71).contains(&most), "{colour:?}");
        }
    }
}
