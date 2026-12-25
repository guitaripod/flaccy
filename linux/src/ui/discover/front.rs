//! Discover's own page: today's album, with a ranking, a calendar and more
//! beside it where the window has room, and the shelves under them over its
//! whole width, two or three to a line on a big display. Words typed in the
//! search box put what they find in the page's place.

use super::chips::Chips;
use super::deeds::{Deeds, Leads};
use super::faces::{CardFace, DoorFace};
use super::ink::px;
use super::list::List;
use super::scene::Scene;
use super::search::Search;
use super::shelf::{once_laid_out, Content, Shelf, GAP};
use super::states::{self, Notice, Skeleton, Trouble, Unknown};
use super::strip::Lay;
use super::tile::Face;
use super::today::{Pose, TodayCard};
use super::wash::Wash;
use crate::discover::{Ask, Look};
use crate::events::AppEvent;
use crate::ui::{resize, ui_scale, Ui};
use adw::prelude::*;
use flaccy_shared::discover::album::{Album, Family};
use flaccy_shared::discover::board::Front;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::details::AlbumDetails;
use flaccy_shared::discover::front_page::{Block, FrontPage};
use flaccy_shared::discover::shelves::{Page, Shelf as Stock, ShelfKind};
use flaccy_shared::discover::wall::Wall;
use flaccy_shared::discover::words::TodayWords;
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::Arc;

/// The most lists that stand beside today's album.
const MOST_LISTS: usize = 4;

/// The page as it is in hand: what it was made of and what stands on it.
struct Made {
    scene: Scene,
    page: Arc<Page>,
    family: Option<Family>,
}

struct State {
    deeds: Rc<Deeds>,
    root: gtk::Overlay,
    main: gtk::Box,
    bar: gtk::Box,
    chips: Rc<Chips>,
    scroll: gtk::ScrolledWindow,
    body: gtk::Box,
    stage: gtk::Box,
    today: TodayCard,
    lists: Vec<Rc<List>>,
    notice: Notice,
    unknown: Unknown,
    foot: gtk::Button,
    sources: gtk::Label,
    wash: Wash,
    trouble: Trouble,
    skeleton: Skeleton,
    search: Rc<Search>,
    shelves: RefCell<HashMap<ShelfKind, Rc<Shelf>>>,
    front: Cell<Option<Front>>,
    made: RefCell<Option<Made>>,
    /// Counts the pages asked for, so an answer that was overtaken is dropped.
    making: Cell<u64>,
    lines: RefCell<Vec<Vec<Block>>>,
    /// Whether the shelves wait for the end of the layout to be looked for.
    is_waiting: Cell<bool>,
    details: RefCell<Option<(String, AlbumDetails)>>,
    /// Whether `details` are all there will be, and not what stands for them while they are read.
    are_details_read: Cell<bool>,
    /// The album whose colours the wash has, and what is asked for them.
    washed: RefCell<Option<(String, Ask)>>,
}

/// An empty place in the sidebar's stack, which becomes the page when it is
/// first looked at: none of it is needed, and nothing is fetched, before.
pub fn build(ui: &Rc<Ui>) -> gtk::Widget {
    let place = adw::Bin::builder().hexpand(true).vexpand(true).build();
    let ui = Rc::clone(ui);
    place.connect_map(move |place| {
        if place.child().is_some() || ui.warming.get() {
            return;
        }
        let state = State::new(&ui);
        place.set_child(Some(&state.root));
        state.listen();
        let page = Rc::downgrade(&state);
        super::demo::follow(&state.deeds, move |family| {
            if let Some(page) = page.upgrade() {
                page.narrow(family);
            }
        });
    });
    place.upcast()
}

impl State {
    fn new(ui: &Rc<Ui>) -> Rc<Self> {
        Rc::new_cyclic(|state: &std::rc::Weak<State>| {
            let deeds = Deeds::new(ui);
            let chosen = state.clone();
            let chips = Chips::new(move |family| {
                if let Some(state) = chosen.upgrade() {
                    state.narrow(family);
                }
            });
            let bar = gtk::Box::builder().spacing(20).css_classes(["discover-bar"]).build();
            bar.append(chips.widget());
            bar.append(&browse_all(&deeds, &["flat", "discover-link"]));
            let body = gtk::Box::builder().orientation(gtk::Orientation::Vertical).css_classes(["discover-body"]).build();
            let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::External).hexpand(true).vexpand(true).child(&body).build();
            ui.register_scroller(&scroll);
            let main = gtk::Box::builder().orientation(gtk::Orientation::Vertical).build();
            main.append(&bar);
            main.append(&scroll);
            let wash = Wash::new();
            let root = gtk::Overlay::builder().child(wash.widget()).build();
            let (trouble, skeleton, search) = (Trouble::new(&deeds.discover.store), Skeleton::default(), Search::new(&deeds));
            for part in [main.upcast_ref::<gtk::Widget>(), skeleton.upcast_ref(), trouble.widget().upcast_ref(), search.widget().upcast_ref()] {
                part.set_visible(false);
                root.add_overlay(part);
            }
            Self {
                today: TodayCard::new(&deeds),
                lists: (0..MOST_LISTS).map(|_| List::new(&deeds)).collect(),
                notice: Notice::new(&deeds.discover.store),
                unknown: Unknown::new(ui),
                foot: browse_all(&deeds, &["pill", "discover-foot"]),
                sources: states::sources(copy::PAGE_SOURCES, None),
                stage: gtk::Box::builder().build(),
                deeds,
                root,
                main,
                bar,
                chips,
                scroll,
                body,
                wash,
                trouble,
                skeleton,
                search,
                shelves: RefCell::default(),
                front: Cell::new(None),
                made: RefCell::default(),
                making: Cell::new(0),
                lines: RefCell::default(),
                is_waiting: Cell::new(false),
                details: RefCell::default(),
                are_details_read: Cell::new(false),
                washed: RefCell::default(),
            }
        })
    }

    fn listen(self: &Rc<Self>) {
        self.stage.append(&self.today);
        self.lists.iter().for_each(|list| self.stage.append(list.widget()));
        let state = Rc::clone(self);
        self.deeds.ui.core.hub.subscribe_widget(&self.root, move |_, event| match event {
            AppEvent::DiscoverChanged => {
                state.render();
                state.search.listen_again();
            }
            AppEvent::PreviewChanged => state.follow_preview(),
            AppEvent::SearchChanged(_) if state.root.is_mapped() => state.look_for(),
            AppEvent::SearchSubmitted if state.root.is_mapped() => state.search.open_first(),
            AppEvent::LookChanged => {
                state.dress();
                state.search.stand();
            }
            _ => {}
        });
        let state = Rc::downgrade(self);
        self.root.connect_map(move |_| {
            if let Some(state) = state.upgrade() {
                state.appear();
            }
        });
        let state = Rc::downgrade(self);
        self.scroll.vadjustment().connect_value_changed(move |_| {
            if let Some(state) = state.upgrade() {
                state.scrolled();
            }
        });
        let state = Rc::downgrade(self);
        self.scroll.vadjustment().connect_changed(move |_| {
            if let Some(state) = state.upgrade() {
                state.scrolled_soon();
            }
        });
        let state = Rc::downgrade(self);
        resize::watch_size(&self.root, move |_, _| {
            if let Some(state) = state.upgrade() {
                state.dress();
            }
        });
        self.skeleton.set_can_target(false);
        self.today.wait();
        self.appear();
    }

    fn appear(self: &Rc<Self>) {
        if self.deeds.ui.warming.get() {
            return;
        }
        self.deeds.discover.store.open(false);
        self.look_for();
        self.render();
    }

    fn narrow(self: &Rc<Self>, family: Option<Family>) {
        self.deeds.family.set(family);
        self.scroll.vadjustment().set_value(0.0);
        self.render();
    }
}

/// How the page is made and shown.
impl State {
    /// Stands the page for the room it has now.
    fn dress(self: &Rc<Self>) {
        let zoom = ui_scale::current();
        let (width, height) = (f64::from(self.root.width()) / zoom, f64::from(self.root.height()) / zoom - 46.0);
        if width <= 1.0 {
            return;
        }
        let front = Front::new(width, height);
        self.front.set(Some(front));
        self.bar.set_margin_start(px(front.margin));
        self.bar.set_margin_end(px(front.margin));
        self.today.set_pose(pose(&front));
        let wide = px(front.today);
        let tall = if front.has_stage() { px(front.stage_height()) } else { self.today.tall(wide) };
        self.skeleton.stand(front, self.today.outline(wide, tall), tall);
        self.arrange();
        self.render();
    }

    /// Makes the page anew when what it is made of has changed, away from the
    /// main thread, and says what stands in its place until then.
    fn render(self: &Rc<Self>) {
        self.show_state();
        let Some(scene) = Scene::now(&self.deeds.discover.store) else { return };
        let family = self.deeds.family.get();
        let is_made = self.made.borrow().as_ref().is_some_and(|made| made.scene.is(&scene) && made.family == family && made.page.today.map(|pick| pick.album) == self.deeds.discover.store.pick().map(|pick| pick.album));
        if is_made {
            return self.show_notice();
        }
        self.making.set(self.making.get() + 1);
        let (state, making, pick, own) = (Rc::downgrade(self), self.making.get(), self.deeds.discover.store.pick(), scene.clone());
        glib::spawn_future_local(async move {
            let page = gio::spawn_blocking(move || Page::new(&own.edition.world, &own.person, &own.today.day(), family, pick)).await;
            let (Some(state), Ok(page)) = (state.upgrade(), page) else { return };
            if state.making.get() == making {
                *state.made.borrow_mut() = Some(Made { scene, page: Arc::new(page), family });
                state.arrange();
                state.show_state();
            }
        });
    }

    /// Whether the page, the shape of it, the reason there is none or what was
    /// searched for is seen.
    fn show_state(self: &Rc<Self>) {
        let store = &self.deeds.discover.store;
        let is_searching = self.search.is_open();
        let is_made = self.made.borrow().is_some();
        let failure = store.failure().filter(|_| !store.is_reading() && store.edition().is_none());
        self.search.widget().set_visible(is_searching);
        self.main.set_visible(is_made && !is_searching);
        self.wash.widget().set_visible(is_made && !is_searching);
        self.trouble.widget().set_visible(!is_made && failure.is_some() && !is_searching);
        if let Some(failure) = failure {
            self.trouble.show(failure);
        }
        let is_waiting = !is_made && failure.is_none() && !is_searching;
        if is_waiting {
            self.skeleton.set_visible(true);
            self.skeleton.appear();
        } else if is_made && !is_searching {
            self.skeleton.leave();
        } else {
            self.skeleton.set_visible(false);
        }
    }

    fn show_notice(&self) {
        let store = &self.deeds.discover.store;
        if let (Some(edition), Some(failure)) = (store.edition(), store.failure()) {
            self.notice.show(edition.date(), failure);
        }
    }

    /// Puts what the page holds where the window has room for it.
    fn arrange(self: &Rc<Self>) {
        let (made, Some(front)) = (self.made.borrow(), self.front.get()) else { return };
        let Some(made) = made.as_ref() else { return };
        let store = &self.deeds.discover.store;
        self.show_notice();
        let day = made.scene.today.day();
        let shown = FrontPage {
            world: made.scene.world(),
            page: &made.page,
            day,
            is_whole: made.scene.edition.is_whole,
            is_known: made.scene.person.is_known(),
            is_old: store.failure().is_some(),
        };
        self.chips.show(&made.page.families, made.family);
        self.unknown.show(made.scene.person.artists.len());
        self.show_foot(&made.scene, made.family);
        self.stand_stage(&shown, &front, &made.scene);
        let lines: Vec<Vec<Block>> = shown.lines(&front).into_iter().filter(|line| line[0] != Block::Chips).collect();
        self.stand_shelves(&lines, &shown, &front, &made.scene);
        if *self.lines.borrow() != lines {
            self.stand_lines(&lines);
            *self.lines.borrow_mut() = lines;
        }
        self.space_lines(&front);
        self.show_wash(made);
        self.scrolled_soon();
    }

    fn stand_stage(self: &Rc<Self>, page: &FrontPage, front: &Front, scene: &Scene) {
        let stage = page.stage(front);
        self.stage.set_spacing(px(front.gap));
        self.today.set_pose(pose(front));
        self.today.set_hexpand(true);
        let tall = if front.has_stage() { px(front.stage_height()) } else { -1 };
        self.today.set_height_request(tall);
        for (at, list) in self.lists.iter().enumerate() {
            list.widget().set_visible(at < stage.len());
            list.widget().set_width_request(px(front.list));
            if let Some(shelf) = stage.get(at) {
                list.show(shelf, front.places, scene);
            }
        }
        self.show_today(page, scene);
    }

    fn show_today(self: &Rc<Self>, page: &FrontPage, scene: &Scene) {
        let Some(pick) = page.page.today else { return self.today.wait() };
        let world = scene.world();
        let album = Rc::new(world.album(pick.album).clone());
        let details = self.details.borrow();
        let known = details.as_ref().filter(|(id, _)| *id == album.id).map(|(_, details)| details);
        let place = scene.person.place(world, pick.album);
        self.today.show(&album, TodayWords::new(&album, known, pick.because, world, place), place);
        let is_new = known.is_none();
        drop(details);
        if is_new {
            self.read_details(&album);
        }
        self.today.settle(self.are_details_read.get());
    }

    /// Reads what the critics said of today's album and how its story begins:
    /// what is kept first, then what the server has newer.
    fn read_details(self: &Rc<Self>, album: &Rc<Album>) {
        let id = album.id.clone();
        *self.details.borrow_mut() = Some((id.clone(), AlbumDetails::default()));
        self.are_details_read.set(false);
        let (state, files) = (Rc::downgrade(self), Arc::clone(&self.deeds.discover.files));
        glib::spawn_future_local(async move {
            let found = gio::spawn_blocking({
                let id = id.clone();
                move || super::album::details(&files, &id)
            });
            let (found, Some(state)) = (found.await.ok().flatten(), state.upgrade()) else { return };
            let is_current = state.details.borrow().as_ref().is_some_and(|(now, _)| *now == id);
            if !is_current {
                return;
            }
            state.are_details_read.set(true);
            match found {
                Some(found) => {
                    *state.details.borrow_mut() = Some((id, found));
                    state.arrange();
                }
                None => state.today.settle(true),
            }
        });
    }

    /// Counts what the button leads to: a wall opened from a page of one family is narrowed to that family.
    fn show_foot(&self, scene: &Scene, family: Option<Family>) {
        let count = scene.world().count(family);
        self.foot.set_label(&format!("Browse All {}", copy::albums(count).replacen("album", "Album", 1)));
    }

    fn stand_shelves(self: &Rc<Self>, lines: &[Vec<Block>], page: &FrontPage, front: &Front, scene: &Scene) {
        let (cover, gap) = front.shelf(GAP);
        let zoom = ui_scale::current();
        let mut kept = HashMap::new();
        for line in lines {
            for (at, block) in line.iter().enumerate() {
                let Block::Shelf(kind) = block else { continue };
                let Some(stock) = page.shelf(*kind) else { continue };
                let known = self.shelves.borrow().get(kind).cloned();
                let shelf = known.unwrap_or_else(|| self.make_shelf(*kind));
                let (outer, inner) = (px(front.margin), px(front.gap / 2.0));
                let is_last = at + 1 == line.len();
                let lay = Lay { side: px(cover), gap: gap * zoom, leading: if at == 0 { outer } else { inner }, trailing: if is_last { outer } else { inner } };
                shelf.lay(lay);
                shelf.widget().set_hexpand(is_last);
                shelf.widget().set_width_request(if is_last { -1 } else { lay.leading + px(front.lane()) + lay.trailing });
                shelf.show(content(stock, scene));
                kept.insert(*kind, shelf);
            }
        }
        *self.shelves.borrow_mut() = kept;
    }

    fn make_shelf(self: &Rc<Self>, kind: ShelfKind) -> Rc<Shelf> {
        let shelf = Shelf::new(&self.deeds, &self.scroll);
        let state = Rc::downgrade(self);
        shelf.on_leave(Box::new(move |direction, x| state.upgrade().is_some_and(|state| state.walk(direction, kind, x))));
        shelf
    }

    /// Puts the lines on the page one under the other.
    fn stand_lines(&self, lines: &[Vec<Block>]) {
        while let Some(line) = self.body.first_child() {
            if let Some(shared) = line.downcast_ref::<gtk::Box>().filter(|line| line.has_css_class("discover-shared")) {
                while let Some(shelf) = shared.first_child() {
                    shared.remove(&shelf);
                }
            }
            self.body.remove(&line);
        }
        for line in lines {
            if line.len() == 1 {
                self.body.append(&self.block(line[0]));
                continue;
            }
            let shared = gtk::Box::builder().css_classes(["discover-shared"]).build();
            line.iter().for_each(|block| shared.append(&self.block(*block)));
            self.body.append(&shared);
        }
    }

    fn block(&self, block: Block) -> gtk::Widget {
        match block {
            Block::Notice => self.notice.widget().clone().upcast(),
            Block::Today | Block::Waiting => self.stage.clone().upcast(),
            Block::Unknown => self.unknown.widget().clone().upcast(),
            Block::Shelf(kind) => self.shelves.borrow()[&kind].widget().clone().upcast(),
            Block::Browse => self.foot.clone().upcast(),
            Block::Chips | Block::Sources => self.sources.clone().upcast(),
        }
    }

    /// Gives every line its room at both sides and under it. A shelf keeps its
    /// own, which its albums scroll through.
    fn space_lines(&self, front: &Front) {
        let lines = self.lines.borrow();
        let mut widget = self.body.first_child();
        for line in &*lines {
            let Some(here) = widget else { break };
            let is_shelf = matches!(line[0], Block::Shelf(_));
            let side = if is_shelf { 0 } else { px(front.margin) };
            here.set_margin_start(side);
            here.set_margin_end(side);
            here.set_margin_bottom(px(match line[0] {
                Block::Notice => 10.0,
                Block::Waiting | Block::Today | Block::Unknown => 28.0,
                Block::Shelf(_) => 14.0,
                Block::Browse => 18.0,
                Block::Chips => 0.0,
                Block::Sources => 16.0,
            }));
            widget = here.next_sibling();
        }
        self.foot.set_halign(gtk::Align::Start);
    }

    /// Takes the colours of today's album for the top of the page and for the
    /// ground of its card.
    fn show_wash(self: &Rc<Self>, made: &Made) {
        let art = made.page.today.map(|pick| made.scene.world().album(pick.album).art.clone()).unwrap_or_default();
        if self.washed.borrow().as_ref().is_some_and(|(shown, _)| *shown == art) {
            return;
        }
        let state = Rc::downgrade(self);
        let ask = self.deeds.discover.covers.ask(&art, Look::Wash, move |wash| {
            if let Some(state) = state.upgrade() {
                state.wash.show(wash);
                state.today.set_wash(Some(wash.clone()));
            }
        });
        *self.washed.borrow_mut() = Some((art, ask));
    }

    fn follow_preview(&self) {
        let made = self.made.borrow();
        if let Some((made, pick)) = made.as_ref().and_then(|made| made.page.today.map(|pick| (made, pick))) {
            self.today.follow_preview(made.scene.person.place(made.scene.world(), pick.album));
        }
        self.lists.iter().for_each(|list| list.follow_preview());
        self.shelves.borrow().values().for_each(|shelf| shelf.follow_preview());
        self.search.follow_preview();
    }
}

/// Scrolling, the keys and the search box.
impl State {
    /// Fades the wash with the page and makes the shelves that come near.
    fn scrolled(&self) {
        self.wash.scrolled(self.scroll.vadjustment().value());
        self.shelves.borrow().values().for_each(|shelf| shelf.come_near_in(&self.scroll));
    }

    /// The same once the page has been laid out, which where a shelf stands
    /// is only known after.
    fn scrolled_soon(self: &Rc<Self>) {
        if self.is_waiting.replace(true) {
            return;
        }
        let state = Rc::downgrade(self);
        once_laid_out(&self.scroll, move || {
            if let Some(state) = state.upgrade() {
                state.is_waiting.set(false);
                state.scrolled();
            }
        });
    }

    /// Takes the keys from one shelf to the next line's, to the album nearest
    /// to where they were.
    fn walk(&self, direction: gtk::DirectionType, from: ShelfKind, x: f64) -> bool {
        let lines = self.lines.borrow();
        let Some(here) = lines.iter().position(|line| line.contains(&Block::Shelf(from))) else { return false };
        let others: Vec<&Vec<Block>> = if direction == gtk::DirectionType::Up { lines[..here].iter().rev().collect() } else { lines[here + 1..].iter().collect() };
        others.first().is_some_and(|line| {
            let shelves = self.shelves.borrow();
            let found: Vec<_> = line.iter().filter_map(|block| if let Block::Shelf(kind) = block { shelves.get(kind) } else { None }).collect();
            let nearest = found.iter().copied().min_by_key(|shelf| super::strip::middle_in_window(shelf.widget().upcast_ref()).map_or(i64::MAX, |middle| (middle - x).abs() as i64));
            nearest.is_some_and(|shelf| {
                shelf.come_near();
                shelf.enter(x)
            })
        })
    }

    /// Shows what the words in the search box find.
    fn look_for(self: &Rc<Self>) {
        let was = self.search.is_open();
        self.search.look_for(self.deeds.ui.query.borrow().trim());
        if was != self.search.is_open() {
            self.show_state();
        }
    }
}

/// How today's album stands on a page laid out as `front` says.
fn pose(front: &Front) -> Pose {
    if front.has_stage() { Pose::Stage } else if front.lies { Pose::Lying(front.lines) } else { Pose::Standing }
}

fn browse_all(deeds: &Rc<Deeds>, classes: &[&str]) -> gtk::Button {
    let button = gtk::Button::builder().label(copy::BROWSE_ALL).valign(gtk::Align::Center).css_classes(classes).build();
    let deeds = Rc::clone(deeds);
    button.connect_clicked(move |_| deeds.open_wall(Wall::Everything));
    button
}

/// What a shelf of the page shows.
fn content(stock: &Stock, scene: &Scene) -> Content {
    let (kind, world) = (stock.kind, scene.world());
    let holds_doors = !stock.doors.is_empty();
    let (cards, doors, own) = (stock.cards.clone(), stock.doors.clone(), scene.clone());
    Content {
        title: copy::shelf_title(kind, world),
        subtitle: copy::shelf_subtitle(kind, &scene.edition.country),
        wall: (!holds_doors).then_some(Wall::Shelf(kind)),
        count: if holds_doors { doors.len() } else { cards.len() },
        holds_doors,
        make: Box::new(move |at| -> (Rc<dyn Face>, Leads) {
            if holds_doors {
                return (DoorFace::new(&doors[at], own.world()), Leads::Wall(doors[at].leads.into()));
            }
            let look = own.look(&cards[at], Some(kind));
            let album = Rc::clone(&look.album);
            (CardFace::new(look), Leads::Album(album))
        }),
    }
}
