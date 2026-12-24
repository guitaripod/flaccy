//! The cards of a wall as GTK's grid reads them. Each becomes an object when
//! the grid comes to it: a wall of everything is 34,000 of them.

use flaccy_shared::discover::shelves::Card;
use gtk::gio::prelude::*;
use gtk::gio::subclass::prelude::*;
use gtk::{gio, glib};

mod imp {
    use super::*;
    use std::cell::RefCell;

    #[derive(Default)]
    pub struct Cards {
        pub cards: RefCell<Vec<Card>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Cards {
        const NAME: &'static str = "FlaccyDiscoverCards";
        type Type = super::Cards;
        type Interfaces = (gio::ListModel,);
    }

    impl ObjectImpl for Cards {}

    impl ListModelImpl for Cards {
        fn item_type(&self) -> glib::Type {
            glib::BoxedAnyObject::static_type()
        }

        fn n_items(&self) -> u32 {
            self.cards.borrow().len() as u32
        }

        fn item(&self, position: u32) -> Option<glib::Object> {
            self.cards.borrow().get(position as usize).map(|card| glib::BoxedAnyObject::new(*card).upcast())
        }
    }
}

glib::wrapper! {
    pub struct Cards(ObjectSubclass<imp::Cards>) @implements gio::ListModel;
}

impl Default for Cards {
    fn default() -> Self {
        glib::Object::new()
    }
}

impl Cards {
    pub fn show(&self, cards: Vec<Card>) {
        let count = cards.len() as u32;
        let before = self.imp().cards.replace(cards).len() as u32;
        self.items_changed(0, before, count);
    }
}
