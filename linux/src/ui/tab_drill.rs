use crate::ui::window::SIDEBAR_PAGES;
use adw::prelude::*;
use gtk::glib;
use std::cell::RefCell;
use std::rc::Rc;
use std::time::{Duration, Instant};

const ROUNDS: usize = 3;
const BUDGET_MS: f64 = 100.0;
const SETTLE: Duration = Duration::from_millis(250);

/// FLACCY_DEMO_TAB_DRILL: once the library has loaded, walks every sidebar
/// page `ROUNDS` times and times each switch from the row's selection to the
/// end of the first frame painted after it. Logs each page's slowest switch
/// and TAB DRILL PASSED when every one stays within `BUDGET_MS`.
pub fn schedule(window: &adw::ApplicationWindow, sidebar: &gtk::ListBox) {
    if !crate::config::demo_mode() || std::env::var_os("FLACCY_DEMO_TAB_DRILL").is_none() {
        return;
    }
    let window = window.clone();
    let sidebar = sidebar.clone();
    glib::timeout_add_local_once(Duration::from_secs(10), move || {
        let slowest = Rc::new(RefCell::new(vec![0.0_f64; SIDEBAR_PAGES.len()]));
        step(window, sidebar, slowest, 0);
    });
}

/// Switches to the `index`th page of the walk, waits for the frame that shows
/// it, records the time and moves on.
fn step(window: adw::ApplicationWindow, sidebar: gtk::ListBox, slowest: Rc<RefCell<Vec<f64>>>, index: usize) {
    if index == ROUNDS * SIDEBAR_PAGES.len() {
        report(&slowest.borrow());
        if let Some(app) = window.application() {
            app.quit();
        }
        return;
    }
    let page = index % SIDEBAR_PAGES.len();
    let Some(clock) = window.frame_clock() else { return };
    let started = Instant::now();
    if let Some(row) = sidebar.row_at_index(page as i32) {
        sidebar.select_row(Some(&row));
    }
    let handler: Rc<RefCell<Option<glib::SignalHandlerId>>> = Rc::new(RefCell::new(None));
    let id = {
        let handler = Rc::clone(&handler);
        clock.connect_after_paint(move |clock| {
            let elapsed = started.elapsed().as_secs_f64() * 1000.0;
            if let Some(id) = handler.borrow_mut().take() {
                clock.disconnect(id);
            }
            crate::logger::info(
                "drill",
                &format!("round {} {}: {elapsed:.1} ms", index / SIDEBAR_PAGES.len() + 1, SIDEBAR_PAGES[page].name),
            );
            let mut slowest_now = slowest.borrow_mut();
            slowest_now[page] = slowest_now[page].max(elapsed);
            drop(slowest_now);
            let window = window.clone();
            let sidebar = sidebar.clone();
            let slowest = Rc::clone(&slowest);
            glib::timeout_add_local_once(SETTLE, move || step(window, sidebar, slowest, index + 1));
        })
    };
    *handler.borrow_mut() = Some(id);
    clock.request_phase(gtk::gdk::FrameClockPhase::PAINT);
}

/// Logs each page's slowest switch and the verdict.
fn report(slowest: &[f64]) {
    for (page, ms) in SIDEBAR_PAGES.iter().zip(slowest) {
        crate::logger::info("drill", &format!("tab switch {}: {ms:.1} ms", page.name));
    }
    let worst = slowest.iter().copied().fold(0.0, f64::max);
    if worst <= BUDGET_MS {
        crate::logger::info("drill", &format!("TAB DRILL PASSED (slowest {worst:.1} ms)"));
    } else {
        crate::logger::info("drill", &format!("TAB DRILL FAILED (slowest {worst:.1} ms)"));
    }
}
