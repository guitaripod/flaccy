//! What the critics said of an album as Discover draws it, on a capsule, at the
//! head of a page and publication by publication; and how a place in a ranking
//! moved.

use super::ink::{self, Font, Frame, Ink, BLACK, WHITE, YELLOW};
use flaccy_shared::discover::shelves::Move;
use flaccy_shared::discover::words::{self, Verdict};
use gtk::{gdk, pango};

/// How tall the capsule of a score is, in points.
pub const BADGE: f64 = 20.0;
pub const STAR: &str = "flaccy-wantlist-symbolic";

const DIGITS: Font = Font::digits(11.5, pango::Weight::Bold);

/// How wide the capsule of a score is, 0 for an album nobody reviewed.
pub fn badge_width(widget: &gtk::Widget, score: u32) -> i32 {
    if score == 0 { 0 } else { ink::line(widget, &score.to_string(), DIGITS).pixel_size().0 + ink::px(26.0) }
}

/// What the critics gave an album out of 100, on a small dark capsule.
pub fn paint_badge(ink: &Ink, score: u32, x: i32, y: i32) {
    if score == 0 {
        return;
    }
    let digits = ink::line(ink.widget, &score.to_string(), DIGITS);
    let (wide, tall) = digits.pixel_size();
    let height = ink::px(BADGE);
    ink.fill(Frame::new(x, y, wide + ink::px(26.0), height), 6.0, &BLACK.with_alpha(0.66));
    let star = ink::px(10.5);
    ink.glyph(STAR, x + ink::px(6.0), y + (height - star) / 2, star, &YELLOW);
    ink.plain(&digits, x + ink::px(19.5), y + (height - tall) / 2, &WHITE);
}

/// The mark of how a place moved and its colour, none where nothing is said.
pub fn moved(moved: Move, page: &gdk::RGBA) -> Option<(String, gdk::RGBA)> {
    let colour = match moved {
        Move::Unsaid => return None,
        Move::Same => page.with_alpha(0.35),
        Move::New => ink::accent(),
        Move::Up(_) => ink::gain(page),
        Move::Down(_) => ink::loss(page),
    };
    Some((words::mark(moved), colour))
}

const SCORE: Font = Font::digits(30.0, pango::Weight::Bold);
const REVIEWS: Font = Font::new(12.0, pango::Weight::Medium);
const VERDICT_BY: Font = Font::new(13.0, pango::Weight::Normal);
const VERDICT_SAID: Font = Font::digits(12.5, pango::Weight::Semibold);

/// How tall a line of what one publication gave an album is, in points.
pub const VERDICT: f64 = 23.0;

/// How large the score with its reviews under it is, nothing for an album
/// nobody reviewed.
pub fn score_size(widget: &gtk::Widget, score: u32, reviews: &str) -> (i32, i32) {
    if score == 0 {
        return (0, 0);
    }
    let digits = ink::line(widget, &score.to_string(), SCORE).pixel_size().0;
    let words = ink::line(widget, reviews, REVIEWS).pixel_size().0;
    ((ink::px(24.0) + digits).max(words), SCORE.height(widget) + REVIEWS.height(widget) - ink::px(2.0))
}

/// The score with a star, and under it how many reviews it stands on, in the
/// colour of the words around it. `is_trailing` sets both against the end of
/// their `width`.
pub fn paint_score(ink: &Ink, score: u32, reviews: &str, at: (i32, i32), width: i32, colour: &gdk::RGBA, is_trailing: bool) {
    if score == 0 {
        return;
    }
    let (x, y) = at;
    let digits = ink::line(ink.widget, &score.to_string(), SCORE);
    let (wide, tall) = digits.pixel_size();
    let end = |own: i32| if is_trailing { x + width - own } else { x };
    let start = end(ink::px(24.0) + wide);
    let star = ink::px(19.0);
    ink.glyph(STAR, start, y + (tall - star) / 2, star, &YELLOW);
    ink.plain(&digits, start + ink::px(24.0), y, colour);
    let words = ink::line(ink.widget, reviews, REVIEWS);
    ink.plain(&words, end(words.pixel_size().0), y + tall - ink::px(2.0), &colour.with_alpha(0.62));
}

/// What the publications gave an album, one to a line in `columns` columns of
/// `lines` lines, over a dark ground.
pub fn paint_verdicts(ink: &Ink, verdicts: &[Verdict], at: (i32, i32), width: i32, lines: usize, columns: usize) {
    let shown = &verdicts[..verdicts.len().min(lines * columns)];
    if shown.is_empty() {
        return;
    }
    let gap = if columns > 1 { ink::px(28.0) } else { 0 };
    let column = (width - gap * (columns as i32 - 1)) / columns as i32;
    let deep = shown.len().div_ceil(columns);
    let tall = VERDICT_BY.height(ink.widget);
    for (place, verdict) in shown.iter().enumerate() {
        let x = at.0 + (place / deep) as i32 * (column + gap);
        let y = at.1 + (place % deep) as i32 * ink::px(VERDICT) + (ink::px(VERDICT) - tall) / 2;
        let said = ink::line(ink.widget, &verdict.said, VERDICT_SAID);
        let own = said.pixel_size().0;
        ink.plain(&said, x + column - own, y, &WHITE);
        let room = column - own - ink::px(10.0);
        let by = ink::set(ink.widget, &verdict.by, VERDICT_BY, room, 1);
        ink.words(&by, x, y, room, &WHITE.with_alpha(0.66));
    }
}
