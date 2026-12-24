//! The parts of an album's page that are made of words: where it stands with
//! the person, what the critics gave it, who made it, where it charted, its
//! honours, its details and its story. A long one folds on a page it shares and
//! is whole in a column of its own.

use super::deeds::Deeds;
use super::ink::px;
use super::states::paragraph;
use crate::ui::artist_page::profile::open_url;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::details::{Review, StoryPart};
use flaccy_shared::discover::words::Line;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// How many reviews and how many lines a folded part shows, in each lane.
const FEWEST_REVIEWS: usize = 6;
const FEWEST_LINES: usize = 8;
const BETWEEN_LANES: f64 = 36.0;
/// How many lines of a story's opening are seen while it is folded, and how
/// many letters it takes to be worth folding.
const OPENING: i32 = 6;
const LONG: usize = 260;
/// How wide a line of the story is at most, however wide the page.
const STORY_WIDTH: f64 = 720.0;

/// How much room a part has.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Room {
    /// Whether it stands in a column of a big window, where nothing needs
    /// folding away.
    pub is_own: bool,
    /// How many lanes its lines are read in.
    pub lanes: usize,
}

/// What a part holds.
#[derive(Clone, Debug, Default, PartialEq)]
pub enum Stock {
    #[default]
    Nothing,
    Words(String),
    Reviews(Vec<Review>),
    Lines(Vec<Line>),
    /// How it begins, what follows, and the address of the article it is from.
    Story(String, Vec<StoryPart>, Option<String>),
}

pub struct Part {
    deeds: Rc<Deeds>,
    root: gtk::Box,
    heading: gtk::Label,
    body: gtk::Box,
    stock: RefCell<(Stock, Room)>,
    is_open: Cell<bool>,
}

impl Part {
    pub fn new(deeds: &Rc<Deeds>) -> Rc<Self> {
        let (root, heading, body) = headed();
        root.set_visible(false);
        Rc::new(Self { deeds: Rc::clone(deeds), root, heading, body, stock: RefCell::default(), is_open: Cell::new(false) })
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    /// Shows what the page knows of it by now. A part with nothing in it takes
    /// no room.
    pub fn show(self: &Rc<Self>, name: &str, stock: Stock, room: Room) {
        self.heading.set_label(name);
        let fresh = (stock, room);
        if *self.stock.borrow() == fresh {
            return;
        }
        *self.stock.borrow_mut() = fresh;
        self.fill();
    }

    fn fill(self: &Rc<Self>) {
        while let Some(old) = self.body.first_child() {
            self.body.remove(&old);
        }
        let (stock, room) = self.stock.borrow().clone();
        self.root.set_visible(stock != Stock::Nothing);
        match stock {
            Stock::Nothing => {}
            Stock::Words(words) => {
                let label = paragraph("discover-said");
                label.set_label(&words);
                self.body.append(&label);
            }
            Stock::Reviews(reviews) => self.stand(&reviews, room, FEWEST_REVIEWS, |_| false, |reviews| self.reviews(reviews)),
            Stock::Lines(lines) => self.stand(&lines, room, FEWEST_LINES, |line| line.is_group, |lines| self.facts(lines)),
            Stock::Story(opening, parts, article) => self.tell(&opening, &parts, article.as_deref(), room),
        }
    }

    /// Stands lines in the lanes there are room for, the first few of them
    /// until the rest is asked for.
    fn stand<T>(self: &Rc<Self>, lines: &[T], room: Room, fewest: usize, names_others: fn(&T) -> bool, lane: impl Fn(&[T]) -> gtk::Widget) {
        let lanes = room.lanes.max(1);
        let can_fold = !room.is_own && lines.len() > fewest * lanes;
        let shown = if can_fold && !self.is_open.get() { &lines[..fewest * lanes] } else { lines };
        let (first, second) = parted(shown, lanes, names_others);
        if lanes > 1 {
            let both = gtk::Grid::builder().column_homogeneous(true).column_spacing(px(BETWEEN_LANES)).build();
            both.attach(&lane(first), 0, 0, 1, 1);
            both.attach(&lane(second), 1, 0, 1, 1);
            self.body.append(&both);
        } else {
            self.body.append(&lane(first));
        }
        if can_fold {
            self.body.append(&self.fold(["Show All", "Show Less"]));
        }
    }

    /// The way to all of a folded part, and back.
    fn fold(self: &Rc<Self>, [open, close]: [&str; 2]) -> gtk::Button {
        let fold = link(if self.is_open.get() { close } else { open }, None);
        let part = Rc::downgrade(self);
        fold.connect_clicked(move |_| {
            if let Some(part) = part.upgrade() {
                part.is_open.set(!part.is_open.get());
                part.fill();
            }
        });
        fold
    }

    fn reviews(&self, reviews: &[Review]) -> gtk::Widget {
        let lane = gtk::Box::builder().orientation(gtk::Orientation::Vertical).valign(gtk::Align::Start).build();
        reviews.iter().for_each(|review| lane.append(&self.review(review)));
        lane.upcast()
    }

    /// A publication's verdict over a line as long as its score. With an
    /// address it opens the review.
    fn review(&self, review: &Review) -> gtk::Widget {
        let by = gtk::Label::builder().label(&review.by).xalign(0.0).hexpand(true).ellipsize(gtk::pango::EllipsizeMode::End).build();
        let said = gtk::Label::builder().label(&review.verdict).css_classes(["discover-verdict"]).build();
        let words = gtk::Box::builder().spacing(px(10.0)).build();
        words.append(&by);
        words.append(&said);
        let body = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(6.0)).build();
        body.append(&words);
        let bar = gtk::ProgressBar::builder().fraction(f64::from(review.score.unwrap_or(0).min(100)) / 100.0).accessible_role(gtk::AccessibleRole::Presentation).build();
        bar.set_opacity(if review.score.is_some() { 1.0 } else { 0.0 });
        body.append(&bar);
        if review.url.is_empty() {
            body.add_css_class("discover-review");
            return body.upcast();
        }
        let button = gtk::Button::builder().child(&body).css_classes(["flat", "discover-review"]).build();
        button.set_tooltip_text(host(&review.url));
        button.update_property(&[gtk::accessible::Property::Label(&format!("{}, {}", review.by, review.verdict))]);
        let (ui, url) = (Rc::clone(&self.deeds.ui), review.url.clone());
        button.connect_clicked(move |_| open_url(&ui, &url));
        button.upcast()
    }

    /// Names with what goes with them, in two columns of which the second is
    /// the wider. A name over others has the whole width.
    fn facts(&self, lines: &[Line]) -> gtk::Widget {
        let grid = gtk::Grid::builder().column_homogeneous(true).row_spacing(px(7.0)).valign(gtk::Align::Start).build();
        for (row, line) in lines.iter().enumerate() {
            let name = self.name(line);
            grid.attach(&name, 0, row as i32, if line.is_group { 7 } else { 3 }, 1);
            if line.is_group {
                name.set_margin_top(if row > 0 { px(9.0) } else { 0 });
                continue;
            }
            name.set_margin_end(px(12.0));
            let value = paragraph("discover-value");
            value.set_label(&line.value);
            value.set_valign(gtk::Align::Start);
            grid.attach(&value, 3, row as i32, 4, 1);
        }
        grid.upcast()
    }

    fn name(&self, line: &Line) -> gtk::Widget {
        let words = paragraph(if line.is_group { "discover-group" } else { "discover-who" });
        words.set_label(&line.name);
        words.set_valign(gtk::Align::Start);
        let Some(artist) = line.artist.clone() else { return words.upcast() };
        let button = gtk::Button::builder().child(&words).halign(gtk::Align::Start).valign(gtk::Align::Start).tooltip_text(copy::GO_TO_ARTIST).css_classes(["flat", "discover-person"]).build();
        let deeds = Rc::clone(&self.deeds);
        button.connect_clicked(move |_| deeds.open_artist_named(&artist, None));
        button.upcast()
    }

    /// The story in its article's words.
    fn tell(self: &Rc<Self>, opening: &str, parts: &[StoryPart], article: Option<&str>, room: Room) {
        let can_fold = !room.is_own && (!parts.is_empty() || opening.chars().count() >= LONG);
        let is_whole = !can_fold || self.is_open.get();
        let story = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(10.0)).build();
        let first = telling("discover-story", opening);
        if !is_whole {
            first.set_lines(OPENING);
            first.set_ellipsize(gtk::pango::EllipsizeMode::End);
        }
        story.append(&first);
        for part in parts.iter().filter(|_| is_whole) {
            let name = telling("discover-chapter", copy::story_part(part.kind));
            name.set_margin_top(px(6.0));
            story.append(&name);
            story.append(&telling("discover-telling", &part.text));
        }
        self.body.append(&adw::Clamp::builder().maximum_size(px(STORY_WIDTH)).tightening_threshold(px(STORY_WIDTH)).halign(gtk::Align::Start).child(&story).build());
        let links = gtk::Box::builder().spacing(px(20.0)).build();
        if can_fold {
            links.append(&self.fold(["Read More", "Show Less"]));
        }
        if let Some(article) = article {
            let read = link("Read on Wikipedia", Some("adw-external-link-symbolic"));
            let (ui, article) = (Rc::clone(&self.deeds.ui), article.to_string());
            read.connect_clicked(move |_| open_url(&ui, &article));
            links.append(&read);
        }
        if links.first_child().is_some() {
            self.body.append(&links);
        }
    }
}

/// A part's place on the page, its name over what it holds.
pub fn headed() -> (gtk::Box, gtk::Label, gtk::Box) {
    let heading = gtk::Label::builder().xalign(0.0).wrap(true).css_classes(["discover-title"]).accessible_role(gtk::AccessibleRole::Heading).build();
    let body = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(10.0)).build();
    let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(10.0)).build();
    root.append(&heading);
    root.append(&body);
    (root, heading, body)
}

/// Words of the story, which can be selected and copied.
fn telling(class: &str, words: &str) -> gtk::Label {
    let label = paragraph(class);
    label.set_label(words);
    label.set_selectable(true);
    label.set_focusable(false);
    label
}

pub fn link(words: &str, icon: Option<&str>) -> gtk::Button {
    let content = gtk::Box::builder().spacing(px(6.0)).build();
    content.append(&gtk::Label::new(Some(words)));
    if let Some(icon) = icon {
        content.append(&gtk::Image::builder().icon_name(icon).pixel_size(px(12.0)).build());
    }
    gtk::Button::builder().child(&content).halign(gtk::Align::Start).css_classes(["flat", "discover-link"]).build()
}

/// The site an address is on, without its "www.".
fn host(address: &str) -> Option<&str> {
    let host = address.split("://").nth(1)?.split(['/', '?', '#']).next()?;
    Some(host.strip_prefix("www.").unwrap_or(host)).filter(|host| !host.is_empty())
}

/// Parts lines over the lanes they are read in, down the first and then down
/// the second. A line that names those under it never ends a lane.
pub fn parted<T>(lines: &[T], lanes: usize, names_others: impl Fn(&T) -> bool) -> (&[T], &[T]) {
    let mut half = if lanes > 1 { lines.len().div_ceil(2) } else { lines.len() };
    if half > 0 && half < lines.len() && names_others(&lines[half - 1]) {
        half -= 1;
    }
    lines.split_at(half)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_over_others_never_ends_a_lane() {
        let lines = ["Musicians", "Ann", "Production", "Bo", "Cy"];
        let is_group = |line: &&str| matches!(*line, "Musicians" | "Production");
        assert_eq!(parted(&lines, 2, is_group), (&lines[..2], &lines[2..]));
        assert_eq!(parted(&lines, 1, is_group), (&lines[..], &lines[5..]));
        assert_eq!(parted(&lines[..4], 2, is_group), (&lines[..2], &lines[2..4]));
        assert_eq!(parted::<&str>(&[], 2, is_group), (&[][..], &[][..]));
    }

    #[test]
    fn an_address_is_known_by_its_site() {
        assert_eq!(host("https://www.pitchfork.com/reviews/albums/1?a=b"), Some("pitchfork.com"));
        assert_eq!(host("https://drownedinsound.com"), Some("drownedinsound.com"));
        assert_eq!(host("nowhere"), None);
    }
}
