//! What a search in Discover finds: artists as capsules, the catalogue's
//! albums under them, and after those what only Apple's store has. The
//! catalogue answers with every letter, and Apple's store once the typing
//! rests.

use super::deeds::Deeds;
use super::ink::px;
use super::scene::{AlbumLook, Scene};
use super::shelf::heading;
use super::tiled::Tiled;
use crate::ui::{resize, ui_scale};
use adw::prelude::*;
use flaccy_library::discover::find;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::board::{Grid, SIDE_WIDTH, STAGE_WIDTH};
use flaccy_shared::discover::copy;
use flaccy_shared::discover::find::Found;
use flaccy_shared::discover::shelves::Card;
use flaccy_shared::discover::wall::Wall;
use flaccy_shared::library_search::{haystack, Query};
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

const MOST_ARTISTS: usize = 12;
const MOST_ALBUMS: usize = 60;
/// How long the typing rests before Apple's store is asked.
const REST: Duration = Duration::from_millis(300);

/// What was found, and in which catalogue its places are.
#[derive(Default)]
struct Answer {
    scene: Option<Scene>,
    here: Found,
    /// Albums only Apple's store has.
    elsewhere: Vec<Rc<Album>>,
}

impl Answer {
    fn is_empty(&self) -> bool {
        self.here.artists.is_empty() && self.here.albums.is_empty() && self.elsewhere.is_empty()
    }
}

pub struct Search {
    deeds: Rc<Deeds>,
    root: gtk::Overlay,
    scroll: gtk::ScrolledWindow,
    body: gtk::Box,
    artists: gtk::Box,
    names: adw::WrapBox,
    albums: Tiled,
    elsewhere: Tiled,
    nothing: adw::StatusPage,
    spinner: adw::Spinner,
    text: RefCell<String>,
    answer: RefCell<Answer>,
    /// Whether Apple's store has still to answer.
    is_asking: Cell<bool>,
    /// Counts the questions, so an older answer never replaces a newer one's.
    searching: Cell<u64>,
}

impl Search {
    pub fn new(deeds: &Rc<Deeds>) -> Rc<Self> {
        let names = adw::WrapBox::builder().child_spacing(px(8.0)).line_spacing(px(8.0)).build();
        let artists = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(10.0)).visible(false).build();
        let who = heading("discover-title");
        who.set_label("Artists");
        artists.append(&who);
        artists.append(&names);
        let (albums, elsewhere) = (Tiled::new(deeds), Tiled::new(deeds));
        albums.name("Albums", "", None);
        elsewhere.name("More from the iTunes Store", "", None);
        let body = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(26.0)).margin_top(px(16.0)).margin_bottom(px(28.0)).build();
        for part in [&artists, albums.widget(), elsewhere.widget()] {
            body.append(part);
        }
        let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::External).vexpand(true).child(&body).build();
        deeds.ui.register_scroller(&scroll);
        let nothing = adw::StatusPage::builder().icon_name("flaccy-search-symbolic").title("No Results").visible(false).build();
        let spinner = adw::Spinner::builder().width_request(px(28.0)).height_request(px(28.0)).halign(gtk::Align::Center).valign(gtk::Align::Center).visible(false).build();
        let root = gtk::Overlay::builder().child(&scroll).build();
        root.add_overlay(&nothing);
        root.add_overlay(&spinner);
        let search = Rc::new(Self { deeds: Rc::clone(deeds), root, scroll, body, artists, names, albums, elsewhere, nothing, spinner, text: RefCell::default(), answer: RefCell::default(), is_asking: Cell::new(false), searching: Cell::new(0) });
        let own = Rc::downgrade(&search);
        resize::watch_width(&search.root, move |_, _| {
            if let Some(own) = own.upgrade() {
                own.stand();
            }
        });
        search
    }

    pub fn widget(&self) -> &gtk::Overlay {
        &self.root
    }

    pub fn is_open(&self) -> bool {
        !self.text.borrow().is_empty()
    }

    pub fn look_for(self: &Rc<Self>, text: &str) {
        if *self.text.borrow() == text {
            return;
        }
        *self.text.borrow_mut() = text.to_string();
        self.searching.set(self.searching.get() + 1);
        self.scroll.vadjustment().set_value(0.0);
        self.is_asking.set(!text.is_empty());
        if text.is_empty() {
            *self.answer.borrow_mut() = Answer::default();
            return self.render();
        }
        self.answer_from_here(text.to_string());
        self.answer_from_the_store(text.to_string());
    }

    /// Opens what the Enter key is most likely meant for: the first album, or
    /// the first artist when there is none.
    pub fn open_first(&self) {
        let answer = self.answer.borrow();
        let first = answer.scene.as_ref().and_then(|scene| answer.here.albums.first().map(|place| Rc::new(scene.world().album(*place).clone())));
        let artist = answer.here.artists.first().copied();
        let elsewhere = answer.elsewhere.first().cloned();
        drop(answer);
        match (first, artist, elsewhere) {
            (Some(album), _, _) | (None, None, Some(album)) => self.deeds.open(&album),
            (None, Some(artist), _) => self.deeds.open_wall(Wall::Artist(artist)),
            (None, None, None) => {}
        }
    }

    pub fn follow_preview(&self) {
        for tiled in [&self.albums, &self.elsewhere] {
            tiled.follow_preview();
        }
    }

    /// Shows again where everything stands with the person, once that or the
    /// catalogue is another.
    pub fn listen_again(self: &Rc<Self>) {
        let is_same = match (&self.answer.borrow().scene, Scene::now(&self.deeds.discover.store)) {
            (Some(before), Some(now)) => before.is(&now),
            _ => false,
        };
        if self.is_open() && !is_same {
            self.answer_from_here(self.text.borrow().clone());
        }
    }

    fn answer_from_here(self: &Rc<Self>, text: String) {
        let (own, searching) = (Rc::downgrade(self), self.searching.get());
        self.deeds.discover.store.finder(move |edition, finder| {
            glib::spawn_future_local(async move {
                let (world, words) = (Arc::clone(&edition), text.clone());
                let here = gio::spawn_blocking(move || finder.found(&world.world, &words, MOST_ARTISTS, MOST_ALBUMS)).await;
                let (Ok(here), Some(own)) = (here, own.upgrade()) else { return };
                let scene = Scene::now(&own.deeds.discover.store).filter(|scene| Arc::ptr_eq(&scene.edition, &edition));
                if own.searching.get() != searching || scene.is_none() {
                    return;
                }
                let elsewhere = std::mem::take(&mut own.answer.borrow_mut().elsewhere).into_iter().filter(|album| answers(album, &text)).collect();
                *own.answer.borrow_mut() = Answer { scene, here, elsewhere };
                own.render();
            });
        });
    }

    /// Asks Apple's store once the typing rests, and keeps what the catalogue
    /// does not hold.
    fn answer_from_the_store(self: &Rc<Self>, text: String) {
        let (own, searching, samples) = (Rc::downgrade(self), self.searching.get(), Arc::clone(&self.deeds.discover.samples));
        let edition = self.deeds.discover.store.edition();
        glib::timeout_add_local_once(REST, move || {
            if !own.upgrade().is_some_and(|own| own.searching.get() == searching) {
                return;
            }
            glib::spawn_future_local(async move {
                let found = gio::spawn_blocking(move || {
                    let found = samples.albums(&text).unwrap_or_default();
                    let is_here = |album: &Album| edition.as_ref().is_some_and(|edition| find(&edition.world, &album.title, &album.credit, album.year()).is_some());
                    found.into_iter().filter(|album| !is_here(album)).collect::<Vec<_>>()
                });
                let (found, Some(own)) = (found.await.unwrap_or_default(), own.upgrade()) else { return };
                if own.searching.get() == searching {
                    own.answer.borrow_mut().elsewhere = found.into_iter().map(Rc::new).collect();
                    own.is_asking.set(false);
                    own.render();
                }
            });
        });
    }

    fn render(self: &Rc<Self>) {
        let answer = self.answer.borrow();
        self.show_artists(&answer);
        let is_empty = answer.is_empty() && self.is_open();
        self.nothing.set_visible(is_empty && !self.is_asking.get());
        self.spinner.set_visible(is_empty && self.is_asking.get());
        let here = answer.scene.iter().flat_map(|scene| answer.here.albums.iter().map(|place| scene.look(&Card { album: *place, ..Card::default() }, None))).collect();
        let store = &self.deeds.discover.store;
        let elsewhere = answer.elsewhere.iter().map(|album| AlbumLook::unlisted((**album).clone(), store.standing(album))).collect();
        self.albums.show(here);
        self.elsewhere.show(elsewhere);
        drop(answer);
        self.stand();
    }

    fn show_artists(self: &Rc<Self>, answer: &Answer) {
        while let Some(old) = self.names.first_child() {
            self.names.remove(&old);
        }
        self.artists.set_visible(!answer.here.artists.is_empty());
        let Some(scene) = &answer.scene else { return };
        for place in &answer.here.artists {
            let (artist, count) = (&scene.world().catalog.artists[*place], copy::albums(scene.world().albums_of(*place).len()));
            let content = gtk::Box::builder().spacing(px(8.0)).build();
            content.append(&gtk::Image::from_icon_name("flaccy-artists-symbolic"));
            content.append(&gtk::Label::builder().label(&artist.name).ellipsize(gtk::pango::EllipsizeMode::End).build());
            content.append(&gtk::Label::builder().label(&count).css_classes(["discover-count"]).build());
            let button = gtk::Button::builder().child(&content).css_classes(["discover-artist-capsule"]).build();
            let (deeds, place) = (Rc::clone(&self.deeds), *place);
            button.connect_clicked(move |_| deeds.open_wall(Wall::Artist(place)));
            self.names.append(&button);
        }
    }

    pub fn stand(&self) {
        let width = f64::from(self.root.width()) / ui_scale::current();
        if width <= 1.0 {
            return;
        }
        let plan = Grid::plain(width);
        self.body.set_margin_start(px(plan.margin));
        self.body.set_margin_end(px(plan.margin));
        for tiled in [&self.albums, &self.elsewhere] {
            tiled.stand(&plan);
        }
        let mut name = self.names.first_child();
        for at in 0.. {
            let Some(here) = name else { break };
            here.set_visible(at < artists_shown(width));
            name = here.next_sibling();
        }
    }
}

/// How many artists stand over the albums: about two lines of them, however
/// wide the page.
fn artists_shown(width: f64) -> usize {
    if width < SIDE_WIDTH { 4 } else if width < STAGE_WIDTH { 6 } else { MOST_ARTISTS }
}

/// Whether what the store said to an earlier question still answers this one,
/// so its albums do not blink between letters.
fn answers(album: &Album, text: &str) -> bool {
    Query::new(text).matches_haystack(&haystack(&[&album.title, &album.credit]))
}
