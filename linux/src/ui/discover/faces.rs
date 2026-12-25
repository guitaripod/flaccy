//! What Discover's tiles show: an album on a shelf or a wall, an album on a
//! line of its own, and a door to a prize or a decade.

use super::deeds::Heard;
use super::art::Art;
use super::ink::{self, px, Font, Frame, Ink, BLACK, WHITE};
use super::marks;
use super::scene::AlbumLook;
use super::tile::{Corner, Face, Job, State, Tile};
use crate::discover::Covers;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::shelves::{Door, Leads};
use flaccy_shared::discover::world::World;
use gtk::prelude::*;
use gtk::pango::Weight;
use std::rc::Rc;

/// How large the round buttons in the corners are, and what is around them, in
/// points.
const BUTTON: f64 = 30.0;
const BETWEEN: f64 = 6.0;
const INSET: f64 = 8.0;
const UNDER_COVER: f64 = 9.0;
/// How much weaker than a page's words its second lines are.
const SECOND: f32 = 0.6;

const TITLE: Font = Font::new(13.0, Weight::Semibold);
const LINE: Font = Font::new(12.0, Weight::Normal);
const RANK: Font = Font::digits(20.0, Weight::Bold);
const MOVED: Font = Font::digits(10.5, Weight::Semibold);

/// An album on a shelf or a wall: its cover with the critics' score, and under
/// it who and what, with its place where the shelf is a ranking.
pub struct CardFace {
    look: AlbumLook,
    art: Rc<Art>,
}

impl CardFace {
    pub fn new(look: AlbumLook) -> Rc<Self> {
        Rc::new(Self { art: Art::new(Rc::clone(&look.album)), look })
    }

    /// How tall a card with a cover `side` pixels wide is.
    pub fn tall(widget: &gtk::Widget, side: i32) -> i32 {
        side + px(UNDER_COVER) + TITLE.height(widget) + 2 * LINE.height(widget) + 2 * px(1.0)
    }

    /// Draws the place in the ranking and how it moved, and answers how far in
    /// the words beside them begin.
    fn paint_rank(&self, ink: &Ink, side: i32, top: i32) -> i32 {
        if self.look.rank == 0 {
            return 0;
        }
        let page = ink.widget.color();
        let rank = ink::line(ink.widget, &self.look.rank.to_string(), RANK);
        let moved = marks::moved(self.look.moved, &page).map(|(mark, colour)| (ink::line(ink.widget, &mark, MOVED), colour));
        let widest = rank.pixel_size().0.max(moved.as_ref().map_or(0, |(mark, _)| mark.pixel_size().0)).max(px(20.0));
        let column = widest.min((f64::from(side) * 0.26) as i32);
        ink.centred(&rank, 0, top - px(4.0), column, &page);
        if let Some((mark, colour)) = moved {
            ink.centred(&mark, 0, top - px(5.0) + rank.pixel_size().1, column, &colour);
        }
        column + px(8.0)
    }
}

impl Face for CardFace {
    fn height(&self, tile: &gtk::Widget, width: i32) -> i32 {
        Self::tall(tile, width)
    }

    fn lift(&self) -> f64 {
        3.0
    }

    fn paint(&self, ink: &Ink, state: &State) {
        let (side, page) = (state.width, ink.widget.color());
        self.art.paint(ink, Frame::square(0, 0, side), 10.0, Some(state.hover));
        marks::paint_badge(ink, self.look.album.score, px(INSET), side - px(INSET) - px(marks::BADGE));
        let mut y = side + px(UNDER_COVER);
        let start = self.paint_rank(ink, side, y);
        let room = side - start;
        let line = if self.look.words.is_about_them { ink::accent() } else { page.with_alpha(SECOND) };
        for (words, font, colour) in [(&self.look.words.title, TITLE, page), (&self.look.words.artist, LINE, page.with_alpha(SECOND)), (&self.look.words.line, LINE, line)] {
            let set = ink::set(ink.widget, words, font, room, 1);
            ink.words(&set, start, y, room, &colour);
            y += font.height(ink.widget) + px(1.0);
        }
    }

    fn corners(&self, _tile: &gtk::Widget, state: &State) -> [Option<Corner>; 2] {
        let job = Job::from(self.look.place);
        let size = px(BUTTON);
        let y = state.width - px(INSET) - size;
        let mut x = state.width - px(INSET) - size;
        let own = (state.is_hovered || job == Job::Wanted).then(|| Corner { job, frame: Frame::square(x, y, size), is_on_page: false });
        if own.is_some() {
            x -= size + px(BETWEEN);
        }
        let heard = (self.look.can_be_heard() && (state.is_hovered || state.heard != Heard::No))
            .then(|| Corner { job: if state.heard == Heard::Playing { Job::Pause } else { Job::Hear }, frame: Frame::square(x, y, size), is_on_page: false });
        [own, heard]
    }

    fn wake(&self, covers: &Covers, tile: &Tile, width: i32) {
        self.art.wake(covers, tile, width);
    }

    fn rest(&self) {
        self.art.rest();
    }

    fn spoken(&self) -> String {
        self.look.words.spoken.clone()
    }

    fn cut(&self, tile: &gtk::Widget, width: i32) -> Option<String> {
        let words = &self.look.words;
        let room = if self.look.rank == 0 { width } else { width - px(28.0) };
        let is_cut = |words: &str, font: Font| ink::line(tile, words, font).pixel_size().0 > room;
        (is_cut(&words.title, TITLE) || is_cut(&words.artist, LINE)).then(|| format!("{}\n{}", words.title, words.artist))
    }
}

/// What stands before the cover on a line.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lead {
    Nothing,
    /// Its place in the ranking and how it moved.
    Place,
    /// The day it comes out, as a calendar shows it.
    Leaf,
}

const ROW_TITLE: Font = Font::new(14.0, Weight::Semibold);
const LEAD: Font = Font::digits(19.0, Weight::Bold);
const LEAF_ALONE: Font = Font::new(12.0, Weight::Bold);
const LEAD_WIDTH: f64 = 36.0;
const ROW_COVER: f64 = 48.0;

/// An album on a line of its own: its place or its day, its cover, who and
/// what, and its score beside a button.
pub struct RowFace {
    look: AlbumLook,
    art: Rc<Art>,
    lead: Lead,
}

impl RowFace {
    /// How tall a line is, in points.
    pub const HEIGHT: f64 = flaccy_shared::discover::board::PLACE_HEIGHT;

    pub fn new(look: AlbumLook, lead: Lead) -> Rc<Self> {
        Rc::new(Self { art: Art::new(Rc::clone(&look.album)), look, lead })
    }

    /// How far in the cover stands.
    fn start(&self) -> i32 {
        if self.lead == Lead::Nothing { 0 } else { px(LEAD_WIDTH + 10.0) }
    }

    fn paint_lead(&self, ink: &Ink, middle: i32) {
        let page = ink.widget.color();
        let (over, font, under) = match self.lead {
            Lead::Nothing => return,
            Lead::Place => (self.look.rank.to_string(), LEAD, marks::moved(self.look.moved, &page)),
            Lead::Leaf => match copy::leaf(&self.look.album.date) {
                Some((month, Some(day))) => (day.to_string(), LEAD, Some((month.to_uppercase(), ink::loss(&page)))),
                Some((month, None)) => (month.to_string(), LEAF_ALONE, None),
                None => (self.look.album.date.chars().take(4).collect(), LEAF_ALONE, None),
            },
        };
        let over = ink::line(ink.widget, &over, font);
        let under = under.map(|(words, colour)| (ink::line(ink.widget, &words, MOVED), colour));
        let tall = over.pixel_size().1;
        let both = tall + under.as_ref().map_or(0, |(words, _)| words.pixel_size().1 - px(3.0));
        let top = middle - both / 2;
        ink.centred(&over, 0, top, px(LEAD_WIDTH), &page);
        if let Some((words, colour)) = under {
            ink.centred(&words, 0, top + tall - px(3.0), px(LEAD_WIDTH), &colour);
        }
    }

    /// The line under the title: the artist, and why the album is here where
    /// nothing stands before the cover to say it.
    fn under(&self) -> String {
        let words = &self.look.words;
        if self.lead == Lead::Nothing { copy::joined([words.artist.clone(), words.line.clone()]) } else { words.artist.clone() }
    }
}

impl Face for RowFace {
    fn height(&self, _tile: &gtk::Widget, _width: i32) -> i32 {
        px(Self::HEIGHT)
    }

    fn paint(&self, ink: &Ink, state: &State) {
        let (page, middle, cover) = (ink.widget.color(), state.height / 2, px(ROW_COVER));
        if state.hover > 0.0 {
            let wash = Frame::new(-px(8.0), px(2.0), state.width + 2 * px(8.0), state.height - 2 * px(2.0));
            ink.fill(wash, 10.0, &page.with_alpha(0.07 * state.hover as f32));
        }
        self.paint_lead(ink, middle);
        let start = self.start();
        self.art.paint(ink, Frame::square(start, middle - cover / 2, cover), 6.0, None);
        let (button, mark) = (px(BUTTON), marks::badge_width(ink.widget, self.look.album.score));
        let badge = state.width - button - px(10.0) - mark;
        marks::paint_badge(ink, self.look.album.score, badge, middle - px(marks::BADGE) / 2);
        let words = start + cover + px(12.0);
        let room = badge - words - if mark > 0 { px(10.0) } else { 0 };
        let title = ink::set(ink.widget, &self.look.words.title, ROW_TITLE, room, 1);
        ink.words(&title, words, middle - ROW_TITLE.height(ink.widget), room, &page);
        let artist = ink::set(ink.widget, &self.under(), LINE, room, 1);
        ink.words(&artist, words, middle + px(1.0), room, &page.with_alpha(SECOND));
    }

    fn corners(&self, _tile: &gtk::Widget, state: &State) -> [Option<Corner>; 2] {
        let size = px(BUTTON);
        let y = (state.height - size) / 2;
        let own = Corner { job: Job::from(self.look.place), frame: Frame::square(state.width - size, y, size), is_on_page: true };
        let over_cover = self.start() + (px(ROW_COVER) - size) / 2;
        let heard = (self.look.can_be_heard() && (state.is_hovered || state.heard != Heard::No))
            .then(|| Corner { job: if state.heard == Heard::Playing { Job::Pause } else { Job::Hear }, frame: Frame::square(over_cover, y, size), is_on_page: false });
        [Some(own), heard]
    }

    fn wake(&self, covers: &Covers, tile: &Tile, _width: i32) {
        self.art.wake(covers, tile, px(ROW_COVER));
    }

    fn rest(&self) {
        self.art.rest();
    }

    fn spoken(&self) -> String {
        self.look.words.spoken.clone()
    }

    fn cut(&self, _tile: &gtk::Widget, _width: i32) -> Option<String> {
        Some(format!("{}\n{}", self.look.words.title, self.under()))
    }
}

/// A door to a prize or a decade: four of its covers, and for a decade its
/// years written over them.
pub struct DoorFace {
    arts: Vec<Rc<Art>>,
    /// The first year of a decade.
    years: Option<i32>,
    title: String,
    line: String,
    is_about_them: bool,
}

impl DoorFace {
    pub fn new(door: &Door, world: &World) -> Rc<Self> {
        Rc::new(Self {
            arts: door.covers.iter().map(|album| Art::new(Rc::new(world.album(*album).clone()))).collect(),
            years: match door.leads {
                Leads::Decade(first) => Some(first),
                Leads::Prize(_) => None,
            },
            title: copy::door_title(door.leads, world),
            line: copy::door_line(door),
            is_about_them: door.owned > 0,
        })
    }

    /// How tall a door `side` pixels wide is: a name on two lines and how many
    /// albums there are.
    pub fn tall(widget: &gtk::Widget, side: i32) -> i32 {
        side + px(UNDER_COVER) + 2 * TITLE.height(widget) + px(2.0) + LINE.height(widget)
    }

    fn paint_covers(&self, ink: &Ink, side: i32) {
        let half = side - side / 2;
        for at in 0..4 {
            let Some(art) = self.arts.get(at % self.arts.len().max(1)) else { break };
            art.paint(ink, Frame::square((at as i32 % 2) * (side - half), (at as i32 / 2) * (side - half), half), 0.0, None);
        }
    }
}

impl Face for DoorFace {
    fn height(&self, tile: &gtk::Widget, width: i32) -> i32 {
        Self::tall(tile, width)
    }

    fn paint(&self, ink: &Ink, state: &State) {
        let (side, page) = (state.width, ink.widget.color());
        let whole = Frame::square(0, 0, side);
        ink.snapshot.push_opacity(1.0 - 0.1 * state.hover);
        ink.snapshot.push_rounded_clip(&ink.rounded(whole, 12.0));
        self.paint_covers(ink, side);
        if let Some(years) = self.years {
            ink.snapshot.append_color(&BLACK.with_alpha(0.42), &ink.rect(whole));
            let size = (f64::from(side) * 0.25 / crate::ui::ui_scale::current()).round();
            let years = ink::line(ink.widget, &years.to_string(), Font::new(size, Weight::Heavy));
            ink.centred(&years, 0, (side - years.pixel_size().1) / 2, side, &WHITE);
        }
        ink.snapshot.pop();
        ink.snapshot.pop();
        let mut y = side + px(UNDER_COVER);
        let title = ink::set(ink.widget, &self.title, TITLE, side, 2);
        ink.words(&title, 0, y, side, &page);
        y += title.pixel_size().1 + px(2.0);
        let line = ink::set(ink.widget, &self.line, LINE, side, 1);
        ink.words(&line, 0, y, side, &if self.is_about_them { ink::accent() } else { page.with_alpha(SECOND) });
    }

    fn wake(&self, covers: &Covers, tile: &Tile, width: i32) {
        for art in &self.arts {
            art.wake(covers, tile, width / 2);
        }
    }

    fn rest(&self) {
        self.arts.iter().for_each(|art| art.rest());
    }

    fn spoken(&self) -> String {
        format!("{}, {}", self.title, self.line)
    }
}
