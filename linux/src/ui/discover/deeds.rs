//! What can be done with an album of Discover's wherever it stands: a press of
//! a tile, of the buttons in its corners, and every entry of its menu. Mirrors
//! `DiscoverDeeds` of the Apple clients.

use crate::discover::{Clip, Command, Discover};
use crate::events::AppEvent;
use crate::songlink;
use crate::ui::context::{self, MenuRow};
use crate::ui::{albums, artist_page, leave_now_playing, Ui};
use flaccy_shared::discover::album::{Album, Family};
use flaccy_shared::discover::copy;
use flaccy_shared::discover::person::Place;
use flaccy_shared::discover::wall::Wall;
use gtk::prelude::*;
use gtk::{gio, glib};
use std::cell::Cell;
use std::rc::Rc;
use std::sync::Arc;

/// Where a press of a tile goes.
#[derive(Clone)]
pub enum Leads {
    Album(Rc<Album>),
    Wall(Wall),
}

/// Whether half minutes of an album are on.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Heard {
    #[default]
    No,
    Playing,
    Paused,
}

pub struct Deeds {
    pub ui: Rc<Ui>,
    pub discover: Rc<Discover>,
    /// The chip that is on, which the walls opened from here begin with.
    pub family: Cell<Option<Family>>,
    /// Counts what was asked to be heard, so only the last of it plays.
    hearing: Cell<u64>,
}

impl Deeds {
    pub fn new(ui: &Rc<Ui>) -> Rc<Self> {
        Rc::new(Self { ui: Rc::clone(ui), discover: ui.core.discover(), family: Cell::new(None), hearing: Cell::new(0) })
    }

    pub fn follow(self: &Rc<Self>, leads: &Leads) {
        match leads {
            Leads::Album(album) => self.open(album),
            Leads::Wall(wall) => self.open_wall(*wall),
        }
    }

    pub fn open(&self, album: &Rc<Album>) {
        super::album::push(&self.ui, album);
    }

    pub fn open_wall(&self, wall: Wall) {
        super::wall::push(&self.ui, wall, self.family.get());
    }

    /// The main button of an album: plays one the library has, takes the mark
    /// off one that is owned elsewhere, and puts any other on the Wantlist or
    /// takes it off.
    pub fn press(&self, album: &Rc<Album>) {
        match self.discover.store.standing(album) {
            Place::Owned => self.play(album),
            Place::Held => self.own(album, false),
            place => self.want(album, place != Place::Wanted),
        }
    }

    pub fn want(&self, album: &Album, is_wanted: bool) {
        let words = if !self.discover.store.want(album, is_wanted) {
            copy::WANTLIST_NOT_SAVED
        } else if is_wanted {
            copy::ADDED
        } else {
            copy::REMOVED
        };
        self.ui.core.toast(words);
    }

    /// Marks an album as one the person owns outside of the library, or takes
    /// that back, either with a way back.
    pub fn own(&self, album: &Album, is_held: bool) {
        match self.discover.store.own(album, is_held) {
            Some(marked) => self.ui.core.hub.emit(&AppEvent::DiscoverMarked(Box::new(marked))),
            None => self.ui.core.toast(copy::WANTLIST_NOT_SAVED),
        }
    }

    /// Plays the library's own copy of an album.
    pub fn play(&self, album: &Album) {
        if let Some(own) = self.discover.store.shelved(album) {
            self.discover.previews.stop();
            self.ui.core.play_album_key(&own.key(), false);
        }
    }

    /// Whether half minutes of the album are on, and whether they sound.
    pub fn heard(&self, album: &Album) -> Heard {
        match &self.discover.previews {
            previews if !previews.is_of(&album.id) => Heard::No,
            previews if previews.is_playing() => Heard::Playing,
            _ => Heard::Paused,
        }
    }

    /// Plays half a minute of every song in a row, or pauses and goes on when
    /// it is this album that is on.
    pub fn hear(self: &Rc<Self>, album: &Rc<Album>) {
        self.hearing.set(self.hearing.get() + 1);
        if self.discover.previews.is_of(&album.id) {
            self.discover.previews.obey(Command::Toggle);
            return;
        }
        let (deeds, album, hearing) = (Rc::clone(self), Rc::clone(album), self.hearing.get());
        let (samples, apple) = (Arc::clone(&self.discover.samples), album.apple);
        glib::spawn_future_local(async move {
            let samples = gio::spawn_blocking(move || samples.of(apple)).await.unwrap_or_default();
            if deeds.hearing.get() != hearing {
                return;
            }
            let clips: Vec<Clip> = samples.into_iter().enumerate().filter(|(_, sample)| !sample.url.is_empty()).map(|(at, sample)| clip(&album, at, &sample.title, sample.url)).collect();
            if clips.is_empty() {
                deeds.ui.core.toast(&copy::no_preview(&album.title));
            } else {
                deeds.discover.previews.play(clips);
            }
        });
    }

    /// Opens the places that sell or give the album.
    pub fn get(&self, album: &Rc<Album>) {
        super::offers::present(&self.ui, album);
    }

    /// Opens the page of whoever the album is by. An artist the catalogue knows
    /// comes with their id, so a name two share still opens the right one.
    pub fn open_artist(&self, album: &Album) {
        let edition = self.discover.store.edition();
        let known = edition.as_ref().and_then(|edition| {
            let world = &edition.world;
            Some(&world.catalog.artists[*world.album(world.place(&album.id)?).artists.first()?])
        });
        match known {
            Some(artist) => self.open_artist_named(&artist.name, Some(artist.id.as_str())),
            None => self.open_artist_named(&album.credit, None),
        }
    }

    pub fn open_artist_named(&self, name: &str, id: Option<&str>) {
        leave_now_playing(&self.ui);
        let name = self.ui.core.library.borrow().artist_name(name);
        artist_page::push_artist_page_with_mbid(&self.ui, &name, id.filter(|id| !id.is_empty()).map(str::to_string));
    }

    /// The library's own page of an album.
    pub fn open_shelved(&self, album: &Album) {
        if let Some(own) = self.discover.store.shelved(album) {
            leave_now_playing(&self.ui);
            albums::push_album_detail(&self.ui, &own);
        }
    }

    /// Copies what is passed on: Flaccy's own page of the album, which opens it
    /// in whatever the other person listens with, or its name when Apple has no
    /// number for it.
    fn copy(&self, album: &Album) {
        let link = if album.apple > 0 { songlink::flaccy_link_url(album.apple, true) } else { copy::by(&album.title, &album.credit) };
        self.ui.window.clipboard().set_text(&link);
        self.ui.core.toast(if album.apple > 0 { "Link copied" } else { "Name copied" });
    }

    /// Says no to an album, with a way back.
    fn dismiss(&self, album: &Album) {
        self.discover.store.dismiss(&album.id, true);
        self.ui.core.hub.emit(&AppEvent::DiscoverDismissed { id: album.id.clone(), title: album.title.clone() });
    }

    /// Opens the menu of an album at a point of `parent`. `is_on_its_page`
    /// leaves out what its page shows as buttons.
    pub fn show_menu(self: &Rc<Self>, album: &Rc<Album>, is_on_its_page: bool, parent: &impl IsA<gtk::Widget>, x: f64, y: f64) {
        let place = self.discover.store.standing(album);
        let row = |label: &str, act: fn(&Rc<Deeds>, &Rc<Album>)| {
            let (deeds, album) = (Rc::clone(self), Rc::clone(album));
            MenuRow::new(label, move || act(&deeds, &album))
        };
        let mut first = Vec::new();
        if place == Place::Owned {
            first.push(row(copy::PLAY, |deeds, album| deeds.play(album)));
            first.push(row(copy::GO_TO_ALBUM, |deeds, album| deeds.open_shelved(album)));
            if !is_on_its_page && self.discover.store.is_to_be_bettered(album) {
                first.push(row(copy::GET_IT, |deeds, album| deeds.get(album)));
            }
        } else {
            if !is_on_its_page && place != Place::Held {
                first.push(row(copy::want(place == Place::Wanted), |deeds, album| deeds.press(album)));
            }
            first.push(match place {
                Place::Held => row(copy::own(true), |deeds, album| deeds.own(album, false)),
                _ => row(copy::own(false), |deeds, album| deeds.own(album, true)),
            });
            if !is_on_its_page {
                first.push(row(copy::GET_IT, |deeds, album| deeds.get(album)));
            }
        }
        if album.apple > 0 && !is_on_its_page {
            first.push(row(copy::hear(self.heard(album) == Heard::Playing), |deeds, album| deeds.hear(album)));
        }
        let mut second = vec![row(copy::GO_TO_ARTIST, |deeds, album| deeds.open_artist(album))];
        second.push(row(if album.apple > 0 { copy::COPY_LINK } else { "Copy Name" }, |deeds, album| deeds.copy(album)));
        let third = if !place.is_theirs() && !album.is_only_apples() { vec![row(copy::NOT_INTERESTED, |deeds, album| deeds.dismiss(album))] } else { Vec::new() };
        context::popup_rows_at(parent, vec![first, second, third], x, y);
    }
}

/// Half a minute of the song at `at` of an album, under the name the album's
/// tiles and its page know it by.
pub fn clip(album: &Rc<Album>, at: usize, title: &str, address: String) -> Clip {
    Clip { key: key(album, at), address, title: title.into(), artist: album.credit.clone(), album: Rc::clone(album) }
}

/// The name the clip of the song at `at` of an album is known by.
pub fn key(album: &Album, at: usize) -> String {
    format!("{} {at}", album.id)
}
