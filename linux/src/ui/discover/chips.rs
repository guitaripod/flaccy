//! The families of music a page can be narrowed to, as a row of chips over it.
//! They work as the library's own do: a lit one shows a cross, and a click on
//! it goes back to all of it.

use crate::ui::edge_fade::EdgeFade;
use crate::ui::filter_chips;
use flaccy_shared::discover::album::Family;
use flaccy_shared::discover::copy;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

struct Chip {
    family: Option<Family>,
    button: gtk::ToggleButton,
    cross: gtk::Image,
}

pub struct Chips {
    root: EdgeFade,
    row: gtk::Box,
    chips: RefCell<Vec<Chip>>,
    chosen: Cell<Option<Family>>,
    is_lighting: Cell<bool>,
    on_choice: Box<dyn Fn(Option<Family>)>,
}

impl Chips {
    pub fn new(on_choice: impl Fn(Option<Family>) + 'static) -> Rc<Self> {
        let row = gtk::Box::builder().spacing(8).build();
        let root = filter_chips::strip(&row);
        root.set_margin_end(0);
        Rc::new(Self { root, row, chips: RefCell::default(), chosen: Cell::new(None), is_lighting: Cell::new(false), on_choice: Box::new(on_choice) })
    }

    pub fn widget(&self) -> &EdgeFade {
        &self.root
    }

    /// Offers everything and then `families`, with `chosen` lit.
    pub fn show(self: &Rc<Self>, families: &[Family], chosen: Option<Family>) {
        let wanted: Vec<Option<Family>> = std::iter::once(None).chain(families.iter().copied().map(Some)).collect();
        let is_same = self.chips.borrow().iter().map(|chip| chip.family).eq(wanted.iter().copied());
        if !is_same {
            for chip in self.chips.take() {
                self.row.remove(&chip.button);
            }
            let made: Vec<Chip> = wanted.into_iter().map(|family| self.chip(family)).collect();
            made.iter().for_each(|chip| self.row.append(&chip.button));
            *self.chips.borrow_mut() = made;
        }
        self.light(chosen);
    }

    fn chip(self: &Rc<Self>, family: Option<Family>) -> Chip {
        let (button, _, cross) = filter_chips::chip(family.map_or(copy::ALL, copy::family));
        filter_chips::show_when_focused(&button);
        let chips = Rc::downgrade(self);
        button.connect_toggled(move |button| {
            let Some(chips) = chips.upgrade().filter(|chips| !chips.is_lighting.get()) else { return };
            let chosen = family.filter(|_| button.is_active());
            chips.light(chosen);
            (chips.on_choice)(chosen);
        });
        Chip { family, button, cross }
    }

    fn light(&self, chosen: Option<Family>) {
        let was = self.chosen.replace(chosen);
        self.is_lighting.set(true);
        for chip in &*self.chips.borrow() {
            let is_lit = chip.family == chosen;
            chip.button.set_active(is_lit);
            chip.cross.set_visible(is_lit && chosen.is_some());
            chip.button.set_tooltip_text((is_lit && chosen.is_some()).then_some("Click again to show everything"));
            if is_lit && was != chosen {
                filter_chips::show(chip.button.upcast_ref());
            }
        }
        self.is_lighting.set(false);
    }
}
