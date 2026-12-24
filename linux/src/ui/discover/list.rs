//! A list beside today's album on a stage: exactly as many lines as the stage
//! is tall, so it never scrolls.

use super::deeds::{Deeds, Leads};
use super::faces::{Lead, RowFace};
use super::ink::px;
use super::scene::Scene;
use super::shelf::heading;
use super::tile::Tile;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::shelves::{Shelf, ShelfKind};
use flaccy_shared::discover::wall::Wall;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// How tall the name over the lines is, in points.
const HEADING: f64 = 44.0;

pub struct List {
    deeds: Rc<Deeds>,
    root: gtk::Box,
    title: gtk::Label,
    see_all: gtk::Button,
    head: gtk::Box,
    rows: RefCell<Vec<Tile>>,
    kind: Cell<Option<ShelfKind>>,
}

impl List {
    pub fn new(deeds: &Rc<Deeds>) -> Rc<Self> {
        let title = heading("discover-title");
        title.set_hexpand(true);
        let see_all = gtk::Button::builder().label(copy::SEE_ALL).css_classes(["flat", "discover-link"]).build();
        let head = gtk::Box::builder().spacing(12).valign(gtk::Align::Start).build();
        head.append(&title);
        head.append(&see_all);
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).hexpand(false).build();
        root.append(&head);
        let list = Rc::new(Self { deeds: Rc::clone(deeds), root, title, see_all, head, rows: RefCell::default(), kind: Cell::new(None) });
        let weak = Rc::downgrade(&list);
        list.see_all.connect_clicked(move |_| {
            if let Some((list, kind)) = weak.upgrade().and_then(|list| list.kind.get().map(|kind| (list, kind))) {
                list.deeds.open_wall(Wall::Shelf(kind));
            }
        });
        list
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    /// Shows the first `most` albums of a shelf.
    pub fn show(&self, shelf: &Shelf, most: usize, scene: &Scene) {
        let title = copy::shelf_title(shelf.kind, scene.world());
        self.kind.set(Some(shelf.kind));
        self.title.set_label(&title);
        self.see_all.update_property(&[gtk::accessible::Property::Label(&format!("{}, {title}", copy::SEE_ALL))]);
        self.head.set_height_request(px(HEADING));
        let cards = &shelf.cards[..shelf.cards.len().min(most)];
        let mut rows = self.rows.borrow_mut();
        while rows.len() < cards.len() {
            let row = Tile::new();
            self.root.append(&row);
            rows.push(row);
        }
        for row in rows.split_off(cards.len()) {
            self.root.remove(&row);
        }
        for (row, card) in rows.iter().zip(cards) {
            let look = scene.look(card, Some(shelf.kind));
            let lead = if shelf.kind == ShelfKind::Soon { Lead::Leaf } else if card.rank > 0 { Lead::Place } else { Lead::Nothing };
            let album = Rc::clone(&look.album);
            row.show(RowFace::new(look, lead), &self.deeds, Leads::Album(album));
            row.wake(&self.deeds.discover.covers, 0);
        }
    }

    pub fn follow_preview(&self) {
        self.rows.borrow().iter().for_each(Tile::follow_preview);
    }
}
