//! The head of an album's page: its cover, who made it, what the critics gave
//! it, where it stands with the person, and what can be done with it. On a big
//! window it stays while the columns under it scroll.

use super::art::Art;
use super::buttons::{Actions, HEIGHT};
use super::canvas::Canvas;
use super::deeds::Deeds;
use super::ink::{px, unbroken};
use super::marks;
use super::states::paragraph;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::details::AlbumDetails;
use flaccy_shared::discover::person::Place;
use gtk::prelude::*;
use std::cell::Cell;
use std::rc::Rc;

const GAP: f64 = 26.0;
/// The narrowest pages whose cover is large, and whose buttons stand beside it.
const FOR_LARGE: f64 = 820.0;
const FOR_BUTTONS: f64 = 560.0;

pub struct Header {
    deeds: Rc<Deeds>,
    art: Rc<Art>,
    root: gtk::Box,
    row: gtk::Box,
    words: gtk::Box,
    foot: gtk::Box,
    cover: Canvas,
    facts: gtk::Label,
    genres: gtk::Label,
    standing: gtk::Label,
    score: Canvas,
    actions: Rc<Actions>,
    /// How many reviews the score stands on, as far as is known.
    reviews: Cell<u32>,
    is_narrow: Cell<Option<bool>>,
}

impl Header {
    pub fn new(deeds: &Rc<Deeds>, album: &Rc<Album>) -> Rc<Self> {
        let title = paragraph("discover-name");
        title.set_label(&album.title);
        title.set_lines(2);
        title.set_ellipsize(gtk::pango::EllipsizeMode::End);
        let (facts, genres, standing) = (paragraph("discover-facts"), paragraph("discover-facts"), paragraph("discover-standing"));
        let words = gtk::Box::builder().orientation(gtk::Orientation::Vertical).hexpand(true).spacing(px(3.0)).build();
        words.append(&title);
        words.append(&artist_link(deeds, album));
        for label in [&facts, &genres, &standing] {
            words.append(label);
        }
        let row = gtk::Box::builder().spacing(px(GAP)).build();
        let cover = Canvas::default();
        cover.set_valign(gtk::Align::Start);
        cover.update_property(&[gtk::accessible::Property::Label(&copy::by(&album.title, &album.credit))]);
        let score = Canvas::default();
        score.set_valign(gtk::Align::Start);
        row.append(&cover);
        row.append(&words);
        let actions = Actions::new(deeds, true);
        let foot = gtk::Box::builder().spacing(px(8.0)).build();
        foot.append(actions.widget());
        foot.append(&more(deeds, album));
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).vexpand(false).spacing(px(16.0)).build();
        root.append(&row);
        Rc::new(Self { deeds: Rc::clone(deeds), art: Art::new(Rc::clone(album)), root, row, words, foot, cover, facts, genres, standing, score, actions, reviews: Cell::new(album.reviews), is_narrow: Cell::new(None) })
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    /// Says what plays the album's half minutes here, where the page knows
    /// which song each of them is.
    pub fn on_hear(&self, hear: impl Fn() + 'static) {
        self.actions.on_hear(hear);
    }

    /// Shows what is known by now: `album` as the catalogue has it, once there
    /// is one.
    pub fn show(&self, album: &Album, genres: &str, details: Option<&AlbumDetails>, place: Place) {
        self.facts.set_label(&unbroken(&copy::facts(album, details)));
        self.genres.set_label(&unbroken(genres));
        self.genres.set_visible(!genres.is_empty());
        let standing = copy::standing(place, album.songs);
        self.standing.set_visible(standing.is_some());
        self.standing.set_label(standing.as_deref().unwrap_or_default());
        let critics = details.and_then(|details| details.critics.as_ref()).map_or(0, |critics| critics.count);
        self.reviews.set(critics.max(album.reviews));
        self.show_score();
        self.follow_preview(place);
    }

    pub fn follow_preview(&self, place: Place) {
        let album = self.art.album();
        self.actions.show(album, place, self.deeds.is_heard(album), self.deeds.discover.store.is_to_be_bettered(album));
    }

    /// Stands the head for a page `width` points wide: the smaller the page,
    /// the smaller its cover, and on a narrow one the buttons go under it.
    pub fn stand(&self, width: f64) {
        let side = if width >= FOR_LARGE { 212.0 } else if width >= FOR_BUTTONS { 172.0 } else { 128.0 };
        self.cover.show_cover(&self.art, &self.deeds.discover.covers, px(side), 14.0, Some(0.5));
        self.row.set_spacing(px(if width >= FOR_BUTTONS { GAP } else { 16.0 }));
        self.show_score();
        let is_narrow = width < FOR_BUTTONS;
        if self.is_narrow.replace(Some(is_narrow)) == Some(is_narrow) {
            return;
        }
        for part in [self.foot.upcast_ref::<gtk::Widget>(), self.score.upcast_ref()] {
            if let Some(place) = part.parent().and_downcast::<gtk::Box>() {
                place.remove(part);
            }
        }
        self.foot.set_vexpand(!is_narrow);
        self.foot.set_valign(if is_narrow { gtk::Align::Start } else { gtk::Align::End });
        self.foot.set_margin_top(if is_narrow { 0 } else { px(12.0) });
        self.score.set_halign(if is_narrow { gtk::Align::Start } else { gtk::Align::End });
        if is_narrow {
            self.words.append(&self.score);
            self.root.append(&self.foot);
        } else {
            self.words.append(&self.foot);
            self.row.append(&self.score);
        }
    }

    fn show_score(&self) {
        let (score, reviews) = (self.art.album().score, self.reviews.get() as usize);
        let words = if reviews > 0 { copy::reviews(reviews) } else { String::new() };
        let size = marks::score_size(self.score.upcast_ref(), score, &words);
        let is_trailing = self.is_narrow.get() == Some(false);
        self.score.set_visible(score > 0);
        self.score.update_property(&[gtk::accessible::Property::Label(&format!("critics {score} out of 100, {words}"))]);
        self.score.show(size, move |ink| marks::paint_score(ink, score, &words, (0, 0), size.0, &ink.widget.color(), is_trailing));
    }
}

/// Who made the album, as the way to their page.
fn artist_link(deeds: &Rc<Deeds>, album: &Rc<Album>) -> gtk::Button {
    let name = gtk::Label::builder().label(&album.credit).xalign(0.0).wrap(true).lines(2).ellipsize(gtk::pango::EllipsizeMode::End).build();
    let link = gtk::Button::builder().child(&name).halign(gtk::Align::Start).tooltip_text(copy::GO_TO_ARTIST).css_classes(["flat", "discover-artist"]).build();
    let (deeds, album) = (Rc::clone(deeds), Rc::clone(album));
    link.connect_clicked(move |_| deeds.open_artist(&album));
    link
}

fn more(deeds: &Rc<Deeds>, album: &Rc<Album>) -> gtk::Button {
    let more = gtk::Button::builder().icon_name("flaccy-more-symbolic").tooltip_text("More").css_classes(["discover-ring"]).build();
    more.set_size_request(px(HEIGHT), px(HEIGHT));
    let (deeds, album) = (Rc::clone(deeds), Rc::clone(album));
    more.connect_clicked(move |more| deeds.show_menu(&album, true, more, f64::from(more.width()) / 2.0, f64::from(more.height())));
    more
}
