//! A debug look for dialogs that stay in memory once they are closed: with FLACCY_DEMO_KEPT=1 each one is closed three
//! seconds after it opened, and two seconds later the log says whether it is gone, as `[layout]` when it is not. One whose
//! buttons hold what holds the dialog never is, and takes its pictures and its part of the library with it.

use adw::prelude::*;
use gtk::glib;
use std::time::Duration;

const LOOKED_AT: Duration = Duration::from_secs(3);
const LET_GO: Duration = Duration::from_secs(2);

pub fn watch(window: &adw::ApplicationWindow) {
    window.connect_visible_dialog_notify(|window| {
        if let Some(dialog) = window.visible_dialog() {
            let dialog = dialog.downgrade();
            glib::timeout_add_local_once(LOOKED_AT, move || close(&dialog));
        }
    });
}

fn close(dialog: &glib::WeakRef<adw::Dialog>) {
    let Some(open) = dialog.upgrade() else {
        return;
    };
    let title = open.title().to_string();
    open.force_close();
    let dialog = dialog.clone();
    glib::timeout_add_local_once(LET_GO, move || {
        if dialog.upgrade().is_some() {
            crate::logger::info("layout", &format!("\u{201C}{title}\u{201D} stays in memory once it is closed"));
        } else {
            crate::logger::info("dialogs", &format!("\u{201C}{title}\u{201D} is gone once it is closed"));
        }
    });
}
