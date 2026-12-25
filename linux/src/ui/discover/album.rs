//! An album's page, whether or not the library has it: one page from top to
//! bottom in a small window, and in a big one a head that stays over two to
//! five columns that each scroll on their own, the last of which is a wall of
//! the artist's other albums on the biggest displays.

use super::deeds::{clip, Deeds, Leads};
use super::faces::CardFace;
use super::header::Header;
use super::ink::px;
use super::parts::{link, Part, Room, Stock};
use super::scene::Scene;
use super::shelf::{Content, Shelf, GAP};
use super::states::{self, paragraph};
use super::strip::Lay;
use super::tile::Face;
use super::tiled::{Tiled, BETWEEN_LINES};
use super::tracks::Songs;
use super::wash::Wash;
use crate::discover::{Ask, Clip, Command, Look};
use crate::events::AppEvent;
use crate::ui::artist_page::profile::USER_AGENT;
use crate::ui::{leave_now_playing, resize, ui_scale, Ui};
use adw::prelude::*;
use flaccy_library::artist_profile;
use flaccy_library::discover::files::{self, Failure, File, Files};
use flaccy_library::discover::tracks::{self, Line};
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::apple::Sample;
use flaccy_shared::discover::board::{Grid, Section, Sheet};
use flaccy_shared::discover::details::AlbumDetails;
use flaccy_shared::discover::person::{Place, Standing};
use flaccy_shared::discover::shelves::{Card, ON_SHELF};
use flaccy_shared::discover::wall::Wall;
use flaccy_shared::discover::world::World;
use flaccy_shared::discover::{copy, taste, words};
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::Arc;

/// Where the page begins, under the Back button that floats over it.
const TOP: f64 = 56.0;
const BETWEEN_PARTS: f64 = 32.0;
/// How far a column reaches into the gap beside it, where its scrollbar is.
const BAR: f64 = 14.0;
/// The narrowest page whose lists stand in two lanes.
const FOR_LANES: f64 = 660.0;
const COVER: f64 = 156.0;
/// How tall the words under a cover of a wall are.
const UNDER_COVER: f64 = 60.0;

/// The parts made of words, in no order: the page's columns have that.
const PARTS: [Section; 7] = [Section::You, Section::Critics, Section::Story, Section::People, Section::World, Section::Honours, Section::Details];

/// Reads what is said of an album beyond its card: newer than what is kept
/// when the server has it, else what is kept. Blocks.
pub fn details(files: &Files, id: &str) -> Option<AlbumDetails> {
    let file = File::of_album(id);
    let renewed = files.renewed(&file).ok().flatten();
    renewed.or_else(|| files.kept(&file)).and_then(|shard| files::details(id, &shard))
}

/// What the page of an album is called among the window's.
pub fn page_name(album: &Album) -> String {
    format!("discover-album {}", album.id)
}

pub fn push(ui: &Rc<Ui>, album: &Rc<Album>) {
    leave_now_playing(ui);
    let page = Page::new(ui, album);
    let place = adw::NavigationPage::builder().title(&album.title).child(&page.root).name(page_name(album)).build();
    let own = Rc::clone(&page);
    ui.core.hub.subscribe_widget(&place, move |_, event| match event {
        AppEvent::DiscoverChanged | AppEvent::LibraryReloaded => own.listen_again(),
        AppEvent::PreviewChanged => own.follow_preview(),
        AppEvent::LookChanged => own.stand(),
        _ => {}
    });
    ui.nav.push(&place);
    page.deeds.discover.store.open(false);
    page.read();
}

/// What is known of the album by now.
#[derive(Default)]
struct Known {
    details: Option<Rc<AlbumDetails>>,
    /// Grokipedia's page on the album or that it has none, `None` until it has
    /// answered, so the link never changes under the pointer.
    grokipedia: Option<Option<String>>,
    samples: Vec<Sample>,
    lines: Rc<Vec<Line>>,
    /// Why there are no details, when something went wrong.
    failure: Option<Failure>,
    is_reading: bool,
}

/// The artist the page is about, with what the person has of them.
struct Artist {
    name: String,
    standing: Standing,
    owned: usize,
    works: usize,
}

struct Page {
    deeds: Rc<Deeds>,
    album: Rc<Album>,
    root: gtk::Overlay,
    back: Rc<Back>,
    frame: gtk::Box,
    columns: gtk::Box,
    header: Rc<Header>,
    status: Status,
    parts: HashMap<Section, Rc<Part>>,
    songs: Rc<Songs>,
    shelves: RefCell<HashMap<Section, Rc<Shelf>>>,
    walls: RefCell<HashMap<Section, Rc<Tiled>>>,
    sources: gtk::Label,
    known: RefCell<Known>,
    sheet: RefCell<Option<Sheet>>,
    wash: Wash,
    /// What is asked for its colours.
    asked: RefCell<Option<Ask>>,
}

impl Page {
    fn new(ui: &Rc<Ui>, album: &Rc<Album>) -> Rc<Self> {
        let deeds = Deeds::new(ui);
        let wash = Wash::new();
        let columns = gtk::Box::builder().vexpand(true).build();
        let frame = gtk::Box::builder().orientation(gtk::Orientation::Vertical).css_classes(["discover-page"]).build();
        frame.append(&columns);
        let root = gtk::Overlay::builder().child(wash.widget()).build();
        root.add_overlay(&frame);
        let back = Rc::new(Back::new(ui));
        root.add_overlay(&back.button);
        let page = Rc::new(Self {
            header: Header::new(&deeds, album),
            status: Status::new(),
            parts: PARTS.into_iter().map(|section| (section, Part::new(&deeds))).collect(),
            songs: Songs::new(&deeds, album),
            shelves: RefCell::default(),
            walls: RefCell::default(),
            sources: states::sources(copy::ALBUM_SOURCES, None),
            known: RefCell::default(),
            sheet: RefCell::default(),
            wash: wash.clone(),
            asked: RefCell::default(),
            deeds,
            album: Rc::clone(album),
            root,
            back,
            frame,
            columns,
        });
        *page.asked.borrow_mut() = Some(page.deeds.discover.covers.ask(&album.art, Look::Wash, move |colours| wash.show(colours)));
        page.listen();
        page
    }

    fn listen(self: &Rc<Self>) {
        let page = Rc::downgrade(self);
        resize::watch_size(&self.root, move |_, _| {
            if let Some(page) = page.upgrade() {
                page.stand();
            }
        });
        let page = Rc::downgrade(self);
        self.status.again.connect_clicked(move |_| {
            if let Some(page) = page.upgrade() {
                page.read();
            }
        });
        let page = Rc::downgrade(self);
        self.header.on_hear(move || {
            if let Some(page) = page.upgrade() {
                page.hear();
            }
        });
    }
}

/// What the page reads, and what it makes of it.
impl Page {
    /// Reads what is kept of the album and then whatever is newer, with the
    /// songs' half minutes at the same time.
    fn read(self: &Rc<Self>) {
        if std::mem::replace(&mut self.known.borrow_mut().is_reading, true) {
            return;
        }
        self.show();
        let (discover, id, apple, is_catalogued) = (&self.deeds.discover, self.album.id.clone(), self.album.apple, !self.album.is_only_apples());
        let (files, samples, page) = (Arc::clone(&discover.files), Arc::clone(&discover.samples), Rc::downgrade(self));
        let songs = gio::spawn_blocking(move || samples.of(apple));
        glib::spawn_future_local(async move {
            let file = File::of_album(&id);
            if is_catalogued {
                let (own, of, kept) = (Arc::clone(&files), id.clone(), file.clone());
                let found = gio::spawn_blocking(move || own.kept(&kept).and_then(|shard| files::details(&of, &shard))).await;
                match page.upgrade() {
                    Some(page) => page.take(found.ok().flatten()),
                    None => return,
                }
                let of = id.clone();
                let found = gio::spawn_blocking(move || files.renewed(&file).map(|shard| shard.and_then(|shard| files::details(&of, &shard)))).await;
                match (page.upgrade(), found) {
                    (Some(page), Ok(found)) => page.take_newer(found),
                    _ => return,
                }
            }
            let samples = songs.await.unwrap_or_default();
            if let Some(page) = page.upgrade() {
                page.known.borrow_mut().samples = samples;
                page.known.borrow_mut().is_reading = false;
                page.listen_again();
            }
        });
    }

    fn take(self: &Rc<Self>, found: Option<AlbumDetails>) {
        let is_news = found.as_ref().is_some_and(|found| self.known.borrow().details.as_deref() != Some(found));
        if is_news {
            let article = |details: Option<&AlbumDetails>| details.map(|details| details.article.clone());
            let (before, after) = (article(self.known.borrow().details.as_deref()), article(found.as_ref()));
            self.known.borrow_mut().details = found.map(Rc::new);
            self.listen_again();
            if let Some(after) = after.filter(|after| before.as_ref() != Some(after)) {
                self.ask_grokipedia(after);
            }
        }
    }

    /// Asks whether Grokipedia has the album whose English article is `article`.
    fn ask_grokipedia(self: &Rc<Self>, article: String) {
        self.known.borrow_mut().grokipedia = None;
        let page = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let of = article.clone();
            let found = gio::spawn_blocking(move || artist_profile::Sources::new(USER_AGENT).grokipedia_page(&of)).await.ok().flatten();
            let Some(page) = page.upgrade() else { return };
            let is_still_it = page.known.borrow().details.as_ref().is_some_and(|details| details.article == article);
            if is_still_it {
                page.known.borrow_mut().grokipedia = Some(found);
                page.show();
            }
        });
    }

    fn take_newer(self: &Rc<Self>, found: Result<Option<AlbumDetails>, Failure>) {
        let failure = found.as_ref().err().copied().filter(|_| self.known.borrow().details.is_none());
        self.known.borrow_mut().failure = failure;
        self.take(found.ok().flatten());
    }

    /// Puts the songs, their half minutes and what the library has of them
    /// together again.
    fn listen_again(self: &Rc<Self>) {
        let own = self.deeds.discover.store.shelved(&self.album).map(|own| tracks::own_titles(&own)).unwrap_or_default();
        let lines = {
            let known = self.known.borrow();
            tracks::lines(known.details.as_deref(), &known.samples, &own)
        };
        self.known.borrow_mut().lines = Rc::new(lines);
        self.show();
    }

    /// Plays every half minute there is, in the album's order, or pauses what is on of it and goes on with it.
    fn hear(&self) {
        let previews = &self.deeds.discover.previews;
        if previews.is_of(&self.album.id) {
            previews.obey(Command::Toggle);
            return;
        }
        let lines = Rc::clone(&self.known.borrow().lines);
        let clips: Vec<Clip> = lines.iter().enumerate().filter(|(_, line)| !line.sample.is_empty()).map(|(at, line)| clip(&self.album, at, &line.song.title, line.sample.clone())).collect();
        if clips.is_empty() { self.deeds.hear(&self.album) } else { previews.play(clips) }
    }

    fn artist(&self, scene: &Scene) -> Option<Artist> {
        let world = scene.world();
        let first = *world.album(world.place(&self.album.id)?).artists.first()?;
        let standing = scene.person.artists.get(&first)?.clone();
        let works: Vec<usize> = world.albums_of(first).iter().copied().filter(|album| world.album(*album).kind.is_a_work()).collect();
        Some(Artist { name: world.catalog.artists[first].name.clone(), standing, owned: works.iter().filter(|album| scene.person.owned.contains_key(album)).count(), works: works.len() })
    }

    fn stock(&self, section: Section, details: Option<&AlbumDetails>, scene: Option<&Scene>, artist: Option<&Artist>) -> Stock {
        let lines = |lines: Vec<words::Line>| if lines.is_empty() { Stock::Nothing } else { Stock::Lines(lines) };
        if section == Section::You {
            let known = artist.filter(|artist| artist.standing.plays > 0 || artist.owned > 0);
            return known.map_or(Stock::Nothing, |artist| Stock::Words(copy::history(&artist.standing, artist.owned, artist.works)));
        }
        let Some(details) = details else { return Stock::Nothing };
        match section {
            Section::Critics => details.critics.as_ref().filter(|critics| !critics.reviews.is_empty()).map_or(Stock::Nothing, |critics| Stock::Reviews(critics.reviews.clone())),
            Section::Story if details.about.is_empty() && details.story.is_empty() => Stock::Nothing,
            Section::Story => {
                let onward = self.known.borrow().grokipedia.as_ref().and_then(|page| details.onward(page.as_deref()));
                Stock::Story(details.about.clone(), details.story.clone(), onward)
            },
            Section::People => lines(words::people(details)),
            Section::World => lines(words::around_the_world(details, self.deeds.discover.store.country())),
            Section::Honours => lines(words::honours(details)),
            Section::Details => scene.map_or(Stock::Nothing, |scene| {
                let world = scene.world();
                lines(words::details(world.place(&self.album.id).map_or(&*self.album, |place| world.album(place)), details, world))
            }),
            Section::You | Section::Tracks | Section::More | Section::Near => Stock::Nothing,
        }
    }
}

/// How the page stands.
impl Page {
    /// Lays the page out for the room it has: anew when the window's size gives
    /// it other columns, and otherwise wider or narrower as it is.
    fn stand(self: &Rc<Self>) {
        let zoom = ui_scale::current();
        let (width, height) = (f64::from(self.root.width()) / zoom, f64::from(self.root.height()) / zoom);
        if width <= 1.0 {
            return;
        }
        let sheet = Sheet::new(width, height);
        let sections = |sheet: &Sheet| sheet.columns.iter().map(|column| column.sections.clone()).collect::<Vec<_>>();
        let is_same = self.sheet.borrow().as_ref().is_some_and(|before| sections(before) == sections(&sheet));
        if !is_same {
            self.build(&sheet);
        }
        self.place(&sheet);
        *self.sheet.borrow_mut() = Some(sheet);
        self.show();
    }

    fn build(self: &Rc<Self>, sheet: &Sheet) {
        self.clear();
        self.wash.scrolled(0.0);
        self.back.scrolled(0.0);
        let is_one = sheet.columns.len() == 1;
        if !is_one {
            self.frame.prepend(self.header.widget());
        }
        for (at, column) in sheet.columns.iter().enumerate() {
            let body = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(BETWEEN_PARTS)).css_classes(["discover-column"]).build();
            let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::External).vexpand(true).child(&body).build();
            self.deeds.ui.register_scroller(&scroll);
            if is_one {
                body.append(self.header.widget());
                let (wash, back) = (self.wash.clone(), Rc::clone(&self.back));
                scroll.vadjustment().connect_value_changed(move |place| {
                    wash.scrolled(place.value());
                    back.scrolled(place.value());
                });
            }
            if at == 0 {
                body.append(&self.status.root);
            }
            for section in &column.sections {
                body.append(&if column.is_wall() { self.wall(*section) } else { self.part(*section, &scroll) });
            }
            if at + 1 == sheet.columns.len() {
                body.append(&self.sources);
            }
            scroll.set_hexpand(match sheet.columns.len() {
                1 | 2 => at == 0,
                _ => at == 1,
            });
            self.columns.append(&scroll);
        }
    }

    /// Takes everything off the page, for it to stand in other columns.
    fn clear(&self) {
        let kept = PARTS.iter().map(|section| self.parts[section].widget().clone().upcast::<gtk::Widget>());
        let kept = kept.chain([self.header.widget().clone().upcast(), self.status.root.clone().upcast(), self.songs.widget().clone().upcast(), self.sources.clone().upcast()]);
        for widget in kept {
            if let Some(place) = widget.parent().and_downcast::<gtk::Box>() {
                place.remove(&widget);
            }
        }
        while let Some(column) = self.columns.first_child() {
            self.columns.remove(&column);
        }
        self.shelves.borrow_mut().clear();
        self.walls.borrow_mut().clear();
    }

    fn wall(&self, section: Section) -> gtk::Widget {
        let tiled = Rc::new(Tiled::new(&self.deeds));
        let widget = tiled.widget().clone();
        self.walls.borrow_mut().insert(section, tiled);
        widget.upcast()
    }

    fn part(self: &Rc<Self>, section: Section, page: &gtk::ScrolledWindow) -> gtk::Widget {
        match section {
            Section::Tracks => self.songs.widget().clone().upcast(),
            Section::More | Section::Near => {
                let shelf = Shelf::new(&self.deeds, page);
                shelf.widget().set_visible(false);
                shelf.come_near();
                let widget = shelf.widget().clone();
                self.shelves.borrow_mut().insert(section, shelf);
                widget.upcast()
            }
            _ => self.parts[&section].widget().clone().upcast(),
        }
    }

    fn place(&self, sheet: &Sheet) {
        let is_one = sheet.columns.len() == 1;
        let margin = px(sheet.margin);
        let usable: f64 = sheet.columns.iter().map(|column| column.width).sum::<f64>() + sheet.gap * (sheet.columns.len() as f64 - 1.0);
        self.header.stand(usable);
        let head = self.header.widget();
        head.set_margin_top(px(TOP));
        self.columns.set_spacing(if is_one { 0 } else { px(sheet.gap - BAR) });
        self.columns.set_margin_top(if is_one { 0 } else { px(22.0) });
        self.columns.set_margin_start(if is_one { 0 } else { margin });
        self.columns.set_margin_end(if is_one { 0 } else { margin - px(BAR) });
        let side = if is_one { margin } else { 0 };
        for part in self.on_its_own() {
            part.set_margin_start(side);
            part.set_margin_end(if is_one { margin } else { px(BAR) });
        }
        head.set_margin_start(margin);
        head.set_margin_end(margin);
        let mut column = self.columns.first_child();
        for planned in &sheet.columns {
            let Some(scroll) = column else { break };
            scroll.set_width_request(if is_one { -1 } else { px(planned.width + BAR) });
            column = scroll.next_sibling();
        }
        for shelf in self.shelves.borrow().values() {
            let trailing = if is_one { margin } else { px(BAR) };
            shelf.lay(Lay { side: px(COVER), gap: GAP * ui_scale::current(), leading: side, trailing });
        }
    }

    /// Everything that has its room at both sides given to it.
    fn on_its_own(&self) -> Vec<gtk::Widget> {
        let parts = PARTS.iter().map(|section| self.parts[section].widget().clone().upcast());
        parts.chain([self.status.root.clone().upcast(), self.songs.widget().clone().upcast(), self.sources.clone().upcast()]).collect()
    }

    /// Shows what is known by now.
    fn show(self: &Rc<Self>) {
        let store = &self.deeds.discover.store;
        let place = store.standing(&self.album);
        let known = self.known.borrow();
        let details = known.details.as_deref();
        let scene = Scene::now(store);
        let listed = scene.as_ref().and_then(|scene| scene.world().place(&self.album.id).map(|place| (scene.world().album(place), scene.world())));
        let genres = listed.map(|(album, world)| genres(album, world)).unwrap_or_default();
        self.header.show(listed.map_or(&*self.album, |(album, _)| album), &genres, details, place);
        self.status.show(&known);
        let Some(room) = self.sheet.borrow().as_ref().map(|sheet| Room { is_own: sheet.columns.len() > 1, lanes: if sheet.columns.len() == 1 && sheet.columns[0].width >= FOR_LANES { 2 } else { 1 } }) else { return };
        let artist = scene.as_ref().and_then(|scene| self.artist(scene));
        let who = artist.as_ref().map(|artist| artist.name.as_str());
        for (section, part) in &self.parts {
            part.show(&copy::section_title(*section, &self.album, who), self.stock(*section, details, scene.as_ref(), artist.as_ref()), room);
        }
        self.songs.show(&known.lines, room);
        states::cite(&self.sources, copy::ALBUM_SOURCES, details.and_then(AlbumDetails::address).as_deref());
        if let Some(scene) = scene {
            self.show_shelves(&scene, who);
        }
    }

    /// The artist's other albums, and what is heard with this one.
    fn show_shelves(&self, scene: &Scene, who: Option<&str>) {
        let world = scene.world();
        let Some(place) = world.place(&self.album.id) else { return };
        let artists = &world.album(place).artists;
        let stood = |section: Section| match section {
            Section::More => (taste::others(world, place), artists.first().map(|artist| Wall::Artist(*artist))),
            _ => (taste::heard_with(world, artists, &scene.today.day(), ON_SHELF), None),
        };
        self.show_walls(scene, who, stood);
        for (section, shelf) in &*self.shelves.borrow() {
            let (mut albums, wall) = stood(*section);
            shelf.widget().set_visible(!albums.is_empty());
            let subtitle = copy::albums(albums.len());
            albums.truncate(ON_SHELF);
            let own = scene.clone();
            shelf.show(Content {
                title: copy::section_title(*section, &self.album, who),
                subtitle,
                wall,
                count: albums.len(),
                holds_doors: false,
                make: Box::new(move |at| -> (Rc<dyn Face>, Leads) {
                    let look = own.look(&Card { album: albums[at], ..Card::default() }, None);
                    let album = Rc::clone(&look.album);
                    (CardFace::new(look), Leads::Album(album))
                }),
            });
        }
    }

    /// The same on the biggest displays, in a grid each, as tall as both have
    /// room for.
    fn show_walls(&self, scene: &Scene, who: Option<&str>, stood: impl Fn(Section) -> (Vec<usize>, Option<Wall>)) {
        let room = self.sheet.borrow().as_ref().and_then(|sheet| sheet.columns.last().filter(|column| column.is_wall()).map(|column| column.width));
        let Some(plan) = room.map(Grid::within) else { return };
        let height = f64::from(self.columns.height()) / ui_scale::current();
        let lines = ((height / 2.0 - 90.0) / (plan.cover + UNDER_COVER + BETWEEN_LINES)).round().max(2.0) as usize;
        for (section, tiled) in &*self.walls.borrow() {
            let (albums, wall) = stood(*section);
            tiled.name(&copy::section_title(*section, &self.album, who), &copy::albums(albums.len()), wall);
            tiled.show(albums.iter().take(lines * plan.columns).map(|album| scene.look(&Card { album: *album, ..Card::default() }, None)).collect());
            tiled.stand(&plan);
        }
    }

    fn follow_preview(&self) {
        self.header.follow_preview(self.place_of_it());
        self.songs.follow_preview();
        self.walls.borrow().values().for_each(|tiled| tiled.follow_preview());
        self.shelves.borrow().values().for_each(|shelf| shelf.follow_preview());
    }

    fn place_of_it(&self) -> Place {
        self.deeds.discover.store.standing(&self.album)
    }
}

/// "Art Rock · Alternative Rock".
fn genres(album: &Album, world: &World) -> String {
    album.genres.iter().map(|genre| world.catalog.genres[*genre].name.as_str()).collect::<Vec<_>>().join(" \u{00B7} ")
}

/// The way back, over the page's upper corner: the window's own header is the
/// same on every page and has none. Where the page scrolls under it, it goes
/// while the reader goes on and comes when they turn back.
struct Back {
    button: gtk::Button,
    place: Cell<f64>,
}

impl Back {
    fn new(ui: &Rc<Ui>) -> Self {
        let button = super::shelf::back(ui);
        button.add_css_class("osd");
        button.set_halign(gtk::Align::Start);
        button.set_valign(gtk::Align::Start);
        button.set_margin_top(px(10.0));
        button.set_margin_start(px(16.0));
        Self { button, place: Cell::default() }
    }

    fn scrolled(&self, place: f64) {
        let way = place - self.place.replace(place);
        let is_away = place > TOP && (way > 0.0 || way == 0.0 && self.button.has_css_class("away"));
        if is_away { self.button.add_css_class("away") } else { self.button.remove_css_class("away") }
        self.button.set_can_target(!is_away);
    }
}

/// Says that the reviews, the songs and the credits are on their way, or why
/// they are not coming.
struct Status {
    root: gtk::Box,
    spinner: adw::Spinner,
    words: gtk::Label,
    again: gtk::Button,
}

impl Status {
    fn new() -> Self {
        let root = gtk::Box::builder().spacing(px(10.0)).visible(false).build();
        let (spinner, words, again) = (adw::Spinner::builder().width_request(px(16.0)).height_request(px(16.0)).build(), paragraph("discover-notice"), link("Try Again", None));
        root.append(&spinner);
        root.append(&words);
        root.append(&again);
        Self { root, spinner, words, again }
    }

    fn show(&self, known: &Known) {
        let is_waiting = known.is_reading && known.details.is_none();
        self.root.set_visible(is_waiting || known.failure.is_some());
        self.spinner.set_visible(is_waiting);
        self.again.set_visible(!is_waiting);
        self.words.set_label(&if is_waiting { "Reading its reviews, songs and credits".into() } else { known.failure.map(why).unwrap_or_default() });
    }
}

fn why(failure: Failure) -> String {
    match states::status_of(failure) {
        None => "Its reviews and credits need a connection.".into(),
        Some(status) => format!("Its reviews and credits didn't come: the server gave an error ({status})."),
    }
}
