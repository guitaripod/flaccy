//! The playbin the player plays through, and how it is emptied without ever holding up the app.
//!
//! A playbin that is emptied while it is still setting up a song can lock up for good, in GStreamer 1.28 too: the thread
//! that puts the song's elements together and the one that takes them down each hold what the other waits for. Skipping
//! a song in the moment the next one was being opened froze the window that way. So the playbin gets a moment to finish
//! what it began, it is emptied on a thread of its own, and one that does not come back, for that reason or because a
//! network drive no longer answers, is left behind for a new one. Nothing of the player's own is held while GStreamer is
//! asked for anything, or a playbin that locked up would keep that too.

use gst::prelude::*;
use std::cell::{Cell, RefCell};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};

/// A playbin that has gained no element for this long is done setting up its song.
const SET_UP: Duration = Duration::from_millis(50);
/// The longest it is waited for.
const SET_UP_LIMIT: Duration = Duration::from_millis(250);
/// How long emptying a playbin may take before it counts as locked up. It takes a few milliseconds otherwise.
const LOCKED_UP: Duration = Duration::from_secs(1);

pub(super) struct Pipeline {
    current: RefCell<Playbin>,
    dress: Box<dyn Fn(&gst::Element)>,
    next_song: Arc<NextSong>,
    left_behind: Cell<u32>,
}

/// Answers where the song that follows the last one the playbin has is, once it has read that to its end.
type NextSong = dyn Fn() -> Option<String> + Send + Sync;

struct Playbin {
    element: gst::Element,
    /// When it last gained an element.
    grew: Arc<Mutex<Option<Instant>>>,
    is_left_behind: Arc<AtomicBool>,
}

impl Pipeline {
    /// `dress` gives each new playbin the stages its sound goes through.
    pub(super) fn new(
        dress: impl Fn(&gst::Element) + 'static,
        next_song: impl Fn() -> Option<String> + Send + Sync + 'static,
    ) -> Self {
        let next_song: Arc<NextSong> = Arc::new(next_song);
        let current = RefCell::new(Playbin::new(&dress, &next_song));
        Self { current, dress: Box::new(dress), next_song, left_behind: Cell::new(0) }
    }

    pub(super) fn playbin(&self) -> gst::Element {
        self.current.borrow().element.clone()
    }

    /// The song in the playbin failed and none was given after it, so nothing is being set up that is worth a wait.
    pub(super) fn gave_up(&self) {
        if let Ok(mut grew) = self.current.borrow().grew.lock() {
            *grew = None;
        }
    }

    /// Takes the song out of the playbin, with every song it was given after it. False when the playbin locked up and a
    /// new one took its place, which nobody listens to yet.
    pub(super) fn empty(&self) -> bool {
        self.current.borrow().finish_setting_up();
        let playbin = self.playbin();
        let (done, emptied) = mpsc::channel();
        std::thread::spawn(move || {
            let _ = playbin.set_state(gst::State::Null);
            let _ = done.send(());
        });
        if emptied.recv_timeout(LOCKED_UP).is_ok() {
            return true;
        }
        self.left_behind.set(self.left_behind.get() + 1);
        crate::logger::error(
            "playback",
            &format!("the pipeline locked up while it was emptied, {} since launch; using a new one", self.left_behind.get()),
        );
        let stuck = self.current.replace(Playbin::new(&self.dress, &self.next_song));
        stuck.is_left_behind.store(true, Ordering::Relaxed);
        false
    }
}

impl Playbin {
    fn new(dress: &dyn Fn(&gst::Element), next_song: &Arc<NextSong>) -> Self {
        let element = gst::ElementFactory::make("playbin3").build().expect("playbin3 must be available");
        element.set_property_from_str("flags", "audio+soft-volume");
        let playbin = Self { element, grew: Arc::default(), is_left_behind: Arc::default() };
        playbin.notice_growth();
        playbin.go_on_with(next_song);
        dress(&playbin.element);
        playbin
    }

    fn notice_growth(&self) {
        let grew = Arc::clone(&self.grew);
        self.element.connect("deep-element-added", false, move |args| {
            if let Ok(mut grew) = grew.lock() {
                *grew = Some(Instant::now());
            }
            if let Ok(element) = args[2].get::<gst::Element>() {
                opt_out_of_stream_restore(&element);
            }
            None
        });
    }

    /// Follows each song with the next one without a gap.
    fn go_on_with(&self, next_song: &Arc<NextSong>) {
        let next_song = Arc::clone(next_song);
        let is_left_behind = Arc::clone(&self.is_left_behind);
        self.element.connect("about-to-finish", false, move |args| {
            let playbin = args[0].get::<gst::Element>().ok()?;
            if !is_left_behind.load(Ordering::Relaxed) {
                playbin.set_property("uri", next_song()?);
            }
            None
        });
    }

    fn finish_setting_up(&self) {
        let deadline = Instant::now() + SET_UP_LIMIT;
        while Instant::now() < deadline {
            let grew = self.grew.lock().ok().and_then(|grew| *grew);
            let Some(left) = grew.and_then(|grew| SET_UP.checked_sub(grew.elapsed())) else {
                return;
            };
            std::thread::sleep(left);
        }
    }
}

/// Keeps the sound server from restoring a remembered volume onto Flaccy's
/// stream. WirePlumber saves a stream's volume under the application name and
/// puts it back on the next stream, so a muted stream from any other run of
/// the app, a test instance included, made later songs start silent while the
/// volume bar, which drives the player's own volume, still read full.
fn opt_out_of_stream_restore(sink: &gst::Element) {
    if sink.find_property("stream-properties").is_none() {
        return;
    }
    let properties = gst::Structure::builder("props")
        .field("state.restore-props", "false")
        .build();
    sink.set_property("stream-properties", &properties);
}

#[cfg(test)]
mod tests {
    use super::super::rig::{track, Rig};
    use super::*;
    use gtk::glib;

    /// Keeps `playbin` from changing its state for as long as the answer lives, like a thread that never lets go.
    fn lock_up(playbin: &gst::Element) -> mpsc::Sender<()> {
        let playbin = playbin.clone();
        let (locked, is_locked) = mpsc::channel();
        let (release, released) = mpsc::channel::<()>();
        std::thread::spawn(move || {
            let element: *mut gst::ffi::GstElement = playbin.as_ptr();
            unsafe { glib::ffi::g_rec_mutex_lock(&mut (*element).state_lock) };
            locked.send(()).expect("a test that waits");
            let _ = released.recv();
            unsafe { glib::ffi::g_rec_mutex_unlock(&mut (*element).state_lock) };
        });
        is_locked.recv().expect("a locked playbin");
        release
    }

    #[test]
    fn a_locked_up_pipeline_is_left_behind_and_the_music_goes_on_at_the_same_volume() {
        Rig::run("locked-up", |rig| {
            rig.player.set_volume(0.5);
            rig.player.play_queue(vec![rig.song("First", 30.0), rig.song("Second", 1.5), rig.song("Third", 3.0)], 0);
            rig.wait("the first song", |rig| rig.plays("First"));
            let stuck = rig.player.pipeline.playbin();
            let lock = lock_up(&stuck);
            rig.player.next();
            rig.wait("the third song", |rig| rig.plays("Third"));
            assert_eq!(rig.player.pipeline.left_behind.get(), 1);
            assert_eq!(rig.player.pipeline.playbin().property::<f64>("volume"), 0.5);
            assert_eq!(*rig.ended.borrow(), ["Second"]);
            drop(lock);
            rig.wait("the old one to let go", |_| stuck.state(gst::ClockTime::ZERO).1 == gst::State::Null);
        });
    }

    #[test]
    fn a_run_of_bad_songs_goes_by_quickly_and_never_locks_it_up() {
        Rig::run("bad-run", |rig| {
            for round in 0..4 {
                let bad = |number: usize| match number % 3 {
                    0 => rig.damaged(&format!("Noise {number}")),
                    1 => rig.hollow(&format!("Hollow {number}")),
                    _ => track(&format!("Gone {number}"), 3.0),
                };
                let started = Instant::now();
                rig.player.play_queue((0..18).map(bad).chain([rig.song("Last", 3.0)]).collect(), 0);
                rig.wait("the last song", |rig| rig.plays("Last"));
                assert!(started.elapsed() < Duration::from_secs(6), "round {round} took {:?}", started.elapsed());
            }
            assert_eq!(rig.player.pipeline.left_behind.get(), 0);
        });
    }

    #[test]
    fn skipping_while_the_next_song_is_being_opened_never_locks_it_up() {
        Rig::run("skipping", |rig| {
            let songs: Vec<_> = (0..40).map(|number| rig.song(&format!("Song {number}"), 0.6)).collect();
            rig.player.play_queue(songs, 0);
            while rig.player.has_next() {
                rig.wait("the next song to be given", |rig| !rig.player.shared.lock().unwrap().handed_over.is_empty());
                rig.player.next();
            }
            assert_eq!(rig.player.pipeline.left_behind.get(), 0);
        });
    }
}
