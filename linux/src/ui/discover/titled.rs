//! The name of a shelf or of a grid of albums over what it means, with the way
//! to all of it.

use super::deeds::Deeds;
use super::ink::px;
use super::shelf::heading;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::wall::Wall;
use gtk::prelude::*;
use std::cell::Cell;
use std::rc::Rc;

pub struct Titled {
    root: gtk::Box,
    title: gtk::Label,
    subtitle: gtk::Label,
    see_all: gtk::Button,
    wall: Rc<Cell<Option<Wall>>>,
}

impl Titled {
    pub fn new(deeds: &Rc<Deeds>) -> Self {
        let (title, subtitle) = (heading("discover-title"), heading("discover-subtitle"));
        for line in [&title, &subtitle] {
            line.set_wrap(true);
            line.set_lines(2);
        }
        let names = gtk::Box::builder().orientation(gtk::Orientation::Vertical).hexpand(true).spacing(1).build();
        names.append(&title);
        names.append(&subtitle);
        let see_all = gtk::Button::builder().label(copy::SEE_ALL).valign(gtk::Align::Start).css_classes(["flat", "discover-link"]).build();
        let root = gtk::Box::builder().spacing(px(12.0)).build();
        root.append(&names);
        root.append(&see_all);
        let wall: Rc<Cell<Option<Wall>>> = Rc::default();
        let (deeds, leads) = (Rc::clone(deeds), Rc::clone(&wall));
        see_all.connect_clicked(move |_| {
            if let Some(wall) = leads.get() {
                deeds.open_wall(wall);
            }
        });
        Self { root, title, subtitle, see_all, wall }
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    pub fn title(&self) -> gtk::glib::GString {
        self.title.label()
    }

    /// `subtitle` is empty where the name needs none; `wall` is where the way
    /// to all of it leads.
    pub fn show(&self, title: &str, subtitle: &str, wall: Option<Wall>) {
        self.title.set_label(title);
        self.subtitle.set_label(subtitle);
        self.subtitle.set_visible(!subtitle.is_empty());
        self.wall.set(wall);
        self.see_all.set_visible(wall.is_some());
        self.see_all.update_property(&[gtk::accessible::Property::Label(&format!("{}, {title}", copy::SEE_ALL))]);
    }
}
