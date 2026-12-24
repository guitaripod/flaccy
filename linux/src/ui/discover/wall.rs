//! A wall of albums: everything on a shelf, by an artist, of a decade, of a
//! prize, or all there is, with the filters beside it on a big window and
//! behind a button on a small one.

use super::deeds::{Deeds, Leads};
use super::faces::CardFace;
use super::filters::Filters;
use super::hung::Cards;
use super::ink::px;
use super::scene::Scene;
use super::shelf::{back, heading};
use super::tile::Tile;
use crate::events::AppEvent;
use crate::ui::{controls, leave_now_playing, resize, ui_scale, Ui};
use adw::prelude::*;
use flaccy_shared::discover::album::Family;
use flaccy_shared::discover::board::{Grid, SIDE_WIDTH};
use flaccy_shared::discover::copy;
use flaccy_shared::discover::filter::{Filter, Sort};
use flaccy_shared::discover::shelves::Card;
use flaccy_shared::discover::wall::{hung, Choices, Wall};
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::sync::Arc;

/// What is over and under a card, for it to lift and cast a shadow in.
const OVER: f64 = 6.0;
const UNDER: f64 = 16.0;
const POPOVER: (f64, f64) = (288.0, 560.0);

/// Opens a wall, narrowed to the family whose chip was lit where it was opened
/// from. An artist is asked for by name, so theirs is always whole.
pub fn push(ui: &Rc<Ui>, wall: Wall, family: Option<Family>) {
    leave_now_playing(ui);
    let hanging = Hanging::new(ui, wall, family.filter(|_| !matches!(wall, Wall::Artist(_))));
    let place = adw::NavigationPage::builder().title(hanging.title.label()).child(&hanging.root).build();
    let own = Rc::clone(&hanging);
    ui.core.hub.subscribe_widget(&place, move |_, event| match event {
        AppEvent::DiscoverChanged => own.hang(false),
        AppEvent::PreviewChanged => own.each_tile(Tile::follow_preview),
        AppEvent::LookChanged => own.stand(),
        _ => {}
    });
    ui.nav.push(&place);
}

/// Every card of a wall before its filters, and the scene it was made for.
type Whole = (Scene, Arc<Vec<Card>>);

struct Hanging {
    deeds: Rc<Deeds>,
    wall: Wall,
    root: gtk::Box,
    head: gtk::Box,
    /// The line of the wall's name and the one under it, one of which holds
    /// the buttons.
    lines: [gtk::Box; 2],
    tools: gtk::Box,
    title: gtk::Label,
    line: gtk::Label,
    sort: gtk::DropDown,
    button: gtk::MenuButton,
    says: gtk::Label,
    behind: gtk::ScrolledWindow,
    column: gtk::ScrolledWindow,
    filters: Rc<Filters>,
    scroll: gtk::ScrolledWindow,
    grid: gtk::GridView,
    cards: Cards,
    nothing: adw::StatusPage,
    filter: RefCell<Filter>,
    choices: RefCell<Choices>,
    scene: RefCell<Option<Scene>>,
    whole: RefCell<Option<Whole>>,
    /// Counts the walls asked for, so an answer that was overtaken is dropped.
    hanging: Cell<u64>,
    plan: Cell<Option<Grid>>,
}

impl Hanging {
    fn new(ui: &Rc<Ui>, wall: Wall, family: Option<Family>) -> Rc<Self> {
        let deeds = Deeds::new(ui);
        let (title, line) = (heading("discover-name"), heading("discover-subtitle"));
        if let Some(edition) = deeds.discover.store.edition() {
            title.set_label(&wall.title(&edition.world));
        }
        let names = gtk::Box::builder().orientation(gtk::Orientation::Vertical).hexpand(true).valign(gtk::Align::Center).build();
        names.append(&title);
        names.append(&line);
        let sort = gtk::DropDown::from_strings(&Sort::ALL.map(copy::sort));
        sort.set_valign(gtk::Align::Center);
        sort.set_tooltip_text(Some("Sort By"));
        let (button, says, behind) = filters_button();
        let tools = gtk::Box::builder().spacing(px(12.0)).build();
        if let Some(artist) = artist_button(&deeds, wall) {
            tools.append(&artist);
        }
        tools.append(&button);
        tools.append(&sort);
        let (first, second) = (gtk::Box::builder().spacing(px(12.0)).build(), gtk::Box::new(gtk::Orientation::Horizontal, 0));
        first.append(&back(ui));
        first.append(&names);
        first.append(&tools);
        let head = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(8.0)).css_classes(["discover-head"]).build();
        head.append(&first);
        head.append(&second);
        let (cards, grid) = (Cards::default(), gtk::GridView::builder().tab_behavior(gtk::ListTabBehavior::Item).css_classes(["discover-wall"]).build());
        grid.set_model(Some(&gtk::NoSelection::new(Some(cards.clone()))));
        let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).hexpand(true).vexpand(true).child(&grid).build();
        ui.register_scroller(&scroll);
        let nothing = adw::StatusPage::builder().icon_name("flaccy-search-symbolic").title("No Album Fits These Filters").visible(false).build();
        let clear = gtk::Button::builder().label("Clear Filters").halign(gtk::Align::Center).css_classes(["pill"]).build();
        nothing.set_child(Some(&clear));
        let hung = gtk::Overlay::builder().child(&scroll).build();
        hung.add_overlay(&nothing);
        let column = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::External).hexpand(false).visible(false).build();
        let below = gtk::Box::builder().vexpand(true).build();
        below.append(&column);
        below.append(&hung);
        let root = gtk::Box::builder().orientation(gtk::Orientation::Vertical).css_classes(["discover-page"]).build();
        root.append(&head);
        root.append(&below);
        let hanging = Rc::new_cyclic(|own: &std::rc::Weak<Self>| {
            let (own, filter) = (own.clone(), RefCell::new(Filter { family, ..Filter::default() }));
            let filters = Filters::new(move |filter| {
                if let Some(own) = own.upgrade() {
                    own.narrow(filter);
                }
            });
            Self { deeds, wall, root, head, lines: [first, second], tools, title, line, sort, button, says, behind, column, filters, scroll, grid, cards, nothing, filter, choices: RefCell::default(), scene: RefCell::default(), whole: RefCell::default(), hanging: Cell::new(0), plan: Cell::new(None) }
        });
        hanging.listen(&clear);
        hanging
    }

    fn listen(self: &Rc<Self>, clear: &gtk::Button) {
        self.grid.set_factory(Some(&self.factory()));
        let own = Rc::downgrade(self);
        self.sort.connect_selected_notify(move |_| {
            if let Some(own) = own.upgrade() {
                own.hang(true);
            }
        });
        let own = Rc::downgrade(self);
        clear.connect_clicked(move |_| {
            if let Some(own) = own.upgrade() {
                own.narrow(Filter::default());
            }
        });
        let own = Rc::downgrade(self);
        resize::watch_size(&self.root, move |_, _| {
            if let Some(own) = own.upgrade() {
                own.stand();
            }
        });
        let previews = Rc::clone(&self.deeds.discover.previews);
        self.root.connect_unmap(move |_| previews.stop());
        self.hang(false);
    }

    fn narrow(self: &Rc<Self>, filter: Filter) {
        *self.filter.borrow_mut() = filter;
        self.hang(true);
    }

    /// Hangs what the filters leave, away from the main thread, and goes back
    /// to the first of it when it was asked for by a choice.
    fn hang(self: &Rc<Self>, is_chosen: bool) {
        let Some(scene) = Scene::now(&self.deeds.discover.store) else { return };
        self.hanging.set(self.hanging.get() + 1);
        let (hanging, wall, filter, sort) = (self.hanging.get(), self.wall, self.filter.borrow().clone(), self.sorted());
        let kept = self.whole.borrow().as_ref().filter(|(before, _)| before.is(&scene)).map(|(_, all)| Arc::clone(all));
        let (own, before) = (Rc::downgrade(self), scene.clone());
        glib::spawn_future_local(async move {
            let made = gio::spawn_blocking(move || {
                let (world, person) = (scene.world(), &scene.person);
                let all = kept.unwrap_or_else(|| Arc::new(wall.cards(world, person, &scene.today.day())));
                let left = hung(&all, world, person, &filter, sort);
                let line = wall.summary(world, person, &all, left.cards.len());
                (all, left, line)
            });
            let (Ok((all, left, line)), Some(own)) = (made.await, own.upgrade()) else { return };
            if own.hanging.get() != hanging {
                return;
            }
            let subtitle = own.wall.shelf().map(|kind| copy::shelf_subtitle(kind, own.deeds.discover.store.country())).unwrap_or_default();
            own.line.set_label(&copy::joined([subtitle, line]));
            own.nothing.set_visible(left.cards.is_empty());
            *own.scene.borrow_mut() = Some(before.clone());
            *own.whole.borrow_mut() = Some((before, all));
            *own.choices.borrow_mut() = left.choices;
            own.cards.show(left.cards);
            own.show_filters();
            if is_chosen {
                controls::scroll_list_to_top(&own.scroll);
            }
        });
    }

    fn sorted(&self) -> Sort {
        Sort::ALL.get(self.sort.selected() as usize).copied().unwrap_or_default()
    }

    fn show_filters(&self) {
        let filter = self.filter.borrow();
        let count = filter.count();
        self.says.set_label(&if count > 0 { format!("Filters \u{00B7} {count}") } else { "Filters".into() });
        if let Some(scene) = &*self.scene.borrow() {
            self.filters.show(&filter, &self.choices.borrow(), scene.world());
        }
    }

    /// Stands the wall for the room it has: its filters in a column beside it
    /// or behind their button, and as many covers to a line as fit.
    fn stand(self: &Rc<Self>) {
        let width = f64::from(self.root.width()) / ui_scale::current();
        if width <= 1.0 {
            return;
        }
        let plan = Grid::new(width);
        let before = self.plan.replace(Some(plan));
        let (margin, half) = (px(plan.margin), px(plan.gap / 2.0));
        self.head.set_margin_start(margin);
        self.head.set_margin_end(margin);
        self.move_tools(width < SIDE_WIDTH);
        self.grid.set_margin_start((if plan.filters > 0.0 { px(32.0) } else { margin }) - half);
        self.grid.set_margin_end(margin - half);
        self.grid.set_min_columns(plan.columns as u32);
        self.grid.set_max_columns(plan.columns as u32);
        self.column.set_margin_start(margin);
        self.column.set_width_request(px(plan.filters));
        if before.map(|before| before.filters > 0.0) != Some(plan.filters > 0.0) {
            self.move_filters(plan.filters > 0.0);
        }
        self.each_tile(|tile| {
            dress(tile, half);
            if tile.is_mapped() {
                self.wake(tile);
            }
        });
    }

    /// Puts the buttons at the end of the wall's name, or under it where the
    /// name would have no room beside them.
    fn move_tools(&self, is_narrow: bool) {
        let [first, second] = &self.lines;
        let place = if is_narrow { second } else { first };
        second.set_visible(is_narrow);
        let stands = self.tools.parent().and_downcast::<gtk::Box>();
        if stands.as_ref() != Some(place) {
            if let Some(stands) = stands {
                stands.remove(&self.tools);
            }
            place.append(&self.tools);
        }
    }

    fn move_filters(&self, has_column: bool) {
        self.behind.set_child(gtk::Widget::NONE);
        self.column.set_child(gtk::Widget::NONE);
        if has_column { &self.column } else { &self.behind }.set_child(Some(self.filters.widget()));
        self.column.set_visible(has_column);
        self.button.set_visible(!has_column);
        if has_column {
            self.button.popdown();
        }
    }

    fn factory(self: &Rc<Self>) -> gtk::SignalListItemFactory {
        let factory = gtk::SignalListItemFactory::new();
        let own = Rc::downgrade(self);
        factory.connect_setup(move |_, item| {
            let (Some(item), Some(own)) = (item.downcast_ref::<gtk::ListItem>(), own.upgrade()) else { return };
            let tile = Tile::new();
            dress(&tile, own.half_a_gap());
            let own = Rc::downgrade(&own);
            tile.connect_map(move |tile| {
                if let Some(own) = own.upgrade() {
                    own.wake(tile);
                }
            });
            item.set_focusable(false);
            item.set_selectable(false);
            item.set_activatable(false);
            item.set_child(Some(&tile));
        });
        let own = Rc::downgrade(self);
        factory.connect_bind(move |_, item| {
            let (Some((tile, card)), Some(own)) = (bound(item), own.upgrade()) else { return };
            let Some(scene) = own.scene.borrow().clone() else { return };
            let look = scene.look(&card, own.wall.shelf());
            let album = Rc::clone(&look.album);
            tile.show(CardFace::new(look), &own.deeds, Leads::Album(album));
            if tile.is_mapped() {
                own.wake(&tile);
            }
        });
        factory.connect_unbind(|_, item| {
            if let Some((tile, _)) = bound(item) {
                tile.rest();
            }
        });
        factory
    }

    /// Gets the picture of a tile that has come into sight.
    fn wake(&self, tile: &Tile) {
        if let Some(plan) = self.plan.get() {
            tile.wake(&self.deeds.discover.covers, px(plan.cover));
        }
    }

    fn half_a_gap(&self) -> i32 {
        px(self.plan.get().map_or(0.0, |plan| plan.gap) / 2.0)
    }

    fn each_tile(&self, act: impl Fn(&Tile)) {
        let mut child = self.grid.first_child();
        while let Some(item) = child {
            if let Some(tile) = item.first_child().and_downcast_ref::<Tile>() {
                act(tile);
            }
            child = item.next_sibling();
        }
    }
}

fn dress(tile: &Tile, half: i32) {
    tile.set_margin_start(half);
    tile.set_margin_end(half);
    tile.set_margin_top(px(OVER));
    tile.set_margin_bottom(px(UNDER));
    tile.set_valign(gtk::Align::Start);
}

fn bound(item: &glib::Object) -> Option<(Tile, Card)> {
    let item = item.downcast_ref::<gtk::ListItem>()?;
    let card = *item.item().and_downcast::<glib::BoxedAnyObject>()?.borrow::<Card>();
    Some((item.child().and_downcast::<Tile>()?, card))
}

/// The button the filters stand behind on a window without room for their
/// column, the label that says how many are on, and the place they stand in.
fn filters_button() -> (gtk::MenuButton, gtk::Label, gtk::ScrolledWindow) {
    let says = gtk::Label::new(Some("Filters"));
    let content = gtk::Box::builder().spacing(px(6.0)).build();
    content.append(&gtk::Image::from_icon_name("flaccy-filter-symbolic"));
    content.append(&says);
    let (width, most) = POPOVER;
    let place = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).propagate_natural_height(true).max_content_height(px(most)).width_request(px(width)).build();
    let popover = gtk::Popover::builder().child(&place).css_classes(["discover-filters-popover"]).build();
    let button = gtk::MenuButton::builder().child(&content).popover(&popover).valign(gtk::Align::Center).build();
    (button, says, place)
}

/// The way from an artist's wall to their page.
fn artist_button(deeds: &Rc<Deeds>, wall: Wall) -> Option<gtk::Button> {
    let Wall::Artist(place) = wall else { return None };
    let edition = deeds.discover.store.edition()?;
    let artist = edition.world.catalog.artists.get(place)?;
    let button = gtk::Button::builder().label(copy::GO_TO_ARTIST).valign(gtk::Align::Center).build();
    let (deeds, name, id) = (Rc::clone(deeds), artist.name.clone(), artist.id.clone());
    button.connect_clicked(move |_| deeds.open_artist_named(&name, Some(&id)));
    Some(button)
}
