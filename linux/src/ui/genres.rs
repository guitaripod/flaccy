//! The library by genre: a wall of genre tiles, each a mosaic of the genre's
//! biggest albums over its name and size, and a page per genre with Play and
//! Shuffle, its albums as a grid and its songs as a table. The grouping is
//! `flaccy_shared::genres`, shared line for line with the Apple clients, over
//! the album genre the album page shows.

use crate::events::AppEvent;
use crate::filters;
use crate::library::{Album, Library, Track};
use crate::ui::artist_page::discography;
use crate::ui::mosaic::{AlbumRef, Mosaic};
use crate::ui::songs::MenuHandler;
use crate::ui::track_page::{Frame, PageMode, TableOptions, TrackTable};
use crate::ui::{context, Ui};
use adw::prelude::*;
use flaccy_library::keys::sort_key;
use flaccy_shared::genres;
use flaccy_shared::playlist_cover;
use gtk::glib::BoxedAnyObject;
use gtk::{gdk, gio, glib, pango};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

pub const ICON: &str = "flaccy-genres-symbolic";
const TILE_SIDE: i32 = 168;
const COVER_SIDE: i32 = 200;
const COVER_COMPACT_SIDE: i32 = 148;
const COVER_WIDE_SIDE: i32 = 288;

/// One genre of the library: its shared key and name, the albums under it as
/// positions in `library.albums` ordered by artist, year and title, how many
/// songs they hold, and the biggest albums' covers for its mosaic.
#[derive(Clone, Debug, PartialEq)]
pub struct GenreEntry {
    pub key: String,
    pub name: String,
    pub albums: Vec<usize>,
    pub songs: usize,
    pub covers: Vec<AlbumRef>,
}

#[derive(Clone, Copy, PartialEq)]
enum GenreSort {
    Name,
    AlbumCount,
}

/// Every genre in `albums`, by name. Untagged albums sit under none, as in
/// Apple Music.
pub fn entries(albums: &[Album]) -> Vec<GenreEntry> {
    let input: Vec<genres::Album> = albums
        .iter()
        .map(|album| {
            let mut artists = vec![album.artist.clone()];
            for track in &album.tracks {
                if !artists.contains(&track.artist) {
                    artists.push(track.artist.clone());
                }
            }
            genres::Album {
                tag: album.genre.clone(),
                artists,
            }
        })
        .collect();
    let mut entries: Vec<GenreEntry> = genres::group(&input)
        .into_iter()
        .map(|group| {
            let mut members = group.members;
            members.sort_by_cached_key(|&index| {
                let album = &albums[index];
                (
                    sort_key(&album.artist),
                    album.year.clone().unwrap_or_default(),
                    sort_key(&album.title),
                )
            });
            let mut biggest = members.clone();
            biggest.sort_by_key(|&index| std::cmp::Reverse(albums[index].tracks.len()));
            let refs: Vec<AlbumRef> = biggest
                .iter()
                .map(|&index| (albums[index].title.clone(), albums[index].artist.clone()))
                .collect();
            GenreEntry {
                songs: members.iter().map(|&index| albums[index].tracks.len()).sum(),
                covers: playlist_cover::mosaic_albums(&refs),
                key: group.key,
                name: group.name,
                albums: members,
            }
        })
        .collect();
    entries.sort_by_cached_key(|entry| (sort_key(&entry.name), entry.key.clone()));
    entries
}

/// Every genre of the library as the person sees it: with Clean Library on, a
/// genre counts each song once, the same songs its page lists and Play queues.
pub fn library_entries(ui: &Rc<Ui>, library: &Library) -> Vec<GenreEntry> {
    let mut all = entries(&library.albums);
    if ui.core.config.borrow().clean_library {
        for entry in &mut all {
            entry.songs = songs_of(ui, library, &entry.albums).len();
        }
    }
    all
}

/// The genre `key` names in the library as it stands now.
pub fn entry(ui: &Rc<Ui>, library: &Library, key: &str) -> Option<GenreEntry> {
    library_entries(ui, library).into_iter().find(|entry| entry.key == key)
}

/// The songs of `albums` as Play queues them: album by album in the order
/// given, one copy of a song when Clean Library is on.
fn songs_of(ui: &Rc<Ui>, library: &Library, albums: &[usize]) -> Vec<Track> {
    let pool: Vec<Track> = albums
        .iter()
        .flat_map(|&index| library.albums[index].tracks.iter().cloned())
        .collect();
    crate::station::station_pool(
        pool,
        ui.core.config.borrow().clean_library,
        &[],
        &library.song_versions_arc(),
    )
}

/// The genre's songs as Play queues them.
pub fn tracks(ui: &Rc<Ui>, key: &str) -> Vec<Track> {
    let library = ui.core.library.borrow().clone();
    entries(&library.albums)
        .into_iter()
        .find(|entry| entry.key == key)
        .map(|entry| songs_of(ui, &library, &entry.albums))
        .unwrap_or_default()
}

pub fn size_text(albums: usize, songs: usize) -> String {
    fn plural(count: usize, noun: &str) -> String {
        format!("{count} {noun}{}", if count == 1 { "" } else { "s" })
    }
    format!("{} · {}", plural(albums, "album"), plural(songs, "song"))
}

pub fn play(ui: &Rc<Ui>, key: &str, shuffle: bool) {
    ui.core.play_list(tracks(ui, key), shuffle, key);
}

pub fn queue(ui: &Rc<Ui>, key: &str, next: bool) {
    let songs = tracks(ui, key);
    if songs.is_empty() {
        return;
    }
    if next {
        for track in songs.into_iter().rev() {
            ui.core.player.insert_next(track);
        }
        ui.core.toast("Playing next");
    } else {
        for track in songs {
            ui.core.player.add_to_queue(track);
        }
        ui.core.toast("Added to queue");
    }
}

pub fn menu(key: &str) -> gio::Menu {
    fn item(label: &str, action: &str, key: &str) -> gio::MenuItem {
        let entry = gio::MenuItem::new(Some(label), None);
        entry.set_action_and_target_value(Some(action), Some(&key.to_variant()));
        entry
    }
    let menu = gio::Menu::new();
    let play = gio::Menu::new();
    play.append_item(&item("Play", "win.genre-play", key));
    play.append_item(&item("Shuffle", "win.genre-shuffle", key));
    menu.append_section(None, &play);
    let queue = gio::Menu::new();
    queue.append_item(&item("Play Next", "win.genre-play-next", key));
    queue.append_item(&item("Add to Queue", "win.genre-queue", key));
    menu.append_section(None, &queue);
    menu
}

/// The Genres page of the sidebar.
pub fn build(ui: &Rc<Ui>) -> gtk::Widget {
    let store = gio::ListStore::new::<BoxedAnyObject>();
    let sort_mode = Rc::new(Cell::new(GenreSort::Name));

    let filter = {
        let query = Rc::clone(&ui.query);
        let needle = filters::SearchNeedle::default();
        gtk::CustomFilter::new(move |obj| {
            let Some(boxed) = obj.downcast_ref::<BoxedAnyObject>() else {
                return true;
            };
            let query = query.borrow();
            needle.matches(&query, &[&boxed.borrow::<GenreEntry>().name])
        })
    };
    let filter_model = gtk::FilterListModel::new(Some(store.clone()), Some(filter.clone()));
    let selection = gtk::NoSelection::new(Some(filter_model.clone()));

    let factory = gtk::SignalListItemFactory::new();
    factory.connect_setup(move |_, item| {
        let Some(item) = item.downcast_ref::<gtk::ListItem>() else {
            return;
        };
        let cell = build_tile();
        let gesture = gtk::GestureClick::builder()
            .button(gdk::BUTTON_SECONDARY)
            .build();
        let item_weak = item.downgrade();
        let anchor = cell.clone();
        gesture.connect_pressed(move |_, _, x, y| {
            let Some(boxed) = item_weak
                .upgrade()
                .and_then(|item| item.item())
                .and_downcast::<BoxedAnyObject>()
            else {
                return;
            };
            let key = boxed.borrow::<GenreEntry>().key.clone();
            context::popup_menu_at(&anchor, &menu(&key), x, y);
        });
        cell.add_controller(gesture);
        item.set_child(Some(&cell));
    });
    {
        let ui = Rc::clone(ui);
        factory.connect_bind(move |_, item| {
            let Some(item) = item.downcast_ref::<gtk::ListItem>() else {
                return;
            };
            let (Some(cell), Some(boxed)) = (item.child(), item.item().and_downcast::<BoxedAnyObject>())
            else {
                return;
            };
            let genre = boxed.borrow::<GenreEntry>();
            let Some(root) = cell.first_child().and_downcast::<gtk::Overlay>() else {
                return;
            };
            let Some(mosaic) = Mosaic::from_root(&root) else {
                return;
            };
            let Some(name) = root.next_sibling().and_downcast::<gtk::Label>() else {
                return;
            };
            let Some(size) = name.next_sibling().and_downcast::<gtk::Label>() else {
                return;
            };
            mosaic.set_covers(&ui, &genre.name, &genre.covers, None);
            name.set_label(&genre.name);
            name.set_tooltip_text(Some(&genre.name));
            size.set_label(&size_text(genre.albums.len(), genre.songs));
            cell.update_property(&[gtk::accessible::Property::Label(&format!(
                "{}, {}",
                genre.name,
                size_text(genre.albums.len(), genre.songs)
            ))]);
        });
    }

    let grid = gtk::GridView::builder()
        .tab_behavior(gtk::ListTabBehavior::Item)
        .model(&selection)
        .factory(&factory)
        .min_columns(1)
        .max_columns(3)
        .single_click_activate(true)
        .margin_top(24)
        .margin_bottom(24)
        .margin_start(24)
        .margin_end(24)
        .build();
    grid.add_css_class("album-grid");
    crate::ui::controls::bind_adaptive_grid_columns(&grid, TILE_SIDE + 16);
    {
        let ui = Rc::clone(ui);
        grid.connect_activate(move |grid, position| {
            let Some(boxed) = grid
                .model()
                .and_then(|model| model.item(position))
                .and_downcast::<BoxedAnyObject>()
            else {
                return;
            };
            let key = boxed.borrow::<GenreEntry>().key.clone();
            push_genre_page(&ui, &key);
        });
    }

    let empty = adw::StatusPage::builder()
        .icon_name(ICON)
        .title("No Genres Yet")
        .description("Albums gather here by genre once they have one, from their own tags or from Last.fm.")
        .build();

    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&grid)
        .build();
    ui.register_scroller(&scroll);

    let sort_dropdown = gtk::DropDown::from_strings(&["Name", "Album Count"]);
    sort_dropdown.set_valign(gtk::Align::Center);
    sort_dropdown.set_tooltip_text(Some("Sort genres"));
    let sort_label = gtk::Label::new(Some("Sort"));
    sort_label.add_css_class("dim");
    sort_label.add_css_class("caption");
    let header = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(8)
        .margin_top(18)
        .margin_start(24)
        .margin_end(24)
        .halign(gtk::Align::End)
        .build();
    header.append(&sort_label);
    header.append(&sort_dropdown);

    let grid_box = gtk::Box::new(gtk::Orientation::Vertical, 0);
    grid_box.append(&header);
    grid_box.append(&crate::ui::no_matches::overlay(ui, &scroll, &filter_model, "Genres"));

    let stack = gtk::Stack::new();
    stack.set_hhomogeneous(false);
    stack.set_vhomogeneous(false);
    stack.add_named(&empty, Some("empty"));
    stack.add_named(&grid_box, Some("grid"));

    let shown: Rc<RefCell<Vec<GenreEntry>>> = Rc::new(RefCell::new(Vec::new()));
    let repopulate: Rc<dyn Fn()> = {
        let store = store.clone();
        let stack = stack.clone();
        let sort_mode = Rc::clone(&sort_mode);
        let shown = Rc::clone(&shown);
        let ui = Rc::clone(ui);
        Rc::new(move || {
            let library = ui.core.library.borrow().clone();
            let mut sorted = library_entries(&ui, &library);
            if sort_mode.get() == GenreSort::AlbumCount {
                sorted.sort_by_key(|entry| std::cmp::Reverse(entry.albums.len()));
            }
            stack.set_visible_child_name(if sorted.is_empty() { "empty" } else { "grid" });
            if *shown.borrow() == sorted {
                return;
            }
            let items: Vec<BoxedAnyObject> = sorted.iter().cloned().map(BoxedAnyObject::new).collect();
            *shown.borrow_mut() = sorted;
            store.splice(0, store.n_items(), &items);
        })
    };
    repopulate();

    {
        let sort_mode = Rc::clone(&sort_mode);
        let repopulate = Rc::clone(&repopulate);
        let scroll = scroll.clone();
        sort_dropdown.connect_selected_notify(move |dropdown| {
            let mode = if dropdown.selected() == 1 {
                GenreSort::AlbumCount
            } else {
                GenreSort::Name
            };
            if sort_mode.replace(mode) != mode {
                scroll.vadjustment().set_value(0.0);
                repopulate();
            }
        });
    }

    {
        let library_dirty = Rc::new(Cell::new(false));
        let search_dirty = Rc::new(Cell::new(false));
        {
            let repopulate = Rc::clone(&repopulate);
            let filter = filter.clone();
            let scroll = scroll.clone();
            let library_dirty = Rc::clone(&library_dirty);
            let search_dirty = Rc::clone(&search_dirty);
            ui.core
                .hub
                .subscribe_widget(&stack, move |stack, event| match event {
                    AppEvent::LibraryReloaded if stack.is_mapped() => repopulate(),
                    AppEvent::LibraryReloaded => library_dirty.set(true),
                    AppEvent::SearchChanged(_) if stack.is_mapped() => {
                        filter.changed(gtk::FilterChange::Different);
                        crate::ui::controls::scroll_list_to_top(&scroll);
                    }
                    AppEvent::SearchChanged(_) => search_dirty.set(true),
                    _ => {}
                });
        }
        let filter = filter.clone();
        stack.connect_map(move |_| {
            if library_dirty.replace(false) {
                repopulate();
            }
            if search_dirty.replace(false) {
                filter.changed(gtk::FilterChange::Different);
                crate::ui::controls::scroll_list_to_top(&scroll);
            }
        });
    }

    stack.upcast()
}

/// An empty genre tile the grid's factory fills: the mosaic, the name and the size.
fn build_tile() -> gtk::Box {
    let cell = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(6)
        .width_request(TILE_SIDE)
        .halign(gtk::Align::Center)
        .valign(gtk::Align::Start)
        .hexpand(true)
        .build();
    cell.add_css_class("album-tile");
    cell.set_accessible_role(gtk::AccessibleRole::Button);

    let mosaic = Mosaic::new();
    mosaic.set_fixed_size(TILE_SIDE);
    mosaic.widget().add_css_class("cover");
    cell.append(mosaic.widget());

    let name = gtk::Label::builder()
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(18)
        .width_request(TILE_SIDE)
        .margin_top(4)
        .build();
    name.add_css_class("album-title");
    cell.append(&name);

    let size = gtk::Label::builder()
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .width_request(TILE_SIDE)
        .build();
    size.add_css_class("dim");
    size.add_css_class("caption");
    cell.append(&size);
    cell
}

/// What a genre page redraws when the library changes.
struct Page {
    ui: Rc<Ui>,
    key: String,
    page: glib::WeakRef<adw::NavigationPage>,
    title: gtk::Label,
    info: gtk::Label,
    mosaic: Mosaic,
    side: Cell<i32>,
    albums: gtk::Box,
    table: Rc<TrackTable>,
    shown: RefCell<Option<GenreEntry>>,
    /// The hero follows the window for as long as somebody holds this.
    _frame: Rc<Frame>,
}

impl Page {
    fn refresh(self: &Rc<Self>) {
        let library = self.ui.core.library.borrow().clone();
        let Some(entry) = entry(&self.ui, &library, &self.key) else {
            if let Some(page) = self.page.upgrade() {
                if self.ui.nav.visible_page().as_ref() == Some(&page) {
                    self.ui.nav.pop();
                }
            }
            return;
        };
        if self.shown.borrow().as_ref() == Some(&entry) {
            return;
        }
        if let Some(page) = self.page.upgrade() {
            page.set_title(&entry.name);
        }
        let songs = tracks(&self.ui, &self.key);
        self.title.set_label(&entry.name);
        self.info.set_label(&size_text(entry.albums.len(), songs.len()));
        self.mosaic.set_covers(&self.ui, &entry.name, &entry.covers, None);
        while let Some(child) = self.albums.first_child() {
            self.albums.remove(&child);
        }
        self.albums.append(&discography::section_heading("Albums"));
        let grid = discography::release_grid();
        for &index in &entry.albums {
            let album = &library.albums[index];
            let line = match discography::year_of(album) {
                Some(year) => format!("{}  ·  {year}", album.artist),
                None => album.artist.clone(),
            };
            grid.append(&discography::release_tile(&self.ui, album, &line));
        }
        self.albums.append(&grid);
        self.table.set_tracks(&crate::ui::smart_playlists::numbered(&songs));
        *self.shown.borrow_mut() = Some(entry);
    }

    fn set_side(&self, side: i32) {
        if self.side.replace(side) != side {
            self.mosaic.set_fixed_size(side);
        }
    }
}

/// Opens a genre's page: its mosaic, name and size, Play and Shuffle, its
/// albums and its songs, redrawn whenever the library changes.
pub fn push_genre_page(ui: &Rc<Ui>, key: &str) {
    let library = ui.core.library.borrow().clone();
    let Some(first) = entry(ui, &library, key) else { return };

    let mosaic = Mosaic::new();
    mosaic.set_fixed_size(COVER_SIDE);
    let cover = mosaic.widget().clone();
    cover.add_css_class("cover-large");
    cover.set_halign(gtk::Align::Start);
    cover.set_valign(gtk::Align::Start);

    let eyebrow_icon = gtk::Image::from_icon_name(ICON);
    eyebrow_icon.add_css_class("playlist-eyebrow");
    let eyebrow_label = gtk::Label::builder().label("Genre").xalign(0.0).build();
    eyebrow_label.add_css_class("playlist-eyebrow");
    let eyebrow = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(6)
        .build();
    eyebrow.append(&eyebrow_icon);
    eyebrow.append(&eyebrow_label);

    let title = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(pango::WrapMode::WordChar)
        .build();
    title.add_css_class("title-1");
    let info = gtk::Label::builder().xalign(0.0).wrap(true).build();
    info.add_css_class("dim");
    info.add_css_class("caption");

    let play = gtk::Button::builder().label("Play").build();
    play.add_css_class("pill");
    play.add_css_class("suggested-action");
    play.set_action_name(Some("win.genre-play"));
    play.set_action_target_value(Some(&key.to_variant()));
    let shuffle = gtk::Button::builder().label("Shuffle").build();
    shuffle.add_css_class("pill");
    shuffle.set_action_name(Some("win.genre-shuffle"));
    shuffle.set_action_target_value(Some(&key.to_variant()));
    let more = gtk::MenuButton::builder()
        .icon_name("flaccy-more-symbolic")
        .tooltip_text("More")
        .valign(gtk::Align::Center)
        .menu_model(&menu(key))
        .build();
    more.add_css_class("circular");
    let buttons = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(10)
        .margin_top(12)
        .build();
    buttons.append(&play);
    buttons.append(&shuffle);
    buttons.append(&more);

    let meta = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(6)
        .valign(gtk::Align::Center)
        .hexpand(true)
        .build();
    meta.append(&eyebrow);
    meta.append(&title);
    meta.append(&info);
    meta.append(&buttons);

    let header = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(24)
        .build();
    header.add_css_class("album-detail-header");
    header.append(&cover);
    header.append(&meta);

    let state: Rc<RefCell<Option<std::rc::Weak<Page>>>> = Rc::new(RefCell::new(None));
    let frame = {
        let state = Rc::clone(&state);
        let cover = cover.clone();
        Frame::new(ui, &header, move |mode| {
            let side = match mode {
                PageMode::Wide => COVER_WIDE_SIDE,
                PageMode::Regular => COVER_SIDE,
                PageMode::Compact => COVER_COMPACT_SIDE,
            };
            if let Some(page) = state.borrow().as_ref().and_then(std::rc::Weak::upgrade) {
                page.set_side(side);
            }
            cover.set_halign(if mode == PageMode::Compact {
                gtk::Align::Center
            } else {
                gtk::Align::Start
            });
        })
    };
    let albums = gtk::Box::new(gtk::Orientation::Vertical, 14);
    frame.body.append(&albums);
    frame.body.append(&discography::section_heading("Songs"));
    let menu_handler: Rc<MenuHandler> = {
        let ui = Rc::clone(ui);
        Rc::new(move |track: &Track, anchor: &gtk::Widget, x, y| {
            let menu = context::track_menu(
                &track.rel_path,
                track.loved,
                ui.core.has_previous_version(&track.rel_path),
            );
            context::popup_menu_at(anchor, &menu, x, y);
        })
    };
    let table = {
        let ui = Rc::clone(ui);
        Rc::new(TrackTable::new(
            &ui,
            TableOptions {
                artists_vary: true,
                ..Default::default()
            },
            menu_handler,
            {
                let ui = Rc::clone(&ui);
                move |tracks, index| ui.core.play_tracks_in(tracks, index, None)
            },
            || {},
        ))
    };
    frame.body.append(&table.widget);

    let nav_page = adw::NavigationPage::builder()
        .title(&first.name)
        .child(&frame.root)
        .build();
    let page = Rc::new(Page {
        ui: Rc::clone(ui),
        key: key.to_string(),
        page: nav_page.downgrade(),
        title,
        info,
        mosaic,
        side: Cell::new(COVER_SIDE),
        albums,
        table,
        shown: RefCell::new(None),
        _frame: frame,
    });
    *state.borrow_mut() = Some(Rc::downgrade(&page));
    page.refresh();
    {
        let page = Rc::clone(&page);
        ui.core.hub.subscribe_widget(&nav_page, move |_, event| {
            if matches!(event, AppEvent::LibraryReloaded) {
                page.refresh();
            }
        });
    }
    crate::logger::info(
        "library",
        &format!("opened genre {} ({} albums, {} songs)", first.name, first.albums.len(), first.songs),
    );
    ui.nav.push(&nav_page);
}

/// `FLACCY_DEMO_GENRES`: `grid` shows the page, `page` opens the biggest genre
/// (or `FLACCY_GENRE`), `drill` proves the path over the loaded library.
pub fn demo(ui: &Rc<Ui>, mode: &str) {
    let library = ui.core.library.borrow().clone();
    let all = library_entries(ui, &library);
    match mode {
        "page" => {
            let wanted = std::env::var("FLACCY_GENRE").ok().map(|name| genres::key(&name));
            let chosen = all
                .iter()
                .find(|entry| Some(&entry.key) == wanted.as_ref())
                .or_else(|| all.iter().max_by_key(|entry| entry.albums.len()));
            if let Some(entry) = chosen {
                push_genre_page(ui, &entry.key);
            }
        }
        "drill" => drill::run(ui),
        _ => {}
    }
}

mod drill {
    use super::*;
    use std::collections::{HashMap, HashSet};
    use std::time::Duration;

    fn check(failures: &Cell<u32>, passed: bool, what: &str) {
        if passed {
            crate::logger::info("library", &format!("GenresDrill PASS: {what}"));
        } else {
            failures.set(failures.get() + 1);
            crate::logger::error("library", &format!("GenresDrill FAIL: {what}"));
        }
    }

    /// Groups the real library, checks every album sits under each genre its
    /// tag names and untagged ones under none, the counts add up, a search by
    /// name finds a genre, then opens the biggest genre's page, plays it and
    /// checks the queue, and stops.
    pub fn run(ui: &Rc<Ui>) {
        let failures = Rc::new(Cell::new(0));
        let library = ui.core.library.borrow().clone();
        let started = std::time::Instant::now();
        let all = library_entries(ui, &library);
        let elapsed = started.elapsed().as_millis();
        let tagged = library
            .albums
            .iter()
            .filter(|album| album.genre.as_deref().is_some_and(|genre| !genre.trim().is_empty()))
            .count();
        check(
            &failures,
            !all.is_empty() && elapsed < 2000,
            &format!(
                "grouped {tagged} tagged albums of {} into {} genres in {elapsed} ms",
                library.albums.len(),
                all.len()
            ),
        );
        let keys: HashSet<&str> = all.iter().map(|entry| entry.key.as_str()).collect();
        check(&failures, keys.len() == all.len(), "each genre is listed once");

        let membership: HashMap<&str, HashSet<usize>> = all
            .iter()
            .map(|entry| (entry.key.as_str(), entry.albums.iter().copied().collect()))
            .collect();
        let mut misfiled = 0;
        let mut untagged_filed = 0;
        let mut spellings: HashMap<String, HashSet<String>> = HashMap::new();
        for (index, album) in library.albums.iter().enumerate() {
            let mut artists = vec![album.artist.clone()];
            artists.extend(album.tracks.iter().map(|track| track.artist.clone()));
            let names = genres::names(album.genre.as_deref(), &artists);
            if names.is_empty() && membership.values().any(|members| members.contains(&index)) {
                untagged_filed += 1;
            }
            for name in names {
                let key = genres::key(&name);
                if !membership.get(key.as_str()).is_some_and(|members| members.contains(&index)) {
                    misfiled += 1;
                }
                spellings.entry(key).or_default().insert(name);
            }
        }
        check(&failures, misfiled == 0, "every album sits under each genre its tag names");
        check(&failures, untagged_filed == 0, "albums without a genre sit under none");
        let counts_add_up = all.iter().all(|entry| {
            let raw: usize = entry.albums.iter().map(|&i| library.albums[i].tracks.len()).sum();
            entry.songs == songs_of(ui, &library, &entry.albums).len() && entry.songs <= raw
        });
        check(&failures, counts_add_up, "each genre counts the songs its page lists");
        let mut merged: Vec<String> = spellings
            .values()
            .filter(|names| names.len() > 1)
            .map(|names| {
                let mut names: Vec<&String> = names.iter().collect();
                names.sort();
                names.iter().map(|name| name.as_str()).collect::<Vec<_>>().join(" = ")
            })
            .collect();
        merged.sort();
        check(
            &failures,
            true,
            &format!("{} genres fold several spellings into one: {}", merged.len(), merged.iter().take(3).cloned().collect::<Vec<_>>().join("; ")),
        );
        if let Some(probe) = all.iter().find(|entry| entry.name.chars().count() > 3) {
            let typed: String = probe.name.to_lowercase().chars().take(4).collect();
            let needle = filters::SearchNeedle::default();
            check(
                &failures,
                needle.matches(&typed, &[&probe.name]),
                &format!("searching “{typed}” finds {}", probe.name),
            );
        }
        let Some(biggest) = all.iter().max_by_key(|entry| entry.albums.len()).cloned() else {
            return finish(&failures);
        };
        push_genre_page(ui, &biggest.key);
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(Duration::from_millis(800), move || {
            let title = ui.nav.visible_page().map(|page| page.title().to_string()).unwrap_or_default();
            check(&failures, title == biggest.name, &format!("the page for {} is open", biggest.name));
            let queue = tracks(&ui, &biggest.key);
            check(
                &failures,
                !queue.is_empty() && queue.len() == biggest.songs,
                &format!(
                    "the page lists {} albums and {} songs, as its tile says",
                    biggest.albums.len(),
                    queue.len()
                ),
            );
            play(&ui, &biggest.key, false);
            let playing = ui.core.player.current_track().map(|track| track.rel_path);
            check(
                &failures,
                playing.as_deref() == queue.first().map(|track| track.rel_path.as_str()),
                "Play starts the genre's first song",
            );
            ui.core.player.stop();
            if std::env::var_os("FLACCY_GENRES_END").is_none() {
                ui.nav.pop();
            }
            finish(&failures);
        });
    }

    fn finish(failures: &Cell<u32>) {
        if failures.get() == 0 {
            crate::logger::info("library", "GENRES DRILL PASSED");
        } else {
            crate::logger::error("library", &format!("GENRES DRILL FAILED: {} checks", failures.get()));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn album(title: &str, artist: &str, genre: Option<&str>, songs: usize) -> Album {
        Album {
            title: title.to_string(),
            artist: artist.to_string(),
            year: None,
            genre: genre.map(str::to_string),
            tracks: (0..songs)
                .map(|n| Track {
                    id: 0,
                    rel_path: format!("{artist}/{title}/{n}.flac"),
                    title: format!("{title} {n}"),
                    artist: artist.to_string(),
                    album: title.to_string(),
                    album_artist: None,
                    track_number: n as i32 + 1,
                    duration: 200.0,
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
                })
                .collect(),
        }
    }

    #[test]
    fn genres_list_by_name_with_albums_by_artist_and_the_biggest_covers() {
        let albums = vec![
            album("Zeta", "Zed", Some("Hip-Hop"), 3),
            album("Alpha", "Ann", Some("hip hop; jazz"), 9),
            album("Mute", "Moe", None, 4),
            album("Beta", "Bob", Some("Jazz"), 1),
        ];
        let found = entries(&albums);
        let names: Vec<&str> = found.iter().map(|entry| entry.name.as_str()).collect();
        assert_eq!(names, ["Hip-Hop", "Jazz"]);
        assert_eq!(found[0].albums, vec![1, 0]);
        assert_eq!(found[0].songs, 12);
        assert_eq!(found[0].covers[0], ("Alpha".to_string(), "Ann".to_string()));
        assert_eq!(found[1].albums, vec![1, 3]);
    }

    #[test]
    fn size_reads_naturally() {
        assert_eq!(size_text(1, 1), "1 album · 1 song");
        assert_eq!(size_text(3, 40), "3 albums · 40 songs");
    }
}
