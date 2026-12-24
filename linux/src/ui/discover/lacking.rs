//! The records of an artist that Discover knows and the library does not have,
//! as a shelf on the artist's own page. They are read from the catalogue as
//! this computer keeps it, which asks nobody anything. Mirrors
//! `DiscoverLacking` of the Apple clients.

use super::deeds::{Deeds, Leads};
use super::faces::CardFace;
use super::ink::px;
use super::scene::Scene;
use super::shelf::{once_laid_out, Content, Shelf, GAP};
use super::strip::Lay;
use super::tile::Face;
use crate::discover::Loan;
use crate::events::AppEvent;
use crate::ui::{ui_scale, Ui};
use flaccy_library::discover::artist_named;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::shelves::{Card, ON_SHELF};
use flaccy_shared::discover::taste;
use flaccy_shared::discover::wall::Wall;
use gtk::prelude::*;
use std::cell::RefCell;
use std::rc::Rc;

pub struct Lacking {
    deeds: Rc<Deeds>,
    shelf: Rc<Shelf>,
    page: gtk::ScrolledWindow,
    artist: String,
    /// How wide a cover is, in points.
    cover: f64,
    /// The artist's MusicBrainz id once the page knows it, for the right one of
    /// two who share a name.
    id: RefCell<Option<String>>,
    /// What the shelf was made of.
    made: RefCell<Option<(Scene, Option<usize>)>>,
    _loan: Rc<Loan>,
}

impl Lacking {
    /// The shelf for the page of `artist`, which scrolls in `page` and has
    /// covers `cover` points wide. It takes no room while there is nothing for
    /// it to show.
    pub fn new(ui: &Rc<Ui>, artist: &str, id: Option<String>, cover: f64, page: &gtk::ScrolledWindow) -> Rc<Self> {
        let deeds = Deeds::new(ui);
        let shelf = Shelf::new(&deeds, page);
        shelf.widget().set_visible(false);
        let loan = deeds.discover.store.lend();
        let lacking = Rc::new(Self { deeds, shelf, page: page.clone(), artist: artist.into(), cover, id: RefCell::new(id), made: RefCell::default(), _loan: loan });
        lacking.listen();
        lacking.stand();
        lacking.show();
        lacking
    }

    pub fn widget(&self) -> &gtk::Box {
        self.shelf.widget()
    }

    /// Looks the artist up again, now that the page knows their MusicBrainz id.
    pub fn know(self: &Rc<Self>, id: &str) {
        *self.id.borrow_mut() = Some(id.into());
        self.show();
    }

    fn listen(self: &Rc<Self>) {
        let lacking = Rc::downgrade(self);
        self.deeds.ui.core.hub.subscribe_widget(self.widget(), move |_, event| {
            let Some(lacking) = lacking.upgrade() else { return };
            match event {
                AppEvent::DiscoverChanged => lacking.show(),
                AppEvent::PreviewChanged => lacking.shelf.follow_preview(),
                AppEvent::LookChanged => lacking.stand(),
                _ => {}
            }
        });
        let previews = Rc::clone(&self.deeds.discover.previews);
        self.widget().connect_unmap(move |_| previews.stop());
        let lacking = Rc::downgrade(self);
        self.page.vadjustment().connect_value_changed(move |_| {
            if let Some(lacking) = lacking.upgrade() {
                lacking.shelf.come_near_in(&lacking.page);
            }
        });
        let lacking = Rc::downgrade(self);
        self.page.vadjustment().connect_changed(move |_| {
            if let Some(lacking) = lacking.upgrade() {
                lacking.come_near_soon();
            }
        });
    }

    fn stand(&self) {
        self.shelf.lay(Lay { side: px(self.cover), gap: GAP * ui_scale::current(), leading: 0, trailing: 0 });
    }

    fn show(self: &Rc<Self>) {
        let Some(scene) = Scene::now(&self.deeds.discover.store) else { return };
        let artist = artist_named(scene.world(), &self.artist, self.id.borrow().as_deref());
        if self.made.borrow().as_ref().is_some_and(|(made, of)| made.is(&scene) && *of == artist) {
            return;
        }
        let albums = artist.map(|artist| taste::lacking(scene.world(), &scene.person, artist)).unwrap_or_default();
        self.widget().set_visible(!albums.is_empty());
        if let Some(artist) = artist.filter(|_| !albums.is_empty()) {
            self.shelf.show(content(scene.clone(), artist, albums));
            self.come_near_soon();
        }
        *self.made.borrow_mut() = Some((scene, artist));
    }

    /// Makes the first tiles when the shelf is near to what is seen of the
    /// page, once the page has been laid out with it.
    fn come_near_soon(self: &Rc<Self>) {
        let lacking = Rc::downgrade(self);
        once_laid_out(&self.page, move || {
            if let Some(lacking) = lacking.upgrade() {
                lacking.shelf.come_near_in(&lacking.page);
            }
        });
    }
}

fn content(scene: Scene, artist: usize, albums: Vec<usize>) -> Content {
    Content {
        title: copy::NOT_IN_YOUR_LIBRARY.into(),
        subtitle: copy::albums(albums.len()),
        wall: Some(Wall::Artist(artist)),
        count: albums.len().min(ON_SHELF),
        holds_doors: false,
        make: Box::new(move |at| -> (Rc<dyn Face>, Leads) {
            let look = scene.look(&Card { album: albums[at], ..Card::default() }, None);
            let album = Rc::clone(&look.album);
            (CardFace::new(look), Leads::Album(album))
        }),
    }
}
