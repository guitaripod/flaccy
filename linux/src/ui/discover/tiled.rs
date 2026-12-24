//! Albums under a name, in as many columns as they have room for. There are a
//! few dozen of them at most, so every one is there.

use super::deeds::{Deeds, Leads};
use super::faces::CardFace;
use super::ink::px;
use super::scene::AlbumLook;
use super::tile::Tile;
use super::titled::Titled;
use flaccy_shared::discover::board::Grid;
use flaccy_shared::discover::wall::Wall;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

pub const BETWEEN_LINES: f64 = 22.0;

pub struct Tiled {
    deeds: Rc<Deeds>,
    root: gtk::Box,
    name: Titled,
    grid: gtk::Grid,
    tiles: RefCell<Vec<Tile>>,
    stands: Cell<(usize, i32, usize)>,
}

impl Tiled {
    pub fn new(deeds: &Rc<Deeds>) -> Self {
        let (name, grid) = (Titled::new(deeds), gtk::Grid::new());
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(10.0)).visible(false).build();
        root.append(name.widget());
        root.append(&grid);
        Self { deeds: Rc::clone(deeds), root, name, grid, tiles: RefCell::default(), stands: Cell::default() }
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    /// Says what the albums are; `wall` is where the way to all of them leads.
    pub fn name(&self, title: &str, subtitle: &str, wall: Option<Wall>) {
        self.name.show(title, subtitle, wall);
    }

    /// Shows the albums, and nothing at all when there are none.
    pub fn show(&self, looks: Vec<AlbumLook>) {
        self.root.set_visible(!looks.is_empty());
        let mut tiles = self.tiles.borrow_mut();
        let kept = looks.len().min(tiles.len());
        for gone in tiles.split_off(kept) {
            self.grid.remove(&gone);
        }
        while tiles.len() < looks.len() {
            tiles.push(Tile::new());
        }
        for (tile, look) in tiles.iter().zip(looks) {
            let album = Rc::clone(&look.album);
            tile.show(CardFace::new(look), &self.deeds, Leads::Album(album));
        }
    }

    /// Stands the albums in the columns of `plan` and gets their covers.
    pub fn stand(&self, plan: &Grid) {
        let (tiles, side) = (self.tiles.borrow(), px(plan.cover));
        self.grid.set_column_spacing(px(plan.gap) as u32);
        self.grid.set_row_spacing(px(BETWEEN_LINES) as u32);
        let stands = (plan.columns, side, tiles.len());
        let is_same = self.stands.replace(stands) == stands;
        for (at, tile) in tiles.iter().enumerate() {
            if !is_same {
                if tile.parent().is_some() {
                    self.grid.remove(tile);
                }
                tile.set_side(side);
                self.grid.attach(tile, (at % plan.columns) as i32, (at / plan.columns) as i32, 1, 1);
            }
            tile.wake(&self.deeds.discover.covers, side);
        }
    }

    pub fn follow_preview(&self) {
        self.tiles.borrow().iter().for_each(Tile::follow_preview);
    }
}
