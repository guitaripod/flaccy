//! Find Online in the artwork editor: the box to search from and the covers the
//! catalogs offer. A cover takes its place once its picture has arrived, so
//! none is ever blank, and the editions that share one picture are shown once.

use crate::artwork_image::{self, MipChain};
use crate::artwork_search::{self, Candidate, FetchError, Findings, Request};
use crate::hygiene::artist_key;
use crate::ui::artwork_crop::{ArtworkSource, ThumbArea};
use adw::prelude::*;
use flaccy_library::cover_search::{self, Fingerprint};
use gtk::glib;
use image::RgbaImage;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

pub const TILE_SIDE: i32 = 120;
const THUMBNAIL_SIDE: u32 = 360;
const THUMBNAIL_BYTES: u64 = 6 * 1024 * 1024;
const THUMBNAIL_WORKERS: usize = 6;
/// How many places there are at least, blank ones too, while pictures are on their way.
const PLACEHOLDERS: usize = 6;
const PLACEHOLDER_NAME: &str = "placeholder";

/// What the shelf looks for: a release by its title and credit, or whatever the
/// person types for a playlist, which has neither.
pub struct Wanted {
    pub title: String,
    pub credit: String,
    pub query: String,
    pub placeholder: &'static str,
}

struct Thumbnail {
    image: RgbaImage,
    print: Fingerprint,
}

enum Arrival {
    Findings(Findings),
    Thumbnail(String, Result<Thumbnail, FetchError>),
}

struct Cover {
    child: gtk::FlowBoxChild,
    tile: Tile,
}

type Pick = Box<dyn Fn(&Candidate, Rc<ArtworkSource>)>;

pub struct CoverShelf {
    wanted: Wanted,
    section: gtk::Box,
    entry: gtk::Entry,
    spinner: gtk::Spinner,
    note: gtk::Box,
    status: gtk::Label,
    retry: gtk::Button,
    flow: gtk::FlowBox,
    places: Rc<RefCell<HashMap<String, usize>>>,
    covers: RefCell<HashMap<String, Cover>>,
    token: Cell<u64>,
    findings: RefCell<Findings>,
    known: RefCell<HashMap<String, Candidate>>,
    /// The covers on the shelf the last time no picture was on its way: they
    /// keep their places.
    settled: RefCell<Vec<String>>,
    asked: RefCell<HashSet<String>>,
    awaited: Cell<usize>,
    lost_connection: Cell<bool>,
    pictures: RefCell<HashMap<String, Rc<ArtworkSource>>>,
    prints: RefCell<HashMap<String, Fingerprint>>,
    chosen: RefCell<Option<String>>,
    pick: RefCell<Option<Pick>>,
}

impl CoverShelf {
    pub fn new(wanted: Wanted) -> Rc<Self> {
        let shelf = Rc::new(Self {
            wanted,
            section: gtk::Box::new(gtk::Orientation::Vertical, 8),
            entry: gtk::Entry::builder().hexpand(true).build(),
            spinner: gtk::Spinner::new(),
            note: gtk::Box::new(gtk::Orientation::Vertical, 8),
            status: gtk::Label::builder().xalign(0.0).wrap(true).wrap_mode(gtk::pango::WrapMode::WordChar).build(),
            retry: gtk::Button::builder().label("Try Again").halign(gtk::Align::Start).build(),
            flow: new_flow(),
            places: Rc::default(),
            covers: RefCell::default(),
            token: Cell::new(0),
            findings: RefCell::default(),
            known: RefCell::default(),
            settled: RefCell::default(),
            asked: RefCell::default(),
            awaited: Cell::new(0),
            lost_connection: Cell::new(false),
            pictures: RefCell::default(),
            prints: RefCell::default(),
            chosen: RefCell::new(None),
            pick: RefCell::new(None),
        });
        shelf.assemble();
        shelf
    }

    pub fn section(&self) -> &gtk::Box {
        &self.section
    }

    /// `handler` is told which cover was picked and is handed the small picture
    /// the shelf already has of it.
    pub fn connect_picked(&self, handler: impl Fn(&Candidate, Rc<ArtworkSource>) + 'static) {
        *self.pick.borrow_mut() = Some(Box::new(handler));
    }

    fn assemble(self: &Rc<Self>) {
        self.section.append(&section_header("Find Online", Some(&self.spinner)));
        crate::ui::press::named(&self.entry, "Search for covers online");
        self.entry.set_text(&self.wanted.query);
        self.entry.set_placeholder_text(Some(self.wanted.placeholder));
        let search = gtk::Button::with_label("Search");
        let row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        row.append(&self.entry);
        row.append(&search);
        self.section.append(&row);

        self.status.add_css_class("caption");
        self.status.add_css_class("dim");
        self.note.append(&self.status);
        self.note.append(&self.retry);
        self.section.append(&self.note);
        self.section.append(&self.flow);

        let places = Rc::clone(&self.places);
        self.flow.set_sort_func(move |left, right| {
            let places = places.borrow();
            let place = |child: &gtk::FlowBoxChild| places.get(child.widget_name().as_str()).copied().unwrap_or(usize::MAX);
            place(left).cmp(&place(right)).into()
        });
        let weak = Rc::downgrade(self);
        self.entry.connect_activate(move |_| run(&weak));
        let weak = Rc::downgrade(self);
        search.connect_clicked(move |_| run(&weak));
        let weak = Rc::downgrade(self);
        self.retry.connect_clicked(move |_| run(&weak));
    }

    /// Looks for what the box says. An album's box that was emptied goes back to
    /// the album's own words; a playlist has none, and waits.
    pub fn run(self: &Rc<Self>) {
        if self.entry.text().trim().is_empty() {
            self.entry.set_text(&self.wanted.query);
        }
        self.start_over();
        if self.query().is_empty() {
            self.say("Search Apple Music, Deezer and the Cover Art Archive.", false);
            return;
        }
        self.say("", false);
        self.spinner.start();
        self.refresh();
        let request = Request::new(&self.query(), &self.wanted.title, &self.wanted.credit);
        let (arrived, arrivals) = async_channel::unbounded();
        let (wanted, queue) = async_channel::unbounded();
        self.start_thumbnail_workers(&queue, &arrived);
        std::thread::Builder::new()
            .name("flaccy-artwork-search".into())
            .spawn(move || {
                artwork_search::search(&request, |findings| arrived.send_blocking(Arrival::Findings(findings)).is_ok())
            })
            .ok();
        let (weak, token) = (Rc::downgrade(self), self.token.get());
        glib::spawn_future_local(async move {
            while let Ok(arrival) = arrivals.recv().await {
                let Some(shelf) = weak.upgrade().filter(|shelf| shelf.token.get() == token) else { return };
                shelf.take_in(arrival, &wanted);
                if shelf.is_settled() {
                    return;
                }
            }
        });
    }

    /// Lets go of a search under way; nothing it still finds is shown.
    pub fn stop(&self) {
        self.token.set(self.token.get() + 1);
        self.spinner.stop();
    }

    fn start_over(&self) {
        self.stop();
        *self.findings.borrow_mut() = Findings::default();
        self.known.borrow_mut().clear();
        self.settled.borrow_mut().clear();
        self.asked.borrow_mut().clear();
        self.awaited.set(0);
        self.lost_connection.set(false);
        self.pictures.borrow_mut().clear();
        self.prints.borrow_mut().clear();
        self.covers.borrow_mut().clear();
        self.flow.remove_all();
    }

    fn start_thumbnail_workers(
        &self,
        queue: &async_channel::Receiver<(String, String)>,
        arrived: &async_channel::Sender<Arrival>,
    ) {
        for _ in 0..THUMBNAIL_WORKERS {
            let (queue, arrived) = (queue.clone(), arrived.clone());
            std::thread::Builder::new()
                .name("flaccy-artwork-thumb".into())
                .spawn(move || {
                    while let Ok((id, url)) = queue.recv_blocking() {
                        if arrived.send_blocking(Arrival::Thumbnail(id, thumbnail(&url))).is_err() {
                            break;
                        }
                    }
                })
                .ok();
        }
    }

    fn take_in(self: &Rc<Self>, arrival: Arrival, wanted: &async_channel::Sender<(String, String)>) {
        match arrival {
            Arrival::Findings(findings) => {
                for candidate in &findings.candidates {
                    if self.asked.borrow_mut().insert(candidate.id.clone()) {
                        self.known.borrow_mut().insert(candidate.id.clone(), candidate.clone());
                        self.awaited.set(self.awaited.get() + 1);
                        let _ = wanted.try_send((candidate.id.clone(), candidate.thumbnail_url.clone()));
                    }
                }
                *self.findings.borrow_mut() = findings;
            }
            Arrival::Thumbnail(id, picture) => {
                self.awaited.set(self.awaited.get() - 1);
                match picture {
                    Ok(picture) => {
                        self.prints.borrow_mut().insert(id.clone(), picture.print);
                        self.pictures.borrow_mut().insert(id, ArtworkSource::new(MipChain::new(picture.image)));
                    }
                    Err(FetchError::Transport(_)) => self.lost_connection.set(true),
                    Err(_) => {}
                }
            }
        }
        self.refresh();
        if self.is_settled() {
            self.settle();
        }
    }

    fn is_settled(&self) -> bool {
        self.findings.borrow().every_catalog_answered && self.awaited.get() == 0
    }

    /// Puts the covers that have arrived on the shelf in their order. A cover
    /// that stays keeps its widget, so nothing blinks and focus stays put.
    fn refresh(self: &Rc<Self>) {
        let found: Vec<String> = self.findings.borrow().candidates.iter().map(|found| found.id.clone()).collect();
        let ranked = cover_search::keeping(&self.settled.borrow(), &found);
        let shown = cover_search::shelf(&ranked, &self.prints.borrow(), self.chosen.borrow().as_deref());
        if self.awaited.get() == 0 {
            self.settled.borrow_mut().clone_from(&shown);
        }
        let mut places: HashMap<String, usize> = shown.iter().cloned().enumerate().map(|(at, id)| (id, at)).collect();
        places.insert(PLACEHOLDER_NAME.to_string(), shown.len());
        *self.places.borrow_mut() = places;
        self.covers.borrow_mut().retain(|id, cover| {
            let stays = shown.contains(id);
            if !stays {
                self.flow.remove(&cover.child);
            }
            stays
        });
        for id in &shown {
            let is_new = !self.covers.borrow().contains_key(id);
            if let Some(candidate) = self.known.borrow().get(id).filter(|_| is_new) {
                self.add(candidate);
            }
        }
        self.flow.invalidate_sort();
        self.fill_with_placeholders(shown.len());
    }

    fn add(self: &Rc<Self>, candidate: &Candidate) {
        let tile = tile(
            &candidate.title,
            Some(self.second_line(candidate)),
            &format!("{} by {}, {}", candidate.title, candidate.artist, candidate.source),
        );
        if let Some(picture) = self.pictures.borrow().get(&candidate.id) {
            tile.art.set_source(Rc::clone(picture));
        }
        if self.chosen.borrow().as_deref() == Some(candidate.id.as_str()) {
            tile.button.add_css_class("artwork-tile-selected");
        }
        let (weak, picked) = (Rc::downgrade(self), candidate.clone());
        tile.button.connect_clicked(move |_| {
            if let Some(shelf) = weak.upgrade() {
                shelf.picked(&picked);
            }
        });
        let child = gtk::FlowBoxChild::builder().child(&tile.button).focusable(false).name(&candidate.id).build();
        self.flow.append(&child);
        self.covers.borrow_mut().insert(candidate.id.clone(), Cover { child, tile });
    }

    /// The artist where it is not the one looked for, else the catalog.
    fn second_line<'a>(&self, candidate: &'a Candidate) -> &'a str {
        let is_expected = artist_key(&candidate.artist) == artist_key(&self.wanted.credit);
        if is_expected || candidate.artist.is_empty() { candidate.source } else { &candidate.artist }
    }

    fn picked(&self, candidate: &Candidate) {
        let picture = self.pictures.borrow().get(&candidate.id).cloned();
        if let (Some(picture), Some(pick)) = (picture, self.pick.borrow().as_ref()) {
            pick(candidate, picture);
        }
    }

    fn fill_with_placeholders(&self, covers: usize) {
        let more_are_coming = self.awaited.get() > 0 || (covers == 0 && !self.is_settled());
        let missing = if more_are_coming { PLACEHOLDERS.saturating_sub(covers) } else { 0 };
        let placeholders: Vec<gtk::Widget> = self
            .flow
            .observe_children()
            .iter::<glib::Object>()
            .flatten()
            .filter_map(|child| child.downcast::<gtk::Widget>().ok())
            .filter(|child| child.widget_name() == PLACEHOLDER_NAME)
            .collect();
        for placeholder in placeholders.iter().skip(missing) {
            self.flow.remove(placeholder);
        }
        for _ in placeholders.len()..missing {
            self.flow.append(&placeholder());
        }
    }

    fn settle(&self) {
        self.spinner.stop();
        let count = self.covers.borrow().len();
        if count > 0 {
            let covers = if count == 1 { "cover" } else { "covers" };
            self.flow.announce(&format!("{count} {covers} found"), gtk::AccessibleAnnouncementPriority::Low);
        } else if self.findings.borrow().unreachable || self.lost_connection.get() {
            self.say("Couldn't reach the online catalogs. Check your connection.", true);
        } else {
            self.say(&format!("No covers found for “{}”. Try fewer words.", self.query()), false);
        }
    }

    fn say(&self, message: &str, offers_retry: bool) {
        self.status.set_label(message);
        self.retry.set_visible(offers_retry);
        self.note.set_visible(!message.is_empty());
        if !message.is_empty() {
            self.status.announce(message, gtk::AccessibleAnnouncementPriority::Medium);
        }
    }

    /// Marks the cover the editor holds, by its candidate's id.
    pub fn choose(&self, id: Option<&str>) {
        let previous = self.chosen.replace(id.map(str::to_string));
        let covers = self.covers.borrow();
        if let Some(cover) = previous.and_then(|old| covers.get(&old)) {
            cover.tile.button.remove_css_class("artwork-tile-selected");
        }
        if let Some(cover) = id.and_then(|new| covers.get(new)) {
            cover.tile.button.add_css_class("artwork-tile-selected");
        }
    }

    pub fn search_for(self: &Rc<Self>, query: &str) {
        self.entry.set_text(query);
        self.run();
    }

    pub fn query(&self) -> String {
        self.entry.text().trim().to_string()
    }

    pub fn count(&self) -> usize {
        self.covers.borrow().len()
    }

    pub fn has_settled(&self) -> bool {
        !self.spinner.is_spinning()
    }

    pub fn status_text(&self) -> Option<String> {
        self.note.is_visible().then(|| self.status.label().to_string())
    }

    /// The covers on the shelf, first to last, as they are captioned.
    pub fn captions(&self) -> Vec<String> {
        let places = self.places.borrow();
        let covers = self.covers.borrow();
        let mut shown: Vec<(usize, String)> = covers
            .iter()
            .map(|(id, cover)| {
                let caption = cover.tile.button.tooltip_text().unwrap_or_default().to_string();
                (places.get(id).copied().unwrap_or(usize::MAX), caption)
            })
            .collect();
        shown.sort();
        shown.into_iter().map(|(_, caption)| caption).collect()
    }

    pub fn click_first(&self) -> bool {
        let places = self.places.borrow().clone();
        let first = self
            .covers
            .borrow()
            .iter()
            .min_by_key(|(id, _)| places.get(*id).copied().unwrap_or(usize::MAX))
            .map(|(_, cover)| cover.tile.button.clone());
        first.map(|button| button.emit_clicked()).is_some()
    }
}

fn run(shelf: &std::rc::Weak<CoverShelf>) {
    if let Some(shelf) = shelf.upgrade() {
        shelf.run();
    }
}

fn thumbnail(url: &str) -> Result<Thumbnail, FetchError> {
    let bytes = artwork_search::fetch_bytes(url, false, THUMBNAIL_BYTES)?;
    let image = artwork_image::thumbnail(&bytes, THUMBNAIL_SIDE).ok_or(FetchError::Unreadable)?;
    let print = artwork_image::fingerprint(&image).ok_or(FetchError::Unreadable)?;
    Ok(Thumbnail { image, print })
}

fn placeholder() -> gtk::FlowBoxChild {
    let made = tile("", Some(""), "");
    made.button.set_sensitive(false);
    made.button.set_tooltip_text(None);
    made.button.set_accessible_role(gtk::AccessibleRole::Presentation);
    gtk::FlowBoxChild::builder().child(&made.button).focusable(false).name(PLACEHOLDER_NAME).build()
}

pub fn new_flow() -> gtk::FlowBox {
    let flow = gtk::FlowBox::builder()
        .selection_mode(gtk::SelectionMode::None)
        .homogeneous(true)
        .min_children_per_line(2)
        .max_children_per_line(4)
        .column_spacing(10)
        .row_spacing(12)
        .valign(gtk::Align::Start)
        .activate_on_single_click(false)
        .build();
    flow.add_css_class("artwork-shelf");
    flow
}

pub fn section_header(title: &str, spinner: Option<&gtk::Spinner>) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    let label = gtk::Label::builder().label(title).xalign(0.0).build();
    label.add_css_class("heading");
    row.append(&label);
    if let Some(spinner) = spinner {
        row.append(spinner);
    }
    row
}

#[derive(Clone)]
pub struct Tile {
    pub button: gtk::Button,
    pub art: ThumbArea,
}

/// One cover on a shelf: a square picture with its caption and a dimmer second
/// line beneath, as a flat button. The whole text is in the tooltip.
pub fn tile(caption: &str, detail: Option<&str>, accessible: &str) -> Tile {
    let art = ThumbArea::new(TILE_SIDE, 9.0);
    let column = gtk::Box::new(gtk::Orientation::Vertical, 4);
    column.set_halign(gtk::Align::Start);
    column.append(art.area());
    column.append(&tile_line(caption, false));
    if let Some(detail) = detail {
        column.append(&tile_line(detail, true));
    }
    let button = gtk::Button::builder().child(&column).build();
    button.add_css_class("flat");
    button.add_css_class("artwork-tile");
    button.set_tooltip_text(Some(accessible));
    button.update_property(&[gtk::accessible::Property::Label(accessible)]);
    Tile { button, art }
}

fn tile_line(text: &str, is_dim: bool) -> gtk::Label {
    let label = gtk::Label::builder()
        .label(text)
        .xalign(0.0)
        .ellipsize(gtk::pango::EllipsizeMode::End)
        .width_chars(1)
        .max_width_chars(1)
        .build();
    label.add_css_class("caption");
    if is_dim {
        label.add_css_class("dim");
    }
    label
}
