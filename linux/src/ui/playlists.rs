use crate::db::{Db, PlaylistRow, PlaylistTrackRow};
use crate::events::AppEvent;
use crate::library::{format_time, Library, Track};
use crate::ui::controls::TrackIndexCell;
use crate::ui::mosaic::{AlbumRef, Mosaic};
use crate::ui::playlist_cover::PlaylistArt;
use crate::ui::track_page::{
    matches_text, reveal, reveal_row, search_text, ControlBar, Frame, PageKind, PageMode,
    TableOptions, TrackLayout, TrackTable, FILTER_THRESHOLD,
};
use crate::ui::{artwork_editor, context, playlist_folders as folder_ui, playlist_import, Ui};
use adw::prelude::*;
use flaccy_library::server_sync::song_key_of;
use flaccy_shared::playlist_cover;
use flaccy_shared::playlist_folders as shared_folders;
use flaccy_shared::playlist_share;
use gtk::glib::BoxedAnyObject;
use gtk::{gdk, gio, glib, pango};
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::rc::{Rc, Weak};

const PICKER_COVER_SIDE: i32 = 48;
const THUMB_PX: i32 = 40;
const DETAIL_COVER_SIDE: i32 = 200;
const DETAIL_COVER_COMPACT_SIDE: i32 = 148;
const DETAIL_COVER_WIDE_SIDE: i32 = 288;
const ALBUM_COLUMN_MIN_WIDTH: i32 = 640;
const DETAIL_KEY: &str = "flaccy-playlist-detail";
const NEW_PLAYLIST: &str = "New Playlist";
const NEW_SMART_PLAYLIST: &str = "New Smart Playlist";

#[derive(Clone, Copy, PartialEq)]
enum PlaylistSort {
    Name,
    RecentlyCreated,
    MostSongs,
    Longest,
}

impl PlaylistSort {
    const ALL: [PlaylistSort; 4] = [
        PlaylistSort::Name,
        PlaylistSort::RecentlyCreated,
        PlaylistSort::MostSongs,
        PlaylistSort::Longest,
    ];

    fn label(self) -> &'static str {
        match self {
            PlaylistSort::Name => "Name",
            PlaylistSort::RecentlyCreated => "Recently Created",
            PlaylistSort::MostSongs => "Most Songs",
            PlaylistSort::Longest => "Longest",
        }
    }

    fn id(self) -> &'static str {
        match self {
            PlaylistSort::Name => "name",
            PlaylistSort::RecentlyCreated => "recently_created",
            PlaylistSort::MostSongs => "most_songs",
            PlaylistSort::Longest => "longest",
        }
    }

    fn from_id(id: &str) -> PlaylistSort {
        Self::ALL
            .into_iter()
            .find(|sort| sort.id() == id)
            .unwrap_or(PlaylistSort::Name)
    }
}

/// One playlist as the grid and the picker show it: its playable size and the
/// single album that stands in for its cover.
#[derive(Clone)]
pub(crate) struct PlaylistCard {
    pub(crate) id: i64,
    pub(crate) name: String,
    name_key: String,
    created_at: i64,
    pub(crate) tracks: usize,
    duration: f64,
    pub(crate) covers: Vec<AlbumRef>,
    /// A smart playlist's card: its id is a `smartPlaylists` row, its songs
    /// are what its rules pick now, and it never has a chosen cover.
    pub(crate) smart: bool,
    pub(crate) folder_id: Option<i64>,
}

#[derive(Clone)]
struct FolderCard {
    id: i64,
    name: String,
    count: usize,
}

#[derive(Clone)]
enum GridItem {
    Playlist(PlaylistCard),
    Folder(FolderCard),
}

impl GridItem {
    fn name(&self) -> &str {
        match self {
            GridItem::Playlist(card) => &card.name,
            GridItem::Folder(folder) => &folder.name,
        }
    }

    fn is_smart(&self) -> bool {
        matches!(self, GridItem::Playlist(card) if card.smart)
    }

    fn covers(&self) -> &[AlbumRef] {
        match self {
            GridItem::Playlist(card) => &card.covers,
            GridItem::Folder(_) => &[],
        }
    }
}

impl PlaylistCard {
    /// The line under a playlist's name. Where a small tile has no room for all of it, it wraps between its parts and
    /// never inside "12 songs" or "1 min".
    pub(crate) fn subtitle(&self) -> String {
        let mut parts = Vec::new();
        if self.smart {
            parts.push("Smart".to_string());
        }
        if self.tracks > 0 {
            parts.extend([songs_text(self.tracks), span_text(self.duration)]);
        } else {
            parts.push(if self.smart { "No songs match" } else { "Empty" }.to_string());
        }
        parts.iter().map(|part| part.replace(' ', "\u{a0}")).collect::<Vec<_>>().join("\u{a0}· ")
    }
}

fn songs_text(count: usize) -> String {
    if count == 1 {
        "1 song".to_string()
    } else {
        format!("{count} songs")
    }
}

/// Total running time as people say it: minutes under an hour, hours and
/// minutes after, whole hours once the minutes stop mattering.
fn span_text(seconds: f64) -> String {
    let minutes = (seconds / 60.0).round() as i64;
    let (hours, rest) = (minutes / 60, minutes % 60);
    if hours == 0 {
        format!("{} min", rest.max(1))
    } else if rest == 0 || hours >= 48 {
        format!("{hours} hr")
    } else {
        format!("{hours} hr {rest} min")
    }
}

fn created_text(created_at: i64) -> String {
    chrono::DateTime::from_timestamp(created_at, 0)
        .map(|stamp| {
            stamp
                .with_timezone(&chrono::Local)
                .format("%b %-d, %Y")
                .to_string()
        })
        .unwrap_or_default()
}

/// The library's songs among `wanted`, by relative path. A path the library
/// lists twice keeps its last entry, as a map of the whole library would.
fn tracks_among<'a>(library: &'a Library, wanted: &HashSet<&str>) -> HashMap<&'a str, &'a Track> {
    library
        .tracks
        .iter()
        .filter(|track| wanted.contains(track.rel_path.as_str()))
        .map(|track| (track.rel_path.as_str(), track))
        .collect()
}

/// Maps the `wanted` library tracks to the (title, artist) key their album's
/// artwork is cached under, which is the album grouping and not the track's own
/// tags.
fn album_index<'a>(
    library: &'a Library,
    wanted: &HashSet<&str>,
) -> HashMap<&'a str, (&'a str, &'a str)> {
    let mut index = HashMap::new();
    for album in &library.albums {
        for track in &album.tracks {
            if wanted.contains(track.rel_path.as_str()) {
                index.insert(
                    track.rel_path.as_str(),
                    (album.title.as_str(), album.artist.as_str()),
                );
            }
        }
    }
    index
}

/// The albums a playlist detail page's automatic mosaic is drawn from: the
/// first distinct releases among its tracks, in playlist order, keyed the way
/// the album grid keys its artwork.
fn cover_albums<'a>(
    rel_paths: impl Iterator<Item = &'a str>,
    album_of: &HashMap<&str, (&str, &str)>,
) -> Vec<AlbumRef> {
    let albums: Vec<AlbumRef> = rel_paths
        .filter_map(|rel| album_of.get(rel))
        .map(|(title, artist)| (title.to_string(), artist.to_string()))
        .collect();
    playlist_cover::mosaic_albums(&albums)
}

/// The single cover a playlist card shows when it has no chosen picture: the
/// first distinct album among its tracks, in playlist order.
fn card_cover<'a>(
    rel_paths: impl Iterator<Item = &'a str>,
    album_of: &HashMap<&str, (&str, &str)>,
) -> Vec<AlbumRef> {
    let albums: Vec<AlbumRef> = rel_paths
        .filter_map(|rel| album_of.get(rel))
        .map(|(title, artist)| (title.to_string(), artist.to_string()))
        .collect();
    playlist_cover::single_album(&albums).into_iter().collect()
}

/// Everything the playlists grid reads from the database, in one pass.
struct PlaylistSnapshot {
    rows: Vec<PlaylistRow>,
    folders: Vec<crate::db::PlaylistFolderRow>,
    tracks: Vec<(i64, String)>,
    smart: Vec<crate::db::SmartPlaylist>,
    /// Every song's plays now, read only when there are smart playlists to
    /// work out.
    plays: crate::library::PlayStats,
}

impl PlaylistSnapshot {
    fn load(db: &Db) -> Self {
        let smart = db.smart_playlists().unwrap_or_default();
        Self {
            rows: db.fetch_playlists(),
            folders: db.playlist_folders(),
            tracks: db.all_playlist_tracks(),
            plays: if smart.is_empty() { Default::default() } else { db.play_stats() },
            smart,
        }
    }

    /// Changes whenever a playlist is created, renamed, deleted or has a song
    /// added, removed or moved, or a folder changes.
    fn digest(&self) -> u64 {
        let mut hash = 0xcbf2_9ce4_8422_2325u64;
        for row in &self.rows {
            hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&row.name);
            hash = hash.rotate_left(5) ^ (row.id as u64);
            hash = hash.rotate_left(5) ^ (row.created_at as u64);
            hash = hash.rotate_left(5) ^ (row.folder_id.unwrap_or(-1) as u64);
        }
        for folder in &self.folders {
            hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&folder.name);
            hash = hash.rotate_left(5) ^ (folder.id as u64);
            hash = hash.rotate_left(5) ^ (folder.position as u64);
            hash = hash.rotate_left(5) ^ (folder.created_at as u64);
        }
        for (playlist_id, rel) in &self.tracks {
            hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(rel);
            hash = hash.rotate_left(5) ^ (*playlist_id as u64);
        }
        for playlist in &self.smart {
            hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&playlist.name);
            hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&playlist.rules.encoded());
            hash = hash.rotate_left(5) ^ (playlist.id as u64);
        }
        hash
    }
}

/// What the last grid rebuild read: when the library, the playlists and the
/// sort are all still the same, nothing the grid shows can have changed.
struct GridSource {
    library: Weak<Library>,
    playlists: u64,
    sort: PlaylistSort,
    open_folder: Option<i64>,
    query: String,
}

impl GridSource {
    fn new(
        library: &Rc<Library>,
        snapshot: &PlaylistSnapshot,
        sort: PlaylistSort,
        open_folder: Option<i64>,
        query: &str,
    ) -> Self {
        Self {
            library: Rc::downgrade(library),
            playlists: snapshot.digest(),
            sort,
            open_folder,
            query: query.to_string(),
        }
    }

    fn same_as(&self, other: &GridSource) -> bool {
        self.library.ptr_eq(&other.library)
            && self.playlists == other.playlists
            && self.sort == other.sort
            && self.open_folder == other.open_folder
            && self.query == other.query
    }
}

/// The ordinary playlist cards for the live library, read on the spot (Home's
/// shelf and search, which open and edit only ordinary playlists).
pub(crate) fn load_cards(ui: &Rc<Ui>) -> Vec<PlaylistCard> {
    let mut snapshot = PlaylistSnapshot::load(&ui.core.db);
    snapshot.smart.clear();
    load_cards_from(&snapshot, &ui.core.library.borrow())
}

/// Every playlist resolved against the live library: files that have left the
/// library neither count nor play, matching what the detail page lists.
fn load_cards_from(snapshot: &PlaylistSnapshot, library: &Library) -> Vec<PlaylistCard> {
    let wanted: HashSet<&str> = snapshot.tracks.iter().map(|(_, rel)| rel.as_str()).collect();
    let by_path = tracks_among(library, &wanted);
    let album_of = album_index(library, &wanted);
    let mut grouped: HashMap<i64, Vec<&str>> = HashMap::new();
    for (playlist_id, rel) in &snapshot.tracks {
        grouped.entry(*playlist_id).or_default().push(rel);
    }
    snapshot
        .rows
        .iter()
        .map(|row| {
            let rels = grouped.remove(&row.id).unwrap_or_default();
            let playable: Vec<&Track> = rels
                .iter()
                .filter_map(|rel| by_path.get(rel).copied())
                .collect();
            PlaylistCard {
                id: row.id,
                name: row.name.clone(),
                name_key: row.name.to_lowercase(),
                created_at: row.created_at,
                tracks: playable.len(),
                duration: playable.iter().map(|track| track.duration).sum(),
                covers: card_cover(
                    playable.iter().map(|track| track.rel_path.as_str()),
                    &album_of,
                ),
                smart: false,
                folder_id: row.folder_id,
            }
        })
        .chain(smart_cards(snapshot, library))
        .collect()
}

/// The smart playlists' cards: what each one's rules pick from the library
/// now.
fn smart_cards(snapshot: &PlaylistSnapshot, library: &Library) -> Vec<PlaylistCard> {
    let picked = crate::ui::smart_playlists::evaluate(library, &snapshot.plays, &snapshot.smart);
    snapshot
        .smart
        .iter()
        .zip(picked)
        .map(|(playlist, tracks)| {
            let albums = crate::ui::smart_playlists::cover_albums(library, &tracks);
            PlaylistCard {
                id: playlist.id,
                name: playlist.name.clone(),
                name_key: playlist.name.to_lowercase(),
                created_at: playlist.created_at,
                tracks: tracks.len(),
                duration: tracks.iter().map(|track| track.duration).sum(),
                covers: playlist_cover::single_album(&albums).into_iter().collect(),
                smart: true,
                folder_id: None,
            }
        })
        .collect()
}

fn sort_cards(cards: &mut [PlaylistCard], sort: PlaylistSort) {
    let by_name = |a: &PlaylistCard, b: &PlaylistCard| {
        a.name_key
            .cmp(&b.name_key)
            .then(a.smart.cmp(&b.smart))
            .then(a.id.cmp(&b.id))
    };
    match sort {
        PlaylistSort::Name => cards.sort_by(by_name),
        PlaylistSort::RecentlyCreated => {
            cards.sort_by(|a, b| b.created_at.cmp(&a.created_at).then_with(|| by_name(a, b)))
        }
        PlaylistSort::MostSongs => {
            cards.sort_by(|a, b| b.tracks.cmp(&a.tracks).then_with(|| by_name(a, b)))
        }
        PlaylistSort::Longest => cards.sort_by(|a, b| {
            (b.duration as i64)
                .cmp(&(a.duration as i64))
                .then_with(|| by_name(a, b))
        }),
    }
}

/// Digest of everything the grid renders, so an unrelated library event does
/// not splice the model and throw away the scroll position.
fn cards_fingerprint(items: &[GridItem]) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325u64;
    for item in items {
        let row = match item {
            GridItem::Playlist(card) => format!(
                "playlist|{}|{}|{}|{}|{}|{}|{:?}",
                card.smart,
                card.id,
                card.name,
                card.tracks,
                card.duration as i64,
                card.folder_id.unwrap_or(-1),
                card.covers
            ),
            GridItem::Folder(folder) => format!("folder|{}|{}|{}", folder.id, folder.name, folder.count),
        };
        hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&row);
    }
    hash
}

struct GridPlan {
    items: Vec<GridItem>,
    folder_title: Option<String>,
    playlist_count: usize,
}

/// The grid's items for the root page (smart playlists, unfiled playlists,
/// then folder cards) or for one open folder (its playlists, in the chosen
/// sort).
fn plan_grid(
    snapshot: &PlaylistSnapshot,
    library: &Library,
    sort: PlaylistSort,
    open_folder: Option<i64>,
    query: &str,
) -> GridPlan {
    let all_cards = load_cards_from(snapshot, library);
    let smart_cards: Vec<PlaylistCard> = all_cards.iter().filter(|card| card.smart).cloned().collect();
    let ordinary_cards: Vec<PlaylistCard> = all_cards.iter().filter(|card| !card.smart).cloned().collect();
    let smart_by_id: HashMap<i64, PlaylistCard> = smart_cards.iter().map(|card| (card.id, card.clone())).collect();
    let ordinary_by_id: HashMap<i64, PlaylistCard> = ordinary_cards.iter().map(|card| (card.id, card.clone())).collect();
    let folder_models: Vec<shared_folders::Folder> = snapshot
        .folders
        .iter()
        .map(|folder| shared_folders::Folder {
            id: folder.id,
            name: folder.name.clone(),
            position: folder.position,
            created_at: folder.created_at,
        })
        .collect();
    let playlist_models: Vec<shared_folders::Playlist> = ordinary_cards
        .iter()
        .map(|card| shared_folders::Playlist {
            id: card.id,
            folder_id: card.folder_id,
            created_at: card.created_at,
        })
        .collect();
    let smart_ids: Vec<i64> = smart_cards.iter().map(|card| card.id).collect();
    let groups = shared_folders::groups(&folder_models, &playlist_models, &smart_ids);
    let open = open_folder.filter(|id| snapshot.folders.iter().any(|folder| folder.id == *id));
    if let Some(folder_id) = open {
        let folder_row = snapshot.folders.iter().find(|folder| folder.id == folder_id);
        let group = groups
            .iter()
            .find(|group| group.folder.as_ref().map(|folder| folder.id) == Some(folder_id));
        let mut cards: Vec<PlaylistCard> = group
            .map(|group| {
                group
                    .playlist_ids
                    .iter()
                    .filter_map(|id| ordinary_by_id.get(id).cloned())
                    .collect()
            })
            .unwrap_or_default();
        sort_cards(&mut cards, sort);
        return GridPlan {
            playlist_count: cards.len(),
            folder_title: folder_row.map(|folder| folder.name.clone()),
            items: cards.into_iter().map(GridItem::Playlist).collect(),
        };
    }
    let root = groups.first();
    let mut smart: Vec<PlaylistCard> = root
        .map(|group| {
            group
                .smart_playlist_ids
                .iter()
                .filter_map(|id| smart_by_id.get(id).cloned())
                .collect()
        })
        .unwrap_or_default();
    sort_cards(&mut smart, sort);
    let mut unfiled: Vec<PlaylistCard> = if query.trim().is_empty() {
        root.map(|group| {
            group
                .playlist_ids
                .iter()
                .filter_map(|id| ordinary_by_id.get(id).cloned())
                .collect()
        })
        .unwrap_or_default()
    } else {
        ordinary_cards.clone()
    };
    sort_cards(&mut unfiled, sort);
    let mut items: Vec<GridItem> = smart
        .into_iter()
        .chain(unfiled)
        .map(GridItem::Playlist)
        .collect();
    for group in groups.iter().skip(1) {
        let Some(folder) = &group.folder else { continue };
        items.push(GridItem::Folder(FolderCard {
            id: folder.id,
            name: folder.name.clone(),
            count: group.playlist_ids.len(),
        }));
    }
    GridPlan {
        items,
        folder_title: None,
        playlist_count: all_cards.len(),
    }
}

/// The playlists page: a responsive grid of single-cover cards under a header
/// with sorting and creation, searchable through the window's search field.
pub fn build(ui: &Rc<Ui>) -> gtk::Widget {
    let store = gio::ListStore::new::<BoxedAnyObject>();
    let sort_mode = Rc::new(Cell::new(PlaylistSort::from_id(
        &ui.core.config.borrow().playlist_sort,
    )));
    let cards: Rc<RefCell<Vec<GridItem>>> = Rc::new(RefCell::new(Vec::new()));
    let open_folder: Rc<Cell<Option<i64>>> = Rc::new(Cell::new(None));
    let request_slot: Rc<RefCell<Option<Rc<dyn Fn(bool)>>>> = Rc::new(RefCell::new(None));

    let needle = Rc::new(RefCell::new(ui.query.borrow().clone()));
    let filter = {
        let needle = Rc::clone(&needle);
        let words = crate::filters::SearchNeedle::default();
        gtk::CustomFilter::new(move |obj| {
            let Some(boxed) = obj.downcast_ref::<BoxedAnyObject>() else {
                return true;
            };
            words.matches(&needle.borrow(), &[boxed.borrow::<GridItem>().name()])
        })
    };
    let filter_model = gtk::FilterListModel::new(Some(store.clone()), Some(filter.clone()));
    let selection = gtk::NoSelection::new(Some(filter_model.clone()));

    let factory = gtk::SignalListItemFactory::new();
    {
        let ui = Rc::clone(ui);
        factory.connect_setup(move |_, item| {
            let Some(item) = item.downcast_ref::<gtk::ListItem>() else {
                return;
            };
            let cell = build_card_cell(&ui);
            let menu_gesture = gtk::GestureClick::builder()
                .button(gdk::BUTTON_SECONDARY)
                .build();
            {
                let item_weak = item.downgrade();
                let anchor = cell.clone();
                let ui = Rc::clone(&ui);
                menu_gesture.connect_pressed(move |_, _, x, y| {
                    let Some(item) = item_weak.upgrade().and_then(|item| grid_item_of(&item)) else {
                        return;
                    };
                    match item {
                        GridItem::Folder(folder) => {
                            context::popup_menu_at(&anchor, &folder_ui::folder_menu(folder.id), x, y);
                        }
                        GridItem::Playlist(card) if card.smart => {
                            context::popup_menu_at(&anchor, &crate::ui::smart_playlists::menu(card.id), x, y);
                        }
                        GridItem::Playlist(card) => {
                            let has_cover = ui.core.db.has_playlist_cover(card.id);
                            let downloads = context::playlist_downloads(&ui.core, card.id);
                            context::popup_menu_at(
                                &anchor,
                                &playlist_list_menu(card.id, has_cover, downloads),
                                x,
                                y,
                            );
                        }
                    }
                });
            }
            cell.add_controller(menu_gesture);
            if let Some(parts) = CardCell::from_widget(cell.upcast_ref()) {
                let item_weak = item.downgrade();
                let play_ui = Rc::clone(&ui);
                parts.fab.connect_clicked(move |_| {
                    if let Some(GridItem::Playlist(card)) = item_weak.upgrade().and_then(|item| grid_item_of(&item)) {
                        if card.smart {
                            crate::ui::smart_playlists::play(&play_ui, card.id, false);
                        } else {
                            play_playlist(&play_ui, card.id, false);
                        }
                    }
                });
                let item_weak = item.downgrade();
                artwork_editor::attach_playlist_image_drop(&parts.art.widget(), &ui, move || {
                    item_weak
                        .upgrade()
                        .and_then(|item| grid_item_of(&item))
                        .and_then(|item| match item {
                            GridItem::Playlist(card) if !card.smart => Some(card.id),
                            _ => None,
                        })
                });
            }
            item.set_child(Some(&cell));
        });
    }
    {
        factory.connect_bind(move |_, item| {
            let Some(item) = item.downcast_ref::<gtk::ListItem>() else {
                return;
            };
            let Some(parts) = item.child().and_then(|child| CardCell::from_widget(&child)) else {
                return;
            };
            let Some(grid_item) = grid_item_of(item) else { return };
            match grid_item {
                GridItem::Playlist(card) => {
                    parts.stack.set_visible_child_name("playlist");
                    parts.title.set_label(&card.name);
                    parts.title.set_tooltip_text(Some(&card.name));
                    parts.subtitle.set_label(&card.subtitle());
                    parts.fab.set_sensitive(card.tracks > 0);
                    parts.art.bind(
                        if card.smart { 0 } else { card.id },
                        &card.name,
                        card.covers.clone(),
                    );
                }
                GridItem::Folder(folder) => {
                    parts.stack.set_visible_child_name("folder");
                    parts.title.set_label(&folder.name);
                    parts.title.set_tooltip_text(Some(&folder.name));
                    parts.subtitle.set_label(&if folder.count == 1 {
                        "1 playlist".to_string()
                    } else {
                        format!("{} playlists", folder.count)
                    });
                    parts.fab.set_sensitive(false);
                }
            }
        });
    }

    let grid = gtk::GridView::builder()
        .tab_behavior(gtk::ListTabBehavior::Item)
        .model(&selection)
        .factory(&factory)
        .min_columns(1)
        .max_columns(3)
        .single_click_activate(true)
        .margin_top(12)
        .margin_bottom(24)
        .margin_start(24)
        .margin_end(24)
        .build();
    grid.add_css_class("album-grid");
    grid.add_css_class("playlist-grid");
    crate::ui::controls::bind_adaptive_grid_columns(&grid, 164);
    let scroll_holder: Rc<RefCell<Option<gtk::ScrolledWindow>>> = Rc::new(RefCell::new(None));
    {
        let ui = Rc::clone(ui);
        let open_folder = Rc::clone(&open_folder);
        let request_slot = Rc::clone(&request_slot);
        let scroll_for_activate = Rc::clone(&scroll_holder);
        grid.connect_activate(move |grid, position| {
            let item = grid
                .model()
                .and_then(|model| model.item(position))
                .and_downcast::<BoxedAnyObject>()
                .map(|boxed| boxed.borrow::<GridItem>().clone());
            match item {
                Some(GridItem::Playlist(card)) if card.smart => {
                    crate::ui::smart_playlists::push_detail(&ui, card.id)
                }
                Some(GridItem::Playlist(card)) => push_playlist_detail(&ui, card.id),
                Some(GridItem::Folder(folder)) => {
                    open_folder.set(Some(folder.id));
                    if let Some(scroll) = scroll_for_activate.borrow().as_ref() {
                        scroll.vadjustment().set_value(0.0);
                    }
                    if let Some(request) = request_slot.borrow().as_ref() {
                        request(false);
                    }
                }
                None => {}
            }
        });
    }

    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&grid)
        .build();
    ui.register_scroller(&scroll);
    *scroll_holder.borrow_mut() = Some(scroll.clone());

    let no_results = adw::StatusPage::builder()
        .icon_name("flaccy-search-symbolic")
        .title("No Results")
        .description("No playlist matches your search.")
        .child(&crate::ui::no_matches::search_everything_button())
        .vexpand(true)
        .build();
    let results = gtk::Stack::new();
    results.add_named(&scroll, Some("grid"));
    results.add_named(&no_results, Some("none"));

    let back_button = gtk::Button::builder()
        .icon_name("flaccy-chevron-left-symbolic")
        .tooltip_text("Back to Playlists")
        .valign(gtk::Align::Center)
        .visible(false)
        .build();
    back_button.add_css_class("flat");
    back_button.add_css_class("circular");
    {
        let open_folder = Rc::clone(&open_folder);
        let request_slot = Rc::clone(&request_slot);
        let scroll = scroll.clone();
        back_button.connect_clicked(move |_| {
            open_folder.set(None);
            scroll.vadjustment().set_value(0.0);
            if let Some(request) = request_slot.borrow().as_ref() {
                request(false);
            }
        });
    }
    let heading = gtk::Label::builder().label("Playlists").xalign(0.0).build();
    heading.add_css_class("title-1");
    let summary = gtk::Label::builder().xalign(0.0).build();
    summary.add_css_class("dim");
    summary.add_css_class("caption");
    let titles = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(2)
        .valign(gtk::Align::Center)
        .hexpand(true)
        .build();
    titles.append(&heading);
    titles.append(&summary);

    let sort_labels: Vec<&str> = PlaylistSort::ALL.iter().map(|s| s.label()).collect();
    let sort_dropdown = gtk::DropDown::from_strings(&sort_labels);
    sort_dropdown.set_valign(gtk::Align::Center);
    sort_dropdown.set_tooltip_text(Some("Sort playlists"));
    sort_dropdown.set_selected(
        PlaylistSort::ALL
            .iter()
            .position(|s| *s == sort_mode.get())
            .unwrap_or(0) as u32,
    );

    let new_content = adw::ButtonContent::builder()
        .icon_name("flaccy-add-symbolic")
        .label(NEW_PLAYLIST)
        .build();
    let new_button = new_playlist_button(ui, &new_content, &open_folder);

    let header = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(12)
        .margin_top(24)
        .margin_start(24)
        .margin_end(24)
        .build();
    header.append(&back_button);
    header.append(&titles);
    header.append(&sort_dropdown);
    header.append(&new_button);

    let list_page = gtk::Box::new(gtk::Orientation::Vertical, 0);
    list_page.append(&header);
    list_page.append(&results);

    let page_bin = adw::BreakpointBin::new();
    page_bin.set_size_request(320, 200);
    page_bin.set_child(Some(&list_page));
    install_list_breakpoints(
        &page_bin,
        &header,
        &summary,
        &new_content,
        &grid,
    );

    let empty = adw::StatusPage::builder()
        .icon_name("flaccy-playlist-symbolic")
        .title("No Playlists")
        .description("Create a playlist, then add songs from any track's context menu.")
        .build();
    let empty_button = gtk::Button::with_label(NEW_PLAYLIST);
    empty_button.add_css_class("pill");
    empty_button.add_css_class("suggested-action");
    empty_button.set_halign(gtk::Align::Center);
    {
        let ui = Rc::clone(ui);
        empty_button.connect_clicked(move |_| prompt_new_playlist(&ui, None));
        empty_button.set_tooltip_text(Some(NEW_PLAYLIST));
    }
    let empty_smart = gtk::Button::with_label(NEW_SMART_PLAYLIST);
    empty_smart.add_css_class("pill");
    {
        let ui = Rc::clone(ui);
        empty_smart.connect_clicked(move |_| crate::ui::smart_playlists::present_editor(&ui, None));
    }
    let empty_buttons = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(12)
        .halign(gtk::Align::Center)
        .build();
    empty_buttons.append(&empty_button);
    empty_buttons.append(&empty_smart);
    let empty_import = gtk::Button::builder()
        .label(playlist_import::TITLE)
        .halign(gtk::Align::Center)
        .action_name(playlist_import::ACTION)
        .build();
    empty_import.add_css_class("pill");
    empty_import.add_css_class("flat");
    let empty_actions = gtk::Box::new(gtk::Orientation::Vertical, 12);
    empty_actions.append(&empty_buttons);
    empty_actions.append(&empty_import);
    empty.set_child(Some(&empty_actions));

    let stack = gtk::Stack::new();
    stack.set_hhomogeneous(false);
    stack.set_vhomogeneous(false);
    stack.add_named(&empty, Some("empty"));
    stack.add_named(&page_bin, Some("list"));

    {
        let results = results.clone();
        let store = store.clone();
        filter_model.connect_items_changed(move |model, _, _, _| {
            let none = model.n_items() == 0 && store.n_items() > 0;
            results.set_visible_child_name(if none { "none" } else { "grid" });
        });
    }

    let rebuild: Rc<dyn Fn(bool)> = {
        let store = store.clone();
        let stack = stack.clone();
        let scroll = scroll.clone();
        let results = results.clone();
        let summary = summary.clone();
        let heading = heading.clone();
        let back_button = back_button.clone();
        let open_folder = Rc::clone(&open_folder);
        let ui = Rc::clone(ui);
        let sort_mode = Rc::clone(&sort_mode);
        let cards = Rc::clone(&cards);
        let needle = Rc::clone(&needle);
        let applied = Cell::new(0u64);
        let source: RefCell<Option<GridSource>> = RefCell::new(None);
        Rc::new(move |force| {
            let snapshot = PlaylistSnapshot::load(&ui.core.db);
            let open = open_folder
                .get()
                .filter(|id| snapshot.folders.iter().any(|folder| folder.id == *id));
            if open != open_folder.get() {
                open_folder.set(open);
            }
            let library = ui.core.library.borrow().clone();
            let query = needle.borrow().clone();
            let read = GridSource::new(&library, &snapshot, sort_mode.get(), open, &query);
            if !force && source.borrow().as_ref().is_some_and(|last| last.same_as(&read)) {
                return;
            }
            *source.borrow_mut() = Some(read);
            let plan = plan_grid(&snapshot, &library, sort_mode.get(), open, &query);
            let loaded = plan.items;
            let fingerprint = cards_fingerprint(&loaded);
            if force {
                applied.set(0);
            }
            heading.set_label(plan.folder_title.as_deref().unwrap_or("Playlists"));
            back_button.set_visible(plan.folder_title.is_some());
            summary.set_label(&match plan.playlist_count {
                1 => "1 playlist".to_string(),
                count => format!("{count} playlists"),
            });
            if applied.replace(fingerprint) != fingerprint {
                let saved = scroll.vadjustment().value();
                let items: Vec<BoxedAnyObject> = loaded
                    .iter()
                    .map(|item| BoxedAnyObject::new(item.clone()))
                    .collect();
                store.splice(0, store.n_items(), &items);
                if saved > 0.0 {
                    let adj = scroll.vadjustment();
                    glib::idle_add_local_once(move || adj.set_value(saved));
                }
            }
            results.set_visible_child_name(if store.n_items() > 0 && loaded.is_empty() {
                "none"
            } else {
                "grid"
            });
            let has_any = !snapshot.rows.is_empty()
                || !snapshot.smart.is_empty()
                || !snapshot.folders.is_empty();
            stack.set_visible_child_name(if !has_any { "empty" } else { "list" });
            *cards.borrow_mut() = loaded;
        })
    };

    let stale = Rc::new(Cell::new(true));
    let stale_forced = Rc::new(Cell::new(false));
    let request: Rc<dyn Fn(bool)> = {
        let rebuild = Rc::clone(&rebuild);
        let stack = stack.clone();
        let stale = Rc::clone(&stale);
        let stale_forced = Rc::clone(&stale_forced);
        Rc::new(move |force| {
            if stack.is_mapped() {
                rebuild(force);
            } else {
                stale.set(true);
                if force {
                    stale_forced.set(true);
                }
            }
        })
    };
    {
        let rebuild = Rc::clone(&rebuild);
        let stale = Rc::clone(&stale);
        let stale_forced = Rc::clone(&stale_forced);
        stack.connect_map(move |_| {
            if stale.replace(false) {
                rebuild(stale_forced.replace(false));
            }
        });
    }

    {
        let ui = Rc::clone(ui);
        let sort_mode = Rc::clone(&sort_mode);
        let request = Rc::clone(&request);
        let scroll = scroll.clone();
        sort_dropdown.connect_selected_notify(move |dropdown| {
            let sort =
                PlaylistSort::ALL[(dropdown.selected() as usize).min(PlaylistSort::ALL.len() - 1)];
            if sort_mode.replace(sort) == sort {
                return;
            }
            ui.core.config.borrow_mut().playlist_sort = sort.id().to_string();
            ui.core.save_config();
            scroll.vadjustment().set_value(0.0);
            request(false);
        });
    }

    {
        let request = Rc::clone(&request);
        let filter = filter.clone();
        let needle = Rc::clone(&needle);
        let cards = Rc::clone(&cards);
        let refresh_pending = Rc::new(Cell::new(false));
        ui.core
            .hub
            .subscribe_widget(&stack, move |_, event| match event {
                AppEvent::LibraryReloaded => request(false),
                AppEvent::LovedChanged { .. }
                | AppEvent::ScrobbleRecorded
                | AppEvent::HistorySynced { .. }
                    if cards.borrow().iter().any(GridItem::is_smart) =>
                {
                    request(true)
                }
                AppEvent::SearchChanged(query) => {
                    *needle.borrow_mut() = query.clone();
                    filter.changed(gtk::FilterChange::Different);
                    request(false);
                }
                AppEvent::AlbumArtworkChanged { title, artist } => {
                    let shown = cards
                        .borrow()
                        .iter()
                        .any(|item| item.covers().iter().any(|(t, a)| t == title && a == artist));
                    if shown && !refresh_pending.replace(true) {
                        let request = Rc::clone(&request);
                        let refresh_pending = Rc::clone(&refresh_pending);
                        glib::timeout_add_local_once(
                            std::time::Duration::from_millis(600),
                            move || {
                                refresh_pending.set(false);
                                request(true);
                            },
                        );
                    }
                }
                _ => {}
            });
    }

    *request_slot.borrow_mut() = Some(Rc::clone(&request));
    folder_ui::install_actions(ui, Rc::clone(&open_folder), Rc::clone(&request));

    request(false);

    stack.upcast()
}

fn grid_item_of(item: &gtk::ListItem) -> Option<GridItem> {
    item.item()
        .and_downcast::<BoxedAnyObject>()
        .map(|boxed| boxed.borrow::<GridItem>().clone())
}

/// The widgets of one grid card, in fixed order: a cover with a play button
/// laid over it, then the name and the size line.
struct CardCell {
    stack: gtk::Stack,
    art: PlaylistArt,
    fab: gtk::Button,
    title: gtk::Label,
    subtitle: gtk::Label,
}

impl CardCell {
    fn from_widget(widget: &gtk::Widget) -> Option<Self> {
        let stack = widget.first_child().and_downcast::<gtk::Stack>()?;
        let overlay = stack.child_by_name("playlist").and_downcast::<gtk::Overlay>()?;
        let cover = overlay.child().and_downcast::<gtk::Overlay>()?;
        let fab = cover.next_sibling().and_downcast::<gtk::Button>()?;
        let title = stack.next_sibling().and_downcast::<gtk::Label>()?;
        let subtitle = title.next_sibling().and_downcast::<gtk::Label>()?;
        Some(Self {
            stack,
            art: PlaylistArt::from_widget(cover.upcast_ref())?,
            fab,
            title,
            subtitle,
        })
    }
}

fn build_card_cell(ui: &Rc<Ui>) -> gtk::Box {
    let cell = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(8)
        .hexpand(true)
        .valign(gtk::Align::Start)
        .build();
    cell.add_css_class("album-tile");
    cell.add_css_class("playlist-tile");

    let art = PlaylistArt::new(ui, 0, "", 0, "cover", Vec::new());
    art.widget().set_size_request(120, -1);
    let fab = gtk::Button::from_icon_name("flaccy-play-symbolic");
    fab.set_halign(gtk::Align::End);
    fab.set_valign(gtk::Align::End);
    fab.set_margin_end(10);
    fab.set_margin_bottom(10);
    fab.set_tooltip_text(Some("Play"));
    fab.add_css_class("circular");
    fab.add_css_class("playlist-fab");
    let overlay = gtk::Overlay::new();
    overlay.set_child(Some(&art.widget()));
    overlay.add_overlay(&fab);

    let folder_page = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .hexpand(true)
        .vexpand(true)
        .build();
    folder_page.add_css_class("card");
    folder_page.add_css_class("cover");
    let folder_icon = gtk::Image::from_icon_name("flaccy-folder-open-symbolic");
    folder_icon.set_pixel_size(56);
    folder_icon.set_halign(gtk::Align::Center);
    folder_icon.set_valign(gtk::Align::Center);
    folder_icon.set_hexpand(true);
    folder_icon.set_vexpand(true);
    folder_icon.add_css_class("dim");
    folder_page.append(&folder_icon);

    let stack = gtk::Stack::new();
    stack.set_hexpand(true);
    stack.add_named(&overlay, Some("playlist"));
    stack.add_named(&folder_page, Some("folder"));
    stack.set_visible_child_name("playlist");
    cell.append(&stack);

    let title = gtk::Label::builder()
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(16)
        .hexpand(true)
        .build();
    title.add_css_class("album-title");
    cell.append(&title);

    let subtitle = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .lines(2)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(18)
        .hexpand(true)
        .build();
    subtitle.add_css_class("dim");
    subtitle.add_css_class("caption");
    cell.append(&subtitle);
    cell
}

/// New Playlist, with the other ways to get one under its arrow: beside the
/// sidebar and the queue the page has no room for a button each.
fn new_playlist_button(
    ui: &Rc<Ui>,
    content: &adw::ButtonContent,
    open_folder: &Rc<Cell<Option<i64>>>,
) -> adw::SplitButton {
    let menu = gio::Menu::new();
    menu.append(Some(NEW_SMART_PLAYLIST), Some("new-playlist.smart"));
    menu.append(Some("New Folder"), Some("new-playlist.folder"));
    let from_elsewhere = gio::Menu::new();
    from_elsewhere.append(Some(playlist_import::TITLE), Some(playlist_import::ACTION));
    menu.append_section(None, &from_elsewhere);

    let actions = gio::SimpleActionGroup::new();
    let smart = gio::SimpleAction::new("smart", None);
    {
        let ui = Rc::clone(ui);
        smart.connect_activate(move |_, _| crate::ui::smart_playlists::present_editor(&ui, None));
    }
    actions.add_action(&smart);
    let folder = gio::SimpleAction::new("folder", None);
    {
        let ui = Rc::clone(ui);
        folder.connect_activate(move |_, _| folder_ui::prompt_new_folder(&ui, None));
    }
    actions.add_action(&folder);

    let button = adw::SplitButton::builder()
        .child(content)
        .menu_model(&menu)
        .valign(gtk::Align::Center)
        .tooltip_text(NEW_PLAYLIST)
        .dropdown_tooltip("More Ways to Add a Playlist")
        .build();
    button.insert_action_group("new-playlist", Some(&actions));
    {
        let ui = Rc::clone(ui);
        let open_folder = Rc::clone(open_folder);
        button.connect_clicked(move |_| prompt_new_playlist_in_folder(&ui, None, open_folder.get()));
    }
    button
}

/// Collapses the list header for narrow windows: the summary line goes, New
/// Playlist shrinks to its icon, and the grid's margins tighten.
fn install_list_breakpoints(
    bin: &adw::BreakpointBin,
    header: &gtk::Box,
    summary: &gtk::Label,
    new_content: &adw::ButtonContent,
    grid: &gtk::GridView,
) {
    let compact = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
        adw::BreakpointConditionLengthType::MaxWidth,
        520.0,
        adw::LengthUnit::Px,
    ));
    {
        let header = header.clone();
        let summary = summary.clone();
        let new_content = new_content.clone();
        let grid = grid.clone();
        compact.connect_apply(move |_| {
            summary.set_visible(false);
            new_content.set_label("");
            header.set_margin_top(16);
            header.set_margin_start(14);
            header.set_margin_end(14);
            grid.set_margin_start(8);
            grid.set_margin_end(8);
        });
    }
    {
        let header = header.clone();
        let summary = summary.clone();
        let new_content = new_content.clone();
        let grid = grid.clone();
        compact.connect_unapply(move |_| {
            summary.set_visible(true);
            new_content.set_label(NEW_PLAYLIST);
            header.set_margin_top(24);
            header.set_margin_start(24);
            header.set_margin_end(24);
            grid.set_margin_start(24);
            grid.set_margin_end(24);
        });
    }
    bin.add_breakpoint(compact);
}

/// Playlist picker backing the context menus' "Add to Playlist…" item; a flat
/// dialog instead of a nested submenu because GtkPopoverMenu (4.22) truncates
/// menus that embed submenu sections. Searchable once the list grows, with each
/// playlist's cover, and marks the ones that already hold the song.
pub fn present_add_to_playlist(ui: &Rc<Ui>, rel_path: &str) {
    let mut snapshot = PlaylistSnapshot::load(&ui.core.db);
    snapshot.smart.clear();
    let mut cards = load_cards_from(&snapshot, &ui.core.library.borrow());
    sort_cards(&mut cards, PlaylistSort::Name);
    let holding: HashSet<i64> = snapshot
        .tracks
        .iter()
        .filter(|(_, rel)| rel == rel_path)
        .map(|(playlist_id, _)| *playlist_id)
        .collect();

    let list = gtk::ListBox::builder()
        .selection_mode(gtk::SelectionMode::None)
        .build();
    list.add_css_class("boxed-list");

    let dialog = adw::Dialog::builder().content_width(380).build();

    let new_row = adw::ActionRow::builder()
        .title("New Playlist…")
        .activatable(true)
        .build();
    let new_icon = gtk::Image::from_icon_name("flaccy-add-symbolic");
    new_icon.add_css_class("playlist-picker-new");
    new_icon.set_pixel_size(20);
    new_row.add_prefix(&new_icon);
    {
        let ui = Rc::clone(ui);
        let rel = rel_path.to_string();
        let dialog = dialog.clone();
        new_row.connect_activated(move |_| {
            dialog.close();
            prompt_new_playlist(&ui, Some(rel.clone()));
        });
    }
    list.append(&new_row);

    for card in &cards {
        let row = adw::ActionRow::builder()
            .title(glib::markup_escape_text(&card.name))
            .subtitle(card.subtitle())
            .activatable(true)
            .build();
        let art = PlaylistArt::new(
            ui,
            card.id,
            &card.name,
            PICKER_COVER_SIDE,
            "playlist-thumb",
            card.covers.clone(),
        );
        art.widget().set_valign(gtk::Align::Center);
        row.add_prefix(&art.widget());
        let already = holding.contains(&card.id);
        if already {
            let check = gtk::Image::from_icon_name("flaccy-check-symbolic");
            check.add_css_class("accent");
            check.set_tooltip_text(Some("Already in this playlist"));
            row.add_suffix(&check);
        }
        let ui = Rc::clone(ui);
        let rel = rel_path.to_string();
        let name = card.name.clone();
        let playlist_id = card.id;
        let dialog = dialog.clone();
        row.connect_activated(move |_| {
            if already {
                ui.core.toast(&format!("Already in {name}"));
            } else {
                match ui.core.db.add_track_to_playlist(playlist_id, &rel) {
                    Ok(()) => {
                        ui.core.hub.emit(&AppEvent::LibraryReloaded);
                        ui.core.toast(&format!("Added to {name}"));
                    }
                    Err(err) => {
                        crate::logger::error("database", &format!("playlist add failed: {err}"));
                        ui.core.toast(&write_failure_message("add to", &name));
                    }
                }
            }
            dialog.close();
        });
        list.append(&row);
    }

    let names: Rc<Vec<String>> = Rc::new(cards.iter().map(|card| card.name.clone()).collect());
    let query = Rc::new(RefCell::new(String::new()));
    {
        let names = Rc::clone(&names);
        let query = Rc::clone(&query);
        let words = crate::filters::SearchNeedle::default();
        list.set_filter_func(move |row| {
            let index = row.index();
            let query = query.borrow();
            if index == 0 || query.is_empty() {
                return true;
            }
            names
                .get(index as usize - 1)
                .is_some_and(|name| words.matches(&query, &[name]))
        });
    }

    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(12)
        .margin_top(8)
        .margin_bottom(18)
        .margin_start(18)
        .margin_end(18)
        .build();
    if cards.len() >= FILTER_THRESHOLD {
        let search = gtk::SearchEntry::builder()
            .placeholder_text("Find a playlist")
            .build();
        crate::ui::press::named(&search, "Find a playlist");
        {
            let list = list.clone();
            let query = Rc::clone(&query);
            search.connect_search_changed(move |entry| {
                *query.borrow_mut() = entry.text().to_string();
                list.invalidate_filter();
            });
        }
        content.append(&search);
        dialog.set_focus(Some(&search));
    }
    content.append(&list);
    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .propagate_natural_height(true)
        .max_content_height(520)
        .child(&content)
        .build();

    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(
        &adw::HeaderBar::builder()
            .title_widget(&adw::WindowTitle::new("Add to Playlist", ""))
            .build(),
    );
    toolbar.set_content(Some(&scroll));
    dialog.set_child(Some(&toolbar));
    dialog.present(Some(&ui.window));
}

pub fn prompt_new_playlist(ui: &Rc<Ui>, add_rel_path: Option<String>) {
    prompt_new_playlist_in_folder(ui, add_rel_path, None);
}

pub(crate) fn prompt_new_playlist_in_folder(
    ui: &Rc<Ui>,
    add_rel_path: Option<String>,
    folder_id: Option<i64>,
) {
    let dialog = adw::AlertDialog::builder()
        .heading("New Playlist")
        .body("Name your new playlist.")
        .close_response("cancel")
        .default_response("create")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("create", "Create");
    dialog.set_response_appearance("create", adw::ResponseAppearance::Suggested);

    let entry = gtk::Entry::builder()
        .placeholder_text("Playlist name")
        .activates_default(true)
        .build();
    crate::ui::press::named(&entry, "Playlist name");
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
        let tracks: Vec<String> = add_rel_path.iter().cloned().collect();
        match ui.core.db.create_playlist_with_tracks_in_folder(&name, &tracks, folder_id) {
            Ok(_) => {
                if !tracks.is_empty() {
                    ui.core.toast(&format!("Added to {name}"));
                }
                crate::logger::info("database", &format!("created playlist '{name}'"));
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("create playlist failed: {err}"));
                ui.core.toast(&write_failure_message("create", &name));
            }
        }
    });
    dialog.present(Some(&window));
}

/// Names and saves a list of songs as a new playlist, in the order given — the
/// Songs page uses it to keep a filtered list such as Most Played · 7D.
pub fn prompt_save_tracks(ui: &Rc<Ui>, default_name: &str, rel_paths: Vec<String>) {
    let dialog = adw::AlertDialog::builder()
        .heading("Save as Playlist")
        .body(format!(
            "{} will be saved in the order they are listed.",
            if rel_paths.len() == 1 {
                "1 song".to_string()
            } else {
                format!("{} songs", rel_paths.len())
            }
        ))
        .close_response("cancel")
        .default_response("save")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("save", "Save");
    dialog.set_response_appearance("save", adw::ResponseAppearance::Suggested);

    let entry = gtk::Entry::builder()
        .text(default_name)
        .activates_default(true)
        .build();
    crate::ui::press::named(&entry, "Playlist name");
    dialog.set_extra_child(Some(&entry));

    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    dialog.connect_response(None, move |_, response| {
        if response != "save" {
            return;
        }
        let name = entry.text().trim().to_string();
        if name.is_empty() {
            return;
        }
        match ui.core.db.create_playlist_with_tracks(&name, &rel_paths) {
            Ok(_) => {
                crate::logger::info(
                    "database",
                    &format!("saved {} songs as playlist '{name}'", rel_paths.len()),
                );
                ui.core.toast(&format!("Saved “{name}”"));
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("save playlist failed: {err}"));
                ui.core.toast(&write_failure_message("create", &name));
            }
        }
    });
    dialog.present(Some(&window));
}

/// Everything the detail page needs to redraw itself when the playlist or the
/// library changes underneath it. The page owns it, and every widget callback
/// holds it weakly, so it lives exactly as long as the page does.
struct DetailView {
    ui: Rc<Ui>,
    playlist_id: i64,
    created_at: i64,
    page: gtk::glib::WeakRef<adw::NavigationPage>,
    scroll: gtk::ScrolledWindow,
    list: gtk::ListBox,
    title: gtk::Label,
    info: gtk::Label,
    resume: gtk::Button,
    art: PlaylistArt,
    backdrop: gtk::DrawingArea,
    dominant: Rc<RefCell<Option<(u8, u8, u8)>>>,
    play: gtk::Button,
    shuffle: gtk::Button,
    frame: Rc<Frame>,
    bar: ControlBar,
    stack: gtk::Stack,
    layout: Cell<TrackLayout>,
    table: RefCell<Option<Rc<TrackTable>>>,
    empty: adw::StatusPage,
    hint: gtk::Label,
    entries: Rc<RefCell<Vec<(i64, Track)>>>,
    albums: RefCell<Vec<Option<AlbumRef>>>,
    search: RefCell<Vec<String>>,
    query: Rc<RefCell<String>>,
    rows: RefCell<Vec<RowSlot>>,
    row_pool: RefCell<HashMap<i64, RowSlot>>,
    list_current: Cell<bool>,
    table_current: Cell<bool>,
    build_generation: Cell<u64>,
    stale: Cell<bool>,
    show_albums: Cell<bool>,
    applied: Cell<u64>,
    source: RefCell<Option<DetailSource>>,
    shelf: Rc<crate::ui::playlist_suggestions::Shelf>,
}

/// Rows built before the first frame of a long list; the rest follow while the
/// window stays responsive.
const FIRST_ROWS: usize = 60;
/// Rows built per idle callback after that.
const ROWS_PER_IDLE: usize = 24;

/// One built row of the list layout and the handles that renumber it.
struct RowSlot {
    row_id: i64,
    rel_path: String,
    look: u64,
    number: Cell<usize>,
    row: gtk::ListBoxRow,
    index_cell: TrackIndexCell,
    album_label: gtk::Label,
}

impl RowSlot {
    fn set_number(&self, number: usize) {
        if self.number.replace(number) != number {
            self.index_cell.set_text(&number.to_string());
        }
    }
}

/// What a row shows of its song, so a row is only reused while it still says
/// the same thing.
fn row_look(track: &Track, album: &Option<AlbumRef>) -> u64 {
    let mut hash = crate::palette::fnv1a_64(&track.title);
    hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&track.artist);
    hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(&track.album);
    hash = hash.rotate_left(5) ^ track.duration.to_bits();
    if let Some((title, artist)) = album {
        hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(title);
        hash = hash.rotate_left(5) ^ crate::palette::fnv1a_64(artist);
    }
    hash
}

/// A row's identity: its place in the stored playlist, its song, and what it
/// shows of it.
type RowKey<'a> = (i64, &'a str, u64);

/// How the rows on screen line up with the rows wanted: the leading and
/// trailing rows that are the same song in the same place stay untouched, and
/// only what lies between them is replaced.
#[derive(Debug, PartialEq)]
struct RowPlan {
    prefix: usize,
    suffix: usize,
}

fn plan_rows(old: &[RowKey], new: &[RowKey]) -> RowPlan {
    let prefix = old.iter().zip(new).take_while(|(a, b)| a == b).count();
    let room = old.len().min(new.len()) - prefix;
    let suffix = old
        .iter()
        .rev()
        .zip(new.iter().rev())
        .take(room)
        .take_while(|(a, b)| a == b)
        .count();
    RowPlan { prefix, suffix }
}

/// What the last detail refresh read: while the library, the name and the
/// stored rows are all still the same, there is nothing to resolve again.
struct DetailSource {
    library: Weak<Library>,
    digest: u64,
}

impl DetailSource {
    fn new(library: &Rc<Library>, name: &str, rows: &[PlaylistTrackRow]) -> Self {
        let mut digest = crate::palette::fnv1a_64(name);
        for row in rows {
            digest = digest.rotate_left(5) ^ crate::palette::fnv1a_64(&row.rel_path);
            digest = digest.rotate_left(5) ^ (row.row_id as u64);
        }
        Self {
            library: Rc::downgrade(library),
            digest,
        }
    }

    fn same_as(&self, other: &DetailSource) -> bool {
        self.library.ptr_eq(&other.library) && self.digest == other.digest
    }
}

impl DetailView {
    /// Shows the album column in the list rows only while the pane has room
    /// for it beside the titles.
    fn set_show_albums(&self, shown: bool) {
        self.show_albums.set(shown);
        for slot in self.rows.borrow().iter() {
            slot.album_label.set_visible(shown);
        }
    }

    fn choose_layout(self: &Rc<Self>, layout: TrackLayout) {
        if self.layout.get() == layout {
            return;
        }
        self.ui.core.config.borrow_mut().detail_layout = layout.id().to_string();
        self.ui.core.save_config();
        self.show_layout(layout);
        self.frame.scroll_to_top();
    }

    fn show_layout(self: &Rc<Self>, layout: TrackLayout) {
        self.layout.set(layout);
        self.bar.set_layout(layout);
        if layout == TrackLayout::Table {
            self.ensure_table();
            self.stack.set_visible_child_name("table");
            self.hint
                .set_label("A table is a view of the playlist: switch to List to reorder · right-click to remove");
        } else {
            if !self.list_current.get() {
                self.sync_rows();
            }
            self.stack.set_visible_child_name("list");
            self.hint
                .set_label("Drag rows to reorder · right-click to remove");
        }
        self.apply_query();
    }

    fn ensure_table(self: &Rc<Self>) {
        if let Some(table) = self.table.borrow().as_ref() {
            if !self.table_current.replace(true) {
                table.set_tracks(&self.numbered_tracks());
            }
            return;
        }
        self.table_current.set(true);
        let options = TableOptions {
            kind: Some(PageKind::Playlist),
            disc_of: None,
            artists_vary: true,
        };
        let menu: Rc<crate::ui::songs::MenuHandler> = {
            let view = Rc::downgrade(self);
            Rc::new(move |track, anchor, x, y| {
                let Some(view) = view.upgrade() else { return };
                let row_id = view
                    .entries
                    .borrow()
                    .get((track.track_number.max(1) - 1) as usize)
                    .map(|(row_id, _)| *row_id);
                let menu = context::track_menu(
                    &track.rel_path,
                    track.loved,
                    view.ui.core.has_previous_version(&track.rel_path),
                );
                if let Some(row_id) = row_id {
                    let remove_section = gio::Menu::new();
                    let remove_item = gio::MenuItem::new(Some("Remove from Playlist"), None);
                    remove_item.set_action_and_target_value(
                        Some("win.playlist-remove-row"),
                        Some(&(view.playlist_id, row_id).to_variant()),
                    );
                    remove_section.append_item(&remove_item);
                    menu.append_section(None, &remove_section);
                }
                context::popup_menu_at(anchor, &menu, x, y);
            })
        };
        let table = {
            let ui = Rc::clone(&self.ui);
            let frame = Rc::clone(&self.frame);
            let playlist_id = self.playlist_id;
            TrackTable::new(
                &self.ui,
                options,
                menu,
                move |tracks, index| {
                    let context = playlist_context(&ui, playlist_id);
                    ui.core.play_tracks_in(tracks, index, Some(context));
                },
                move || frame.scroll_to_top(),
            )
        };
        table.set_tracks(&self.numbered_tracks());
        table.follow(&self.frame.scroll);
        self.stack.add_named(&table.widget, Some("table"));
        *self.table.borrow_mut() = Some(Rc::new(table));
    }

    /// The playlist's songs with their place in it standing in for the track
    /// number, which is what the table's first column shows and sorts by.
    fn numbered_tracks(&self) -> Vec<Track> {
        self.entries
            .borrow()
            .iter()
            .enumerate()
            .map(|(index, (_, track))| {
                let mut track = track.clone();
                track.track_number = index as i32 + 1;
                track
            })
            .collect()
    }

    fn apply_query(&self) {
        self.list.invalidate_filter();
        if let Some(table) = self.table.borrow().as_ref() {
            table.set_query(&self.query.borrow());
        }
        self.update_filter_status();
    }

    fn locate_playing(self: &Rc<Self>) {
        let Some(current) = self.ui.core.player.current_track() else {
            self.ui.core.toast("Nothing is playing");
            return;
        };
        let index = self
            .entries
            .borrow()
            .iter()
            .position(|(_, track)| track.rel_path == current.rel_path);
        let Some(index) = index else {
            self.ui.core.toast(&format!(
                "“{}” isn't in this playlist",
                current.title
            ));
            return;
        };
        if !self.query.borrow().is_empty() {
            self.query.borrow_mut().clear();
            self.apply_query();
            self.bar.clear_filter();
        }
        let scroll = self.frame.scroll.clone();
        let table = self.table.borrow().clone();
        let layout = self.layout.get();
        self.build_through(index);
        let row = self.list.row_at_index(index as i32);
        let rel_path = current.rel_path.clone();
        glib::idle_add_local_once(move || match (layout, table) {
            (TrackLayout::Table, Some(table)) => {
                if let Some(position) = table.position_of(&rel_path) {
                    reveal_row(&scroll, &table, position);
                }
            }
            _ => {
                if let Some(row) = row {
                    reveal(&scroll, &row);
                }
            }
        });
    }

    /// Drops this page from the navigation stack, for a playlist that was
    /// deleted while its page was open.
    fn close(&self) {
        let Some(page) = self.page.upgrade() else {
            return;
        };
        if self.ui.nav.visible_page().as_ref() == Some(&page) {
            self.ui.nav.pop();
        } else {
            self.ui.nav.remove(&page);
        }
    }

    /// Brings the page up to date with the database and the library. A page
    /// that is not on screen only notes that it is stale: it catches up when
    /// it is shown again, so a library reload never rebuilds a hidden list.
    fn refresh(self: &Rc<Self>) {
        let Some(name) = self.ui.core.db.playlist_name(self.playlist_id) else {
            self.close();
            return;
        };
        if !self.is_shown() {
            self.stale.set(true);
            return;
        }
        self.reload(&name);
    }

    fn is_shown(&self) -> bool {
        self.page.upgrade().is_some_and(|page| page.is_mapped())
    }

    /// Runs the pending refresh, if any, once the page is on screen again.
    fn catch_up(self: &Rc<Self>) {
        if self.stale.replace(false) {
            self.refresh();
        }
    }

    fn reload(self: &Rc<Self>, name: &str) {
        let ui = &self.ui;
        let library = ui.core.library.borrow().clone();
        let rows = ui.core.db.playlist_tracks(self.playlist_id);
        let read = DetailSource::new(&library, name, &rows);
        if self
            .source
            .borrow()
            .as_ref()
            .is_some_and(|last| last.same_as(&read))
        {
            return;
        }
        *self.source.borrow_mut() = Some(read);

        let wanted: HashSet<&str> = rows.iter().map(|row| row.rel_path.as_str()).collect();
        let by_path = tracks_among(&library, &wanted);
        let found: Vec<(i64, &Track)> = rows
            .iter()
            .filter_map(|row| {
                by_path
                    .get(row.rel_path.as_str())
                    .map(|track| (row.row_id, *track))
            })
            .collect();

        let mut fingerprint = crate::palette::fnv1a_64(name);
        for (row_id, track) in &found {
            fingerprint = fingerprint.rotate_left(5)
                ^ crate::palette::fnv1a_64(&format!("{row_id}|{}", track.rel_path));
        }
        if self.applied.replace(fingerprint) == fingerprint {
            return;
        }

        self.title.set_label(name);
        if let Some(page) = self.page.upgrade() {
            page.set_title(name);
        }
        let duration: f64 = found.iter().map(|(_, track)| track.duration).sum();
        let created = created_text(self.created_at);
        let missing = rows.len() - found.len();
        let mut info_parts = if found.is_empty() && missing == 0 {
            vec!["No songs yet".to_string()]
        } else {
            vec![songs_text(rows.len()), span_text(duration)]
        };
        if missing > 0 {
            info_parts.push(format!("{missing} missing"));
        }
        if !created.is_empty() {
            info_parts.push(format!("Created {created}"));
        }
        self.info.set_label(&info_parts.join(" · "));

        let album_of = album_index(&library, &wanted);
        let covers = cover_albums(
            found.iter().map(|(_, track)| track.rel_path.as_str()),
            &album_of,
        );
        self.art.bind(self.playlist_id, name, covers);
        if found.is_empty() {
            *self.dominant.borrow_mut() = None;
            self.backdrop.queue_draw();
        }

        *self.albums.borrow_mut() = found
            .iter()
            .map(|(_, track)| {
                album_of
                    .get(track.rel_path.as_str())
                    .map(|(title, artist)| (title.to_string(), artist.to_string()))
            })
            .collect();
        *self.search.borrow_mut() = found.iter().map(|(_, track)| search_text(track)).collect();
        *self.entries.borrow_mut() = found
            .into_iter()
            .map(|(row_id, track)| (row_id, track.clone()))
            .collect();
        self.refresh_playhead();

        let saved = self.scroll.vadjustment().value();
        self.build_generation.set(self.build_generation.get() + 1);
        self.list_current.set(false);
        self.table_current.set(false);
        if self.layout.get() == TrackLayout::Table {
            self.ensure_table();
        } else {
            self.sync_rows();
        }

        let has_tracks = !self.entries.borrow().is_empty();
        let listed: Vec<Track> = self.entries.borrow().iter().map(|(_, track)| track.clone()).collect();
        self.shelf.update(&listed);
        self.play.set_sensitive(has_tracks);
        self.shuffle.set_sensitive(has_tracks);
        self.stack.set_visible(has_tracks);
        self.empty.set_visible(!has_tracks);
        self.hint.set_visible(has_tracks);
        self.bar
            .show_filter(self.entries.borrow().len() >= FILTER_THRESHOLD);
        self.apply_query();
        if saved > 0.0 {
            let adj = self.scroll.vadjustment();
            glib::idle_add_local_once(move || adj.set_value(saved));
        }
    }

    /// Updates the Continue pill from the playlist's stored playhead: the
    /// song, the place and how much of it is left, and which device left it.
    fn refresh_playhead(self: &Rc<Self>) {
        let Some(head) = self.ui.core.db.playlist_playhead(self.playlist_id) else {
            self.resume.set_visible(false);
            return;
        };
        let entries = self.entries.borrow();
        let keys: Vec<String> = entries
            .iter()
            .map(|(_, track)| song_key_of(&track.title, &track.artist))
            .collect();
        let Some(index) = head.resume_index(&keys, &[]) else {
            self.resume.set_visible(false);
            return;
        };
        let track = &entries[index].1;
        let same = keys.get(index).is_some_and(|key| key == &head.song_key);
        let offset = head.resume_offset_ms(same, (track.duration * 1000.0).round() as i64);
        let remaining = (track.duration - offset as f64 / 1000.0).max(0.0);
        let here = head.device == crate::server_sync::address::device_name();
        let now = chrono::Utc::now().timestamp_millis();
        let label = if here && head.is_playing_now(now) {
            format!("Playing on {}", head.device)
        } else if here {
            "Continue".to_string()
        } else {
            format!("Continue on {}", head.device)
        };
        self.resume.set_label(&label);
        self.resume.set_tooltip_text(Some(&format!(
            "{} · {} of {} · {} left",
            track.title,
            index + 1,
            entries.len(),
            span_text(remaining)
        )));
        self.resume.set_visible(true);
    }


    /// Makes the list rows match the entries. Rows that are already the right
    /// song in the right place stay as they are, moved songs keep their row,
    /// and only new songs get a row built; when many are new, the first
    /// screenful is built now and the rest in idle callbacks.
    fn sync_rows(self: &Rc<Self>) {
        self.list_current.set(true);
        self.build_generation.set(self.build_generation.get() + 1);
        let entries = self.entries.borrow();
        let mut kept = std::mem::take(&mut *self.rows.borrow_mut());
        let mut pool = std::mem::take(&mut *self.row_pool.borrow_mut());

        let albums = self.albums.borrow();
        let looks: Vec<u64> = entries
            .iter()
            .zip(albums.iter())
            .map(|((_, track), album)| row_look(track, album))
            .collect();
        let plan = {
            let old: Vec<RowKey> = kept
                .iter()
                .map(|slot| (slot.row_id, slot.rel_path.as_str(), slot.look))
                .collect();
            let new: Vec<RowKey> = entries
                .iter()
                .zip(&looks)
                .map(|((row_id, track), look)| (*row_id, track.rel_path.as_str(), *look))
                .collect();
            plan_rows(&old, &new)
        };
        let mut tail = kept.split_off(kept.len() - plan.suffix);
        for slot in kept.split_off(plan.prefix) {
            self.list.remove(&slot.row);
            pool.insert(slot.row_id, slot);
        }

        let wanted_end = |tail_len: usize| entries.len() - tail_len;
        let to_build = (plan.prefix..wanted_end(tail.len()))
            .filter(|&position| {
                let (row_id, track) = &entries[position];
                pool.get(row_id).is_none_or(|slot| {
                    slot.rel_path != track.rel_path || slot.look != looks[position]
                })
            })
            .count();
        if to_build > FIRST_ROWS && !tail.is_empty() {
            for slot in tail.drain(..) {
                self.list.remove(&slot.row);
                pool.insert(slot.row_id, slot);
            }
        }

        let end = wanted_end(tail.len());
        let mut built = 0;
        while kept.len() < end && (!tail.is_empty() || built < FIRST_ROWS) {
            let (slot, fresh) = self.take_or_build(&mut pool, kept.len(), &entries, &albums);
            self.list.insert(&slot.row, kept.len() as i32);
            kept.push(slot);
            built += usize::from(fresh);
        }
        let finished = kept.len() >= end;
        let placed = kept.len();
        for (offset, slot) in tail.iter().enumerate() {
            slot.set_number(placed + offset + 1);
        }
        kept.extend(tail);
        drop(albums);
        drop(entries);
        *self.rows.borrow_mut() = kept;
        if finished {
            pool.clear();
        } else {
            self.schedule_build();
        }
        *self.row_pool.borrow_mut() = pool;
    }

    fn update_filter_status(&self) {
        let query = self.query.borrow();
        if query.is_empty() {
            self.bar.set_status(None);
            return;
        }
        let search = self.search.borrow();
        let shown = search
            .iter()
            .filter(|text| matches_text(text, &query))
            .count();
        self.bar.set_status(Some(&if shown == 0 {
            "No songs match".to_string()
        } else {
            format!("{shown} of {}", search.len())
        }));
    }

    /// The row for the entry at `position`: the one already built for that
    /// very song if the pool still holds it, a new one otherwise. The flag
    /// says whether it had to be built.
    fn take_or_build(
        self: &Rc<Self>,
        pool: &mut HashMap<i64, RowSlot>,
        position: usize,
        entries: &[(i64, Track)],
        albums: &[Option<AlbumRef>],
    ) -> (RowSlot, bool) {
        let (row_id, track) = &entries[position];
        let look = row_look(track, &albums[position]);
        if let Some(slot) = pool.remove(row_id) {
            if slot.rel_path == track.rel_path && slot.look == look {
                slot.set_number(position + 1);
                return (slot, false);
            }
        }
        let slot = self.build_row(position + 1, *row_id, track, albums[position].clone(), look);
        (slot, true)
    }

    /// Builds the next `count` rows of a list that is still being filled in.
    /// Returns whether every entry now has its row.
    fn build_more(self: &Rc<Self>, count: usize) -> bool {
        let entries = self.entries.borrow();
        let albums = self.albums.borrow();
        let mut rows = self.rows.borrow_mut();
        let mut pool = self.row_pool.borrow_mut();
        let end = entries.len().min(rows.len() + count);
        while rows.len() < end {
            let (slot, _) = self.take_or_build(&mut pool, rows.len(), &entries, &albums);
            self.list.insert(&slot.row, rows.len() as i32);
            rows.push(slot);
        }
        let finished = rows.len() >= entries.len();
        if finished {
            pool.clear();
        }
        finished
    }

    /// Makes sure the list has a row for the entry at `index`, finishing the
    /// idle build early when something needs that row now.
    fn build_through(self: &Rc<Self>, index: usize) {
        if self.layout.get() != TrackLayout::List || !self.list_current.get() {
            return;
        }
        let built = self.rows.borrow().len();
        if built <= index {
            self.build_more(index + 1 - built);
        }
    }

    fn schedule_build(self: &Rc<Self>) {
        let generation = self.build_generation.get();
        let view = Rc::downgrade(self);
        glib::idle_add_local_full(glib::Priority::DEFAULT_IDLE, move || {
            let Some(view) = view.upgrade() else {
                return glib::ControlFlow::Break;
            };
            if view.build_generation.get() != generation || view.build_more(ROWS_PER_IDLE) {
                glib::ControlFlow::Break
            } else {
                glib::ControlFlow::Continue
            }
        });
    }

    fn build_row(
        self: &Rc<Self>,
        index: usize,
        row_id: i64,
        track: &Track,
        album: Option<AlbumRef>,
        look: u64,
    ) -> RowSlot {
        let ui = &self.ui;
        let row_box = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(12)
            .margin_top(8)
            .margin_bottom(8)
            .margin_start(12)
            .margin_end(12)
            .build();
        let index_cell = crate::ui::controls::track_index_cell(&index.to_string());
        row_box.append(&index_cell.widget);

        let thumb = Mosaic::new();
        thumb.set_fixed_size(THUMB_PX);
        thumb.widget().set_valign(gtk::Align::Center);
        thumb.widget().add_css_class("cover-thumb");
        let seed = album
            .as_ref()
            .map(|(title, artist)| format!("{title}|{artist}"))
            .unwrap_or_else(|| track.rel_path.clone());
        thumb.set_covers(ui, &seed, album.as_slice(), None);
        if let Some(album) = album {
            let weak_ui = Rc::downgrade(ui);
            ui.core
                .hub
                .subscribe_widget(thumb.widget(), move |host, event| {
                    let AppEvent::AlbumArtworkChanged { title, artist } = event else {
                        return;
                    };
                    if (title, artist) != (&album.0, &album.1) {
                        return;
                    }
                    if let (Some(ui), Some(thumb)) = (weak_ui.upgrade(), Mosaic::from_root(host)) {
                        thumb.set_covers(&ui, &seed, std::slice::from_ref(&album), None);
                    }
                });
        }
        row_box.append(thumb.widget());

        let text_box = gtk::Box::new(gtk::Orientation::Vertical, 2);
        text_box.set_hexpand(true);
        text_box.set_valign(gtk::Align::Center);
        let title = gtk::Label::builder()
            .label(&track.title)
            .xalign(0.0)
            .ellipsize(pango::EllipsizeMode::End)
            .tooltip_text(&track.title)
            .build();
        let title_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        title_row.append(&title);
        title_row.append(&crate::ui::controls::live_new_mix_chip(ui, track));
        text_box.append(&title_row);
        let artist = gtk::Label::builder()
            .label(&track.artist)
            .xalign(0.0)
            .ellipsize(pango::EllipsizeMode::End)
            .build();
        artist.add_css_class("dim");
        artist.add_css_class("caption");
        text_box.append(&artist);
        row_box.append(&text_box);

        let album_label = gtk::Label::builder()
            .label(&track.album)
            .xalign(0.0)
            .ellipsize(pango::EllipsizeMode::End)
            .max_width_chars(22)
            .width_chars(22)
            .tooltip_text(&track.album)
            .visible(self.show_albums.get())
            .build();
        album_label.add_css_class("dim");
        album_label.add_css_class("caption");
        row_box.append(&album_label);

        let heart = gtk::Image::from_icon_name("flaccy-heart-symbolic");
        heart.add_css_class("loved-heart");
        heart.set_visible(track.loved);
        row_box.append(&heart);
        {
            let rel = track.rel_path.clone();
            ui.core.hub.subscribe_widget(&heart, move |heart, event| {
                if let AppEvent::LovedChanged { rel_path, loved } = event {
                    if rel_path == &rel {
                        heart.set_visible(*loved);
                    }
                }
            });
        }

        let duration = gtk::Label::new(Some(&format_time(track.duration)));
        duration.add_css_class("duration-label");
        row_box.append(&duration);

        let handle = gtk::Image::from_icon_name("flaccy-drag-handle-symbolic");
        handle.add_css_class("playlist-drag-handle");
        handle.set_tooltip_text(Some("Drag to reorder"));
        row_box.append(&handle);

        let row = crate::ui::press::row(&row_box);
        attach_playlist_row_menu(ui, &row, self.playlist_id, row_id, track);
        self.attach_reorder_dnd(&row);
        crate::ui::controls::attach_now_playing_row(
            ui,
            &row,
            &index_cell,
            &title,
            track.rel_path.clone(),
        );
        RowSlot {
            row_id,
            rel_path: track.rel_path.clone(),
            look,
            number: Cell::new(index),
            row,
            index_cell,
            album_label,
        }
    }

    /// Drag a row onto another to take that row's place; a highlight line shows
    /// where it will land. Disabled while the list is filtered, because the
    /// visible rows no longer map onto the stored order.
    fn attach_reorder_dnd(self: &Rc<Self>, row: &gtk::ListBoxRow) {
        let drag = gtk::DragSource::builder()
            .actions(gdk::DragAction::MOVE)
            .build();
        {
            let row = row.clone();
            let view = Rc::downgrade(self);
            drag.connect_prepare(move |_, _, _| {
                let view = view.upgrade()?;
                if !view.query.borrow().is_empty() {
                    return None;
                }
                Some(gdk::ContentProvider::for_value(&(row.index()).to_value()))
            });
        }
        {
            let row = row.clone();
            drag.connect_drag_begin(move |source, _| {
                let paintable = gtk::WidgetPaintable::new(Some(&row));
                source.set_icon(Some(&paintable), 24, 24);
            });
        }
        row.add_controller(drag);

        let drop = gtk::DropTarget::new(i32::static_type(), gdk::DragAction::MOVE);
        {
            let list = self.list.clone();
            let row = row.clone();
            let view = Rc::downgrade(self);
            drop.connect_enter(move |_, _, _| {
                let Some(view) = view.upgrade() else {
                    return gdk::DragAction::empty();
                };
                if !view.query.borrow().is_empty() {
                    return gdk::DragAction::empty();
                }
                list.drag_highlight_row(&row);
                gdk::DragAction::MOVE
            });
        }
        {
            let list = self.list.clone();
            drop.connect_leave(move |_| list.drag_unhighlight_row());
        }
        {
            let view = Rc::downgrade(self);
            let row = row.clone();
            drop.connect_drop(move |_, value, _, _| {
                let Some(view) = view.upgrade() else {
                    return false;
                };
                view.list.drag_unhighlight_row();
                let Ok(source_index) = value.get::<i32>() else {
                    return false;
                };
                let target_index = row.index();
                if source_index == target_index || source_index < 0 || target_index < 0 {
                    return false;
                }
                let mut order: Vec<i64> = view.entries.borrow().iter().map(|(id, _)| *id).collect();
                if source_index as usize >= order.len() {
                    return false;
                }
                let moved = order.remove(source_index as usize);
                order.insert((target_index as usize).min(order.len()), moved);
                if let Err(err) = view.ui.core.db.reorder_playlist(view.playlist_id, &order) {
                    crate::logger::error("database", &format!("reorder failed: {err}"));
                    return false;
                }
                view.ui.core.hub.emit(&AppEvent::LibraryReloaded);
                true
            });
        }
        row.add_controller(drop);
    }
}

pub(crate) fn push_playlist_detail(ui: &Rc<Ui>, playlist_id: i64) {
    let name = ui
        .core
        .db
        .playlist_name(playlist_id)
        .unwrap_or_else(|| "Playlist".to_string());
    let created_at = ui
        .core
        .db
        .fetch_playlists()
        .iter()
        .find(|row| row.id == playlist_id)
        .map(|row| row.created_at)
        .unwrap_or(0);

    let dominant: Rc<RefCell<Option<(u8, u8, u8)>>> = Rc::new(RefCell::new(None));
    let backdrop = crate::ui::controls::hero_backdrop(&dominant);

    let art = PlaylistArt::new(
        ui,
        playlist_id,
        &name,
        DETAIL_COVER_SIDE,
        "cover-large",
        Vec::new(),
    );
    {
        let dominant = Rc::clone(&dominant);
        let backdrop = backdrop.downgrade();
        art.set_on_color(Rc::new(move |color| {
            *dominant.borrow_mut() = Some(color);
            if let Some(backdrop) = backdrop.upgrade() {
                backdrop.queue_draw();
            }
        }));
    }
    let cover_host = editable_cover(ui, &art, playlist_id);

    let eyebrow = gtk::Label::builder().label("Playlist").xalign(0.0).build();
    eyebrow.add_css_class("playlist-eyebrow");
    let title = gtk::Label::builder()
        .label(&name)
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
    play.set_action_name(Some("win.playlist-play"));
    play.set_action_target_value(Some(&playlist_id.to_variant()));
    let resume = gtk::Button::builder().label("Continue").build();
    resume.add_css_class("pill");
    resume.set_visible(false);
    {
        let ui = Rc::clone(ui);
        resume.connect_clicked(move |_| resume_playlist(&ui, playlist_id));
    }
    let shuffle = gtk::Button::builder().label("Shuffle").build();
    shuffle.add_css_class("pill");
    shuffle.set_action_name(Some("win.playlist-shuffle"));
    shuffle.set_action_target_value(Some(&playlist_id.to_variant()));
    let more = gtk::MenuButton::builder()
        .icon_name("flaccy-more-symbolic")
        .tooltip_text("More")
        .valign(gtk::Align::Center)
        .build();
    more.add_css_class("circular");
    {
        let ui = Rc::clone(ui);
        more.set_create_popup_func(move |button| {
            let has_cover = ui.core.db.has_playlist_cover(playlist_id);
            let downloads = context::playlist_downloads(&ui.core, playlist_id);
            let menu = gio::Menu::new();
            let queue = gio::Menu::new();
            queue.append_item(&playlist_item("Play Next", "win.playlist-play-next", playlist_id));
            queue.append_item(&playlist_item("Add to Queue", "win.playlist-queue", playlist_id));
            menu.append_section(None, &queue);
            let page = gio::Menu::new();
            let shown = crate::ui::playlist_suggestions::is_shown(&ui.core);
            page.append_item(&playlist_item(
                if shown { crate::ui::playlist_suggestions::HIDE } else { crate::ui::playlist_suggestions::SHOW },
                "win.playlist-suggestions-toggle",
                playlist_id,
            ));
            let missing = missing_entries(&ui, playlist_id).len();
            if missing > 0 {
                page.append_item(&playlist_item(
                    &format!("Remove {missing} Missing Songs"),
                    "win.playlist-remove-missing",
                    playlist_id,
                ));
            }
            menu.append_section(None, &page);
            if ui.core.server_sync.get().is_some_and(|service| service.connected()) {
                let shared = ui.core.db.playlist_visibility(playlist_id) == "household";
                let household = gio::Menu::new();
                household.append_item(&playlist_item(
                    if shared { "Stop Sharing with Household" } else { "Share with Household" },
                    "win.playlist-household",
                    playlist_id,
                ));
                menu.append_section(None, &household);
            }
            let share = gio::Menu::new();
            share.append_item(&playlist_item("Copy as Text", "win.playlist-copy-text", playlist_id));
            share.append_item(&playlist_item("Save as M3U…", "win.playlist-save-m3u", playlist_id));
            menu.append_section(Some("Share Playlist"), &share);
            menu.append_section(None, &playlist_manage_menu(playlist_id, has_cover, downloads));
            button.set_menu_model(Some(&menu));
        });
    }
    let buttons = adw::WrapBox::builder().child_spacing(10).line_spacing(10).margin_top(12).build();
    buttons.append(&resume);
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
    header.append(&cover_host);
    header.append(&meta);

    let list = gtk::ListBox::builder()
        .selection_mode(gtk::SelectionMode::None)
        .valign(gtk::Align::Start)
        .build();
    list.add_css_class("boxed-list");

    let stack = gtk::Stack::new();
    stack.set_hhomogeneous(false);
    stack.set_vhomogeneous(false);
    stack.add_named(&list, Some("list"));

    let empty = adw::StatusPage::builder()
        .icon_name("flaccy-song-symbolic")
        .title("No Songs Yet")
        .description("Right-click any song and choose Add to Playlist.")
        .visible(false)
        .build();
    empty.add_css_class("compact");

    let hint = gtk::Label::new(Some("Drag rows to reorder · right-click to remove"));
    hint.add_css_class("dim");
    hint.add_css_class("caption");
    hint.set_xalign(0.0);

    let frame = {
        let art = art.clone();
        let cover_host = cover_host.clone();
        Frame::new(ui, &header, move |mode| {
            let side = match mode {
                PageMode::Wide => DETAIL_COVER_WIDE_SIDE,
                PageMode::Regular => DETAIL_COVER_SIDE,
                PageMode::Compact => DETAIL_COVER_COMPACT_SIDE,
            };
            art.set_side(side);
            cover_host.set_halign(if mode == PageMode::Compact {
                gtk::Align::Center
            } else {
                gtk::Align::Start
            });
        })
    };

    let saved = TrackLayout::from_id(&ui.core.config.borrow().detail_layout)
        .resolved_for(PageKind::Playlist);
    let slot: Rc<RefCell<Option<std::rc::Weak<DetailView>>>> = Rc::new(RefCell::new(None));
    let with_view = |slot: &Rc<RefCell<Option<std::rc::Weak<DetailView>>>>| {
        let slot = Rc::clone(slot);
        move || slot.borrow().as_ref().and_then(std::rc::Weak::upgrade)
    };
    let bar = {
        let on_layout = with_view(&slot);
        let on_filter = with_view(&slot);
        let on_jump = with_view(&slot);
        ControlBar::new(
            PageKind::Playlist,
            saved,
            move |layout| {
                if let Some(view) = on_layout() {
                    view.choose_layout(layout);
                }
            },
            move |needle| {
                if let Some(view) = on_filter() {
                    *view.query.borrow_mut() = needle.to_string();
                    view.apply_query();
                }
            },
            move || {
                if let Some(view) = on_jump() {
                    view.locate_playing();
                }
            },
        )
    };
    frame.body.append(&bar.widget);
    frame.body.append(&stack);
    frame.body.append(&empty);
    frame.body.append(&hint);
    let shelf = crate::ui::playlist_suggestions::Shelf::new(ui, playlist_id);
    frame.body.append(&shelf.root);

    let overlay = gtk::Overlay::new();
    overlay.set_child(Some(&backdrop));
    overlay.add_overlay(&frame.root);

    let page = adw::NavigationPage::builder()
        .title(&name)
        .child(&overlay)
        .build();

    let view = Rc::new(DetailView {
        ui: Rc::clone(ui),
        playlist_id,
        created_at,
        page: page.downgrade(),
        scroll: frame.scroll.clone(),
        list: list.clone(),
        title,
        info,
        resume,
        art,
        backdrop,
        dominant,
        play,
        shuffle,
        frame: Rc::clone(&frame),
        bar,
        stack: stack.clone(),
        layout: Cell::new(saved),
        table: RefCell::new(None),
        empty,
        hint: hint.clone(),
        entries: Rc::new(RefCell::new(Vec::new())),
        albums: RefCell::new(Vec::new()),
        search: RefCell::new(Vec::new()),
        query: Rc::new(RefCell::new(String::new())),
        rows: RefCell::new(Vec::new()),
        row_pool: RefCell::new(HashMap::new()),
        list_current: Cell::new(false),
        table_current: Cell::new(false),
        build_generation: Cell::new(0),
        stale: Cell::new(false),
        show_albums: Cell::new(true),
        applied: Cell::new(0),
        source: RefCell::new(None),
        shelf,
    });
    *slot.borrow_mut() = Some(Rc::downgrade(&view));

    {
        let view = Rc::downgrade(&view);
        list.set_filter_func(move |row| {
            let Some(view) = view.upgrade() else {
                return true;
            };
            let query = view.query.borrow();
            if query.is_empty() {
                return true;
            }
            let search = view.search.borrow();
            search
                .get(row.index().max(0) as usize)
                .is_none_or(|text| matches_text(text, &query))
        });
    }
    {
        let ui = Rc::clone(ui);
        let view = Rc::downgrade(&view);
        list.connect_row_activated(move |_, row| {
            let Some(view) = view.upgrade() else { return };
            let tracks: Vec<Track> = view
                .entries
                .borrow()
                .iter()
                .map(|(_, track)| track.clone())
                .collect();
            let index = row.index().max(0) as usize;
            if index < tracks.len() {
                let context = playlist_context(&ui, view.playlist_id);
                ui.core.play_tracks_in(tracks, index, Some(context));
            }
        });
    }
    {
        let view = Rc::downgrade(&view);
        crate::ui::resize::watch_width(&stack, move |width, _| {
            if let Some(view) = view.upgrade() {
                view.set_show_albums(width >= ALBUM_COLUMN_MIN_WIDTH);
            }
        });
    }

    match ui.core.db.playlist_name(playlist_id) {
        Some(name) => view.reload(&name),
        None => view.close(),
    }
    view.show_layout(saved);

    {
        let view = Rc::downgrade(&view);
        ui.core
            .hub
            .subscribe_widget(&frame.scroll, move |_, event| {
                let Some(view) = view.upgrade() else { return };
                match event {
                    AppEvent::LibraryReloaded => view.refresh(),
                    AppEvent::PlaylistPlayheadChanged => view.refresh_playhead(),
                    _ => {}
                }
            });
    }
    {
        let view = Rc::downgrade(&view);
        page.connect_map(move |_| {
            if let Some(view) = view.upgrade() {
                view.catch_up();
            }
        });
    }

    unsafe {
        page.set_data(DETAIL_KEY, Rc::clone(&view));
    }
    ui.nav.push(&page);
}

fn attach_playlist_list_menu(row: &impl IsA<gtk::Widget>, ui: &Rc<Ui>, playlist_id: i64) {
    let gesture = gtk::GestureClick::builder()
        .button(gdk::BUTTON_SECONDARY)
        .build();
    let target = row.clone().upcast::<gtk::Widget>();
    let ui = Rc::clone(ui);
    gesture.connect_pressed(move |_, _, x, y| {
        let has_cover = ui.core.db.has_playlist_cover(playlist_id);
        let downloads = context::playlist_downloads(&ui.core, playlist_id);
        context::popup_menu_at(
            &target,
            &playlist_list_menu(playlist_id, has_cover, downloads),
            x,
            y,
        );
    });
    row.add_controller(gesture);
}

/// The detail page's cover with the pencil that fades in on hover or focus,
/// the playlist menu on right-click, and a drop target: an image dropped on it
/// opens the cover editor with that picture already framed.
fn editable_cover(ui: &Rc<Ui>, art: &PlaylistArt, playlist_id: i64) -> gtk::Overlay {
    let host = gtk::Overlay::new();
    host.set_child(Some(&art.widget()));
    host.set_halign(gtk::Align::Start);
    host.set_valign(gtk::Align::Start);
    host.add_css_class("album-cover-host");
    let pencil = gtk::Button::from_icon_name("flaccy-edit-symbolic");
    pencil.add_css_class("osd");
    pencil.add_css_class("circular");
    pencil.add_css_class("artwork-pencil");
    pencil.set_halign(gtk::Align::End);
    pencil.set_valign(gtk::Align::End);
    pencil.set_tooltip_text(Some("Edit Cover"));
    pencil.update_property(&[gtk::accessible::Property::Label("Edit Cover")]);
    {
        let ui = Rc::clone(ui);
        pencil.connect_clicked(move |_| {
            artwork_editor::present_playlist(&ui, playlist_id, None);
        });
    }
    host.add_overlay(&pencil);
    attach_playlist_list_menu(&host, ui, playlist_id);
    artwork_editor::attach_playlist_image_drop(&host, ui, move || Some(playlist_id));
    host
}

pub(crate) fn playlist_list_menu(
    playlist_id: i64,
    has_cover: bool,
    downloads: Option<bool>,
) -> gio::Menu {
    let menu = gio::Menu::new();
    let play_section = gio::Menu::new();
    play_section.append_item(&playlist_item("Play", "win.playlist-play", playlist_id));
    play_section.append_item(&playlist_item(
        "Shuffle",
        "win.playlist-shuffle",
        playlist_id,
    ));
    play_section.append_item(&playlist_item("Play Next", "win.playlist-play-next", playlist_id));
    play_section.append_item(&playlist_item("Add to Queue", "win.playlist-queue", playlist_id));
    menu.append_section(None, &play_section);
    menu.append_section(None, &playlist_manage_menu(playlist_id, has_cover, downloads));
    menu
}

fn playlist_manage_menu(playlist_id: i64, has_cover: bool, downloads: Option<bool>) -> gio::Menu {
    let manage_section = gio::Menu::new();
    if let Some(kept) = downloads {
        let (label, action) = context::download_entry(kept, "win.playlist-unpin", "win.playlist-pin");
        manage_section.append_item(&playlist_item(label, action, playlist_id));
    }
    manage_section.append_item(&playlist_item(
        "Move to Folder…",
        "win.playlist-move-folder",
        playlist_id,
    ));
    manage_section.append_item(&playlist_item(
        "Rename…",
        "win.playlist-rename",
        playlist_id,
    ));
    manage_section.append_item(&playlist_item("Duplicate", "win.playlist-duplicate", playlist_id));
    manage_section.append_item(&playlist_item(
        "Edit Cover…",
        "win.playlist-cover-edit",
        playlist_id,
    ));
    if has_cover {
        manage_section.append_item(&playlist_item(
            "Use Automatic Cover",
            "win.playlist-cover-reset",
            playlist_id,
        ));
    }
    manage_section.append_item(&playlist_item("Delete", "win.playlist-delete", playlist_id));
    manage_section
}

fn playlist_item(label: &str, action: &str, playlist_id: i64) -> gio::MenuItem {
    let entry = gio::MenuItem::new(Some(label), None);
    entry.set_action_and_target_value(Some(action), Some(&playlist_id.to_variant()));
    entry
}

/// Resolves a playlist's stored track order against the live library, dropping
/// rows whose file has since left the library.
fn resolve_playlist_tracks(ui: &Rc<Ui>, playlist_id: i64) -> Vec<Track> {
    let library = ui.core.library.borrow().clone();
    let rows = ui.core.db.playlist_tracks(playlist_id);
    let wanted: HashSet<&str> = rows.iter().map(|row| row.rel_path.as_str()).collect();
    let by_rel_path = tracks_among(&library, &wanted);
    rows.iter()
        .filter_map(|row| {
            by_rel_path
                .get(row.rel_path.as_str())
                .map(|track| (*track).clone())
        })
        .collect()
}

/// The toast for a playlist change the database refused, worded the same as
/// the Apple clients: `verb` completes "Couldn't {verb} “{name}”".
pub(crate) fn write_failure_message(verb: &str, name: &str) -> String {
    format!(
        "Couldn't {verb} “{name}” — the library database couldn't be written. Check free disk space and try again."
    )
}

/// Deletes a playlist, telling the listener when the database refuses.
fn delete_playlist_or_toast(ui: &Rc<Ui>, playlist_id: i64) -> bool {
    let name = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
    match ui.core.db.delete_playlist(playlist_id) {
        Ok(()) => true,
        Err(err) => {
            crate::logger::error("database", &format!("delete playlist failed: {err}"));
            ui.core.toast(&write_failure_message("delete", &name));
            false
        }
    }
}

/// Why a playlist with nothing to play has nothing to play: it holds no songs,
/// or none of the songs it holds are in the library any more.
fn unplayable_playlist_message(ui: &Rc<Ui>, playlist_id: i64) -> String {
    let name = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
    match ui.core.db.playlist_tracks(playlist_id).len() {
        0 => format!("“{name}” has no songs yet. Add some from a song’s menu."),
        1 => format!("The song in “{name}” is no longer in the library. Its file may have moved."),
        held => format!(
            "None of the {held} songs in “{name}” are in the library any more. Their files may have moved."
        ),
    }
}

/// Takes entries out of a playlist in one commit; the toast's Undo puts each
/// song back where it stood.
pub fn remove_entries(ui: &Rc<Ui>, playlist_id: i64, row_ids: &[i64]) {
    match ui.core.db.remove_playlist_entries(playlist_id, row_ids) {
        Ok(removed) if !removed.is_empty() => {
            crate::logger::info("database", &format!("removed {} songs from a playlist", removed.len()));
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
            ui.core.hub.emit(&AppEvent::PlaylistSongsRemoved { playlist_id, removed });
        }
        Ok(_) => {}
        Err(err) => {
            crate::logger::error("database", &format!("playlist remove failed: {err}"));
            let name = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
            ui.core.toast(&write_failure_message("change", &name));
        }
    }
}

/// Takes out the songs the playlist names but the library no longer has.
pub fn remove_missing(ui: &Rc<Ui>, playlist_id: i64) {
    let missing = missing_entries(ui, playlist_id);
    remove_entries(ui, playlist_id, &missing);
}

/// The entries whose song the library no longer has.
fn missing_entries(ui: &Rc<Ui>, playlist_id: i64) -> Vec<i64> {
    let library = ui.core.library.borrow();
    ui.core
        .db
        .playlist_tracks(playlist_id)
        .into_iter()
        .filter(|row| library.track_by_rel_path(&row.rel_path).is_none())
        .map(|row| row.row_id)
        .collect()
}

/// Appends songs the playlist does not hold yet and says what happened.
pub fn add_to_playlist(ui: &Rc<Ui>, playlist_id: i64, rel_paths: &[String]) {
    let name = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
    match ui.core.db.add_missing_tracks_to_playlist(playlist_id, rel_paths) {
        Ok(addition) => {
            let message = match (addition.added.len(), addition.already_in.len()) {
                (0, _) => format!("Already in “{name}”"),
                (1, 0) => format!("Added to {name}"),
                (added, 0) => format!("Added {added} songs to {name}"),
                (added, skipped) => format!("Added {added} songs to {name} · {skipped} already there"),
            };
            ui.core.toast(&message);
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
        }
        Err(err) => {
            crate::logger::error("database", &format!("playlist add failed: {err}"));
            ui.core.toast(&write_failure_message("add to", &name));
        }
    }
}

/// Makes a copy called "Name Copy" (or the next free number).
pub fn duplicate_playlist(ui: &Rc<Ui>, playlist_id: i64) {
    let name = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
    let taken: Vec<String> = ui.core.db.fetch_playlists().into_iter().map(|row| row.name).collect();
    let copy = flaccy_shared::playlist_editing::copy_name(&name, "Copy", &taken);
    match ui.core.db.duplicate_playlist(playlist_id, &copy) {
        Ok(_) => {
            ui.core.toast(&format!("Made “{copy}”"));
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
        }
        Err(err) => {
            crate::logger::error("database", &format!("playlist copy failed: {err}"));
            ui.core.toast(&write_failure_message("copy", &name));
        }
    }
}

/// Puts a whole playlist next in line or at the end of the queue.
pub fn queue_playlist(ui: &Rc<Ui>, playlist_id: i64, next: bool) {
    let tracks = resolve_playlist_tracks(ui, playlist_id);
    if tracks.is_empty() {
        ui.core.toast(&unplayable_playlist_message(ui, playlist_id));
        return;
    }
    if next {
        for track in tracks.into_iter().rev() {
            ui.core.player.insert_next(track);
        }
        ui.core.toast("Playing next");
    } else {
        for track in tracks {
            ui.core.player.add_to_queue(track);
        }
        ui.core.toast("Added to queue");
    }
}

pub fn play_playlist(ui: &Rc<Ui>, playlist_id: i64, shuffle: bool) {
    let tracks = resolve_playlist_tracks(ui, playlist_id);
    if tracks.is_empty() {
        ui.core.toast(&unplayable_playlist_message(ui, playlist_id));
        return;
    }
    let mut tracks = tracks;
    if shuffle {
        use rand::seq::SliceRandom;
        tracks.shuffle(&mut rand::rng());
    }
    let context = playlist_context(ui, playlist_id);
    ui.core.play_tracks_in(tracks, 0, Some(context));
}

/// Picks the playlist up where it was left: the song its playhead names and
/// the second it names, when this computer still has that song.
pub fn resume_playlist(ui: &Rc<Ui>, playlist_id: i64) {
    let tracks = resolve_playlist_tracks(ui, playlist_id);
    if tracks.is_empty() {
        ui.core.toast(&unplayable_playlist_message(ui, playlist_id));
        return;
    }
    let head = ui.core.db.playlist_playhead(playlist_id);
    let keys: Vec<String> = tracks
        .iter()
        .map(|track| song_key_of(&track.title, &track.artist))
        .collect();
    let index = head
        .as_ref()
        .and_then(|head| head.resume_index(&keys, &[]))
        .unwrap_or(0);
    let offset = head.as_ref().map_or(0.0, |head| {
        let same = keys.get(index).is_some_and(|key| key == &head.song_key);
        head.resume_offset_ms(same, (tracks[index].duration * 1000.0).round() as i64) as f64 / 1000.0
    });
    let context = playlist_context(ui, playlist_id);
    ui.core.play_tracks_in_at(tracks, index, offset, Some(context));
}

/// The songs of a playlist as the shared list and M3U see them.
fn share_entries(ui: &Rc<Ui>, playlist_id: i64) -> Vec<playlist_share::Entry> {
    resolve_playlist_tracks(ui, playlist_id)
        .into_iter()
        .map(|track| playlist_share::Entry {
            title: track.title,
            artist: track.artist,
            seconds: track.duration,
            path: track.rel_path,
        })
        .collect()
}

/// Copies the playlist as a numbered list anyone can read in a message.
pub fn copy_playlist_text(ui: &Rc<Ui>, playlist_id: i64) {
    let name = ui
        .core
        .db
        .playlist_name(playlist_id)
        .unwrap_or_else(|| "Playlist".to_owned());
    let text = playlist_share::text(&name, &share_entries(ui, playlist_id));
    ui.window.clipboard().set_text(&text);
    ui.core.toast("Copied the playlist as text");
}

/// Saves the playlist as an extended M3U any player can open.
pub fn save_playlist_m3u(ui: &Rc<Ui>, playlist_id: i64) {
    let name = ui
        .core
        .db
        .playlist_name(playlist_id)
        .unwrap_or_else(|| "Playlist".to_owned());
    let contents = playlist_share::m3u(&share_entries(ui, playlist_id));
    let dialog = gtk::FileDialog::builder()
        .title("Save Playlist as M3U")
        .initial_name(playlist_share::file_name(&name, "m3u"))
        .build();
    if let Some(music) = dirs::audio_dir().or_else(dirs::home_dir) {
        dialog.set_initial_folder(Some(&gio::File::for_path(music)));
    }
    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    dialog.save(Some(&window), None::<&gio::Cancellable>, move |result| {
        let Ok(file) = result else { return };
        let Some(path) = file.path() else { return };
        match std::fs::write(&path, &contents) {
            Ok(()) => {
                crate::logger::info("ui", &format!("playlist saved to {}", path.display()));
                ui.core.toast(&format!("Saved {}", path.display()));
            }
            Err(err) => {
                crate::logger::error("ui", &format!("playlist save failed: {err}"));
                ui.core.toast(&format!(
                    "Couldn't save the playlist to “{}” — {err}.",
                    path.file_name().and_then(|name| name.to_str()).unwrap_or("that location")
                ));
            }
        }
    });
}

/// Shares the playlist with the server's household, or takes it back to
/// private, and says which happened.
pub fn toggle_household(ui: &Rc<Ui>, playlist_id: i64) {
    let shared = ui.core.db.playlist_visibility(playlist_id) == "household";
    match ui.core.db.set_playlist_visibility(playlist_id, if shared { "private" } else { "household" }) {
        Ok(()) => {
            ui.core.toast(if shared { "Private again" } else { "Shared with your household" });
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
        }
        Err(err) => {
            crate::logger::error("database", &format!("playlist visibility failed: {err}"));
            ui.core.toast("Couldn't change who the playlist is shared with — the library database couldn't be written.");
        }
    }
}

/// What a queue started from this playlist is called on Home.
pub fn playlist_context(ui: &Rc<Ui>, playlist_id: i64) -> flaccy_shared::home::PlaybackContext {
    flaccy_shared::home::PlaybackContext {
        kind: flaccy_shared::home::ContextKind::Playlist,
        id: playlist_id.to_string(),
        title: ui.core.db.playlist_name(playlist_id).unwrap_or_default(),
        subtitle: String::new(),
    }
}

pub fn prompt_rename_playlist(ui: &Rc<Ui>, playlist_id: i64) {
    let current = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
    let dialog = adw::AlertDialog::builder()
        .heading("Rename Playlist")
        .body("Choose a new name.")
        .close_response("cancel")
        .default_response("rename")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("rename", "Rename");
    dialog.set_response_appearance("rename", adw::ResponseAppearance::Suggested);

    let entry = gtk::Entry::builder()
        .text(&current)
        .activates_default(true)
        .build();
    crate::ui::press::named(&entry, "Playlist name");
    dialog.set_extra_child(Some(&entry));

    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    dialog.connect_response(None, move |_, response| {
        if response != "rename" {
            return;
        }
        let name = entry.text().trim().to_string();
        if name.is_empty() {
            return;
        }
        match ui.core.db.rename_playlist(playlist_id, &name) {
            Ok(()) => {
                crate::logger::info(
                    "database",
                    &format!("renamed playlist {playlist_id} to '{name}'"),
                );
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("rename playlist failed: {err}"));
                ui.core.toast(&write_failure_message("rename", &current));
            }
        }
    });
    dialog.present(Some(&window));
}

pub fn confirm_delete_playlist(ui: &Rc<Ui>, playlist_id: i64) {
    let name = ui.core.db.playlist_name(playlist_id).unwrap_or_default();
    let dialog = adw::AlertDialog::builder()
        .heading("Delete Playlist?")
        .body(format!(
            "“{name}” will be removed. Your music files stay untouched."
        ))
        .close_response("cancel")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("delete", "Delete");
    dialog.set_response_appearance("delete", adw::ResponseAppearance::Destructive);
    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    dialog.connect_response(None, move |_, response| {
        if response == "delete" && delete_playlist_or_toast(&ui, playlist_id) {
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
        }
    });
    dialog.present(Some(&window));
}

fn attach_playlist_row_menu(
    ui: &Rc<Ui>,
    row: &gtk::ListBoxRow,
    playlist_id: i64,
    row_id: i64,
    track: &Track,
) {
    let gesture = gtk::GestureClick::builder()
        .button(gdk::BUTTON_SECONDARY)
        .build();
    let ui = Rc::clone(ui);
    let target = row.clone();
    let rel_path = track.rel_path.clone();
    gesture.connect_pressed(move |_, _, x, y| {
        let loved = ui
            .core
            .library
            .borrow()
            .track_by_rel_path(&rel_path)
            .map(|t| t.loved)
            .unwrap_or(false);
        let menu = context::track_menu(&rel_path, loved, ui.core.has_previous_version(&rel_path));
        let remove_section = gio::Menu::new();
        let remove_item = gio::MenuItem::new(Some("Remove from Playlist"), None);
        remove_item.set_action_and_target_value(
            Some("win.playlist-remove-row"),
            Some(&(playlist_id, row_id).to_variant()),
        );
        remove_section.append_item(&remove_item);
        menu.append_section(None, &remove_section);
        context::popup_menu_at(&target, &menu, x, y);
    });
    row.add_controller(gesture);
}


#[cfg(test)]
mod tests {
    use super::*;

    fn card(id: i64, name: &str, created_at: i64, tracks: usize, duration: f64) -> PlaylistCard {
        PlaylistCard {
            id,
            name: name.to_string(),
            name_key: name.to_lowercase(),
            created_at,
            tracks,
            duration,
            covers: Vec::new(),
            smart: false,
            folder_id: None,
        }
    }

    #[test]
    fn the_line_under_a_playlist_wraps_between_its_parts_only() {
        let mut card = card(1, "Road Trip", 0, 12, 60.0);
        assert_eq!(card.subtitle(), "12\u{a0}songs\u{a0}· 1\u{a0}min");
        card.smart = true;
        assert_eq!(card.subtitle(), "Smart\u{a0}· 12\u{a0}songs\u{a0}· 1\u{a0}min");
        card.tracks = 0;
        assert_eq!(card.subtitle(), "Smart\u{a0}· No\u{a0}songs\u{a0}match");
    }

    fn playlist_row(id: i64, name: &str, created_at: i64, folder_id: Option<i64>) -> PlaylistRow {
        PlaylistRow {
            id,
            name: name.to_string(),
            created_at,
            folder_id,
        }
    }

    fn folder_row(id: i64, name: &str, position: i64, created_at: i64) -> crate::db::PlaylistFolderRow {
        crate::db::PlaylistFolderRow {
            id,
            name: name.to_string(),
            position,
            created_at,
        }
    }

    fn names(cards: &[PlaylistCard]) -> Vec<&str> {
        cards.iter().map(|card| card.name.as_str()).collect()
    }

    #[test]
    fn span_reads_as_people_say_it() {
        assert_eq!(span_text(10.0), "1 min");
        assert_eq!(span_text(39.0 * 60.0), "39 min");
        assert_eq!(span_text(3600.0), "1 hr");
        assert_eq!(span_text(4.0 * 3600.0 + 41.0 * 60.0), "4 hr 41 min");
        assert_eq!(span_text(60.0 * 3600.0 + 20.0 * 60.0), "60 hr");
    }

    #[test]
    fn song_counts_pluralize() {
        assert_eq!(songs_text(1), "1 song");
        assert_eq!(songs_text(0), "0 songs");
        assert_eq!(songs_text(2), "2 songs");
    }

    #[test]
    fn sorts_order_by_their_key_with_name_as_tiebreak() {
        let mut cards = vec![
            card(1, "beta", 10, 5, 100.0),
            card(2, "Alpha", 30, 5, 400.0),
            card(3, "gamma", 20, 9, 400.0),
        ];
        sort_cards(&mut cards, PlaylistSort::Name);
        assert_eq!(names(&cards), ["Alpha", "beta", "gamma"]);
        sort_cards(&mut cards, PlaylistSort::RecentlyCreated);
        assert_eq!(names(&cards), ["Alpha", "gamma", "beta"]);
        sort_cards(&mut cards, PlaylistSort::MostSongs);
        assert_eq!(names(&cards), ["gamma", "Alpha", "beta"]);
        sort_cards(&mut cards, PlaylistSort::Longest);
        assert_eq!(names(&cards), ["Alpha", "gamma", "beta"]);
    }

    #[test]
    fn sort_ids_round_trip() {
        for sort in PlaylistSort::ALL {
            assert!(PlaylistSort::from_id(sort.id()) == sort);
        }
        assert!(PlaylistSort::from_id("nonsense") == PlaylistSort::Name);
    }

    #[test]
    fn covers_take_the_first_four_distinct_albums() {
        let albums = [
            ("A", "x"),
            ("A", "x"),
            ("B", "x"),
            ("C", "y"),
            ("D", "y"),
            ("E", "z"),
        ];
        let rels: Vec<String> = (0..albums.len()).map(|i| format!("t{i}")).collect();
        let album_of: HashMap<&str, (&str, &str)> = rels
            .iter()
            .map(String::as_str)
            .zip(albums.iter().copied())
            .collect();
        let covers = cover_albums(rels.iter().map(String::as_str), &album_of);
        assert_eq!(covers.len(), 4);
        assert_eq!(covers[0], ("A".to_string(), "x".to_string()));
        assert_eq!(covers[3], ("D".to_string(), "y".to_string()));
    }

    #[test]
    fn card_covers_take_only_the_first_album() {
        let albums = [("", "x"), ("A", "x"), ("A", "x"), ("B", "x"), ("C", "y")];
        let rels: Vec<String> = (0..albums.len()).map(|i| format!("t{i}")).collect();
        let album_of: HashMap<&str, (&str, &str)> = rels
            .iter()
            .map(String::as_str)
            .zip(albums.iter().copied())
            .collect();
        let covers = card_cover(rels.iter().map(String::as_str), &album_of);
        assert_eq!(covers, vec![("A".to_string(), "x".to_string())]);
    }

    fn song(rel: &str) -> Track {
        Track {
            id: 0,
            rel_path: rel.to_string(),
            title: rel.to_string(),
            artist: "artist".to_string(),
            album: "album".to_string(),
            album_artist: None,
            track_number: 1,
            duration: 60.0,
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

    fn library_of(albums: &[(&str, &[&str])]) -> Library {
        let albums: Vec<crate::library::Album> = albums
            .iter()
            .map(|(title, rels)| crate::library::Album {
                title: title.to_string(),
                artist: "artist".to_string(),
                year: None,
                genre: None,
                tracks: rels.iter().map(|rel| song(rel)).collect(),
            })
            .collect();
        Library {
            tracks: albums
                .iter()
                .flat_map(|album| album.tracks.iter().cloned())
                .collect(),
            albums,
            artists: Vec::new(),
            index: Default::default(),
        }
    }

    fn keys<'a>(rows: &'a [(i64, &'a str)]) -> Vec<RowKey<'a>> {
        rows.iter().map(|(id, rel)| (*id, *rel, 0)).collect()
    }

    fn plan(old: &[(i64, &str)], new: &[(i64, &str)]) -> (usize, usize) {
        let plan = plan_rows(&keys(old), &keys(new));
        (plan.prefix, plan.suffix)
    }

    #[test]
    fn identical_rows_all_stay() {
        let rows = [(1, "a"), (2, "b"), (3, "c")];
        assert_eq!(plan(&rows, &rows), (3, 0));
        assert_eq!(plan(&[], &[]), (0, 0));
    }

    #[test]
    fn an_appended_row_keeps_every_existing_one() {
        let old = [(1, "a"), (2, "b")];
        let new = [(1, "a"), (2, "b"), (3, "c")];
        assert_eq!(plan(&old, &new), (2, 0));
    }

    #[test]
    fn a_removed_row_in_the_middle_keeps_both_sides() {
        let old = [(1, "a"), (2, "b"), (3, "c"), (4, "d")];
        let new = [(1, "a"), (3, "c"), (4, "d")];
        assert_eq!(plan(&old, &new), (1, 2));
    }

    #[test]
    fn a_move_replaces_only_the_span_it_crosses() {
        let old = [(1, "a"), (2, "b"), (3, "c"), (4, "d"), (5, "e")];
        let new = [(1, "a"), (3, "c"), (4, "d"), (2, "b"), (5, "e")];
        assert_eq!(plan(&old, &new), (1, 1));
    }

    #[test]
    fn prefix_and_suffix_never_overlap() {
        let old = [(1, "a"), (2, "b")];
        let new = [(1, "a")];
        assert_eq!(plan(&old, &new), (1, 0));
        let old = [(7, "x"), (7, "x")];
        let new = [(7, "x")];
        let (prefix, suffix) = plan(&old, &new);
        assert!(prefix + suffix <= new.len());
    }

    #[test]
    fn a_row_that_now_shows_something_else_is_replaced() {
        let old: Vec<RowKey> = vec![(1, "a", 10), (2, "b", 20), (3, "c", 30)];
        let new: Vec<RowKey> = vec![(1, "a", 10), (2, "b", 21), (3, "c", 30)];
        let plan = plan_rows(&old, &new);
        assert_eq!((plan.prefix, plan.suffix), (1, 1));
    }

    #[test]
    fn only_wanted_songs_are_looked_up() {
        let library = library_of(&[("One", &["a", "b"]), ("Two", &["c", "d"])]);
        let wanted: HashSet<&str> = ["b", "c", "gone"].into_iter().collect();
        let found = tracks_among(&library, &wanted);
        let mut found_paths: Vec<&str> = found.keys().copied().collect();
        found_paths.sort();
        assert_eq!(found_paths, ["b", "c"]);
        let albums = album_index(&library, &wanted);
        assert_eq!(albums.get("b"), Some(&("One", "artist")));
        assert_eq!(albums.get("c"), Some(&("Two", "artist")));
        assert_eq!(albums.len(), 2);
    }

    #[test]
    fn cards_count_only_songs_the_library_still_has() {
        let library = library_of(&[("One", &["a", "b"]), ("Two", &["c"])]);
        let snapshot = PlaylistSnapshot {
            rows: vec![
                playlist_row(1, "Mix", 5, None),
                playlist_row(2, "Empty", 6, None),
            ],
            folders: Vec::new(),
            tracks: vec![
                (1, "a".to_string()),
                (1, "gone".to_string()),
                (1, "c".to_string()),
            ],
            smart: Vec::new(),
            plays: Default::default(),
        };
        let cards = load_cards_from(&snapshot, &library);
        assert_eq!(cards.len(), 2);
        assert_eq!(cards[0].tracks, 2);
        assert_eq!(cards[0].duration, 120.0);
        assert_eq!(cards[0].covers, vec![("One".to_string(), "artist".to_string())]);
        assert_eq!(cards[1].tracks, 0);
        assert!(cards[1].covers.is_empty());
    }

    #[test]
    fn the_playlist_digest_follows_names_and_songs() {
        let make = |name: &str, rels: &[&str]| PlaylistSnapshot {
            rows: vec![playlist_row(1, name, 5, None)],
            folders: Vec::new(),
            tracks: rels.iter().map(|rel| (1, rel.to_string())).collect(),
            smart: Vec::new(),
            plays: Default::default(),
        };
        let base = make("Mix", &["a", "b"]).digest();
        assert_eq!(base, make("Mix", &["a", "b"]).digest());
        assert_ne!(base, make("Mix 2", &["a", "b"]).digest());
        assert_ne!(base, make("Mix", &["b", "a"]).digest());
        assert_ne!(base, make("Mix", &["a"]).digest());

        let smart = |name: &str, plays: f64| {
            let mut snapshot = make("Mix", &["a", "b"]);
            snapshot.smart.push(crate::db::SmartPlaylist {
                id: 1,
                name: name.to_string(),
                rules: flaccy_shared::smart_playlist::SmartPlaylistRules {
                    conditions: vec![flaccy_shared::smart_playlist::SmartCondition {
                        number: Some(plays),
                        ..flaccy_shared::smart_playlist::SmartCondition::new(
                            flaccy_shared::smart_playlist::SmartField::Plays,
                            flaccy_shared::smart_playlist::SmartOperator::GreaterThan,
                        )
                    }],
                    ..Default::default()
                },
                created_at: 5,
            });
            snapshot.digest()
        };
        assert_ne!(base, smart("Top", 3.0));
        assert_eq!(smart("Top", 3.0), smart("Top", 3.0));
        assert_ne!(smart("Top", 3.0), smart("Top", 4.0));
        assert_ne!(smart("Top", 3.0), smart("Most", 3.0));
    }

    #[test]
    fn root_keeps_smart_and_unfiled_then_folder_cards_in_order() {
        let library = library_of(&[("One", &["a", "b"])]);
        let snapshot = PlaylistSnapshot {
            rows: vec![
                playlist_row(1, "Road Mix", 10, Some(10)),
                playlist_row(2, "Loose", 20, None),
                playlist_row(3, "Gym Mix", 30, Some(20)),
                playlist_row(4, "Orphan", 40, Some(99)),
            ],
            folders: vec![folder_row(20, "Gym", 1, 2), folder_row(10, "Road", 0, 1)],
            tracks: vec![(1, "a".to_string()), (2, "a".to_string()), (3, "a".to_string())],
            smart: Vec::new(),
            plays: Default::default(),
        };
        let plan = plan_grid(&snapshot, &library, PlaylistSort::Name, None, "");
        let names: Vec<&str> = plan.items.iter().map(GridItem::name).collect();
        assert_eq!(names, ["Loose", "Orphan", "Road", "Gym"]);
        let folder_counts: Vec<(i64, usize)> = plan
            .items
            .iter()
            .filter_map(|item| match item {
                GridItem::Folder(folder) => Some((folder.id, folder.count)),
                GridItem::Playlist(_) => None,
            })
            .collect();
        assert_eq!(folder_counts, [(10, 1), (20, 1)]);
        assert_eq!(plan.playlist_count, 4);
        assert!(plan.folder_title.is_none());
    }

    #[test]
    fn opening_a_folder_lists_its_playlists_and_falls_back_to_root_when_gone() {
        let library = library_of(&[("One", &["a", "b"])]);
        let snapshot = PlaylistSnapshot {
            rows: vec![
                playlist_row(1, "Road B", 10, Some(10)),
                playlist_row(2, "Road A", 20, Some(10)),
                playlist_row(3, "Loose", 30, None),
            ],
            folders: vec![folder_row(10, "Road", 0, 1)],
            tracks: vec![(1, "a".to_string()), (2, "a".to_string())],
            smart: Vec::new(),
            plays: Default::default(),
        };
        let opened = plan_grid(&snapshot, &library, PlaylistSort::Name, Some(10), "");
        let names: Vec<&str> = opened.items.iter().map(GridItem::name).collect();
        assert_eq!(names, ["Road A", "Road B"]);
        assert_eq!(opened.folder_title.as_deref(), Some("Road"));
        assert_eq!(opened.playlist_count, 2);

        let missing = plan_grid(&snapshot, &library, PlaylistSort::Name, Some(99), "");
        let names: Vec<&str> = missing.items.iter().map(GridItem::name).collect();
        assert_eq!(names, ["Loose", "Road"]);
        assert!(missing.folder_title.is_none());
    }
}
