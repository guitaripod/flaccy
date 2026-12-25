//! The catalogue as it stands today, what the person's own music says of it,
//! and the album picked for the day. Every page of Discover reads it, and Home
//! the one album it shows. It reads the network while a page of Discover is
//! open, and otherwise only when Home runs out of albums for the days to come.
//! Whatever changes is told by `AppEvent::DiscoverChanged`. Mirrors
//! `DiscoverStore` of the Apple clients.

use super::covers::Covers;
use crate::app::AppCore;
use crate::db::discover::{Before, OWNED};
use crate::db::{Db, WantlistItemRow};
use crate::events::AppEvent;
use crate::logger;
use chrono::Offset;
use flaccy_library::discover::edition::{self, Edition};
use flaccy_library::discover::files::{Failure, Files};
use flaccy_library::discover::listening::{self, Mine};
use flaccy_library::discover::memory::Memory;
use flaccy_library::library::Album as Shelved;
use flaccy_shared::day_order;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::find::Finder;
use flaccy_shared::discover::leaf::{self, Leaf};
use flaccy_shared::discover::person::{Person, Place};
use flaccy_shared::discover::taste::{self, Day, Pick};
use flaccy_shared::discover::{covers, dates};
use flaccy_shared::home::album_key;
use gtk::prelude::*;
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::rc::{Rc, Weak};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// How long an answer stands before the server is asked again.
const STANDS_FOR: Duration = Duration::from_secs(3 * 60 * 60);
/// How long the library is left to settle before it is held against the
/// catalogue again.
const SETTLING: Duration = Duration::from_millis(800);
/// How long Home waits before it has the network asked for its albums again.
const HOME_ASKS_EVERY: Duration = Duration::from_secs(60 * 60);
/// How often a catalogue on loan is looked after, which is how long it stays in
/// hand for the next page like the last.
const LOOKS_AFTER_LOANS_EVERY: Duration = Duration::from_secs(3 * 60);

/// The person's own date and listening day, held so a page can be made for it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Today {
    date: String,
    number: i64,
}

impl Today {
    fn now() -> Self {
        let now = chrono::Local::now();
        let number = day_order::day_of(now.timestamp(), i64::from(now.offset().fix().local_minus_utc()));
        Self { date: dates::written(number), number }
    }

    pub fn day(&self) -> Day<'_> {
        Day { date: &self.date, number: self.number }
    }
}

/// Keeps the catalogue in hand for a page outside of Discover for as long as
/// the page holds it.
pub struct Loan;

/// That an album was marked as owned, or that this was taken back, as much of it
/// as it takes to undo.
#[derive(Clone, Debug)]
pub struct Marked {
    pub album: Album,
    pub is_held: bool,
    before: Option<Before>,
}

/// What the reading thread hands over.
enum News {
    Edition(Arc<Edition>, Person),
    /// Nothing more comes. The answer of the server when it was asked.
    Done(Option<Result<(), Failure>>),
}

pub struct Store {
    core: Weak<AppCore>,
    files: Arc<Files>,
    covers: Rc<Covers>,
    country: String,
    memory: RefCell<Memory>,
    edition: RefCell<Option<Arc<Edition>>>,
    person: RefCell<Arc<Person>>,
    today: RefCell<Today>,
    pick: Cell<Option<Pick>>,
    failure: Cell<Option<Failure>>,
    answered_at: Cell<Option<Instant>>,
    is_reading: Cell<bool>,
    /// Counts what changed about the library, so only the last change is
    /// answered.
    hearing: Cell<u64>,
    /// Counts the weeks picked ahead, so only the last of them is kept.
    looking: Cell<u64>,
    /// Whether a page of Discover has been open, which then keeps the
    /// catalogue in hand.
    is_wanted: Cell<bool>,
    loans: RefCell<Vec<Weak<Loan>>>,
    looks_after_loans: Cell<bool>,
    stocked_at: Cell<Option<Instant>>,
    /// How many pixels wide Home shows a cover, once it has said so.
    home_pixels: Cell<Option<u32>>,
    /// The day's album when it was said no to or marked as owned, for it to
    /// come back if that is taken back.
    refused: RefCell<Option<Leaf>>,
    /// The library's albums by title and credit, for an album the catalogue in
    /// hand does not hold.
    shelf: RefCell<Option<HashMap<String, Shelved>>>,
    finder: RefCell<Option<Arc<Finder>>>,
}

impl Store {
    pub fn new(core: &Rc<AppCore>, files: Arc<Files>, covers: Rc<Covers>, country: &str) -> Rc<Self> {
        let store = Rc::new(Self {
            core: Rc::downgrade(core),
            files,
            covers,
            country: country.into(),
            memory: RefCell::new(Memory::open(&crate::home_state::data_dir().join("discover.json"))),
            edition: RefCell::default(),
            person: RefCell::default(),
            today: RefCell::new(Today::now()),
            pick: Cell::new(None),
            failure: Cell::new(None),
            answered_at: Cell::new(None),
            is_reading: Cell::new(false),
            hearing: Cell::new(0),
            looking: Cell::new(0),
            is_wanted: Cell::new(false),
            loans: RefCell::default(),
            looks_after_loans: Cell::new(false),
            stocked_at: Cell::new(None),
            home_pixels: Cell::new(None),
            refused: RefCell::default(),
            shelf: RefCell::default(),
            finder: RefCell::default(),
        });
        let weak = Rc::downgrade(&store);
        core.hub.subscribe(move |event| {
            let Some(store) = weak.upgrade() else { return false };
            if matches!(event, AppEvent::LibraryReloaded | AppEvent::WantlistChanged) {
                store.shelf.take();
                store.listen_again();
            }
            true
        });
        store
    }

    pub fn edition(&self) -> Option<Arc<Edition>> {
        self.edition.borrow().clone()
    }

    pub fn person(&self) -> Arc<Person> {
        Arc::clone(&self.person.borrow())
    }

    pub fn today(&self) -> Today {
        self.today.borrow().clone()
    }

    /// The album of the day; none until the whole catalogue is in.
    pub fn pick(&self) -> Option<Pick> {
        self.pick.get()
    }

    /// The album of the day as Home shows it, which asks no catalogue.
    pub fn leaf(&self) -> Option<Leaf> {
        self.memory.borrow().leaf(Today::now().number).cloned()
    }

    /// Why the last question to the server came to nothing.
    pub fn failure(&self) -> Option<Failure> {
        self.failure.get()
    }

    /// Whether anything is still on its way.
    pub fn is_reading(&self) -> bool {
        self.is_reading.get()
    }

    /// The country of the person, in two small letters.
    pub fn country(&self) -> &str {
        &self.country
    }

    /// Brings Discover up to date: what is kept at once, then whatever is
    /// newer. Called when a page of it comes on, and with `anew` when the
    /// person asks.
    pub fn open(self: &Rc<Self>, anew: bool) {
        self.is_wanted.set(true);
        self.read(anew, true);
    }

    /// Has the albums of the days to come picked for Home before it runs out
    /// of them: once there is none for tomorrow, and at most once in a while.
    /// Over a connection that is paid for by the byte they are picked from what
    /// is kept. What is read for it is let go of again when no page of Discover
    /// wants it. Their covers are brought in as wide as Home shows them.
    pub fn stock_home(self: &Rc<Self>, pixels: u32) {
        self.home_pixels.set(Some(pixels));
        self.bring_covers();
        let has_tomorrow = self.memory.borrow().leaf(Today::now().number + 1).is_some();
        let is_early = self.stocked_at.get().is_some_and(|at| at.elapsed() < HOME_ASKS_EVERY);
        if !has_tomorrow && !is_early {
            self.stocked_at.set(Some(Instant::now()));
            self.read(false, !gio::NetworkMonitor::default().is_network_metered());
        }
    }

    /// Has the catalogue read for a page outside of Discover that shows albums
    /// of it, from what is kept and without asking the network. The page hears
    /// of it as Discover's own do. It stays in hand for as long as the loan is
    /// held, and some minutes more for the next.
    pub fn lend(self: &Rc<Self>) -> Rc<Loan> {
        let loan = Rc::new(Loan);
        self.loans.borrow_mut().push(Rc::downgrade(&loan));
        if !self.has_all() {
            self.read(false, false);
        }
        self.look_after_loans();
        loan
    }

    fn look_after_loans(self: &Rc<Self>) {
        if self.looks_after_loans.replace(true) {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::timeout_add_local(LOOKS_AFTER_LOANS_EVERY, move || {
            let Some(store) = weak.upgrade() else { return glib::ControlFlow::Break };
            if store.is_on_loan() || store.is_reading.get() {
                return glib::ControlFlow::Continue;
            }
            store.looks_after_loans.set(false);
            store.rest();
            glib::ControlFlow::Break
        });
    }

    fn is_on_loan(&self) -> bool {
        let mut loans = self.loans.borrow_mut();
        loans.retain(|loan| loan.strong_count() > 0);
        !loans.is_empty()
    }

    /// Whether the whole catalogue is in hand.
    fn has_all(&self) -> bool {
        self.edition.borrow().as_ref().is_some_and(|edition| edition.is_whole)
    }

    /// Reads what is kept, and with `asks` whatever the server has that is
    /// newer.
    fn read(self: &Rc<Self>, anew: bool, asks: bool) {
        self.turn_the_day();
        let is_due = self.answered_at.get().is_none_or(|at| at.elapsed() >= STANDS_FOR);
        let is_whole = self.has_all();
        if self.is_reading.get() || !(anew || is_due || !is_whole) {
            return;
        }
        let Some(listener) = self.listener() else { return };
        self.is_reading.set(true);
        let (news, incoming) = async_channel::unbounded::<News>();
        let (files, country, has_edition) = (Arc::clone(&self.files), self.country.clone(), self.edition.borrow().is_some());
        let reading = std::thread::Builder::new().name("flaccy-discover".into()).spawn(move || {
            let hand_over = |edition: Edition| {
                let person = listener.person(&edition);
                let _ = news.send_blocking(News::Edition(Arc::new(edition), person));
            };
            let kept = if has_edition { None } else { Edition::kept(&files, &country) };
            let is_whole = is_whole || kept.as_ref().is_some_and(|edition| edition.is_whole);
            kept.into_iter().for_each(&hand_over);
            let answer = asks.then(|| edition::renew(&files, &country, is_whole, hand_over).map_or(Ok(()), Err));
            let _ = news.send_blocking(News::Done(answer));
        });
        if let Err(error) = reading {
            logger::error("discover", &format!("could not start reading: {error}"));
            self.is_reading.set(false);
            return;
        }
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            while let Ok(news) = incoming.recv().await {
                let Some(store) = weak.upgrade() else { break };
                store.take(news);
            }
        });
        self.changed();
    }

    fn take(self: &Rc<Self>, news: News) {
        match news {
            News::Edition(edition, mut person) => {
                person.dismissed.extend(self.memory.borrow().dismissed().iter().filter_map(|album| edition.world.place(album)));
                logger::info(
                    "discover",
                    &format!("{}: {} albums, {} of them owned, {} artists known", edition.date(), edition.world.catalog.albums.len(), person.owned.len(), person.artists.len()),
                );
                *self.edition.borrow_mut() = Some(edition);
                *self.person.borrow_mut() = Arc::new(person);
                self.finder.borrow_mut().take();
                self.pick_for_the_day();
            }
            News::Done(answer) => {
                match answer {
                    Some(Err(failure)) => logger::warn("discover", &format!("could not be read: {failure:?}")),
                    Some(Ok(())) => self.answered_at.set(Some(Instant::now())),
                    None => {}
                }
                if let Some(answer) = answer {
                    self.failure.set(answer.err());
                }
                self.is_reading.set(false);
                self.rest();
            }
        }
        self.changed();
    }

    /// Lets go of a catalogue that no page of Discover wants and that nobody
    /// has on loan.
    fn rest(&self) {
        if !self.is_wanted.get() && !self.is_on_loan() {
            self.edition.take();
            self.finder.take();
            self.pick.set(None);
            self.person.replace(Arc::default());
        }
    }

    /// What the person's library, plays and Wantlist are read by, off the main
    /// thread.
    fn listener(&self) -> Option<Listener> {
        let core = self.core.upgrade()?;
        let albums = listening::mine(&core.library.borrow(), crate::samples::SAMPLE_DIR);
        Some(Listener { albums, dismissed: self.memory.borrow().dismissed(), db_path: core.db_path.clone() })
    }

    /// Goes on to the day the clock says, which turns at five in the morning.
    /// Says whether there was one to go on to.
    pub fn turn_the_day(self: &Rc<Self>) -> bool {
        let today = Today::now();
        if today == *self.today.borrow() {
            return false;
        }
        *self.today.borrow_mut() = today;
        self.pick_for_the_day();
        self.changed();
        true
    }

    /// Keeps the album already picked for the day, or picks one. It waits for
    /// the whole catalogue: a feed alone knows too little to choose from.
    fn pick_for_the_day(self: &Rc<Self>) {
        let Some(edition) = self.edition().filter(|edition| edition.is_whole) else { return };
        let (world, person, today) = (&edition.world, self.person(), self.today());
        let past = self.memory.borrow().past(today.number);
        let kept = self.memory.borrow().leaf(today.number).and_then(|leaf| {
            let album = world.place(&leaf.album).filter(|album| !person.dismissed.contains(album) && !person.held.contains(album))?;
            let because = world.catalog.artists.iter().position(|artist| !artist.id.is_empty() && artist.id == leaf.because_id);
            Some(Pick { album, because, score: 0.0 })
        });
        let pick = kept.or_else(|| taste::today(world, &person, &today.day(), &past));
        self.pick.set(pick);
        if let Some(pick) = pick {
            self.look_ahead(edition, person, today, pick, past);
        }
    }

    /// Picks the albums of the days to come behind the one of today, away from
    /// the main thread, for Home to show each on its own morning.
    fn look_ahead(self: &Rc<Self>, edition: Arc<Edition>, person: Arc<Person>, today: Today, pick: Pick, past: HashSet<String>) {
        self.looking.set(self.looking.get() + 1);
        let looking = self.looking.get();
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let week = gio::spawn_blocking(move || leaf::week(&edition.world, &person, &today.day(), pick, &past)).await;
            let (Ok(week), Some(store)) = (week, weak.upgrade()) else { return };
            if store.looking.get() == looking {
                store.lay(week);
            }
        });
    }

    /// Brings in the covers of the days to come, for Home's card to be whole on
    /// a morning without a network. A connection that is paid for by the byte is
    /// left alone.
    fn bring_covers(&self) {
        let Some(pixels) = self.home_pixels.get().filter(|_| !gio::NetworkMonitor::default().is_network_metered()) else { return };
        let arts = self.memory.borrow().week().iter().map(|leaf| leaf.art.clone()).filter(|art| !art.is_empty()).collect();
        self.covers.bring(arts, pixels);
    }

    fn lay(&self, week: Vec<Leaf>) {
        let was = self.leaf();
        self.memory.borrow_mut().lay(week);
        self.bring_covers();
        if self.leaf() != was {
            if let Some(core) = self.core.upgrade() {
                core.hub.emit(&AppEvent::HomeChanged);
            }
        }
    }

    /// Holds the library against the catalogue again, once whatever changed it
    /// has settled.
    fn listen_again(self: &Rc<Self>) {
        self.hearing.set(self.hearing.get() + 1);
        let (hearing, weak) = (self.hearing.get(), Rc::downgrade(self));
        glib::timeout_add_local_once(SETTLING, move || {
            if let Some(store) = weak.upgrade().filter(|store| store.hearing.get() == hearing) {
                store.listen(hearing);
            }
        });
    }

    fn listen(self: &Rc<Self>, hearing: u64) {
        let (Some(edition), Some(listener)) = (self.edition(), self.listener()) else { return };
        let (heard, incoming) = async_channel::bounded::<Person>(1);
        let held_against = Arc::clone(&edition);
        let _ = std::thread::Builder::new().name("flaccy-discover-person".into()).spawn(move || {
            let _ = heard.send_blocking(listener.person(&held_against));
        });
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let (Ok(person), Some(store)) = (incoming.recv().await, weak.upgrade()) else { return };
            let is_current = store.hearing.get() == hearing && store.edition().is_some_and(|now| Arc::ptr_eq(&now, &edition));
            if is_current && person != *store.person() {
                *store.person.borrow_mut() = Arc::new(person);
                store.pick_for_the_day();
                store.changed();
            }
        });
    }

    /// Where an album stands with the person, one the catalogue in hand does not
    /// hold included, which is then known by its name.
    pub fn standing(&self, album: &Album) -> Place {
        if let Some((edition, place)) = self.edition().and_then(|edition| edition.world.place(&album.id).map(|place| (Arc::clone(&edition), place))) {
            return self.person().place(&edition.world, place);
        }
        let Some(core) = self.core.upgrade() else { return Place::None };
        if self.named(album).is_some() {
            return Place::Owned;
        }
        let key = wanted_key(album);
        let is_among = |items: Vec<WantlistItemRow>| items.iter().any(|item| item.norm_key == key);
        if is_among(core.db.fetch_held_albums()) {
            Place::Held
        } else if is_among(core.db.fetch_wanted_items()) {
            Place::Wanted
        } else {
            Place::None
        }
    }

    /// The library's album of the same title and credit.
    fn named(&self, album: &Album) -> Option<Shelved> {
        let library = self.core.upgrade()?.library.borrow().clone();
        let mut shelf = self.shelf.borrow_mut();
        let shelf = shelf.get_or_insert_with(|| library.albums.iter().rev().map(|own| (album_key(&own.title, &own.artist), own.clone())).collect());
        shelf.get(&album_key(&album.title, &album.credit)).cloned()
    }

    /// Puts an album on the Wantlist or takes it off again, one the catalogue
    /// does not hold included. Answers whether that was written down.
    pub fn want(&self, album: &Album, is_wanted: bool) -> bool {
        let Some(core) = self.core.upgrade() else { return false };
        let written = if is_wanted {
            core.db.want_by_hand(&line_of(album, "manual"))
        } else {
            core.db.set_wantlist_state(&wanted_key(album), "dismissed")
        };
        if let Err(error) = written {
            logger::error("discover", &format!("the Wantlist could not be written: {error}"));
            return false;
        }
        self.note(&album.id, |person, place| person.want(place, is_wanted));
        core.hub.emit(&AppEvent::WantlistChanged);
        self.changed();
        true
    }

    /// Changes what is known of the person and an album of the catalogue in
    /// hand, ahead of the library being held against it again.
    fn note(&self, id: &str, change: impl FnOnce(&mut Person, usize)) {
        if let Some(place) = self.edition().and_then(|edition| edition.world.place(id)) {
            change(Arc::make_mut(&mut self.person.borrow_mut()), place);
        }
    }

    /// Marks an album as one the person owns outside of the library, or takes
    /// that back, one the catalogue does not hold included. It is not offered
    /// again while it is marked, and another takes its place when it was the
    /// day's. Answers what undoes it, none when it could not be written down.
    pub fn own(self: &Rc<Self>, album: &Album, is_held: bool) -> Option<Marked> {
        let core = self.core.upgrade()?;
        let written = if is_held { core.db.own_by_hand(&line_of(album, OWNED)) } else { core.db.disown(&wanted_key(album), None).map(|()| None) };
        let before = written.inspect_err(|error| logger::error("discover", &format!("an album could not be marked as owned: {error}"))).ok()?;
        self.follow_mark(&core, album, is_held, false);
        Some(Marked { album: album.clone(), is_held, before })
    }

    /// Undoes what `own` did. Answers whether that was written down.
    pub fn undo(self: &Rc<Self>, marked: &Marked) -> bool {
        if !marked.is_held {
            return self.own(&marked.album, true).is_some();
        }
        let Some(core) = self.core.upgrade() else { return false };
        if let Err(error) = core.db.disown(&wanted_key(&marked.album), marked.before.as_ref()) {
            logger::error("discover", &format!("a mark could not be taken back: {error}"));
            return false;
        }
        self.follow_mark(&core, &marked.album, false, marked.before.as_ref().is_some_and(Before::was_wanted));
        true
    }

    fn follow_mark(self: &Rc<Self>, core: &AppCore, album: &Album, is_held: bool, is_wanted: bool) {
        self.note(&album.id, |person, place| {
            person.hold(place, is_held);
            if is_wanted {
                person.want(place, true);
            }
        });
        core.hub.emit(&AppEvent::WantlistChanged);
        self.offer_again(&album.id, !is_held);
    }

    /// Says no to an album by its id, or takes that back. What is said no to is
    /// not offered again, and another album takes the place of one that was the
    /// day's.
    pub fn dismiss(self: &Rc<Self>, id: &str, is_dismissed: bool) {
        self.memory.borrow_mut().dismiss(id, is_dismissed);
        self.note(id, |person, place| {
            if is_dismissed { person.dismissed.insert(place) } else { person.dismissed.remove(&place) };
        });
        self.offer_again(id, !is_dismissed);
    }

    /// Goes on after an album may no longer be the day's, or may be again: one
    /// that was it comes back.
    fn offer_again(self: &Rc<Self>, id: &str, may_be: bool) {
        if !may_be {
            if let Some(leaf) = self.leaf().filter(|leaf| leaf.album == id) {
                self.refused.replace(Some(leaf));
            }
        } else if let Some(leaf) = self.refused.borrow_mut().take_if(|leaf| leaf.album == id).filter(|leaf| leaf.day == Today::now().number) {
            self.lay(vec![leaf]);
        }
        if self.edition().is_none() {
            return self.read(false, false);
        }
        self.pick_for_the_day();
        self.changed();
    }

    /// The library's own copy of an album, the fullest when it has several.
    pub fn shelved(&self, album: &Album) -> Option<Shelved> {
        let Some((edition, place)) = self.edition().and_then(|edition| edition.world.place(&album.id).map(|place| (Arc::clone(&edition), place))) else { return self.named(album) };
        if !self.person.borrow().owned.contains_key(&place) {
            return None;
        }
        let library = self.core.upgrade()?.library.borrow().clone();
        listening::shelved(&edition.world, place, &library).cloned()
    }

    /// Whether the library has an album in a copy the Wantlist would have
    /// completed, or replaced by a lossless one.
    pub fn is_to_be_bettered(&self, album: &Album) -> bool {
        let (Some(own), Some(core)) = (self.shelved(album), self.core.upgrade()) else { return false };
        let key = crate::wantlist::norm_key("album", &own.title, &own.artist);
        core.db.fetch_wanted_items().iter().any(|item| item.norm_key == key)
    }

    /// The album of the catalogue in hand that a title and a credit name, as a
    /// line of the Wantlist has them.
    pub fn album_titled(&self, title: &str, credit: &str) -> Option<Rc<Album>> {
        let edition = self.edition()?;
        flaccy_library::discover::find(&edition.world, title, credit, 0).map(|place| Rc::new(edition.world.album(place).clone()))
    }

    /// Where the catalogue in hand has the artist who goes by a name.
    pub fn artist_named(&self, name: &str) -> Option<usize> {
        flaccy_library::discover::artist_named(&self.edition()?.world, name, None)
    }

    /// Search over the catalogue in hand, made ready the first time it is
    /// asked for.
    pub fn finder(self: &Rc<Self>, then: impl FnOnce(Arc<Edition>, Arc<Finder>) + 'static) {
        let Some(edition) = self.edition() else { return };
        if let Some(finder) = self.finder.borrow().clone() {
            return then(edition, finder);
        }
        let (ready, incoming) = async_channel::bounded::<Arc<Finder>>(1);
        let searched = Arc::clone(&edition);
        let _ = std::thread::Builder::new().name("flaccy-discover-finder".into()).spawn(move || {
            let _ = ready.send_blocking(Arc::new(Finder::new(&searched.world)));
        });
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let (Ok(finder), Some(store)) = (incoming.recv().await, weak.upgrade()) else { return };
            if store.edition().is_some_and(|now| Arc::ptr_eq(&now, &edition)) {
                *store.finder.borrow_mut() = Some(Arc::clone(&finder));
            }
            then(edition, finder);
        });
    }

    fn changed(&self) {
        if let Some(core) = self.core.upgrade() {
            core.hub.emit(&AppEvent::DiscoverChanged);
        }
    }
}

fn wanted_key(album: &Album) -> String {
    crate::wantlist::norm_key("album", &album.title, &album.credit)
}

/// A line of the Wantlist's list for an album, as the person's own doing.
fn line_of(album: &Album, source: &str) -> WantlistItemRow {
    WantlistItemRow {
        norm_key: wanted_key(album),
        kind: "album".into(),
        title: album.title.clone(),
        artist: album.credit.clone(),
        image_url: covers::address(&album.art, 600),
        source: source.into(),
        score: 1_000.0,
        reason: "Added by you".into(),
        play_count: 0,
    }
}

/// The person's own music as another thread reads it.
struct Listener {
    albums: Vec<Mine>,
    dismissed: HashSet<String>,
    db_path: PathBuf,
}

impl Listener {
    fn person(&self, edition: &Edition) -> Person {
        match Db::open(&self.db_path) {
            Ok(db) => listening::person(&edition.world, &self.albums, self.dismissed.clone(), &db, chrono::Utc::now().timestamp()),
            Err(error) => {
                logger::error("discover", &format!("could not open the library: {error}"));
                Person::default()
            }
        }
    }
}
