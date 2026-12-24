//! The filters of a wall: what is left out, the least the critics must have
//! given, and the genre, the decade and the kind, each choice with how many
//! albums it would leave.

use super::ink::px;
use super::parts::link;
use adw::prelude::*;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::filter::{Filter, SCORES};
use flaccy_shared::discover::wall::Choices;
use flaccy_shared::discover::world::World;
use flaccy_shared::load_progress::group_digits;
use std::cell::{Cell, RefCell};
use std::collections::HashSet;
use std::rc::Rc;

/// How many choices of a group are seen before the rest is asked for.
const FEWEST: usize = 8;

struct Choice {
    name: String,
    count: Option<usize>,
    is_on: bool,
    /// The filter a press of it asks for.
    leaves: Filter,
}

struct Group {
    name: &'static str,
    choices: Vec<Choice>,
}

pub struct Filters {
    root: gtk::Box,
    clear: gtk::Button,
    owned: gtk::Switch,
    groups: gtk::Box,
    on_choice: Box<dyn Fn(Filter)>,
    filter: RefCell<Filter>,
    /// The groups all of whose choices are seen.
    opened: RefCell<HashSet<&'static str>>,
    shown: RefCell<Vec<Group>>,
    /// Whether the switch is being set and not pressed.
    is_showing: Cell<bool>,
}

impl Filters {
    pub fn new(on_choice: impl Fn(Filter) + 'static) -> Rc<Self> {
        let clear = link("Clear Filters", None);
        let owned = gtk::Switch::builder().valign(gtk::Align::Center).build();
        let words = gtk::Label::builder().label("Hide What I Own").xalign(0.0).hexpand(true).mnemonic_widget(&owned).css_classes(["discover-choice-name"]).build();
        let hides = gtk::Box::builder().spacing(px(8.0)).css_classes(["discover-switch"]).build();
        hides.append(&words);
        hides.append(&owned);
        let groups = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(18.0)).build();
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(12.0)).css_classes(["discover-filters"]).build();
        for part in [clear.upcast_ref::<gtk::Widget>(), hides.upcast_ref(), groups.upcast_ref()] {
            root.append(part);
        }
        let filters = Rc::new(Self { root, clear, owned, groups, on_choice: Box::new(on_choice), filter: RefCell::default(), opened: RefCell::default(), shown: RefCell::default(), is_showing: Cell::new(false) });
        let own = Rc::downgrade(&filters);
        filters.clear.connect_clicked(move |_| {
            if let Some(own) = own.upgrade() {
                (own.on_choice)(Filter::default());
            }
        });
        let own = Rc::downgrade(&filters);
        filters.owned.connect_active_notify(move |owned| {
            if let Some(own) = own.upgrade().filter(|own| !own.is_showing.get()) {
                let hides_owned = owned.is_active();
                let filter = own.filter.borrow().clone();
                (own.on_choice)(Filter { hides_owned, ..filter });
            }
        });
        filters
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    pub fn show(self: &Rc<Self>, filter: &Filter, choices: &Choices, world: &World) {
        *self.filter.borrow_mut() = filter.clone();
        self.is_showing.set(true);
        self.owned.set_active(filter.hides_owned);
        self.is_showing.set(false);
        self.clear.set_visible(filter.count() > 0);
        *self.shown.borrow_mut() = groups(filter, choices, world);
        self.fill();
    }

    /// Stands the groups anew, with the keys left on the choice they were on.
    fn fill(self: &Rc<Self>) {
        let held = self.root.root().and_then(|root| root.focus()).filter(|focus| focus.is_ancestor(&self.groups)).map(|focus| focus.widget_name());
        while let Some(old) = self.groups.first_child() {
            self.groups.remove(&old);
        }
        for group in &*self.shown.borrow() {
            self.groups.append(&self.group(group, held.as_deref()));
        }
    }

    fn group(self: &Rc<Self>, group: &Group, held: Option<&str>) -> gtk::Box {
        let list = gtk::Box::builder().orientation(gtk::Orientation::Vertical).build();
        list.append(&gtk::Label::builder().label(group.name).xalign(0.0).css_classes(["discover-choices"]).build());
        let is_open = self.opened.borrow().contains(group.name) || group.choices.len() <= FEWEST + 1;
        for (_, choice) in group.choices.iter().enumerate().filter(|(at, choice)| is_open || *at < FEWEST || choice.is_on) {
            let row = self.row(choice);
            row.set_widget_name(&format!("{} {}", group.name, choice.name));
            let is_held = held == Some(row.widget_name().as_str());
            list.append(&row);
            if is_held {
                row.grab_focus();
            }
        }
        if !is_open {
            let (more, own, name) = (link("Show All", None), Rc::downgrade(self), group.name);
            more.connect_clicked(move |_| {
                if let Some(own) = own.upgrade() {
                    own.opened.borrow_mut().insert(name);
                    own.fill();
                }
            });
            list.append(&more);
        }
        list
    }

    fn row(self: &Rc<Self>, choice: &Choice) -> gtk::ToggleButton {
        let content = gtk::Box::builder().spacing(px(8.0)).build();
        content.append(&gtk::Image::builder().icon_name(if choice.is_on { "flaccy-check-circle-symbolic" } else { "flaccy-circle-symbolic" }).pixel_size(px(16.0)).build());
        content.append(&gtk::Label::builder().label(&choice.name).xalign(0.0).hexpand(true).ellipsize(gtk::pango::EllipsizeMode::End).css_classes(["discover-choice-name"]).build());
        if let Some(count) = choice.count {
            content.append(&gtk::Label::builder().label(group_digits(count)).css_classes(["discover-choice-count"]).build());
        }
        let row = gtk::ToggleButton::builder().child(&content).active(choice.is_on).css_classes(["flat", "discover-choice"]).build();
        let spoken = choice.count.map_or_else(|| choice.name.clone(), |count| format!("{}, {}", choice.name, copy::albums(count)));
        row.update_property(&[gtk::accessible::Property::Label(&spoken)]);
        let (own, leaves) = (Rc::downgrade(self), choice.leaves.clone());
        row.connect_clicked(move |_| {
            if let Some(own) = own.upgrade() {
                (own.on_choice)(leaves.clone());
            }
        });
        row
    }
}

/// The groups there is something to choose in: more than one choice, or one
/// that is on and can be let go of.
fn groups(filter: &Filter, choices: &Choices, world: &World) -> Vec<Group> {
    let mut groups = vec![
        Group {
            name: "Critics",
            choices: SCORES.iter().map(|score| Choice { name: format!("{score} and up"), count: None, is_on: filter.score == *score, leaves: Filter { score: if filter.score == *score { 0 } else { *score }, ..filter.clone() } }).collect(),
        },
        Group {
            name: "Genre",
            choices: choices
                .families
                .iter()
                .map(|(family, count)| {
                    let is_on = filter.family == Some(*family);
                    Choice { name: copy::family(*family).into(), count: Some(*count), is_on, leaves: Filter { family: (!is_on).then_some(*family), genre: None, ..filter.clone() } }
                })
                .collect(),
        },
    ];
    if filter.family.is_some() {
        let style = |(genre, count): &(usize, usize)| {
            let is_on = filter.genre == Some(*genre);
            Choice { name: world.catalog.genres[*genre].name.clone(), count: Some(*count), is_on, leaves: Filter { genre: (!is_on).then_some(*genre), ..filter.clone() } }
        };
        groups.push(Group { name: "Style", choices: choices.genres.iter().map(style).collect() });
    }
    let decade = |(decade, count): &(i32, usize)| {
        let is_on = filter.decade == Some(*decade);
        Choice { name: copy::decade(*decade), count: Some(*count), is_on, leaves: Filter { decade: (!is_on).then_some(*decade), ..filter.clone() } }
    };
    groups.push(Group { name: "Decade", choices: choices.decades.iter().map(decade).collect() });
    let kind = |(kind, count): &(flaccy_shared::discover::album::Kind, usize)| {
        let is_on = filter.kind == Some(*kind);
        Choice { name: copy::kind(*kind).into(), count: Some(*count), is_on, leaves: Filter { kind: (!is_on).then_some(*kind), ..filter.clone() } }
    };
    groups.push(Group { name: "Kind", choices: choices.kinds.iter().map(kind).collect() });
    groups.retain(|group| group.choices.len() > 1 || group.choices.iter().any(|choice| choice.is_on));
    groups
}
