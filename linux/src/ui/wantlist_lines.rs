//! The lines of the Wantlist's page, of which those that Discover has a page of
//! open it.

use crate::db::{NewReleaseRow, WantlistItemRow};
use crate::discover::Loan;
use crate::ui::discover::{Deeds, Leads};
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::discover::edition::Edition;
use flaccy_shared::discover::wall::Wall;
use std::cell::RefCell;
use std::rc::Rc;
use std::sync::{Arc, Weak};

/// What a line of the list names, which Discover may have a page of.
pub enum Named {
    Album(String, String),
    Artist(String),
    Song,
}

impl Named {
    pub fn item(item: &WantlistItemRow) -> Self {
        match item.kind.as_str() {
            "album" => Self::Album(item.title.clone(), item.artist.clone()),
            "artist" => Self::Artist(item.artist.clone()),
            _ => Self::Song,
        }
    }

    pub fn release(release: &NewReleaseRow) -> Self {
        Self::Album(release.album.clone(), release.artist.clone())
    }

    /// The page Discover has of an album or the wall of an artist, as far as
    /// the catalogue in hand knows them.
    fn leads(&self, deeds: &Deeds) -> Option<Leads> {
        let store = &deeds.discover.store;
        match self {
            Self::Album(title, credit) => store.album_titled(title, credit).map(Leads::Album),
            Self::Artist(name) => store.artist_named(name).map(|place| Leads::Wall(Wall::Artist(place))),
            Self::Song => None,
        }
    }
}

/// The page's lines and what each names. Those that Discover has a page of open
/// it, which a newer catalogue says anew without a line being made again.
pub struct Lines {
    deeds: Rc<Deeds>,
    lists: RefCell<Vec<(gtk::ListBox, Rc<Vec<Named>>)>>,
    /// The catalogue the lines were last held against.
    held_against: RefCell<Weak<Edition>>,
}

impl Lines {
    pub fn new(ui: &Rc<Ui>) -> Self {
        Self { deeds: Deeds::new(ui), lists: RefCell::default(), held_against: RefCell::default() }
    }

    /// Has the catalogue read for the lines, and keeps it for as long as the
    /// loan is held.
    pub fn lend(&self) -> Rc<Loan> {
        self.deeds.discover.store.lend()
    }

    pub fn clear(&self) {
        self.lists.take();
        self.held_against.take();
    }

    pub fn list(&self, rows: impl Iterator<Item = (Named, gtk::ListBoxRow)>) -> gtk::ListBox {
        let list = gtk::ListBox::builder()
            .tab_behavior(gtk::ListTabBehavior::Item)
            .selection_mode(gtk::SelectionMode::None)
            .build();
        list.add_css_class("boxed-list");
        let names: Vec<Named> = rows
            .map(|(named, row)| {
                row.set_activatable(false);
                list.append(&row);
                named
            })
            .collect();
        let names = Rc::new(names);
        self.lists.borrow_mut().push((list.clone(), Rc::clone(&names)));
        let deeds = Rc::clone(&self.deeds);
        list.connect_row_activated(move |_, row| {
            if let Some(leads) = names.get(row.index().max(0) as usize).and_then(|named| named.leads(&deeds)) {
                deeds.follow(&leads);
            }
        });
        list
    }

    /// Lets the lines be clicked that the catalogue in hand has a page for.
    /// While there is none they stay as the last one left them.
    pub fn lead(&self) {
        let Some(edition) = self.deeds.discover.store.edition().map(|edition| Arc::downgrade(&edition)) else { return };
        if self.held_against.borrow().ptr_eq(&edition) {
            return;
        }
        for (list, names) in self.lists.borrow().iter() {
            for (index, named) in names.iter().enumerate() {
                let Some(row) = list.row_at_index(index as i32) else { continue };
                let is_known = named.leads(&self.deeds).is_some();
                row.set_activatable(is_known);
                row.set_cursor_from_name(is_known.then_some("pointer"));
            }
        }
        self.held_against.replace(edition);
    }
}
