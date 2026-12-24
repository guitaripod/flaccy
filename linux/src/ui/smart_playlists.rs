//! Smart playlists on Linux: the page that lists a smart playlist's songs, the
//! editor that writes its rules, and the actions its menus run. The rules and
//! the editor's form are `flaccy_shared::smart_playlist`, shared line for line
//! with the Apple clients; the songs are worked out from the loaded library
//! each time the page or the grid reads them, so they follow every play, love,
//! edit and import.

use crate::db::SmartPlaylist;
use crate::events::AppEvent;
use crate::library::{smart_library, Library, Track};
use crate::ui::mosaic::{AlbumRef, Mosaic};
use crate::ui::songs::MenuHandler;
use crate::ui::track_page::{Frame, PageMode, TableOptions, TrackTable};
use crate::ui::{context, Ui};
use adw::prelude::*;
use flaccy_shared::dotted_line::dots_kept;
use flaccy_shared::playlist_cover;
use flaccy_shared::smart_playlist::{
    FieldKind, Match, Problem, Shows, SmartCondition, SmartDateUnit, SmartField, SmartLimitUnit,
    SmartOperator, SmartPlaylistForm, SmartPlaylistRules, SmartSelection, SmartSong,
};
use gtk::{gio, glib, pango};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

const COVER_SIDE: i32 = 200;
const COVER_COMPACT_SIDE: i32 = 148;
const COVER_WIDE_SIDE: i32 = 288;
pub const SMART_ICON: &str = "flaccy-settings-symbolic";

fn now() -> i64 {
    chrono::Utc::now().timestamp()
}

/// Every smart playlist with the songs its rules pick from `library` now, the
/// library read once for all of them.
pub(crate) fn evaluate(
    library: &Library,
    plays: &crate::library::PlayStats,
    playlists: &[SmartPlaylist],
) -> Vec<Vec<Track>> {
    if playlists.is_empty() {
        return Vec::new();
    }
    let songs = smart_library(library, plays);
    let by_path = tracks_by_path(library);
    let now = now();
    playlists
        .iter()
        .map(|playlist| picked(&playlist.rules, &songs, &by_path, now))
        .collect()
}

fn tracks_by_path(library: &Library) -> HashMap<&str, &Track> {
    library
        .albums
        .iter()
        .flat_map(|album| album.tracks.iter())
        .map(|track| (track.rel_path.as_str(), track))
        .collect()
}

fn picked(rules: &SmartPlaylistRules, songs: &[SmartSong], by_path: &HashMap<&str, &Track>, now: i64) -> Vec<Track> {
    rules
        .songs(songs, now)
        .into_iter()
        .filter_map(|song| by_path.get(song.key.as_str()).map(|track| (*track).clone()))
        .collect()
}

/// The playlist and its songs now, or None once it is gone.
fn load(ui: &Rc<Ui>, id: i64) -> Option<(SmartPlaylist, Vec<Track>)> {
    let playlist = ui.core.db.smart_playlist(id).ok().flatten()?;
    let library = ui.core.library.borrow().clone();
    let tracks = crate::library::smart_songs(&library, &ui.core.db.play_stats(), &playlist.rules, now());
    Some((playlist, tracks))
}

/// The first distinct albums among `tracks`, as the playlist mosaic shows
/// them.
pub(crate) fn cover_albums(library: &Library, tracks: &[Track]) -> Vec<AlbumRef> {
    let mut album_of: HashMap<&str, (&str, &str)> = HashMap::new();
    for album in &library.albums {
        for track in &album.tracks {
            album_of.insert(track.rel_path.as_str(), (album.title.as_str(), album.artist.as_str()));
        }
    }
    let albums: Vec<AlbumRef> = tracks
        .iter()
        .filter_map(|track| album_of.get(track.rel_path.as_str()))
        .map(|(title, artist)| (title.to_string(), artist.to_string()))
        .collect();
    playlist_cover::mosaic_albums(&albums)
}

fn field_label(field: SmartField) -> &'static str {
    match field {
        SmartField::Title => "Title",
        SmartField::Artist => "Artist",
        SmartField::Album => "Album",
        SmartField::AlbumArtist => "Album Artist",
        SmartField::Genre => "Genre",
        SmartField::Year => "Year",
        SmartField::Plays => "Plays",
        SmartField::Duration => "Length",
        SmartField::DateAdded => "Date Added",
        SmartField::LastPlayed => "Last Played",
        SmartField::Loved => "Loved",
        SmartField::Lossless => "Lossless",
    }
}

fn operator_label(op: SmartOperator) -> &'static str {
    match op {
        SmartOperator::Contains => "contains",
        SmartOperator::DoesNotContain => "does not contain",
        SmartOperator::Is => "is",
        SmartOperator::IsNot => "is not",
        SmartOperator::BeginsWith => "begins with",
        SmartOperator::EndsWith => "ends with",
        SmartOperator::GreaterThan => "is greater than",
        SmartOperator::LessThan => "is less than",
        SmartOperator::Between => "is in the range",
        SmartOperator::InTheLast => "is in the last",
        SmartOperator::NotInTheLast => "is not in the last",
        SmartOperator::IsTrue => "yes",
        SmartOperator::IsFalse => "no",
    }
}

fn unit_label(unit: SmartDateUnit, count: i64) -> &'static str {
    match (unit, count == 1) {
        (SmartDateUnit::Days, true) => "day",
        (SmartDateUnit::Days, false) => "days",
        (SmartDateUnit::Weeks, true) => "week",
        (SmartDateUnit::Weeks, false) => "weeks",
        (SmartDateUnit::Months, true) => "month",
        (SmartDateUnit::Months, false) => "months",
    }
}

fn limit_unit_label(unit: SmartLimitUnit) -> &'static str {
    match unit {
        SmartLimitUnit::Songs => "songs",
        SmartLimitUnit::Minutes => "minutes",
        SmartLimitUnit::Hours => "hours",
    }
}

fn selection_label(selection: SmartSelection) -> &'static str {
    match selection {
        SmartSelection::Random => "Random",
        SmartSelection::Title => "Title",
        SmartSelection::Album => "Album",
        SmartSelection::Artist => "Artist",
        SmartSelection::MostPlayed => "Most Played",
        SmartSelection::LeastPlayed => "Least Played",
        SmartSelection::RecentlyAdded => "Most Recently Added",
        SmartSelection::RecentlyPlayed => "Most Recently Played",
        SmartSelection::LeastRecentlyPlayed => "Least Recently Played",
    }
}

fn whole(value: Option<f64>) -> i64 {
    value.unwrap_or(0.0) as i64
}

/// One rule as a phrase: "Artist contains “Björk”", "Year is 1990 to 1999",
/// "Date Added is in the last 2 weeks", "Loved".
fn condition_text(condition: &SmartCondition) -> String {
    let field = field_label(condition.field);
    let op = operator_label(condition.op);
    match condition.field.kind() {
        FieldKind::Text => {
            let text = condition.text.as_deref().unwrap_or("");
            match (condition.op, text.is_empty()) {
                (SmartOperator::Is, true) => format!("{field} is empty"),
                (SmartOperator::IsNot, true) => format!("{field} is not empty"),
                _ => format!("{field} {op} “{text}”"),
            }
        }
        FieldKind::Number => {
            let unit = if condition.field == SmartField::Duration { " min" } else { "" };
            let number = whole(condition.number);
            if condition.op == SmartOperator::Between {
                format!("{field} is {number} to {}{unit}", whole(condition.upper))
            } else {
                format!("{field} {op} {number}{unit}")
            }
        }
        FieldKind::Date => {
            let count = whole(condition.number);
            let unit = unit_label(condition.unit.unwrap_or(SmartDateUnit::Days), count);
            format!("{field} {op} {count} {unit}")
        }
        FieldKind::Flag => {
            if condition.op == SmartOperator::IsTrue {
                field.to_string()
            } else {
                format!("Not {}", field.to_lowercase())
            }
        }
    }
}

/// The rules as one line under the playlist's title.
pub(crate) fn rules_summary(rules: &SmartPlaylistRules) -> String {
    let joiner = if rules.match_ == Match::All { " and " } else { " or " };
    let mut text = if rules.conditions.is_empty() {
        "Every song".to_string()
    } else {
        rules.conditions.iter().map(condition_text).collect::<Vec<_>>().join(joiner)
    };
    if let Some(limit) = rules.limit {
        let unit = match (limit.unit, limit.count == 1) {
            (SmartLimitUnit::Songs, true) => "song",
            (SmartLimitUnit::Minutes, true) => "minute",
            (SmartLimitUnit::Hours, true) => "hour",
            (unit, false) => limit_unit_label(unit),
        };
        text.push_str(&format!(" · {} {unit}, {}", limit.count, selection_label(limit.by).to_lowercase()));
    }
    text
}

fn problem_text(problem: Problem) -> String {
    match problem {
        Problem::MissingName => "Name the playlist.".to_string(),
        Problem::MissingText { row } => format!("Rule {} needs some text.", row + 1),
        Problem::BadNumber { row } => format!("Rule {} needs a whole number.", row + 1),
        Problem::BadLimit => "The limit needs a number of 1 or more.".to_string(),
    }
}

fn songs_text(count: usize) -> String {
    if count == 1 {
        "1 song".to_string()
    } else {
        format!("{count} songs")
    }
}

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

pub(crate) fn size_text(tracks: &[Track]) -> String {
    if tracks.is_empty() {
        "No songs match".to_string()
    } else {
        let seconds: f64 = tracks.iter().map(|track| track.duration).sum();
        format!("{} · {}", songs_text(tracks.len()), span_text(seconds))
    }
}

fn item(label: &str, action: &str, id: i64) -> gio::MenuItem {
    let item = gio::MenuItem::new(Some(label), None);
    item.set_action_and_target_value(Some(action), Some(&id.to_variant()));
    item
}

/// The menu a smart playlist's card and page offer.
pub(crate) fn menu(id: i64) -> gio::Menu {
    let menu = gio::Menu::new();
    let play = gio::Menu::new();
    play.append_item(&item("Play", "win.smart-playlist-play", id));
    play.append_item(&item("Shuffle", "win.smart-playlist-shuffle", id));
    play.append_item(&item("Play Next", "win.smart-playlist-play-next", id));
    play.append_item(&item("Add to Queue", "win.smart-playlist-queue", id));
    menu.append_section(None, &play);
    let manage = gio::Menu::new();
    manage.append_item(&item("Edit Rules…", "win.smart-playlist-edit", id));
    manage.append_item(&item("Save as Playlist…", "win.smart-playlist-save", id));
    manage.append_item(&item("Delete", "win.smart-playlist-delete", id));
    menu.append_section(None, &manage);
    menu
}

pub fn play(ui: &Rc<Ui>, id: i64, shuffle: bool) {
    let Some((playlist, mut tracks)) = load(ui, id) else { return };
    if tracks.is_empty() {
        ui.core.toast(&format!("No songs match “{}” right now", playlist.name));
        return;
    }
    if shuffle {
        use rand::seq::SliceRandom;
        tracks.shuffle(&mut rand::rng());
    }
    ui.core.play_tracks_in(tracks, 0, None);
}

pub fn queue(ui: &Rc<Ui>, id: i64, next: bool) {
    let Some((playlist, tracks)) = load(ui, id) else { return };
    if tracks.is_empty() {
        ui.core.toast(&format!("No songs match “{}” right now", playlist.name));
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

/// Keeps what the rules pick now as an ordinary playlist the person can edit.
pub fn save_copy(ui: &Rc<Ui>, id: i64) {
    let Some((playlist, tracks)) = load(ui, id) else { return };
    let paths: Vec<String> = tracks.into_iter().map(|track| track.rel_path).collect();
    crate::ui::playlists::prompt_save_tracks(ui, &playlist.name, paths);
}

pub fn edit(ui: &Rc<Ui>, id: i64) {
    if let Some(playlist) = ui.core.db.smart_playlist(id).ok().flatten() {
        present_editor(ui, Some(playlist));
    }
}

pub fn confirm_delete(ui: &Rc<Ui>, id: i64) {
    let Some(playlist) = ui.core.db.smart_playlist(id).ok().flatten() else { return };
    let dialog = adw::AlertDialog::builder()
        .heading("Delete Smart Playlist?")
        .body(format!("“{}” and its rules will be deleted. Your songs stay in the library.", playlist.name))
        .close_response("cancel")
        .default_response("cancel")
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
        match ui.core.db.delete_smart_playlist(id) {
            Ok(()) => {
                crate::logger::info("database", &format!("deleted smart playlist {id}"));
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
            }
            Err(err) => {
                crate::logger::error("database", &format!("delete smart playlist failed: {err}"));
                ui.core.toast(&format!("Couldn’t delete “{}”", playlist.name));
            }
        }
    });
    dialog.present(Some(&window));
}

/// What the page redraws when the library or the rules change.
struct Page {
    ui: Rc<Ui>,
    id: i64,
    page: glib::WeakRef<adw::NavigationPage>,
    title: gtk::Label,
    rules: gtk::Label,
    info: gtk::Label,
    mosaic: Mosaic,
    side: Cell<i32>,
    play: gtk::Button,
    shuffle: gtk::Button,
    table: RefCell<Option<Rc<TrackTable>>>,
    stack: gtk::Stack,
    shown: RefCell<Vec<String>>,
    /// The hero follows the window for as long as somebody holds this.
    _frame: Rc<Frame>,
}

impl Page {
    fn refresh(self: &Rc<Self>) {
        let Some((playlist, tracks)) = load(&self.ui, self.id) else {
            if let Some(page) = self.page.upgrade() {
                if self.ui.nav.visible_page().as_ref() == Some(&page) {
                    self.ui.nav.pop();
                }
            }
            return;
        };
        if let Some(page) = self.page.upgrade() {
            page.set_title(&playlist.name);
        }
        self.title.set_label(&playlist.name);
        self.rules.set_label(&dots_kept(&rules_summary(&playlist.rules)));
        self.info.set_label(&dots_kept(&size_text(&tracks)));
        self.play.set_sensitive(!tracks.is_empty());
        self.shuffle.set_sensitive(!tracks.is_empty());
        let paths: Vec<String> = tracks.iter().map(|track| track.rel_path.clone()).collect();
        let library = self.ui.core.library.borrow().clone();
        self.mosaic.set_covers(&self.ui, &playlist.name, &cover_albums(&library, &tracks), None);
        if *self.shown.borrow() != paths || self.table.borrow().is_none() {
            *self.shown.borrow_mut() = paths;
            self.ensure_table().set_tracks(&numbered(&tracks));
        }
        self.stack.set_visible_child_name(if tracks.is_empty() { "empty" } else { "songs" });
    }

    fn ensure_table(self: &Rc<Self>) -> Rc<TrackTable> {
        if let Some(table) = self.table.borrow().as_ref() {
            return Rc::clone(table);
        }
        let menu: Rc<MenuHandler> = {
            let ui = Rc::clone(&self.ui);
            Rc::new(move |track: &Track, anchor: &gtk::Widget, x, y| {
                let menu = context::track_menu(
                    &track.rel_path,
                    track.loved,
                    ui.core.has_previous_version(&track.rel_path),
                );
                context::popup_menu_at(anchor, &menu, x, y);
            })
        };
        let ui = Rc::clone(&self.ui);
        let table = Rc::new(TrackTable::new(
            &self.ui,
            TableOptions {
                artists_vary: true,
                ..Default::default()
            },
            menu,
            move |tracks, index| ui.core.play_tracks_in(tracks, index, None),
            || {},
        ));
        self.stack.add_named(&table.widget, Some("songs"));
        *self.table.borrow_mut() = Some(Rc::clone(&table));
        table
    }

    fn set_side(&self, side: i32) {
        if self.side.replace(side) != side {
            self.mosaic.set_fixed_size(side);
        }
    }
}

/// The songs numbered by their place in the playlist, which is what the
/// table's first column shows and sorts by.
pub(crate) fn numbered(tracks: &[Track]) -> Vec<Track> {
    tracks
        .iter()
        .enumerate()
        .map(|(index, track)| {
            let mut track = track.clone();
            track.track_number = index as i32 + 1;
            track
        })
        .collect()
}

/// Opens a smart playlist's page: its cover, rules, size and songs, redrawn
/// whenever the library changes.
pub fn push_detail(ui: &Rc<Ui>, id: i64) {
    let Some((playlist, _)) = load(ui, id) else { return };

    let mosaic = Mosaic::new();
    mosaic.set_fixed_size(COVER_SIDE);
    let cover = mosaic.widget().clone();
    cover.add_css_class("cover-large");
    cover.set_halign(gtk::Align::Start);
    cover.set_valign(gtk::Align::Start);

    let eyebrow_icon = gtk::Image::from_icon_name(SMART_ICON);
    eyebrow_icon.add_css_class("playlist-eyebrow");
    let eyebrow_label = gtk::Label::builder().label("Smart Playlist").xalign(0.0).build();
    eyebrow_label.add_css_class("playlist-eyebrow");
    let eyebrow = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(6)
        .build();
    eyebrow.append(&eyebrow_icon);
    eyebrow.append(&eyebrow_label);

    let title = gtk::Label::builder()
        .label(&playlist.name)
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(pango::WrapMode::WordChar)
        .build();
    title.add_css_class("title-1");
    let rules = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(pango::WrapMode::WordChar)
        .build();
    rules.add_css_class("smart-rules");
    let info = gtk::Label::builder().xalign(0.0).wrap(true).build();
    info.add_css_class("dim");
    info.add_css_class("caption");

    let play = gtk::Button::builder().label("Play").build();
    play.add_css_class("pill");
    play.add_css_class("suggested-action");
    play.set_action_name(Some("win.smart-playlist-play"));
    play.set_action_target_value(Some(&id.to_variant()));
    let shuffle = gtk::Button::builder().label("Shuffle").build();
    shuffle.add_css_class("pill");
    shuffle.set_action_name(Some("win.smart-playlist-shuffle"));
    shuffle.set_action_target_value(Some(&id.to_variant()));
    let edit = gtk::Button::builder().label("Edit Rules").build();
    edit.add_css_class("pill");
    edit.set_action_name(Some("win.smart-playlist-edit"));
    edit.set_action_target_value(Some(&id.to_variant()));
    let more = gtk::MenuButton::builder()
        .icon_name("flaccy-more-symbolic")
        .tooltip_text("More")
        .valign(gtk::Align::Center)
        .menu_model(&menu(id))
        .build();
    more.add_css_class("circular");
    let buttons = adw::WrapBox::builder().child_spacing(10).line_spacing(10).margin_top(12).build();
    buttons.append(&play);
    buttons.append(&shuffle);
    buttons.append(&edit);
    buttons.append(&more);

    let meta = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(6)
        .valign(gtk::Align::Center)
        .hexpand(true)
        .build();
    meta.append(&eyebrow);
    meta.append(&title);
    meta.append(&rules);
    meta.append(&info);
    meta.append(&buttons);

    let header = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(24)
        .build();
    header.add_css_class("album-detail-header");
    header.append(&cover);
    header.append(&meta);

    let empty = adw::StatusPage::builder()
        .icon_name(SMART_ICON)
        .title("No Songs Match")
        .description("Songs that match the rules appear here as soon as the library has them.")
        .build();
    empty.add_css_class("compact");
    let stack = gtk::Stack::new();
    stack.set_hhomogeneous(false);
    stack.set_vhomogeneous(false);
    stack.add_named(&empty, Some("empty"));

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
    frame.body.append(&stack);

    let nav_page = adw::NavigationPage::builder()
        .title(&playlist.name)
        .child(&frame.root)
        .build();
    let page = Rc::new(Page {
        ui: Rc::clone(ui),
        id,
        page: nav_page.downgrade(),
        title,
        rules,
        info,
        mosaic,
        side: Cell::new(COVER_SIDE),
        play,
        shuffle,
        table: RefCell::new(None),
        stack,
        shown: RefCell::new(Vec::new()),
        _frame: frame,
    });
    *state.borrow_mut() = Some(Rc::downgrade(&page));
    page.refresh();
    {
        let page = Rc::clone(&page);
        ui.core.hub.subscribe_widget(&nav_page, move |_, event| {
            if matches!(
                event,
                AppEvent::LibraryReloaded
                    | AppEvent::LovedChanged { .. }
                    | AppEvent::ScrobbleRecorded
                    | AppEvent::HistorySynced { .. }
            ) {
                page.refresh();
            }
        });
    }
    crate::logger::info("library", &format!("opened smart playlist {id}"));
    ui.nav.push(&nav_page);
}

/// The editor's widgets that outlive one rebuild of the rule rows.
struct Editor {
    ui: Rc<Ui>,
    form: RefCell<SmartPlaylistForm>,
    existing: Option<i64>,
    library: Vec<SmartSong>,
    rows: gtk::ListBox,
    match_row: gtk::Box,
    status: gtk::Label,
    save: gtk::Button,
}

impl Editor {
    /// Redraws the status line and the Save button from the form: the first
    /// problem, or how many songs the rules pick now.
    fn update(&self) {
        let form = self.form.borrow();
        self.match_row.set_visible(form.rows().len() > 1);
        let mut named = form.clone();
        if named.cleaned_name().is_empty() {
            named.name = "-".into();
        }
        match named.problem() {
            Some(problem) => {
                self.status.set_label(&problem_text(problem));
                self.status.add_css_class("error");
                self.save.set_sensitive(false);
            }
            None => {
                let rules = named.rules(0).unwrap_or_default();
                let picked = rules.songs(&self.library, now());
                let seconds: f64 = picked.iter().map(|song| song.duration).sum();
                self.status.set_label(&if picked.is_empty() {
                    "No songs match right now".to_string()
                } else {
                    format!("{} match · {}", songs_text(picked.len()), span_text(seconds))
                });
                self.status.remove_css_class("error");
                self.save.set_sensitive(form.problem().is_none());
            }
        }
    }

    /// Rebuilds every rule row from the form, after a rule is added, removed
    /// or changes what it asks for.
    fn rebuild(self: &Rc<Self>) {
        while let Some(child) = self.rows.first_child() {
            self.rows.remove(&child);
        }
        let rows: Vec<_> = self.form.borrow().rows().to_vec();
        let removable = self.form.borrow().can_remove_rows();
        for row in rows {
            self.rows.append(&self.rule_row(&row, removable));
        }
        self.update();
    }

    fn rule_row(self: &Rc<Self>, row: &flaccy_shared::smart_playlist::Row, removable: bool) -> gtk::ListBoxRow {
        let id = row.id;
        let line = adw::WrapBox::builder().child_spacing(8).line_spacing(8).hexpand(true).build();

        let fields: Vec<&str> = SmartField::ALL.iter().map(|field| field_label(*field)).collect();
        let field = gtk::DropDown::from_strings(&fields);
        field.set_selected(SmartField::ALL.iter().position(|f| *f == row.field).unwrap_or(0) as u32);
        field.set_tooltip_text(Some("What the rule looks at"));
        {
            let editor = Rc::downgrade(self);
            field.connect_selected_notify(move |dropdown| {
                let Some(editor) = editor.upgrade() else { return };
                let chosen = SmartField::ALL[(dropdown.selected() as usize).min(SmartField::ALL.len() - 1)];
                editor.form.borrow_mut().set_field(chosen, id);
                let editor = Rc::clone(&editor);
                glib::idle_add_local_once(move || editor.rebuild());
            });
        }
        line.append(&field);

        let operators = row.field.operators();
        let labels: Vec<&str> = operators.iter().map(|op| operator_label(*op)).collect();
        let op = gtk::DropDown::from_strings(&labels);
        op.set_selected(operators.iter().position(|o| *o == row.op).unwrap_or(0) as u32);
        op.set_tooltip_text(Some("How the rule compares"));
        {
            let editor = Rc::downgrade(self);
            let operators = operators.to_vec();
            op.connect_selected_notify(move |dropdown| {
                let Some(editor) = editor.upgrade() else { return };
                let chosen = operators[(dropdown.selected() as usize).min(operators.len() - 1)];
                let before = editor.form.borrow().rows().iter().find(|r| r.id == id).map(|r| r.shows());
                editor.form.borrow_mut().set_operator(chosen, id);
                let after = editor.form.borrow().rows().iter().find(|r| r.id == id).map(|r| r.shows());
                if before != after {
                    let editor = Rc::clone(&editor);
                    glib::idle_add_local_once(move || editor.rebuild());
                } else {
                    editor.update();
                }
            });
        }
        line.append(&op);

        let entry = |text: &str, chars: i32, placeholder: &str| {
            gtk::Entry::builder()
                .text(text)
                .width_chars(chars)
                .max_width_chars(chars)
                .placeholder_text(placeholder)
                .hexpand(chars > 8)
                .build()
        };
        match row.shows() {
            Shows::Text => {
                let value = entry(&row.text, 14, "Text");
                crate::ui::press::named(&value, field_label(row.field));
                let editor = Rc::downgrade(self);
                value.connect_changed(move |entry| {
                    if let Some(editor) = editor.upgrade() {
                        editor.form.borrow_mut().set_text(&entry.text(), id);
                        editor.update();
                    }
                });
                line.append(&value);
            }
            Shows::Number | Shows::Range | Shows::Period => {
                let value = entry(&row.number, 6, "0");
                crate::ui::press::named(&value, field_label(row.field));
                value.set_input_purpose(gtk::InputPurpose::Digits);
                {
                    let editor = Rc::downgrade(self);
                    value.connect_changed(move |entry| {
                        if let Some(editor) = editor.upgrade() {
                            editor.form.borrow_mut().set_number(&entry.text(), id);
                            editor.update();
                        }
                    });
                }
                line.append(&value);
                if row.shows() == Shows::Range {
                    let to = gtk::Label::new(Some("to"));
                    to.add_css_class("dim");
                    line.append(&to);
                    let upper = entry(&row.upper, 6, "0");
                    crate::ui::press::named(&upper, &format!("{}, at most", field_label(row.field)));
                    upper.set_input_purpose(gtk::InputPurpose::Digits);
                    let editor = Rc::downgrade(self);
                    upper.connect_changed(move |entry| {
                        if let Some(editor) = editor.upgrade() {
                            editor.form.borrow_mut().set_upper(&entry.text(), id);
                            editor.update();
                        }
                    });
                    line.append(&upper);
                }
                if row.field == SmartField::Duration {
                    let minutes = gtk::Label::new(Some("min"));
                    minutes.add_css_class("dim");
                    line.append(&minutes);
                }
                if row.shows() == Shows::Period {
                    let units: Vec<&str> = SmartDateUnit::ALL.iter().map(|unit| unit_label(*unit, 2)).collect();
                    let unit = gtk::DropDown::from_strings(&units);
                    unit.set_selected(SmartDateUnit::ALL.iter().position(|u| *u == row.unit).unwrap_or(0) as u32);
                    let editor = Rc::downgrade(self);
                    unit.connect_selected_notify(move |dropdown| {
                        if let Some(editor) = editor.upgrade() {
                            let chosen = SmartDateUnit::ALL[(dropdown.selected() as usize).min(2)];
                            editor.form.borrow_mut().set_unit(chosen, id);
                            editor.update();
                        }
                    });
                    line.append(&unit);
                }
            }
            Shows::Nothing => {}
        }

        let remove = gtk::Button::from_icon_name("flaccy-remove-symbolic");
        remove.add_css_class("flat");
        remove.add_css_class("circular");
        remove.set_tooltip_text(Some("Remove Rule"));
        remove.set_valign(gtk::Align::Center);
        remove.set_sensitive(removable);
        {
            let editor = Rc::downgrade(self);
            remove.connect_clicked(move |_| {
                let Some(editor) = editor.upgrade() else { return };
                editor.form.borrow_mut().remove_row(id);
                let editor = Rc::clone(&editor);
                glib::idle_add_local_once(move || editor.rebuild());
            });
        }
        let content = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(8)
            .margin_top(8)
            .margin_bottom(8)
            .margin_start(10)
            .margin_end(8)
            .build();
        content.append(&line);
        content.append(&remove);

        let list_row =
            gtk::ListBoxRow::builder().activatable(false).selectable(false).focusable(false).child(&content).build();
        list_row.add_css_class("smart-rule");
        list_row
    }

    fn save(self: &Rc<Self>, dialog: &adw::Dialog) {
        let form = self.form.borrow().clone();
        let Some(rules) = form.rules(rand::random()) else { return };
        let name = form.cleaned_name();
        let result = match self.existing {
            Some(id) => self.ui.core.db.update_smart_playlist(id, &name, &rules).map(|()| id),
            None => self.ui.core.db.create_smart_playlist(&name, &rules),
        };
        match result {
            Ok(id) => {
                crate::logger::info("database", &format!("saved smart playlist {id} '{name}': {}", rules.encoded()));
                dialog.close();
                self.ui.core.hub.emit(&AppEvent::LibraryReloaded);
                if self.existing.is_none() {
                    push_detail(&self.ui, id);
                }
            }
            Err(err) => {
                crate::logger::error("database", &format!("save smart playlist failed: {err}"));
                self.ui.core.toast(&format!("Couldn’t save “{name}”"));
            }
        }
    }
}

/// The smart playlist editor: a name, all or any of a list of rules, an
/// optional limit, and a live count of the songs the rules pick.
pub fn present_editor(ui: &Rc<Ui>, existing: Option<SmartPlaylist>) {
    open_editor(ui, existing, None);
}

/// Opens the editor on `existing`, or on `start` when given (the demo's
/// prepared rules), and hands back its state and dialog.
fn open_editor(
    ui: &Rc<Ui>,
    existing: Option<SmartPlaylist>,
    start: Option<SmartPlaylistForm>,
) -> (Rc<Editor>, adw::Dialog) {
    let form = match (&existing, start) {
        (_, Some(form)) => form,
        (Some(playlist), None) => SmartPlaylistForm::new(&playlist.name, Some(&playlist.rules)),
        (None, None) => SmartPlaylistForm::new("", None),
    };
    let library = smart_library(&ui.core.library.borrow(), &ui.core.db.play_stats());

    let name = adw::EntryRow::builder().title("Name").text(&form.name).build();
    let name_group = adw::PreferencesGroup::new();
    name_group.add(&name);

    let match_dropdown = gtk::DropDown::from_strings(&["all", "any"]);
    match_dropdown.set_selected(if form.match_ == Match::Any { 1 } else { 0 });
    let match_row = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(8)
        .build();
    let match_lead = gtk::Label::new(Some("Match"));
    let match_tail = gtk::Label::new(Some("of the following rules"));
    match_row.append(&match_lead);
    match_row.append(&match_dropdown);
    match_row.append(&match_tail);

    let rows = gtk::ListBox::builder().selection_mode(gtk::SelectionMode::None).build();
    rows.add_css_class("boxed-list");
    let add = gtk::Button::builder()
        .child(&adw::ButtonContent::builder().icon_name("flaccy-add-symbolic").label("Add Rule").build())
        .halign(gtk::Align::Start)
        .build();
    add.add_css_class("flat");
    let rules_box = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(10).build();
    let rules_title = gtk::Label::builder().label("Rules").xalign(0.0).build();
    rules_title.add_css_class("heading");
    rules_box.append(&rules_title);
    rules_box.append(&match_row);
    rules_box.append(&rows);
    rules_box.append(&add);

    let limit = adw::ExpanderRow::builder()
        .title("Limit")
        .subtitle("Keep only some of the songs that match")
        .show_enable_switch(true)
        .enable_expansion(form.limited)
        .expanded(form.limited)
        .build();
    crate::ui::press::named_by_title(&limit);
    let count = gtk::Entry::builder()
        .text(&form.limit_count)
        .width_chars(5)
        .max_width_chars(5)
        .valign(gtk::Align::Center)
        .input_purpose(gtk::InputPurpose::Digits)
        .build();
    crate::ui::press::named(&count, "How much to keep");
    let limit_units: Vec<&str> = SmartLimitUnit::ALL.iter().map(|unit| limit_unit_label(*unit)).collect();
    let unit = gtk::DropDown::from_strings(&limit_units);
    unit.set_valign(gtk::Align::Center);
    unit.set_selected(SmartLimitUnit::ALL.iter().position(|u| *u == form.limit_unit).unwrap_or(0) as u32);
    let selections: Vec<&str> = SmartSelection::ALL.iter().map(|s| selection_label(*s)).collect();
    let by = gtk::DropDown::from_strings(&selections);
    by.set_valign(gtk::Align::Center);
    by.set_selected(SmartSelection::ALL.iter().position(|s| *s == form.limit_by).unwrap_or(0) as u32);
    let amount_row = adw::ActionRow::builder().title("Keep").build();
    amount_row.add_suffix(&count);
    amount_row.add_suffix(&unit);
    let by_row = adw::ActionRow::builder().title("Picked by").build();
    by_row.add_suffix(&by);
    limit.add_row(&amount_row);
    limit.add_row(&by_row);
    let limit_group = adw::PreferencesGroup::new();
    limit_group.add(&limit);

    let status = gtk::Label::builder().xalign(0.0).wrap(true).build();
    status.add_css_class("dim");

    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(22)
        .margin_top(18)
        .margin_bottom(24)
        .margin_start(18)
        .margin_end(18)
        .build();
    content.append(&name_group);
    content.append(&rules_box);
    content.append(&limit_group);
    status.set_margin_top(10);
    status.set_margin_bottom(12);
    status.set_margin_start(24);
    status.set_margin_end(24);
    let clamp = adw::Clamp::builder().maximum_size(760).child(&content).build();
    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .propagate_natural_height(true)
        .child(&clamp)
        .build();

    let cancel = gtk::Button::with_label("Cancel");
    let save = gtk::Button::with_label(if existing.is_some() { "Save" } else { "Create" });
    save.add_css_class("suggested-action");
    let header = adw::HeaderBar::builder()
        .show_start_title_buttons(false)
        .show_end_title_buttons(false)
        .build();
    header.pack_start(&cancel);
    header.pack_end(&save);
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&header);
    toolbar.set_content(Some(&scroll));
    toolbar.add_bottom_bar(&status);

    let dialog = adw::Dialog::builder()
        .title(if existing.is_some() { "Edit Smart Playlist" } else { "New Smart Playlist" })
        .content_width(720)
        .content_height(620)
        .child(&toolbar)
        .build();

    let editor = Rc::new(Editor {
        ui: Rc::clone(ui),
        form: RefCell::new(form),
        existing: existing.as_ref().map(|playlist| playlist.id),
        library,
        rows,
        match_row,
        status,
        save: save.clone(),
    });
    editor.rebuild();

    {
        let editor = Rc::clone(&editor);
        name.connect_changed(move |row| {
            editor.form.borrow_mut().name = row.text().to_string();
            editor.update();
        });
    }
    {
        let editor = Rc::clone(&editor);
        match_dropdown.connect_selected_notify(move |dropdown| {
            editor.form.borrow_mut().match_ = if dropdown.selected() == 1 { Match::Any } else { Match::All };
            editor.update();
        });
    }
    {
        let editor = Rc::clone(&editor);
        add.connect_clicked(move |_| {
            editor.form.borrow_mut().add_row();
            editor.rebuild();
        });
    }
    {
        let editor = Rc::clone(&editor);
        limit.connect_enable_expansion_notify(move |row| {
            editor.form.borrow_mut().limited = row.enables_expansion();
            if row.enables_expansion() {
                row.set_expanded(true);
            }
            editor.update();
        });
    }
    {
        let editor = Rc::clone(&editor);
        count.connect_changed(move |entry| {
            editor.form.borrow_mut().limit_count = entry.text().to_string();
            editor.update();
        });
    }
    {
        let editor = Rc::clone(&editor);
        unit.connect_selected_notify(move |dropdown| {
            editor.form.borrow_mut().limit_unit = SmartLimitUnit::ALL[(dropdown.selected() as usize).min(2)];
            editor.update();
        });
    }
    {
        let editor = Rc::clone(&editor);
        by.connect_selected_notify(move |dropdown| {
            let last = SmartSelection::ALL.len() - 1;
            editor.form.borrow_mut().limit_by = SmartSelection::ALL[(dropdown.selected() as usize).min(last)];
            editor.update();
        });
    }
    {
        let dialog = dialog.downgrade();
        cancel.connect_clicked(move |_| {
            if let Some(dialog) = dialog.upgrade() {
                dialog.close();
            }
        });
    }
    {
        let editor = Rc::clone(&editor);
        let dialog_weak = dialog.downgrade();
        save.connect_clicked(move |_| {
            if let Some(dialog) = dialog_weak.upgrade() {
                editor.save(&dialog);
            }
        });
    }
    dialog.set_default_widget(Some(&save));
    dialog.present(Some(&ui.window));
    name.grab_focus();
    (editor, dialog)
}

/// `FLACCY_DEMO_SMART=editor|page|drill`: opens the editor on prepared rules,
/// opens a smart playlist's page (making "Recent Favorites" when there is
/// none), or proves the whole path and logs SMART PLAYLIST DRILL PASSED.
pub fn demo(ui: &Rc<Ui>, mode: &str) {
    match mode {
        "editor" => {
            let mut form = SmartPlaylistForm::new("Late Night Favorites", None);
            let first = form.rows()[0].id;
            form.set_field(SmartField::DateAdded, first);
            form.set_number("2", first);
            form.set_unit(SmartDateUnit::Months, first);
            let second = form.add_row();
            form.set_field(SmartField::Artist, second);
            form.set_operator(SmartOperator::DoesNotContain, second);
            form.set_text("Hollowmen", second);
            let third = form.add_row();
            form.set_field(SmartField::Duration, third);
            form.set_operator(SmartOperator::LessThan, third);
            form.set_number("10", third);
            form.limited = true;
            form.limit_count = "12".into();
            form.limit_by = SmartSelection::MostPlayed;
            open_editor(ui, None, Some(form));
        }
        "page" => {
            let existing = ui.core.db.smart_playlists().unwrap_or_default();
            let id = match existing.first() {
                Some(playlist) => playlist.id,
                None => {
                    let rules = SmartPlaylistRules {
                        conditions: vec![SmartCondition {
                            number: Some(1.0),
                            unit: Some(SmartDateUnit::Months),
                            ..SmartCondition::new(SmartField::DateAdded, SmartOperator::InTheLast)
                        }],
                        limit: Some(flaccy_shared::smart_playlist::SmartLimit {
                            count: 12,
                            unit: SmartLimitUnit::Songs,
                            by: SmartSelection::RecentlyAdded,
                        }),
                        ..Default::default()
                    };
                    match ui.core.db.create_smart_playlist("Recent Favorites", &rules) {
                        Ok(id) => id,
                        Err(err) => {
                            crate::logger::error("library", &format!("smart demo failed: {err}"));
                            return;
                        }
                    }
                }
            };
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
            push_detail(ui, id);
        }
        "drill" => drill::run(ui),
        "grid" => {
            if ui.core.db.smart_playlists().unwrap_or_default().is_empty() {
                demo(ui, "page");
                ui.nav.pop();
            }
        }
        _ => present_editor(ui, None),
    }
}

mod drill {
    use super::*;
    use std::time::Duration;

    fn check(failures: &Cell<u32>, passed: bool, what: &str) {
        if passed {
            crate::logger::info("library", &format!("SmartPlaylistDrill PASS: {what}"));
        } else {
            failures.set(failures.get() + 1);
            crate::logger::error("library", &format!("SmartPlaylistDrill FAIL: {what}"));
        }
    }

    fn visible_title(ui: &Rc<Ui>) -> String {
        ui.nav.visible_page().map(|page| page.title().to_string()).unwrap_or_default()
    }

    /// Dates two albums 2024 the way Get Info does, makes "Drill 2024" (Year
    /// is 2024) through the editor's own save, checks its page and songs
    /// against the library, narrows it to loved songs, plays it, deletes it
    /// and checks the page goes.
    pub fn run(ui: &Rc<Ui>) {
        let failures = Rc::new(Cell::new(0));
        let library = ui.core.library.borrow().clone();
        let dated: Vec<_> = library.albums.iter().take(2).cloned().collect();
        let mut expected: Vec<String> = Vec::new();
        for album in &dated {
            let ids: Vec<i64> = album.tracks.iter().map(|track| track.id).collect();
            let _ = ui.core.db.set_album_details(&ids, &album.title, &album.artist, Some(Some("2024")), None);
            expected.extend(album.tracks.iter().map(|track| track.rel_path.clone()));
        }
        check(&failures, expected.len() >= 2, &format!("two albums dated 2024 hold {} songs", expected.len()));
        ui.core.reload_library();
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(Duration::from_millis(1500), move || saves(&ui, failures, expected, dated));
    }

    fn saves(ui: &Rc<Ui>, failures: Rc<Cell<u32>>, expected: Vec<String>, dated: Vec<crate::library::Album>) {
        let mut form = SmartPlaylistForm::new("Drill 2024", None);
        let row = form.rows()[0].id;
        form.set_field(SmartField::Year, row);
        form.set_number("2024", row);
        let (editor, dialog) = open_editor(ui, None, Some(form));
        editor.rebuild();
        let status = editor.status.label().to_string();
        check(
            &failures,
            status.starts_with(&format!("{} match", songs_text(expected.len()))),
            &format!("the editor counts the matches before saving: {status}"),
        );
        check(&failures, editor.save.is_sensitive(), "the editor can save");
        editor.save(&dialog);

        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(Duration::from_millis(600), move || {
            let Some(playlist) = ui.core.db.smart_playlists().unwrap_or_default().into_iter().find(|p| p.name == "Drill 2024") else {
                check(&failures, false, "the save stored the playlist");
                return finish(&failures);
            };
            let id = playlist.id;
            check(&failures, visible_title(&ui) == "Drill 2024", "the save opened the playlist's page");
            let songs: Vec<String> = load(&ui, id).map(|(_, tracks)| tracks.into_iter().map(|t| t.rel_path).collect()).unwrap_or_default();
            let mut sorted_songs = songs.clone();
            sorted_songs.sort();
            let mut sorted_expected = expected.clone();
            sorted_expected.sort();
            check(&failures, sorted_songs == sorted_expected, "the page lists exactly the 2024 songs");
            let Some(favorite) = songs.first().cloned() else {
                return finish(&failures);
            };

            ui.core.toggle_love(&favorite);
            let mut rules = playlist.rules.clone();
            rules.conditions.push(SmartCondition::new(SmartField::Loved, SmartOperator::IsTrue));
            let _ = ui.core.db.update_smart_playlist(id, "Drill Loved", &rules);
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
            let ui = Rc::clone(&ui);
            glib::timeout_add_local_once(Duration::from_millis(500), move || {
                let narrowed: Vec<String> = load(&ui, id).map(|(_, tracks)| tracks.into_iter().map(|t| t.rel_path).collect()).unwrap_or_default();
                check(&failures, narrowed == vec![favorite.clone()], "a love narrows the playlist to that song");
                check(&failures, visible_title(&ui) == "Drill Loved", "the page took the new name");

                let _ = ui.core.db.increment_play_count(&favorite);
                let mut most = rules.clone();
                most.conditions = vec![SmartCondition { number: Some(0.0), ..SmartCondition::new(SmartField::Plays, SmartOperator::GreaterThan) }];
                let picked: Vec<String> = crate::library::smart_songs(&ui.core.library.borrow(), &ui.core.db.play_stats(), &most, now())
                    .into_iter()
                    .map(|track| track.rel_path)
                    .collect();
                check(&failures, picked.contains(&favorite), "a play counts before the library reloads");

                play(&ui, id, false);
                let playing = ui.core.player.current_track().map(|track| track.rel_path);
                check(&failures, playing.as_deref() == Some(favorite.as_str()), "Play starts the playlist's song");
                ui.core.player.stop();

                let _ = ui.core.db.delete_smart_playlist(id);
                ui.core.hub.emit(&AppEvent::LibraryReloaded);
                ui.core.toggle_love(&favorite);
                for album in &dated {
                    let ids: Vec<i64> = album.tracks.iter().map(|track| track.id).collect();
                    let _ = ui.core.db.set_album_details(&ids, &album.title, &album.artist, Some(None), None);
                }
                let ui = Rc::clone(&ui);
                glib::timeout_add_local_once(Duration::from_millis(400), move || {
                    check(&failures, visible_title(&ui) != "Drill Loved", "deleting the playlist closes its page");
                    check(&failures, ui.core.db.smart_playlists().unwrap_or_default().is_empty(), "the playlist is gone");
                    finish(&failures);
                });
            });
        });
    }

    fn finish(failures: &Cell<u32>) {
        if failures.get() == 0 {
            crate::logger::info("library", "SMART PLAYLIST DRILL PASSED");
        } else {
            crate::logger::error("library", &format!("SMART PLAYLIST DRILL FAILED: {} checks", failures.get()));
        }
    }
}
