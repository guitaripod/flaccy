//! Hide Song and the way back from it. Hiding takes songs out of the library
//! wherever it is shown or played while their files stay where they are; the
//! Hidden Songs list, opened from Preferences, shows them again.

use crate::app::AppCore;
use crate::events::AppEvent;
use crate::ui::{toasts, Ui};
use adw::prelude::*;
use flaccy_shared::library_edit_sync::HiddenSongDocument;
use std::collections::HashSet;
use std::rc::Rc;

const DIALOG_WIDTH: i32 = 560;
const DIALOG_HEIGHT: i32 = 640;
const COULD_NOT_SAVE: &str =
    "Couldn't change the hidden songs — the library database couldn't be written. Check free disk space and try again.";

/// Hides the songs at `paths`: they leave the queue and the library, and a
/// toast offers Undo.
pub fn hide(core: &Rc<AppCore>, paths: &[String]) {
    let name = match paths {
        [path] => core.library.borrow().track_by_rel_path(path).map(|track| track.title.clone()),
        _ => None,
    };
    match core.db.hide_songs(paths) {
        Ok(keys) if !keys.is_empty() => {
            crate::logger::info("library", &format!("hid {} songs", keys.len()));
            core.player.handle_deleted(&hidden_paths(core));
            core.reload_library();
            core.hub.emit(&AppEvent::SongsHidden { message: hidden_message(name.as_deref(), paths.len()), keys });
        }
        Ok(_) => {}
        Err(error) => failed(core, &error.to_string()),
    }
}

/// Shows hidden songs again, wherever they were.
pub fn show(core: &Rc<AppCore>, keys: &[String]) -> bool {
    match core.db.show_hidden_songs(keys) {
        Ok(shown) => {
            crate::logger::info("library", &format!("showing {shown} hidden songs again"));
            core.reload_library();
            true
        }
        Err(error) => {
            failed(core, &error.to_string());
            false
        }
    }
}

/// The paths of the hidden songs; none when they cannot be read.
pub fn hidden_paths(core: &AppCore) -> HashSet<String> {
    core.db.hidden_paths().unwrap_or_else(|error| {
        crate::logger::error("database", &format!("hidden songs could not be read: {error}"));
        HashSet::new()
    })
}

fn failed(core: &AppCore, error: &str) {
    crate::logger::error("database", &format!("hidden songs write failed: {error}"));
    core.toast(COULD_NOT_SAVE);
}

fn hidden_message(name: Option<&str>, count: usize) -> String {
    match name {
        Some(name) => format!("Hid “{name}”"),
        None if count == 1 => "Hid 1 song".to_string(),
        None => format!("Hid {count} songs"),
    }
}

/// Says what was hidden and offers to show it again.
pub fn hidden_toast(core: &Rc<AppCore>, message: &str, keys: &[String]) -> adw::Toast {
    let toast = toasts::toast(message);
    toast.set_button_label(Some("Undo"));
    toast.set_timeout(10);
    let (core, keys) = (Rc::clone(core), keys.to_vec());
    toast.connect_button_clicked(move |_| {
        show(&core, &keys);
    });
    toast
}

/// What Preferences says under Hidden Songs.
pub fn summary(core: &AppCore) -> String {
    match listed(core).len() {
        0 => "Hide a song from its menu. Its file stays where it is.".to_string(),
        1 => "1 song is hidden. Its file stays where it is.".to_string(),
        count => format!("{count} songs are hidden. Their files stay where they are."),
    }
}

fn listed(core: &AppCore) -> Vec<(String, HiddenSongDocument)> {
    core.db.hidden_songs().unwrap_or_else(|error| {
        crate::logger::error("database", &format!("hidden songs could not be read: {error}"));
        Vec::new()
    })
}

/// The list of hidden songs, each with a button that shows it again.
pub fn present(ui: &Rc<Ui>) {
    let dialog = adw::Dialog::builder()
        .title("Hidden Songs")
        .content_width(DIALOG_WIDTH)
        .content_height(DIALOG_HEIGHT)
        .build();
    let show_all = gtk::Button::with_label("Show All");
    let header = adw::HeaderBar::new();
    header.pack_start(&show_all);
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&header);

    let page = adw::PreferencesPage::new();
    let group = adw::PreferencesGroup::builder()
        .description("These songs are left out of your library, search, shuffle and stations. Their files stay where they are.")
        .build();
    let list = gtk::ListBox::builder().selection_mode(gtk::SelectionMode::None).build();
    list.add_css_class("boxed-list");
    group.add(&list);
    page.add(&group);
    let empty = adw::StatusPage::builder()
        .title("No Hidden Songs")
        .description("Hide a song from its menu and it waits here until you want it back.")
        .build();
    let stack = gtk::Stack::new();
    stack.add_named(&page, Some("songs"));
    stack.add_named(&empty, Some("empty"));

    let fill: Rc<dyn Fn()> = {
        let (ui, list, stack, show_all) = (Rc::clone(ui), list.clone(), stack.clone(), show_all.clone());
        Rc::new(move || {
            list.remove_all();
            let songs = listed(&ui.core);
            for (key, song) in &songs {
                list.append(&song_row(&ui.core, key, song));
            }
            show_all.set_sensitive(!songs.is_empty());
            stack.set_visible_child_name(if songs.is_empty() { "empty" } else { "songs" });
        })
    };
    fill();
    {
        let ui = Rc::clone(ui);
        show_all.connect_clicked(move |_| {
            let keys: Vec<String> = listed(&ui.core).into_iter().map(|(key, _)| key).collect();
            show(&ui.core, &keys);
        });
    }
    ui.core.hub.subscribe_widget(&stack, move |_, event| {
        if matches!(event, AppEvent::LibraryReloaded) {
            fill();
        }
    });

    toolbar.set_content(Some(&stack));
    dialog.set_child(Some(&toolbar));
    dialog.present(Some(&ui.window));
}

fn song_row(core: &Rc<AppCore>, key: &str, song: &HiddenSongDocument) -> adw::ActionRow {
    let detail = [song.artist.as_str(), song.album.as_str()]
        .into_iter()
        .filter(|part| !part.is_empty())
        .collect::<Vec<_>>()
        .join(" · ");
    let row = adw::ActionRow::builder()
        .use_markup(false)
        .title(&song.title)
        .subtitle(detail)
        .build();
    let back = gtk::Button::with_label("Show Again");
    back.set_valign(gtk::Align::Center);
    back.set_tooltip_text(Some("Put this song back in the library"));
    let (core, key) = (Rc::clone(core), key.to_string());
    back.connect_clicked(move |button| {
        button.set_sensitive(!show(&core, std::slice::from_ref(&key)));
    });
    row.add_suffix(&back);
    row
}
