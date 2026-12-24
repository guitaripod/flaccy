//! The catalogue as it stands today, what the person's own music says of it,
//! and the album picked for the day. Every page of Discover reads it, and it
//! reads the network only when one of them is open. Whatever changes is told
//! by `AppEvent::DiscoverChanged`. Mirrors `DiscoverStore` of the Apple
//! clients.

use crate::app::AppCore;
use crate::db::{Db, WantlistItemRow};
use crate::events::AppEvent;
use crate::logger;
use chrono::Offset;
use flaccy_library::discover::edition::{self, Edition};
use flaccy_library::discover::files::{Failure, Files};
use flaccy_library::discover::listening::{self, Mine};
use flaccy_library::discover::memory::{Memory, Shown};
use flaccy_library::library::Album as Shelved;
use flaccy_shared::day_order;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::find::Finder;
use flaccy_shared::discover::person::{Person, Place};
use flaccy_shared::discover::taste::{self, Day, Pick};
use flaccy_shared::discover::{covers, dates};
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::collections::HashSet;
use std::path::PathBuf;
use std::rc::{Rc, Weak};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// How long an answer stands before the server is asked again.
const STANDS_FOR: Duration = Duration::from_secs(3 * 60 * 60);
/// How long the library is left to settle before it is held against the
/// catalogue again.
const SETTLING: Duration = Duration::from_millis(800);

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

/// What the reading thread hands over.
enum News {
    Edition(Arc<Edition>, Person),
    Done(Option<Failure>),
}

pub struct Store {
    core: Weak<AppCore>,
    files: Arc<Files>,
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
    finder: RefCell<Option<Arc<Finder>>>,
}

impl Store {
    pub fn new(core: &Rc<AppCore>, files: Arc<Files>, country: &str) -> Rc<Self> {
        let store = Rc::new(Self {
            core: Rc::downgrade(core),
            files,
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
            finder: RefCell::default(),
        });
        let weak = Rc::downgrade(&store);
        core.hub.subscribe(move |event| {
            let Some(store) = weak.upgrade() else { return false };
            if matches!(event, AppEvent::LibraryReloaded | AppEvent::WantlistChanged) {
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
        self.turn_the_day();
        let is_due = self.answered_at.get().is_none_or(|at| at.elapsed() >= STANDS_FOR);
        let is_whole = self.edition.borrow().as_ref().is_some_and(|edition| edition.is_whole);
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
            let failure = edition::renew(&files, &country, is_whole, hand_over);
            let _ = news.send_blocking(News::Done(failure));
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

    fn take(&self, news: News) {
        match news {
            News::Edition(edition, person) => {
                logger::info(
                    "discover",
                    &format!("{}: {} albums, {} of them owned, {} artists known", edition.date(), edition.world.catalog.albums.len(), person.owned.len(), person.artists.len()),
                );
                *self.edition.borrow_mut() = Some(edition);
                *self.person.borrow_mut() = Arc::new(person);
                self.finder.borrow_mut().take();
                self.pick_for_the_day();
            }
            News::Done(failure) => {
                if let Some(failure) = failure {
                    logger::warn("discover", &format!("could not be read: {failure:?}"));
                } else {
                    self.answered_at.set(Some(Instant::now()));
                }
                self.failure.set(failure);
                self.is_reading.set(false);
            }
        }
        self.changed();
    }

    /// What the person's library, plays and Wantlist are read by, off the main
    /// thread.
    fn listener(&self) -> Option<Listener> {
        let core = self.core.upgrade()?;
        let albums = listening::mine(&core.library.borrow(), crate::samples::SAMPLE_DIR);
        Some(Listener { albums, dismissed: self.memory.borrow().dismissed(), db_path: core.db_path.clone() })
    }

    fn turn_the_day(&self) {
        let today = Today::now();
        if today == *self.today.borrow() {
            return;
        }
        *self.today.borrow_mut() = today;
        self.pick_for_the_day();
        self.changed();
    }

    /// Keeps the album already picked for the day, or picks one. It waits for
    /// the whole catalogue: a feed alone knows too little to choose from.
    fn pick_for_the_day(&self) {
        let Some(edition) = self.edition().filter(|edition| edition.is_whole) else { return };
        let (world, person, today) = (&edition.world, self.person(), self.today());
        let mut memory = self.memory.borrow_mut();
        let kept = memory.pick(today.number).and_then(|kept| {
            let album = world.place(&kept.album).filter(|album| !person.dismissed.contains(album))?;
            let because = kept.because.as_ref().and_then(|id| world.catalog.artists.iter().position(|artist| artist.id == *id));
            Some(Pick { album, because, score: 0.0 })
        });
        if kept.is_some() {
            return self.pick.set(kept);
        }
        let pick = taste::today(world, &person, &today.day(), &memory.past(today.number));
        self.pick.set(pick);
        if let Some(pick) = pick {
            let because = pick.because.map(|artist| world.catalog.artists[artist].id.clone());
            memory.remember(Shown { day: today.number, album: world.album(pick.album).id.clone(), because });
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

    /// Where an album stands with the person, one the catalogue does not hold
    /// included.
    pub fn standing(&self, album: &Album) -> Place {
        if let Some((edition, place)) = self.edition().and_then(|edition| edition.world.place(&album.id).map(|place| (Arc::clone(&edition), place))) {
            return self.person().place(&edition.world, place);
        }
        let Some(core) = self.core.upgrade() else { return Place::None };
        let key = wanted_key(album);
        if core.db.fetch_wanted_items().iter().any(|item| item.norm_key == key) { Place::Wanted } else { Place::None }
    }

    /// Puts an album on the Wantlist or takes it off again, one the catalogue
    /// does not hold included. Answers whether that was written down.
    pub fn want(&self, album: &Album, is_wanted: bool) -> bool {
        let Some(core) = self.core.upgrade() else { return false };
        let written = if is_wanted {
            core.db.want_by_hand(&WantlistItemRow {
                norm_key: wanted_key(album),
                kind: "album".into(),
                title: album.title.clone(),
                artist: album.credit.clone(),
                image_url: covers::address(&album.art, 600),
                source: "manual".into(),
                score: 1_000.0,
                reason: "Added by you".into(),
                play_count: 0,
            })
        } else {
            core.db.set_wantlist_state(&wanted_key(album), "dismissed")
        };
        if let Err(error) = written {
            logger::error("discover", &format!("the Wantlist could not be written: {error}"));
            return false;
        }
        if let Some(place) = self.edition().and_then(|edition| edition.world.place(&album.id)) {
            let mut person = self.person.borrow_mut();
            let wanted = &mut Arc::make_mut(&mut person).wanted;
            if is_wanted { wanted.insert(place) } else { wanted.remove(&place) };
        }
        core.hub.emit(&AppEvent::WantlistChanged);
        self.changed();
        true
    }

    /// Says no to an album by its id, or takes that back. What is said no to is
    /// not offered again.
    pub fn dismiss(&self, id: &str, is_dismissed: bool) {
        self.memory.borrow_mut().dismiss(id, is_dismissed);
        if let Some(place) = self.edition().and_then(|edition| edition.world.place(id)) {
            let mut person = self.person.borrow_mut();
            let dismissed = &mut Arc::make_mut(&mut person).dismissed;
            if is_dismissed { dismissed.insert(place) } else { dismissed.remove(&place) };
        }
        self.pick_for_the_day();
        self.changed();
    }

    /// The library's own copy of an album, the fullest when it has several.
    pub fn shelved(&self, album: &Album) -> Option<Shelved> {
        let (core, edition) = (self.core.upgrade()?, self.edition()?);
        let place = edition.world.place(&album.id).filter(|place| self.person.borrow().owned.contains_key(place))?;
        let library = core.library.borrow().clone();
        listening::shelved(&edition.world, place, &library).cloned()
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
