use crate::ui::Ui;
use adw::prelude::*;
use gtk::{gdk, glib};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::{Duration, Instant};

const ROUNDS: usize = 3;
const PRESS_BUDGET_MS: f64 = 16.0;
const GAP_BUDGET_MS: f64 = 34.0;
const SETTLE: Duration = Duration::from_millis(700);
const QUEUE_LENGTH: usize = 300;

/// One press of a panel's button: how long it held the main thread, and the longest the window went without a new frame
/// while the panel came or went.
struct Move {
    round: usize,
    name: &'static str,
    press: f64,
    gap: f64,
}

struct Drill {
    ui: Rc<Ui>,
    page: glib::WeakRef<gtk::Widget>,
    toggles: Vec<(&'static str, gtk::ToggleButton)>,
    moves: RefCell<Vec<Move>>,
}

/// FLACCY_DEMO_PLAYER_DRILL: with a long queue playing, opens and closes each panel of Now Playing `ROUNDS` times over,
/// alone and two at a time, and times every press and the frames that follow it. Logs PLAYER PANELS DRILL PASSED when every
/// press stays within `PRESS_BUDGET_MS` and no two frames of a move lie further apart than `GAP_BUDGET_MS`.
pub fn schedule(ui: &Rc<Ui>, page: &impl IsA<gtk::Widget>, toggles: &[(&'static str, &gtk::ToggleButton)]) {
    if !crate::config::demo_mode() || std::env::var_os("FLACCY_DEMO_PLAYER_DRILL").is_none() {
        return;
    }
    let drill = Rc::new(Drill {
        ui: Rc::clone(ui),
        page: page.as_ref().downgrade(),
        toggles: toggles.iter().map(|(name, toggle)| (*name, (*toggle).clone())).collect(),
        moves: RefCell::new(Vec::new()),
    });
    glib::timeout_add_local_once(Duration::from_secs(4), move || {
        drill.play_a_long_queue();
        glib::timeout_add_local_once(Duration::from_secs(1), move || drill.step(0));
    });
}

impl Drill {
    fn play_a_long_queue(&self) {
        let Some(playing) = self.ui.core.player.current_track() else { return };
        let songs = self.ui.core.library.borrow().tracks.clone();
        let queue = std::iter::once(playing).chain(songs.iter().cycle().take(QUEUE_LENGTH).cloned()).collect();
        self.ui.core.player.play_queue(queue, 0);
    }

    /// The presses of one round: each panel in and out by itself, then the lyrics with every other one.
    fn walk(&self) -> Vec<usize> {
        let mut presses: Vec<usize> = (0..self.toggles.len()).flat_map(|index| [index, index]).collect();
        for other in 1..self.toggles.len() {
            presses.extend([0, other, other, 0]);
        }
        presses
    }

    fn step(self: Rc<Self>, index: usize) {
        let walk = self.walk();
        let Some(page) = self.page.upgrade() else { return };
        if index == walk.len() * ROUNDS {
            self.report();
            if let Some(app) = self.ui.window.application() {
                app.quit();
            }
            return;
        }
        let Some(clock) = page.frame_clock() else { return };
        let (name, toggle) = &self.toggles[walk[index % walk.len()]];
        let started = Instant::now();
        toggle.set_active(!toggle.is_active());
        let press = started.elapsed().as_secs_f64() * 1000.0;
        let frames = Frames::watch(&page, &clock, started);
        let (name, round) = (*name, index / walk.len() + 1);
        glib::timeout_add_local_once(SETTLE, move || {
            let gap = frames.finish();
            crate::logger::info("drill", &format!("round {round} {name}: press {press:.1} ms, gap {gap:.1} ms"));
            self.moves.borrow_mut().push(Move { round, name, press, gap });
            self.step(index + 1);
        });
    }

    fn report(&self) {
        let moves = self.moves.borrow();
        let worst = |pick: fn(&Move) -> f64| moves.iter().max_by(|a, b| pick(a).total_cmp(&pick(b)));
        let median = |pick: fn(&Move) -> f64| {
            let mut all: Vec<f64> = moves.iter().map(pick).collect();
            all.sort_by(f64::total_cmp);
            all.get(all.len() / 2).copied().unwrap_or_default()
        };
        let (Some(press), Some(gap)) = (worst(|m| m.press), worst(|m| m.gap)) else { return };
        let passed = press.press <= PRESS_BUDGET_MS && gap.gap <= GAP_BUDGET_MS;
        crate::logger::info(
            "drill",
            &format!(
                "PLAYER PANELS DRILL {} (press worst {:.1} ms at {} in round {}, median {:.1}; gap worst {:.1} ms at {} in round {}, median {:.1}; {} moves)",
                if passed { "PASSED" } else { "FAILED" },
                press.press, press.name, press.round, median(|m| m.press),
                gap.gap, gap.name, gap.round, median(|m| m.gap),
                moves.len(),
            ),
        );
    }
}

/// Watches a move's frames, asking for one at every refresh so that a gap is a late frame and never a still picture.
struct Frames {
    clock: gdk::FrameClock,
    painted: glib::SignalHandlerId,
    asking: gtk::TickCallbackId,
    longest: Rc<Cell<f64>>,
}

impl Frames {
    fn watch(page: &gtk::Widget, clock: &gdk::FrameClock, started: Instant) -> Self {
        let longest = Rc::new(Cell::new(0.0_f64));
        let last = Cell::new(started);
        let painted = {
            let longest = Rc::clone(&longest);
            clock.connect_after_paint(move |_| {
                let now = Instant::now();
                let gap = now.duration_since(last.replace(now)).as_secs_f64() * 1000.0;
                longest.set(longest.get().max(gap));
            })
        };
        let asking = page.add_tick_callback(|_, _| glib::ControlFlow::Continue);
        Self { clock: clock.clone(), painted, asking, longest }
    }

    fn finish(self) -> f64 {
        self.clock.disconnect(self.painted);
        self.asking.remove();
        self.longest.get()
    }
}
