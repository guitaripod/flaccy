//! Playlist folder actions and dialogs: create, rename, delete (keeping its
//! playlists), and moving a playlist between the root and a folder. The grid
//! itself lives in `playlists.rs`; the folder rows are local to this computer.

use crate::events::AppEvent;
use crate::ui::playlists::{prompt_new_playlist_in_folder, write_failure_message};
use crate::ui::Ui;
use adw::prelude::*;
use gtk::gio;
use gtk::glib;
use std::cell::Cell;
use std::rc::Rc;

pub(crate) fn folder_menu(folder_id: i64) -> gio::Menu {
    let menu = gio::Menu::new();
    let open_section = gio::Menu::new();
    open_section.append_item(&folder_item("Open", "win.playlist-folder-open", folder_id));
    menu.append_section(None, &open_section);
    let manage = gio::Menu::new();
    manage.append_item(&folder_item(
        "New Playlist",
        "win.playlist-folder-new-playlist",
        folder_id,
    ));
    manage.append_item(&folder_item(
        "Rename Folder…",
        "win.playlist-folder-rename",
        folder_id,
    ));
    manage.append_item(&folder_item(
        "Delete Folder",
        "win.playlist-folder-delete",
        folder_id,
    ));
    menu.append_section(None, &manage);
    menu
}

fn folder_item(label: &str, action: &str, folder_id: i64) -> gio::MenuItem {
    let entry = gio::MenuItem::new(Some(label), None);
    entry.set_action_and_target_value(Some(action), Some(&folder_id.to_variant()));
    entry
}

pub(crate) fn install_actions(
    ui: &Rc<Ui>,
    open_folder: Rc<Cell<Option<i64>>>,
    request: Rc<dyn Fn(bool)>,
) {
    let open = gio::SimpleAction::new("playlist-folder-open", Some(&glib::VariantTy::INT64));
    {
        let open_folder = Rc::clone(&open_folder);
        open.connect_activate(move |_, parameter| {
            if let Some(id) = parameter.and_then(|value| value.get::<i64>()) {
                open_folder.set(Some(id));
                request(false);
            }
        });
    }
    ui.window.add_action(&open);

    let rename = gio::SimpleAction::new("playlist-folder-rename", Some(&glib::VariantTy::INT64));
    {
        let ui = Rc::clone(ui);
        rename.connect_activate(move |_, parameter| {
            if let Some(id) = parameter.and_then(|value| value.get::<i64>()) {
                prompt_rename_folder(&ui, id);
            }
        });
    }
    ui.window.add_action(&rename);

    let delete = gio::SimpleAction::new("playlist-folder-delete", Some(&glib::VariantTy::INT64));
    {
        let ui = Rc::clone(ui);
        delete.connect_activate(move |_, parameter| {
            if let Some(id) = parameter.and_then(|value| value.get::<i64>()) {
                confirm_delete_folder(&ui, id);
            }
        });
    }
    ui.window.add_action(&delete);

    let new_playlist =
        gio::SimpleAction::new("playlist-folder-new-playlist", Some(&glib::VariantTy::INT64));
    {
        let ui = Rc::clone(ui);
        new_playlist.connect_activate(move |_, parameter| {
            if let Some(id) = parameter.and_then(|value| value.get::<i64>()) {
                prompt_new_playlist_in_folder(&ui, None, Some(id));
            }
        });
    }
    ui.window.add_action(&new_playlist);

    let move_folder =
        gio::SimpleAction::new("playlist-move-folder", Some(&glib::VariantTy::INT64));
    {
        let ui = Rc::clone(ui);
        move_folder.connect_activate(move |_, parameter| {
            if let Some(id) = parameter.and_then(|value| value.get::<i64>()) {
                present_move_to_folder(&ui, id);
            }
        });
    }
    ui.window.add_action(&move_folder);
}

pub(crate) fn prompt_new_folder(ui: &Rc<Ui>, move_playlist: Option<i64>) {
    let dialog = adw::AlertDialog::builder()
        .heading("New Folder")
        .body("Name your new folder.")
        .close_response("cancel")
        .default_response("create")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("create", "Create");
    dialog.set_response_appearance("create", adw::ResponseAppearance::Suggested);
    let entry = gtk::Entry::builder()
        .placeholder_text("Folder name")
        .activates_default(true)
        .build();
    crate::ui::press::named(&entry, "Folder name");
    dialog.set_extra_child(Some(&entry));
    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    dialog.connect_response(None, move |_, response| {
        if response != "create" {
            return;
        }
        let name = entry.text().trim().to_string();
        if name.is_empty() {
            return;
        }
        match ui.core.db.create_playlist_folder(&name) {
            Ok(folder_id) => {
                crate::logger::info("database", &format!("created playlist folder '{name}'"));
                if let Some(playlist_id) = move_playlist {
                    if let Err(err) = ui.core.db.move_playlist_to_folder(playlist_id, Some(folder_id)) {
                        crate::logger::error("database", &format!("playlist move failed: {err}"));
                        let playlist = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
                        ui.core.toast(&write_failure_message("move", &playlist));
                    } else {
                        ui.core.toast(&format!("Moved to “{name}”"));
                    }
                }
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("create playlist folder failed: {err}"));
                ui.core.toast(&write_failure_message("create", &name));
            }
        }
    });
    dialog.present(Some(&window));
}

pub(crate) fn prompt_rename_folder(ui: &Rc<Ui>, folder_id: i64) {
    let Some(current) = ui
        .core
        .db
        .playlist_folders()
        .into_iter()
        .find(|folder| folder.id == folder_id)
    else {
        return;
    };
    let dialog = adw::AlertDialog::builder()
        .heading("Rename Folder")
        .body("Choose a new name.")
        .close_response("cancel")
        .default_response("rename")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("rename", "Rename");
    dialog.set_response_appearance("rename", adw::ResponseAppearance::Suggested);
    let entry = gtk::Entry::builder()
        .text(&current.name)
        .activates_default(true)
        .build();
    crate::ui::press::named(&entry, "Folder name");
    dialog.set_extra_child(Some(&entry));
    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    let old_name = current.name.clone();
    dialog.connect_response(None, move |_, response| {
        if response != "rename" {
            return;
        }
        let name = entry.text().trim().to_string();
        if name.is_empty() || name == old_name {
            return;
        }
        match ui.core.db.rename_playlist_folder(folder_id, &name) {
            Ok(()) => {
                crate::logger::info("database", &format!("renamed playlist folder to '{name}'"));
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("rename playlist folder failed: {err}"));
                ui.core.toast(&write_failure_message("rename", &old_name));
            }
        }
    });
    dialog.present(Some(&window));
}

pub(crate) fn confirm_delete_folder(ui: &Rc<Ui>, folder_id: i64) {
    let Some(folder) = ui
        .core
        .db
        .playlist_folders()
        .into_iter()
        .find(|folder| folder.id == folder_id)
    else {
        return;
    };
    let dialog = adw::AlertDialog::builder()
        .heading("Delete Folder?")
        .body(format!(
            "“{}” will be removed. Its playlists are kept.",
            folder.name
        ))
        .close_response("cancel")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("delete", "Delete");
    dialog.set_response_appearance("delete", adw::ResponseAppearance::Destructive);
    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    dialog.connect_response(None, move |_, response| {
        if response != "delete" {
            return;
        }
        match ui.core.db.delete_playlist_folder(folder_id) {
            Ok(()) => {
                crate::logger::info("database", "deleted a playlist folder");
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("delete playlist folder failed: {err}"));
                ui.core.toast(&write_failure_message("delete", &folder.name));
            }
        }
    });
    dialog.present(Some(&window));
}

pub(crate) fn present_move_to_folder(ui: &Rc<Ui>, playlist_id: i64) {
    let Some(playlist) = ui
        .core
        .db
        .fetch_playlists()
        .into_iter()
        .find(|row| row.id == playlist_id)
    else {
        return;
    };
    let folders = ui.core.db.playlist_folders();
    let list = gtk::ListBox::builder()
        .selection_mode(gtk::SelectionMode::None)
        .build();
    list.add_css_class("boxed-list");

    let dialog = adw::Dialog::builder().content_width(380).build();

    let no_folder = adw::ActionRow::builder()
        .title("No Folder")
        .activatable(true)
        .build();
    if playlist.folder_id.is_none() {
        let check = gtk::Image::from_icon_name("flaccy-check-symbolic");
        check.add_css_class("accent");
        no_folder.add_suffix(&check);
    }
    {
        let ui = Rc::clone(ui);
        let dialog = dialog.clone();
        let name = playlist.name.clone();
        no_folder.connect_activated(move |_| {
            dialog.close();
            move_playlist(&ui, playlist_id, None, None, &name);
        });
    }
    list.append(&no_folder);

    for folder in &folders {
        let row = adw::ActionRow::builder()
            .title(glib::markup_escape_text(&folder.name))
            .activatable(true)
            .build();
        if playlist.folder_id == Some(folder.id) {
            let check = gtk::Image::from_icon_name("flaccy-check-symbolic");
            check.add_css_class("accent");
            row.add_suffix(&check);
        }
        let ui = Rc::clone(ui);
        let dialog = dialog.clone();
        let folder_id = folder.id;
        let folder_name = folder.name.clone();
        let name = playlist.name.clone();
        row.connect_activated(move |_| {
            dialog.close();
            move_playlist(
                &ui,
                playlist_id,
                Some(folder_id),
                Some(&folder_name),
                &name,
            );
        });
        list.append(&row);
    }

    let new_row = adw::ActionRow::builder()
        .title("New Folder…")
        .activatable(true)
        .build();
    let new_icon = gtk::Image::from_icon_name("flaccy-add-symbolic");
    new_icon.set_pixel_size(20);
    new_row.add_prefix(&new_icon);
    {
        let ui = Rc::clone(ui);
        let dialog = dialog.clone();
        new_row.connect_activated(move |_| {
            dialog.close();
            prompt_new_folder(&ui, Some(playlist_id));
        });
    }
    list.append(&new_row);

    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .propagate_natural_height(true)
        .max_content_height(480)
        .margin_bottom(18)
        .margin_start(18)
        .margin_end(18)
        .margin_top(8)
        .child(&list)
        .build();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(
        &adw::HeaderBar::builder()
            .title_widget(&adw::WindowTitle::new("Move to Folder", ""))
            .build(),
    );
    toolbar.set_content(Some(&scroll));
    dialog.set_child(Some(&toolbar));
    dialog.present(Some(&ui.window));
}

fn move_playlist(
    ui: &Rc<Ui>,
    playlist_id: i64,
    folder_id: Option<i64>,
    folder_name: Option<&str>,
    playlist_name: &str,
) {
    match ui.core.db.move_playlist_to_folder(playlist_id, folder_id) {
        Ok(()) => {
            let message = folder_name
                .map(|name| format!("Moved to “{name}”"))
                .unwrap_or_else(|| "Moved to Unfiled".to_string());
            ui.core.toast(&message);
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
        }
        Err(err) => {
            crate::logger::error("database", &format!("playlist move failed: {err}"));
            ui.core.toast(&write_failure_message("move", playlist_name));
        }
    }
}
