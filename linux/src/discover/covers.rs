//! The covers Discover shows, each decoded to the size it is drawn at. What is
//! fetched stays as it came in a folder `caches` bounds; what is decoded stays
//! in memory while there is room for it. What was asked for last comes first, in
//! the order it was asked for, and a cover nobody waits for any more is not
//! fetched. Mirrors `DiscoverCovers` of the Apple clients.

use flaccy_library::disk_cache::CacheFolder;
use flaccy_shared::discover::covers::{address, name};
use gtk::{gdk, glib};
use gtk::prelude::*;
use image::RgbaImage;
use std::cell::{Cell, RefCell};
use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};
use std::io::Read;
use std::path::PathBuf;
use std::rc::{Rc, Weak as RcWeak};
use std::sync::{Arc, Condvar, Mutex, Weak};
use std::time::Duration;

const WORKERS: usize = 6;
const PATIENCE: Duration = Duration::from_secs(20);
/// How much of what is decoded stays in memory.
const MOST_HELD: usize = 96 << 20;
/// None of the covers comes near it.
const MOST_BYTES: u64 = 16 << 20;
/// How wide the cover a wash is made of has to be.
const WASH_SOURCE: u32 = 200;

/// What a cover is wanted for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Look {
    /// The cover itself, no wider than so many pixels.
    Cover(u32),
    /// Its colours, blurred into a picture small enough to cost nothing.
    Wash,
}

type Key = (String, Look);
type Waiter = (RcWeak<()>, Box<dyn Fn(&gdk::Texture)>);

/// A place that waits for a cover. Dropped, the place is given up, and a cover
/// nobody else waits for is not fetched.
pub struct Ask {
    _wanted: Arc<()>,
    _own: Rc<()>,
}

struct Fetch {
    id: u64,
    wanted: Weak<()>,
    waiters: Vec<Waiter>,
}

struct Job {
    key: Key,
    id: u64,
    /// The turn of the main loop it was asked in, which is one for all the
    /// covers of a screen.
    turn: u64,
    wanted: Weak<()>,
}

struct Answer {
    key: Key,
    id: u64,
    picture: Option<RgbaImage>,
}

#[derive(Default)]
struct Queue {
    jobs: Mutex<(Vec<Job>, bool)>,
    more: Condvar,
}

impl Queue {
    fn push(&self, job: Job) {
        if let Ok(mut jobs) = self.jobs.lock() {
            jobs.0.push(job);
            self.more.notify_one();
        }
    }

    /// The first job of the last turn, once there is one; nothing when the app
    /// closes.
    fn next(&self) -> Option<Job> {
        let mut jobs = self.jobs.lock().ok()?;
        loop {
            if jobs.1 {
                return None;
            }
            if let Some(at) = (0..jobs.0.len()).max_by_key(|at| (jobs.0[*at].turn, Reverse(*at))) {
                return Some(jobs.0.remove(at));
            }
            jobs = self.more.wait(jobs).ok()?;
        }
    }

    fn close(&self) {
        if let Ok(mut jobs) = self.jobs.lock() {
            jobs.1 = true;
            self.more.notify_all();
        }
    }
}

/// The covers being brought in ahead right now, by how wide they are wanted.
#[derive(Clone, Default)]
struct Ahead(Arc<Mutex<HashSet<(String, u32)>>>);

impl Ahead {
    /// Takes on those of `arts` nobody is after yet, so that Home opened twice
    /// in a row does not ask for the same covers twice.
    fn take_on(&self, mut arts: Vec<String>, pixels: u32) -> Vec<String> {
        let Ok(mut taken) = self.0.lock() else { return Vec::new() };
        arts.retain(|art| taken.insert((art.clone(), pixels)));
        arts
    }

    fn done(&self, art: String, pixels: u32) {
        if let Ok(mut taken) = self.0.lock() {
            taken.remove(&(art, pixels));
        }
    }
}

/// Counts the turns of the main loop in which covers were asked for.
#[derive(Clone, Copy, Default)]
struct Turn {
    number: u64,
    is_open: bool,
}

struct Held {
    texture: gdk::Texture,
    bytes: usize,
    used: u64,
}

/// Where covers come from: Apple's servers, or the drawn ones of a demo.
#[derive(Clone)]
struct Source {
    folder: CacheFolder,
    agent: ureq::Agent,
    stand_in: Option<String>,
}

pub struct Covers {
    source: Source,
    held: RefCell<HashMap<Key, Held>>,
    held_bytes: Cell<usize>,
    clock: Cell<u64>,
    turn: Rc<Cell<Turn>>,
    fetches: RefCell<HashMap<Key, Fetch>>,
    queue: Arc<Queue>,
    ahead: Ahead,
}

impl Drop for Covers {
    fn drop(&mut self) {
        self.queue.close();
    }
}

impl Covers {
    /// Keeps covers in `folder`. `stand_in` serves them in place of Apple, for
    /// a demo's invented catalogue.
    pub fn new(folder: CacheFolder, user_agent: &str, stand_in: Option<String>) -> Rc<Self> {
        let agent = ureq::AgentBuilder::new().timeout(PATIENCE).max_idle_connections_per_host(WORKERS).user_agent(user_agent).build();
        let source = Source { folder, agent, stand_in };
        let covers = Rc::new(Self {
            source: source.clone(),
            held: RefCell::default(),
            held_bytes: Cell::new(0),
            clock: Cell::new(0),
            turn: Rc::default(),
            fetches: RefCell::default(),
            queue: Arc::new(Queue::default()),
            ahead: Ahead::default(),
        });
        let (answers, incoming) = async_channel::unbounded::<Answer>();
        for number in 0..WORKERS {
            let (queue, source, answers) = (Arc::clone(&covers.queue), source.clone(), answers.clone());
            let _ = std::thread::Builder::new().name(format!("flaccy-discover-cover-{number}")).spawn(move || work(&queue, &source, &answers));
        }
        let weak = Rc::downgrade(&covers);
        glib::spawn_future_local(async move {
            while let Ok(answer) = incoming.recv().await {
                let Some(covers) = weak.upgrade() else { break };
                covers.take(answer);
            }
        });
        covers
    }

    /// The cover as it is held in memory, for a place that must show it at once.
    pub fn held(&self, art: &str, look: Look) -> Option<gdk::Texture> {
        let mut held = self.held.borrow_mut();
        let found = held.get_mut(&(art.to_string(), look))?;
        found.used = self.tick();
        Some(found.texture.clone())
    }

    /// Fetches the cover `art` and hands it over once it is there, for as long
    /// as the answer is kept. Nothing comes when it cannot be had.
    pub fn ask(&self, art: &str, look: Look, then: impl Fn(&gdk::Texture) + 'static) -> Ask {
        let (key, own) = ((art.to_string(), look), Rc::new(()));
        let waiter: Waiter = (Rc::downgrade(&own), Box::new(then));
        let mut fetches = self.fetches.borrow_mut();
        if let Some((fetch, wanted)) = fetches.get_mut(&key).and_then(|fetch| fetch.wanted.upgrade().map(|wanted| (fetch, wanted))) {
            fetch.waiters.push(waiter);
            return Ask { _wanted: wanted, _own: own };
        }
        let (wanted, id) = (Arc::new(()), self.tick());
        fetches.insert(key.clone(), Fetch { id, wanted: Arc::downgrade(&wanted), waiters: vec![waiter] });
        self.queue.push(Job { key, id, turn: self.turn(), wanted: Arc::downgrade(&wanted) });
        Ask { _wanted: wanted, _own: own }
    }

    /// What finds the file of the cover `art`, wide enough for `pixels`, and fetches it when it is not kept. It blocks, so it is
    /// called away from the main thread.
    pub fn finder(&self, art: &str, pixels: u32) -> impl FnOnce() -> Option<PathBuf> + Send + 'static {
        let (source, art) = (self.source.clone(), art.to_string());
        move || {
            source.bytes(&art, pixels)?;
            Some(source.folder.path().join(file_name(&art, &address(&art, pixels)?)?)).filter(|path| path.exists())
        }
    }

    /// Brings covers into the folder for a place `pixels` wide and for their
    /// colours, for a page that is shown when there may be no network.
    pub fn bring(&self, arts: Vec<String>, pixels: u32) {
        let arts = self.ahead.take_on(arts, pixels);
        if arts.is_empty() {
            return;
        }
        let (source, ahead, wanted) = (self.source.clone(), self.ahead.clone(), arts.clone());
        let started = std::thread::Builder::new().name("flaccy-discover-ahead".into()).spawn(move || {
            for art in wanted {
                for size in [pixels, WASH_SOURCE] {
                    source.bytes(&art, size);
                }
                ahead.done(art, pixels);
            }
        });
        if started.is_err() {
            arts.into_iter().for_each(|art| self.ahead.done(art, pixels));
        }
    }

    fn take(&self, answer: Answer) {
        let is_current = self.fetches.borrow().get(&answer.key).is_some_and(|fetch| fetch.id == answer.id);
        let texture = answer.picture.map(texture);
        if let Some(texture) = &texture {
            self.hold(answer.key.clone(), texture);
        }
        if !is_current {
            return;
        }
        let Some(fetch) = self.fetches.borrow_mut().remove(&answer.key) else { return };
        let Some(texture) = texture else { return };
        for (own, then) in fetch.waiters {
            if own.upgrade().is_some() {
                then(&texture);
            }
        }
    }

    fn hold(&self, key: Key, texture: &gdk::Texture) {
        let bytes = (texture.width() * texture.height() * 4) as usize;
        let mut held = self.held.borrow_mut();
        let before = held.insert(key, Held { texture: texture.clone(), bytes, used: self.tick() });
        let mut total = self.held_bytes.get() + bytes - before.map_or(0, |held| held.bytes);
        if total > MOST_HELD {
            let mut by_use: Vec<(u64, Key)> = held.iter().map(|(key, held)| (held.used, key.clone())).collect();
            by_use.sort_unstable_by_key(|(used, _)| *used);
            for (_, key) in by_use {
                if total <= MOST_HELD * 3 / 4 {
                    break;
                }
                total -= held.remove(&key).map_or(0, |held| held.bytes);
            }
        }
        self.held_bytes.set(total);
    }

    fn turn(&self) -> u64 {
        let Turn { number, is_open } = self.turn.get();
        if is_open {
            return number;
        }
        self.turn.set(Turn { number: number + 1, is_open: true });
        let turn = Rc::clone(&self.turn);
        glib::idle_add_local_once(move || turn.set(Turn { is_open: false, ..turn.get() }));
        number + 1
    }

    fn tick(&self) -> u64 {
        self.clock.set(self.clock.get() + 1);
        self.clock.get()
    }
}

fn texture(picture: RgbaImage) -> gdk::Texture {
    let (width, height) = picture.dimensions();
    gdk::MemoryTexture::new(width as i32, height as i32, gdk::MemoryFormat::R8g8b8a8, &glib::Bytes::from_owned(picture.into_raw()), (width * 4) as usize).upcast()
}

fn work(queue: &Queue, source: &Source, answers: &async_channel::Sender<Answer>) {
    while let Some(Job { key, id, wanted, .. }) = queue.next() {
        let picture = wanted.upgrade().and_then(|_| source.picture(&key));
        if answers.send_blocking(Answer { key, id, picture }).is_err() {
            break;
        }
    }
}

impl Source {
    fn picture(&self, (art, look): &Key) -> Option<RgbaImage> {
        let pixels = match look {
            Look::Cover(pixels) => *pixels,
            Look::Wash => WASH_SOURCE,
        };
        let bytes = self.bytes(art, pixels)?;
        match look {
            Look::Cover(_) => crate::artwork_image::decode(&bytes, pixels),
            Look::Wash => Some(crate::ui::artwork::backdrop_pixels(&image::load_from_memory(&bytes).ok()?)),
        }
    }

    /// The file of a cover as it came, kept from before or fetched.
    fn bytes(&self, art: &str, pixels: u32) -> Option<Vec<u8>> {
        let address = address(art, pixels)?;
        let name = file_name(art, &address)?;
        if let Some(kept) = self.folder.read(&name) {
            return Some(kept);
        }
        let from = match &self.stand_in {
            Some(stand_in) => format!("{stand_in}/{}", address.splitn(4, '/').nth(3)?),
            None => address,
        };
        let answer = self.agent.get(&from).call().ok().filter(|answer| answer.status() == 200)?;
        let mut bytes = Vec::new();
        answer.into_reader().take(MOST_BYTES).read_to_end(&mut bytes).ok()?;
        if let Err(error) = self.folder.keep(&name, &bytes) {
            crate::logger::warn("discover", &format!("could not keep a cover: {error}"));
        }
        Some(bytes)
    }
}

/// "dd50c790-…-600x600bb.jpg": the cover's own name and its size.
fn file_name(art: &str, address: &str) -> Option<String> {
    Some(format!("{}-{}", name(art), address.rsplit('/').next()?))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ART: &str = "Music126/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png";

    #[test]
    fn a_cover_is_kept_under_its_own_id_and_its_size() {
        let address = address(ART, 300).unwrap();
        assert_eq!(file_name(ART, &address).as_deref(), Some("dd50c790-99ac-d3d0-5ab8-e3891fb8fd52-400x400bb.jpg"));
        assert_eq!(file_name("Music/y2005/m09/d19/h20/mzi.ykiinwgl.jpg", &address).as_deref(), Some("Music-y2005-m09-d19-h20-mzi.ykiinwgl.jpg-400x400bb.jpg"));
    }

    #[test]
    fn a_cover_on_its_way_is_not_brought_twice() {
        let (ahead, arts) = (Ahead::default(), vec!["a".to_string(), "b".to_string()]);
        assert_eq!(ahead.take_on(arts.clone(), 300), arts);
        assert!(ahead.take_on(arts.clone(), 300).is_empty());
        assert_eq!(ahead.take_on(arts.clone(), 600), arts, "a wider one is another");
        ahead.done("a".into(), 300);
        assert_eq!(ahead.take_on(arts, 300), ["a"]);
    }

    #[test]
    fn the_last_screen_comes_first_from_its_top_and_a_closed_queue_ends_the_work() {
        let queue = Queue::default();
        let wanted = Arc::new(());
        for (id, turn) in [(1, 1), (2, 1), (3, 2), (4, 2), (5, 1)] {
            queue.push(Job { key: (ART.into(), Look::Cover(id)), id: u64::from(id), turn, wanted: Arc::downgrade(&wanted) });
        }
        let ids: Vec<u64> = (0..4).filter_map(|_| queue.next()).map(|job| job.id).collect();
        assert_eq!(ids, [3, 4, 1, 2]);
        queue.close();
        assert!(queue.next().is_none());
    }
}
