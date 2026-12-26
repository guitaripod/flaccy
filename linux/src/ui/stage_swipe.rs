use crate::ui::video_stage::{Pulled, VideoStage};
use adw::prelude::*;
use flaccy_shared::player_stage::{finishes, release_velocity, stretch};
use gtk::{gdk, glib};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::{Duration, Instant};

/// How far fingers travel before they are taken to go sideways, and how much further sideways than up or down that is: two
/// on a trackpad, and one on a touchscreen, which has to be known before a queue row under it takes the finger for a drag at
/// GTK's own eight pixels.
const TRACKPAD_SLOP: f64 = 7.0;
const TOUCH_SLOP: f64 = 8.0;
const SIDEWAYS: f64 = 1.3;
/// How far a panel gives when it is pulled in over the stage, where it has nowhere to go.
const GIVE: f64 = 44.0;
/// A pull counts for more than the way it has gone, so that a third of the way is enough.
const EAGER: f64 = 1.6;
/// The least a panel has to be pulled before even a flick sends it off.
const LEAST_PULL: f64 = 24.0;
const SONG_LEAVES: Duration = Duration::from_millis(130);
/// Where the next song comes in from, as a share of the way the last one left by.
const SONG_ENTERS: f64 = 0.6;
/// The spring everything lands on: critically damped, about a third of a second.
const STIFFNESS: f64 = 420.0;

/// What a swipe does once it is let go far or fast enough.
pub struct Swiped {
    pub close: Box<dyn Fn(Pulled)>,
    /// The next song, or the one before.
    pub change_song: Box<dyn Fn(bool)>,
    /// Whether there is a song to swipe.
    pub has_song: Box<dyn Fn() -> bool>,
}

#[derive(Clone, Copy, Default)]
struct Swipe {
    hold: Hold,
    x: f64,
    y: f64,
    speed: f64,
    moved: Option<Instant>,
}

#[derive(Clone, Copy, Default, PartialEq)]
enum Hold {
    /// Not yet far enough to tell a swipe from a scroll.
    #[default]
    Undecided,
    /// A scroll, or anything else that belongs to what lies under the fingers.
    NotOurs,
    Ours(Pulled),
}

/// Fingers sideways over Now Playing, two on a trackpad or one on a touchscreen: over the cover they change the song, over
/// an open panel they push it off the stage. The cover and the panels follow the fingers exactly.
struct StageSwipe {
    stage: VideoStage,
    done: Swiped,
    swipe: Cell<Swipe>,
    pointer: Cell<(f64, f64)>,
    landing: RefCell<Option<adw::Animation>>,
}

pub fn install(stage: &VideoStage, done: Swiped) {
    let swiping = Rc::new(StageSwipe {
        stage: stage.clone(),
        done,
        swipe: Cell::default(),
        pointer: Cell::new((f64::NAN, f64::NAN)),
        landing: RefCell::new(None),
    });
    swiping.listen_to_the_trackpad();
    swiping.listen_to_touch();
}

impl StageSwipe {
    fn listen_to_the_trackpad(self: &Rc<Self>) {
        let motion = gtk::EventControllerMotion::new();
        motion.set_propagation_phase(gtk::PropagationPhase::Capture);
        let swiping = Rc::clone(self);
        motion.connect_motion(move |_, x, y| swiping.pointer.set((x, y)));
        let swiping = Rc::clone(self);
        motion.connect_enter(move |_, x, y| swiping.pointer.set((x, y)));
        self.stage.add_controller(motion);

        let scroll = gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::BOTH_AXES);
        scroll.set_propagation_phase(gtk::PropagationPhase::Capture);
        let swiping = Rc::clone(self);
        scroll.connect_scroll_begin(move |_| swiping.begin());
        let swiping = Rc::clone(self);
        scroll.connect_scroll(move |scroll, dx, dy| {
            if scroll.unit() != gdk::ScrollUnit::Surface {
                return glib::Propagation::Proceed;
            }
            let (x, y) = swiping.pointer.get();
            swiping.carry(-dx, -dy, TRACKPAD_SLOP, || swiping.stage.under(x, y));
            if matches!(swiping.swipe.get().hold, Hold::Ours(_)) {
                glib::Propagation::Stop
            } else {
                glib::Propagation::Proceed
            }
        });
        let swiping = Rc::clone(self);
        scroll.connect_scroll_end(move |_| swiping.release());
        self.stage.add_controller(scroll);
    }

    fn listen_to_touch(self: &Rc<Self>) {
        let drag = gtk::GestureDrag::new();
        drag.set_touch_only(true);
        drag.set_propagation_phase(gtk::PropagationPhase::Capture);
        let swiping = Rc::clone(self);
        drag.connect_drag_begin(move |_, _, _| swiping.begin());
        let swiping = Rc::clone(self);
        drag.connect_drag_update(move |drag, x, y| {
            let swipe = swiping.swipe.get();
            let start = drag.start_point().unwrap_or_default();
            swiping.carry(x - swipe.x, y - swipe.y, TOUCH_SLOP, || swiping.stage.under(start.0, start.1));
            match swiping.swipe.get().hold {
                Hold::Undecided => {}
                Hold::NotOurs => {
                    drag.set_state(gtk::EventSequenceState::Denied);
                }
                Hold::Ours(_) => {
                    drag.set_state(gtk::EventSequenceState::Claimed);
                }
            }
        });
        let swiping = Rc::clone(self);
        drag.connect_drag_end(move |_, _, _| swiping.release());
        self.stage.add_controller(drag);
    }

    fn begin(&self) {
        self.swipe.set(Swipe::default());
    }

    /// Takes one more step of the fingers, and hold of what lies `under` them once they are known to go sideways.
    fn carry(&self, dx: f64, dy: f64, slop: f64, under: impl Fn() -> Option<Pulled>) {
        let mut swipe = self.swipe.get();
        swipe.x += dx;
        swipe.y += dy;
        let now = Instant::now();
        if let Some(moved) = swipe.moved {
            let passed = now.duration_since(moved).as_secs_f64();
            if passed > 0.0 {
                swipe.speed = swipe.speed * 0.4 + dx / passed * 0.6;
            }
        }
        swipe.moved = Some(now);
        if swipe.hold == Hold::Undecided && swipe.x.hypot(swipe.y) >= slop {
            let sideways = swipe.x.abs() > swipe.y.abs() * SIDEWAYS;
            swipe.hold = match under().filter(|what| sideways && self.may_take(*what)) {
                Some(what) => Hold::Ours(what),
                None => Hold::NotOurs,
            };
        }
        self.swipe.set(swipe);
        if let Hold::Ours(what) = swipe.hold {
            self.stage.pull(what, self.give(what, swipe.x));
        }
    }

    fn may_take(&self, what: Pulled) -> bool {
        if self.landing.borrow().as_ref().is_some_and(|landing| landing.state() == adw::AnimationState::Playing) {
            return false;
        }
        what != Pulled::Song || (self.done.has_song)()
    }

    /// How far `what` follows fingers that have travelled `travel`: all the way, but for a panel pulled in over the stage.
    fn give(&self, what: Pulled, travel: f64) -> f64 {
        let way = self.stage.way_out(what);
        if what == Pulled::Song || travel * way >= 0.0 {
            travel
        } else {
            -way * stretch(travel.abs(), GIVE)
        }
    }

    fn release(self: &Rc<Self>) {
        let swipe = self.swipe.replace(Swipe { hold: Hold::NotOurs, ..Swipe::default() });
        let Hold::Ours(what) = swipe.hold else { return };
        let rested = swipe.moved.map_or(f64::INFINITY, |moved| moved.elapsed().as_secs_f64());
        let velocity = release_velocity(swipe.speed, rested);
        match what {
            Pulled::Song => self.release_song(swipe.x, velocity),
            Pulled::Lyrics | Pulled::Queue => self.release_panel(what, swipe.x, velocity),
        }
    }

    fn release_panel(self: &Rc<Self>, what: Pulled, travel: f64, velocity: f64) {
        let way = self.stage.way_out(what);
        let width = self
            .stage
            .arrangement()
            .and_then(|shown| match what {
                Pulled::Lyrics => shown.lyrics.map(|(_, rect)| rect.width),
                _ => shown.queue.map(|(rect, _)| rect.width),
            })
            .unwrap_or(1.0);
        if travel * way > LEAST_PULL && finishes(travel * way / width * EAGER, velocity * way) {
            (self.done.close)(what);
        } else {
            self.land(what, self.stage.pulled(what), velocity);
        }
    }

    fn release_song(self: &Rc<Self>, travel: f64, velocity: f64) {
        let way = if travel < 0.0 { -1.0 } else { 1.0 };
        let far = self.stage.song_travel();
        if !finishes(travel.abs() / far * EAGER, velocity * way) {
            self.land(Pulled::Song, travel, velocity);
            return;
        }
        let swiping = Rc::clone(self);
        let away = way * far.max(travel.abs() + 60.0);
        self.glide(Pulled::Song, travel, away, move || {
            (swiping.done.change_song)(way < 0.0);
            swiping.land(Pulled::Song, -way * far * SONG_ENTERS, 0.0);
        });
    }

    /// Lets `what` spring back to its place from `from`, on at the speed it was let go with.
    fn land(self: &Rc<Self>, what: Pulled, from: f64, velocity: f64) {
        let spring = adw::SpringAnimation::new(
            &self.stage,
            from,
            0.0,
            adw::SpringParams::new(1.0, 1.0, STIFFNESS),
            self.drawing(what),
        );
        spring.set_initial_velocity(velocity);
        spring.set_epsilon(0.002);
        let stage = self.stage.clone();
        spring.connect_done(move |_| stage.let_go());
        self.start(spring);
    }

    fn glide(self: &Rc<Self>, what: Pulled, from: f64, to: f64, then: impl Fn() + 'static) {
        let glide = adw::TimedAnimation::new(&self.stage, from, to, SONG_LEAVES.as_millis() as u32, self.drawing(what));
        glide.set_easing(adw::Easing::EaseOutQuad);
        glide.connect_done(move |_| then());
        self.start(glide);
    }

    fn drawing(&self, what: Pulled) -> adw::CallbackAnimationTarget {
        let stage = self.stage.clone();
        adw::CallbackAnimationTarget::new(move |by| stage.pull(what, by))
    }

    fn start(&self, animation: impl IsA<adw::Animation>) {
        let animation = animation.upcast();
        *self.landing.borrow_mut() = Some(animation.clone());
        animation.play();
    }
}
