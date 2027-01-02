use crate::app::AppCore;
use crate::remote::DownloadStep;
use flaccy_shared::track_revision::copy;
use gtk::gdk;
use gtk::gio;
use gtk::glib;
use gtk::prelude::*;
use std::rc::Rc;

/// Menus render through `popup_menu_at`'s plain-widget popover (GtkPopoverMenu
/// on GTK 4.22 under-allocates multi-section models and clips trailing rows),
/// so section count is not constrained.
pub fn track_menu(rel_path: &str, loved: bool, has_previous: bool) -> gio::Menu {
    let remote = crate::remote::is_remote(rel_path);
    let menu = gio::Menu::new();
    let queue_section = gio::Menu::new();
    queue_section.append_item(&item("Play Next", "win.track-play-next", rel_path));
    queue_section.append_item(&item("Add to Queue", "win.track-queue", rel_path));
    menu.append_section(None, &queue_section);

    let nav_section = gio::Menu::new();
    nav_section.append_item(&item("Go to Album", "win.track-go-album", rel_path));
    nav_section.append_item(&item("Go to Artist", "win.track-go-artist", rel_path));
    menu.append_section(None, &nav_section);

    let station_section = gio::Menu::new();
    station_section.append_item(&item("Start Station", "win.track-station", rel_path));
    menu.append_section(None, &station_section);

    let actions_section = gio::Menu::new();
    let love_label = if loved { "Unlove" } else { "Love on Last.fm" };
    actions_section.append_item(&item(love_label, "win.track-love", rel_path));
    actions_section.append_item(&item("Add to Playlist…", "win.playlist-choose", rel_path));
    actions_section.append_item(&item("Get Info", "win.track-info", rel_path));
    actions_section.append_item(&item("Edit Artwork…", "win.track-artwork", rel_path));
    actions_section.append_item(&item("Song Volume…", "win.track-song-volume", rel_path));
    actions_section.append_item(&item(
        "Choose Preferred Version…",
        "win.track-preferred-version",
        rel_path,
    ));
    actions_section.append_item(&item("Share Link…", "win.track-share", rel_path));
    actions_section.append_item(&item("Copy Link", "win.track-songlink", rel_path));
    if let Some(step) = crate::remote::downloads_state([rel_path]) {
        let (label, action) = download_entry(step, "win.track");
        actions_section.append_item(&item(label, &action, rel_path));
    }
    if !remote {
        actions_section.append_item(&item("Show in Files", "win.track-reveal", rel_path));
    }
    if has_previous {
        actions_section.append_item(&item(
            copy::RESTORE_PREVIOUS,
            "win.track-restore",
            rel_path,
        ));
    }
    menu.append_section(None, &actions_section);

    let remove_section = gio::Menu::new();
    remove_section.append_item(&item("Hide Song", "win.track-hide", rel_path));
    if !remote {
        remove_section.append_item(&item("Move to Trash…", "win.track-delete", rel_path));
    }
    menu.append_section(None, &remove_section);
    menu
}

/// The label and action of a menu's Download entry. `subject` is what the
/// actions are named after, such as `win.album`.
pub fn download_entry(step: DownloadStep, subject: &str) -> (&'static str, String) {
    match step {
        DownloadStep::Download => ("Download", format!("{subject}-pin")),
        DownloadStep::Stop => ("Stop Downloading", format!("{subject}-pin-stop")),
        DownloadStep::Remove => ("Remove Download", format!("{subject}-unpin")),
    }
}

/// What an album's Download entry offers, from the songs the library holds for
/// it; see `crate::remote::downloads_state`.
pub fn album_downloads(core: &AppCore, key: &str) -> Option<DownloadStep> {
    let library = core.library.borrow().clone();
    let album = library.album_by_key(key)?;
    crate::remote::downloads_state(album.tracks.iter().map(|track| track.rel_path.as_str()))
}

/// What a playlist's Download entry offers, from the songs it holds.
pub fn playlist_downloads(core: &AppCore, playlist_id: i64) -> Option<DownloadStep> {
    let rows = core.db.playlist_tracks(playlist_id);
    crate::remote::downloads_state(rows.iter().map(|row| row.rel_path.as_str()))
}

pub fn album_menu(key: &str, downloads: Option<DownloadStep>) -> gio::Menu {
    let menu = gio::Menu::new();
    let play_section = gio::Menu::new();
    play_section.append_item(&item("Play", "win.play-album", key));
    play_section.append_item(&item("Shuffle", "win.shuffle-album", key));
    menu.append_section(None, &play_section);
    let queue_section = gio::Menu::new();
    queue_section.append_item(&item("Play Next", "win.album-play-next", key));
    queue_section.append_item(&item("Add to Queue", "win.album-queue", key));
    menu.append_section(None, &queue_section);
    let nav_section = gio::Menu::new();
    nav_section.append_item(&item("Go to Artist", "win.album-go-artist", key));
    menu.append_section(None, &nav_section);
    let extra_section = gio::Menu::new();
    extra_section.append_item(&item("Start Station", "win.album-station", key));
    extra_section.append_item(&item("Share Link…", "win.album-share", key));
    extra_section.append_item(&item("Copy Link", "win.album-songlink", key));
    extra_section.append_item(&item("Get Info", "win.album-info", key));
    extra_section.append_item(&item("Edit Artwork…", "win.album-artwork", key));
    extra_section.append_item(&item("Album Volume…", "win.album-volume", key));
    extra_section.append_item(&item("Enrich Metadata", "win.album-enrich", key));
    if let Some(step) = downloads {
        let (label, action) = download_entry(step, "win.album");
        extra_section.append_item(&item(label, &action, key));
    }
    extra_section.append_item(&item("Show in Files", "win.album-reveal", key));
    menu.append_section(None, &extra_section);

    let delete_section = gio::Menu::new();
    delete_section.append_item(&item("Move to Trash…", "win.album-delete", key));
    menu.append_section(None, &delete_section);
    menu
}

pub fn artist_menu(artist: &str) -> gio::Menu {
    let menu = gio::Menu::new();
    let play_section = gio::Menu::new();
    play_section.append_item(&item("Play", "win.artist-play", artist));
    play_section.append_item(&item("Shuffle", "win.artist-shuffle", artist));
    menu.append_section(None, &play_section);
    let queue_section = gio::Menu::new();
    queue_section.append_item(&item("Play Next", "win.artist-play-next", artist));
    queue_section.append_item(&item("Add to Queue", "win.artist-queue", artist));
    menu.append_section(None, &queue_section);
    let station_section = gio::Menu::new();
    station_section.append_item(&item("Start Station", "win.artist-station", artist));
    menu.append_section(None, &station_section);
    let nav_section = gio::Menu::new();
    nav_section.append_item(&item("Go to Artist", "win.artist-go", artist));
    menu.append_section(None, &nav_section);
    menu
}

fn item(label: &str, action: &str, target: &str) -> gio::MenuItem {
    let entry = gio::MenuItem::new(Some(label), None);
    entry.set_action_and_target_value(Some(action), Some(&target.to_variant()));
    entry
}

/// A row of a menu: what it says and what a press of it does. The button is
/// handed over so a window's action can be reached from where the menu stood.
pub struct MenuRow {
    label: String,
    act: Box<dyn Fn(&gtk::Button)>,
}

impl MenuRow {
    pub fn new(label: impl Into<String>, act: impl Fn() + 'static) -> Self {
        Self { label: label.into(), act: Box::new(move |_| act()) }
    }

    /// The row an item of a menu model asks for, none for one without an action.
    fn of(items: &gio::MenuModel, index: i32) -> Option<Self> {
        let text = |name: &str| items.item_attribute_value(index, name, Some(glib::VariantTy::STRING)).and_then(|value| value.str().map(str::to_string));
        let (label, action) = (text("label")?, text("action")?);
        let target = items.item_attribute_value(index, "target", None);
        let act = move |button: &gtk::Button| {
            let _ = gtk::prelude::WidgetExt::activate_action(button, &action, target.as_ref());
        };
        Some(Self { label, act: Box::new(act) })
    }
}

/// Shows a menu model at a point of `parent`. A model has either sections or
/// items of its own.
pub fn popup_menu_at(parent: &impl IsA<gtk::Widget>, menu: &gio::Menu, x: f64, y: f64) {
    let rows = |items: &gio::MenuModel| (0..items.n_items()).filter_map(|index| MenuRow::of(items, index)).collect::<Vec<_>>();
    let sections: Vec<_> = (0..menu.n_items()).filter_map(|section| menu.item_link(section, gio::MENU_LINK_SECTION)).collect();
    let groups = if sections.is_empty() { vec![rows(menu.upcast_ref())] } else { sections.iter().map(rows).collect() };
    popup_rows_at(parent, groups, x, y);
}

/// Shows groups of rows as a menu at a point of `parent`, with a line between
/// two groups. It is made of plain widgets in a gtk::Popover and not a
/// GtkPopoverMenu: GTK 4.22's PopoverMenu under-allocates multi-section models
/// and silently clips the trailing rows (reproduced with a minimal PyGObject
/// app on this GTK, so not a flaccy regression).
pub fn popup_rows_at(parent: &impl IsA<gtk::Widget>, groups: Vec<Vec<MenuRow>>, x: f64, y: f64) {
    let popover = gtk::Popover::builder().has_arrow(false).autohide(true).css_classes(["menu"]).build();
    popover.set_parent(parent);
    popover.set_pointing_to(Some(&gdk::Rectangle::new(x as i32, y as i32, 1, 1)));
    let content = gtk::Box::new(gtk::Orientation::Vertical, 0);
    for (place, group) in groups.into_iter().filter(|group| !group.is_empty()).enumerate() {
        if place > 0 {
            content.append(&gtk::Separator::builder().margin_top(4).margin_bottom(4).build());
        }
        for row in group {
            content.append(&menu_button(row, &popover));
        }
    }
    popover.set_child(Some(&content));
    popover.connect_closed(|popover| {
        let popover = popover.clone();
        glib::idle_add_local_once(move || popover.unparent());
    });
    popover.popup();
}

fn menu_button(row: MenuRow, popover: &gtk::Popover) -> gtk::Button {
    let label = gtk::Label::builder().label(&row.label).xalign(0.0).build();
    let button = gtk::Button::builder().child(&label).css_classes(["flat", "context-menu-item"]).build();
    let popover = popover.clone();
    button.connect_clicked(move |button| {
        popover.popdown();
        (row.act)(button);
    });
    button
}

pub fn attach_track_context_menu(
    widget: &impl IsA<gtk::Widget>,
    core: &Rc<AppCore>,
    rel_path: String,
) {
    let gesture = gtk::GestureClick::builder()
        .button(gdk::BUTTON_SECONDARY)
        .build();
    let core = Rc::clone(core);
    let target = widget.clone().upcast::<gtk::Widget>();
    gesture.connect_pressed(move |_, _, x, y| {
        let loved = core
            .library
            .borrow()
            .track_by_rel_path(&rel_path)
            .map(|t| t.loved)
            .unwrap_or(false);
        let menu = track_menu(&rel_path, loved, core.has_previous_version(&rel_path));
        popup_menu_at(&target, &menu, x, y);
    });
    widget.add_controller(gesture);
}

/// The song's own menu on what stands for the song playing, whichever that is
/// when it is asked for. Nothing opens while `is_elsewhere` says that another
/// device plays.
pub fn attach_playing_context_menu(
    widget: &impl IsA<gtk::Widget>,
    core: &Rc<AppCore>,
    is_elsewhere: impl Fn() -> bool + 'static,
) {
    let gesture = gtk::GestureClick::builder().button(gdk::BUTTON_SECONDARY).build();
    let core = Rc::clone(core);
    let target = widget.clone().upcast::<gtk::Widget>();
    gesture.connect_pressed(move |_, _, x, y| {
        let Some(track) = core.player.current_track().filter(|_| !is_elsewhere()) else { return };
        let menu = track_menu(&track.rel_path, track.loved, core.has_previous_version(&track.rel_path));
        popup_menu_at(&target, &menu, x, y);
    });
    widget.add_controller(gesture);
}

/// A round pencil in a cover's lower corner that shows while the pointer is over
/// `host` or the pencil has the keyboard.
pub fn artwork_pencil(host: &gtk::Overlay, edit: impl Fn() + 'static) {
    let pencil = gtk::Button::from_icon_name("flaccy-edit-symbolic");
    pencil.add_css_class("osd");
    pencil.add_css_class("circular");
    pencil.add_css_class("artwork-pencil");
    pencil.set_halign(gtk::Align::End);
    pencil.set_valign(gtk::Align::End);
    pencil.set_tooltip_text(Some("Edit Artwork"));
    pencil.update_property(&[gtk::accessible::Property::Label("Edit Artwork")]);
    pencil.connect_clicked(move |_| edit());
    host.add_css_class("artwork-pencil-host");
    host.add_overlay(&pencil);
}

pub fn attach_artist_context_menu(widget: &impl IsA<gtk::Widget>, artist: String) {
    let gesture = gtk::GestureClick::builder()
        .button(gdk::BUTTON_SECONDARY)
        .build();
    let target = widget.clone().upcast::<gtk::Widget>();
    gesture.connect_pressed(move |_, _, x, y| {
        let menu = artist_menu(&artist);
        popup_menu_at(&target, &menu, x, y);
    });
    widget.add_controller(gesture);
}

/// Right-click on a Jump Back In row offers to take it off the shelf.
pub fn attach_jump_back_in_menu(widget: &impl IsA<gtk::Widget>, key: String) {
    let gesture = gtk::GestureClick::builder()
        .button(gdk::BUTTON_SECONDARY)
        .build();
    let target = widget.clone().upcast::<gtk::Widget>();
    gesture.connect_pressed(move |_, _, x, y| {
        let menu = gio::Menu::new();
        menu.append_item(&item(
            flaccy_shared::home_copy::REMOVE_FROM_JUMP_BACK_IN,
            "win.home-jump-remove",
            &key,
        ));
        popup_menu_at(&target, &menu, x, y);
    });
    widget.add_controller(gesture);
}

pub fn attach_album_context_menu(widget: &impl IsA<gtk::Widget>, core: &Rc<AppCore>, key: String) {
    let core = Rc::clone(core);
    let gesture = gtk::GestureClick::builder()
        .button(gdk::BUTTON_SECONDARY)
        .build();
    let target = widget.clone().upcast::<gtk::Widget>();
    gesture.connect_pressed(move |_, _, x, y| {
        let menu = album_menu(&key, album_downloads(&core, &key));
        popup_menu_at(&target, &menu, x, y);
    });
    widget.add_controller(gesture);
}
