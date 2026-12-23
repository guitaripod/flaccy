//! What the player's tests play through: a real pipeline whose sound goes nowhere at the speed of music.

use super::{failures, Player};
use crate::eq::EqShared;
use crate::events::{AppEvent, EventHub};
use crate::library::Track;
use gst::prelude::*;
use gtk::glib;
use std::cell::RefCell;
use std::panic::{catch_unwind, resume_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::{Duration, Instant};

type Job = Box<dyn FnOnce() + Send>;

/// Runs `body` after the ones before it, on the thread they all share: glib's timers belong to the one default main
/// loop, and what they hold to the thread that made them. A failure is said again on the thread of the test it belongs
/// to, since what that shared thread prints is kept with the first test that used it.
fn on_the_main_loop(body: impl FnOnce() + Send + 'static) {
    static JOBS: OnceLock<Mutex<mpsc::Sender<Job>>> = OnceLock::new();
    let jobs = JOBS.get_or_init(|| {
        let (sender, jobs) = mpsc::channel::<Job>();
        std::thread::spawn(move || jobs.into_iter().for_each(|job| job()));
        Mutex::new(sender)
    });
    let (done, outcome) = mpsc::channel();
    let job: Job = Box::new(move || {
        let _ = done.send(catch_unwind(AssertUnwindSafe(body)));
    });
    jobs.lock().expect("the queue of tests").send(job).expect("the thread of tests");
    if let Err(panic) = outcome.recv().expect("an outcome") {
        match panic.downcast_ref::<String>() {
            Some(said) => panic!("{said}"),
            None => resume_unwind(panic),
        }
    }
}

/// Gives every test a folder and a player of its own, whose sound goes nowhere at the speed of music.
pub(super) struct Rig {
    pub(super) player: Rc<Player>,
    pub(super) folder: PathBuf,
    pub(super) toasts: Rc<RefCell<Vec<String>>>,
    pub(super) started: Rc<RefCell<Vec<String>>>,
    pub(super) ended: Rc<RefCell<Vec<String>>>,
    context: glib::MainContext,
}

impl Rig {
    pub(super) fn run(name: &'static str, body: impl FnOnce(&Rig) + Send + 'static) {
        on_the_main_loop(move || {
            gst::init().expect("gst init");
            let context = glib::MainContext::default();
            let _held = context.acquire().expect("the main context");
            body(&Self::new(name, context.clone()));
        });
    }

    fn new(name: &str, context: glib::MainContext) -> Self {
        let folder = std::env::temp_dir().join(format!("flaccy-player-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&folder).expect("a folder");
        let hub = Rc::new(EventHub::default());
        let toasts: Rc<RefCell<Vec<String>>> = Rc::default();
        let started: Rc<RefCell<Vec<String>>> = Rc::default();
        let ended: Rc<RefCell<Vec<String>>> = Rc::default();
        {
            let (toasts, started, ended) = (toasts.clone(), started.clone(), ended.clone());
            hub.subscribe(move |event| {
                match event {
                    AppEvent::Toast(message) => toasts.borrow_mut().push(message.clone()),
                    AppEvent::TrackChanged(Some(track)) => started.borrow_mut().push(track.title.clone()),
                    AppEvent::NaturalEnd(track) => ended.borrow_mut().push(track.title.clone()),
                    _ => {}
                }
                true
            });
        }
        let silent = |playbin: &gst::Element| {
            let sink = gst::ElementFactory::make("fakesink").property("sync", true).build().expect("fakesink");
            playbin.set_property("audio-sink", &sink);
        };
        let player = Player::new(hub, folder.clone(), silent, EqShared::new());
        let ticking = Rc::downgrade(&player);
        glib::timeout_add_local(Duration::from_millis(50), move || match ticking.upgrade() {
            Some(player) => {
                player.check_progress();
                glib::ControlFlow::Continue
            }
            None => glib::ControlFlow::Break,
        });
        Self { player, folder, toasts, started, ended, context }
    }

    /// A song of `seconds` of silence in the folder, named after itself.
    pub(super) fn song(&self, title: &str, seconds: f64) -> Track {
        std::fs::write(self.folder.join(format!("{title}.wav")), silence(seconds)).expect("a song");
        track(title, seconds)
    }

    /// A song whose file is there and holds no music.
    pub(super) fn damaged(&self, title: &str) -> Track {
        std::fs::write(self.folder.join(format!("{title}.wav")), b"not music at all ".repeat(4_000)).expect("a file");
        track(title, 3.0)
    }

    /// A FLAC file of 1.4 seconds whose header is whole and whose music is not.
    pub(super) fn hollow(&self, title: &str) -> Track {
        self.spoilt(title, 60, 0.0)
    }

    /// A FLAC file of `buffers` / 43 seconds whose music is damaged from `whole` of the way on.
    pub(super) fn spoilt(&self, title: &str, buffers: u32, whole: f64) -> Track {
        let path = self.folder.join(format!("{title}.flac"));
        let pipeline = gst::parse::launch(&format!(
            "audiotestsrc num-buffers={buffers} wave=ticks ! flacenc ! filesink location=\"{}\"", path.display()
        ))
        .expect("an encoder");
        pipeline.set_state(gst::State::Playing).expect("encoding");
        let bus = pipeline.bus().expect("a bus");
        bus.timed_pop_filtered(gst::ClockTime::from_seconds(5), &[gst::MessageType::Eos]).expect("a whole file");
        pipeline.set_state(gst::State::Null).expect("closed");
        let mut bytes = std::fs::read(&path).expect("the file");
        let mut at = 4;
        loop {
            let (kind, size) = (bytes[at], u32::from_be_bytes([0, bytes[at + 1], bytes[at + 2], bytes[at + 3]]));
            at += 4 + size as usize;
            if kind & 0x80 != 0 {
                break;
            }
        }
        at += ((bytes.len() - at) as f64 * whole) as usize;
        bytes[at..].fill(0x5a);
        std::fs::write(&path, bytes).expect("the spoilt file");
        Track { rel_path: format!("{title}.flac"), ..track(title, f64::from(buffers) * 1024.0 / 44_100.0) }
    }

    /// Runs the main loop until `done`, and fails once a test has waited far longer than it should.
    pub(super) fn wait(&self, what: &str, done: impl Fn(&Rig) -> bool) {
        let started = Instant::now();
        while !done(self) {
            assert!(started.elapsed() < Duration::from_secs(15), "waited too long for {what}: {}", self.describe());
            self.context.iteration(false);
            std::thread::sleep(Duration::from_millis(1));
        }
    }

    /// What the player holds, for the words of a test that waited in vain.
    fn describe(&self) -> String {
        let player = &self.player;
        let title = player.current_track().map(|track| track.title);
        let (_, state, pending) = player.pipeline.playbin().state(gst::ClockTime::ZERO);
        let handed_over = player.shared.lock().map(|shared| shared.handed_over.len()).unwrap_or_default();
        format!(
            "{title:?} in hand, playing {}, parked at {:?}, position {:.2}, pipeline {state:?} on its way to {pending:?}, \
             {handed_over} given ahead, {} left behind, started {:?}, said {:?}",
            player.is_playing(),
            player.parked.get(),
            self.position(),
            player.pipeline.left_behind.get(),
            self.started.borrow(),
            self.toasts.borrow(),
        )
    }

    pub(super) fn settle(&self) {
        let started = Instant::now();
        self.wait("things to settle", |_| started.elapsed() > failures::NOTICE_DELAY + Duration::from_millis(200));
    }

    pub(super) fn playing(&self) -> Option<String> {
        self.player.current_track().filter(|_| self.player.is_playing()).map(|track| track.title)
    }

    pub(super) fn position(&self) -> f64 {
        self.player.position().unwrap_or(0.0)
    }

    pub(super) fn plays(&self, title: &str) -> bool {
        self.playing().as_deref() == Some(title) && self.player.parked.get().is_none() && self.position() > 0.1
    }
}

impl Drop for Rig {
    fn drop(&mut self) {
        self.player.forget_failures();
        self.player.park(0.0);
        let _ = std::fs::remove_dir_all(&self.folder);
    }
}

pub(super) fn track(title: &str, duration: f64) -> Track {
    Track {
        id: 0,
        rel_path: format!("{title}.wav"),
        title: title.to_string(),
        artist: "Nobody".to_string(),
        album: "Quiet".to_string(),
        album_artist: None,
        track_number: 1,
        duration,
        codec: None,
        bit_depth: None,
        sample_rate: None,
        channels: None,
        loved: false,
        play_count: 0,
        date_added: 0,
        last_played: None,
        revision: 1,
        revised_at: None,
        file_modified_ms: None,
        disc_number: None,
        tagged: Default::default(),
    }
}

fn silence(seconds: f64) -> Vec<u8> {
    let (rate, frame) = (44_100_u32, 4_u32);
    let length = (seconds * f64::from(rate)) as u32 * frame;
    let mut file = Vec::with_capacity(length as usize + 44);
    file.extend_from_slice(b"RIFF");
    file.extend_from_slice(&(length + 36).to_le_bytes());
    file.extend_from_slice(b"WAVEfmt ");
    file.extend_from_slice(&16_u32.to_le_bytes());
    file.extend_from_slice(&1_u16.to_le_bytes());
    file.extend_from_slice(&2_u16.to_le_bytes());
    file.extend_from_slice(&rate.to_le_bytes());
    file.extend_from_slice(&(rate * frame).to_le_bytes());
    file.extend_from_slice(&(frame as u16).to_le_bytes());
    file.extend_from_slice(&16_u16.to_le_bytes());
    file.extend_from_slice(b"data");
    file.extend_from_slice(&length.to_le_bytes());
    file.resize(length as usize + 44, 0);
    file
}
