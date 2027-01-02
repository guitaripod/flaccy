use crate::config::{self, Session};
use crate::events::AppEvent;
use crate::history_sync::group_thousands;
use crate::lastfm::{self, LastFmClient, SessionRefusal};
use crate::meaning;
use crate::musicvideo;
use crate::ui::{press, ui_scale, Ui};
use adw::prelude::*;
use flaccy_shared::dotted_line::dots_kept;
use flaccy_shared::enrichment_job::{copy as job_copy, Activity, JobProgress, Scope};
use flaccy_shared::library_debut::copy as debut_copy;
use gtk::gio;
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// The Preferences dialog as its pages know it: somewhere to push a page of
/// their own, and a way to close it.
#[derive(Clone)]
pub struct PrefsDialog {
    dialog: adw::Dialog,
    pages: adw::NavigationView,
}

pub struct WeakPrefsDialog {
    dialog: glib::WeakRef<adw::Dialog>,
    pages: glib::WeakRef<adw::NavigationView>,
}

impl PrefsDialog {
    pub fn downgrade(&self) -> WeakPrefsDialog {
        WeakPrefsDialog {
            dialog: self.dialog.downgrade(),
            pages: self.pages.downgrade(),
        }
    }

    pub fn push_subpage(&self, page: &adw::NavigationPage) {
        self.pages.push(page);
    }

    pub fn close(&self) {
        self.dialog.close();
    }
}

impl WeakPrefsDialog {
    pub fn upgrade(&self) -> Option<PrefsDialog> {
        Some(PrefsDialog {
            dialog: self.dialog.upgrade()?,
            pages: self.pages.upgrade()?,
        })
    }
}

/// The pages a button elsewhere in the window opens by name.
pub const LIBRARY_PAGE: &str = "library";
pub const SERVERS_PAGE: &str = "servers";

/// One entry of the Preferences sidebar and the page it opens.
struct Section {
    id: &'static str,
    title: &'static str,
    icon: &'static str,
    tint: &'static str,
    page: adw::PreferencesPage,
}

fn section(
    id: &'static str,
    title: &'static str,
    icon: &'static str,
    tint: &'static str,
    groups: Vec<adw::PreferencesGroup>,
) -> Section {
    let page = adw::PreferencesPage::new();
    for group in &groups {
        if group.title() == title {
            group.set_title("");
        }
        page.add(group);
    }
    Section {
        id,
        title,
        icon,
        tint,
        page,
    }
}

/// Every page of Preferences in sidebar order. Pages for features this build
/// or this computer lacks are left out.
fn sections(ui: &Rc<Ui>, dialog: &PrefsDialog) -> Vec<Section> {
    let mut sections = vec![
        section(
            "general",
            "General",
            "flaccy-settings-symbolic",
            "sound-tint-gray",
            vec![hero_group(ui), startup_group(ui), playback_group(ui)],
        ),
        section(
            "appearance",
            "Appearance",
            "flaccy-appearance-symbolic",
            "sound-tint-blue",
            crate::ui::prefs_appearance::groups(ui),
        ),
        Section {
            id: "sound",
            title: "Sound",
            icon: "flaccy-sound-symbolic",
            tint: "sound-tint-pink",
            page: crate::ui::prefs_sound::page(ui, dialog),
        },
        section(
            "lyrics",
            "Lyrics",
            "flaccy-lyrics-symbolic",
            "sound-tint-purple",
            lyrics_groups(ui),
        ),
    ];
    if musicvideo::available() {
        sections.push(section(
            "music-videos",
            "Music Videos",
            "flaccy-video-symbolic",
            "sound-tint-indigo",
            vec![music_video_group(ui)],
        ));
    }
    sections.push(section(
        "prepare",
        "Prepare Ahead",
        "flaccy-prepare-symbolic",
        "sound-tint-teal",
        vec![prepare_group(ui)],
    ));
    sections.push(section(
        LIBRARY_PAGE,
        "Library",
        "flaccy-library-symbolic",
        "sound-tint-orange",
        vec![library_group(ui), metadata_group(ui)],
    ));
    sections.push(Section {
        id: SERVERS_PAGE,
        title: "Servers",
        icon: "flaccy-server-symbolic",
        tint: "sound-tint-green",
        page: crate::ui::servers::page(ui),
    });
    if lastfm::keys_available() {
        sections.push(section(
            "lastfm",
            "Last.fm",
            "flaccy-lastfm-symbolic",
            "sound-tint-red",
            vec![lastfm_group(ui)],
        ));
    }
    sections.push(section(
        "about",
        "About",
        "flaccy-about-symbolic",
        "sound-tint-faint",
        vec![about_group()],
    ));
    sections
}

/// Everything a page says, folded for the sidebar's search: its name and the
/// title and subtitle of every group and row on it.
fn search_text(section: &Section) -> String {
    fn collect(widget: &gtk::Widget, words: &mut Vec<String>) {
        if let Some(row) = widget.downcast_ref::<adw::PreferencesRow>() {
            words.push(row.title().to_string());
        }
        if let Some(row) = widget.downcast_ref::<adw::ActionRow>() {
            words.extend(row.subtitle().map(|subtitle| subtitle.to_string()));
        }
        if let Some(card) = widget.downcast_ref::<gtk::FlowBoxChild>() {
            words.push(card.widget_name().to_string());
        }
        if let Some(group) = widget.downcast_ref::<adw::PreferencesGroup>() {
            words.push(group.title().to_string());
            words.extend(group.description().map(|description| description.to_string()));
        }
        let mut child = widget.first_child();
        while let Some(next) = child {
            collect(&next, words);
            child = next.next_sibling();
        }
    }
    let mut words = vec![section.title.to_string()];
    collect(section.page.upcast_ref(), &mut words);
    let fields: Vec<&str> = words.iter().map(String::as_str).collect();
    flaccy_shared::library_search::haystack(&fields)
}

fn sidebar_row(section: &Section) -> gtk::ListBoxRow {
    let row_box = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(10)
        .margin_top(5)
        .margin_bottom(5)
        .margin_start(6)
        .margin_end(6)
        .build();
    let tile = crate::ui::prefs_sound::icon_tile(section.icon, section.tint);
    tile.add_css_class("prefs-tile");
    row_box.append(&tile);
    row_box.append(&gtk::Label::builder().label(section.title).xalign(0.0).build());
    crate::ui::press::row(&row_box)
}

/// A page of Preferences under a header bar that names it, ready to be the
/// root of the dialog's content.
fn content_page(section: &Section) -> adw::NavigationPage {
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::new());
    toolbar.set_content(Some(&section.page));
    adw::NavigationPage::builder()
        .title(section.title)
        .tag(section.id)
        .child(&toolbar)
        .build()
}

const DIALOG_WIDTH: i32 = 940;
const DIALOG_HEIGHT: i32 = 700;
const COLLAPSE_BELOW: f64 = 660.0;

/// Preferences, laid out the way a system's own settings are: a searchable
/// list of pages on the left, each led by a colored icon, and the chosen page
/// on the right. In a narrow window the list and the page take turns.
pub fn present(ui: &Rc<Ui>) {
    open(ui, None);
}

/// Opens Preferences on one of its pages, for a button or a demo (`FLACCY_DEMO_PREFS`) that names it. Where the list and
/// the page take turns, the page comes first and Back leads to the list.
pub fn present_page(ui: &Rc<Ui>, page: &str) {
    open(ui, Some(page));
}

fn open(ui: &Rc<Ui>, page: Option<&str>) {
    let pages = adw::NavigationView::new();
    let split = adw::NavigationSplitView::builder()
        .min_sidebar_width(220.0)
        .max_sidebar_width(260.0)
        .build();
    let dialog = adw::Dialog::builder()
        .title("Preferences")
        .content_width(DIALOG_WIDTH)
        .content_height(DIALOG_HEIGHT)
        .child(&split)
        .build();
    let handle = PrefsDialog {
        dialog: dialog.clone(),
        pages: pages.clone(),
    };
    let sections = sections(ui, &handle);

    let list = gtk::ListBox::builder()
        .tab_behavior(gtk::ListTabBehavior::Item)
        .selection_mode(gtk::SelectionMode::Single)
        .build();
    list.add_css_class("navigation-sidebar");
    list.add_css_class("prefs-sidebar");
    let nothing = gtk::Label::builder()
        .label("No setting matches. Check the spelling or search for fewer words.")
        .wrap(true)
        .justify(gtk::Justification::Center)
        .margin_top(24)
        .margin_start(16)
        .margin_end(16)
        .build();
    nothing.add_css_class("dim");
    list.set_placeholder(Some(&nothing));
    let roots: Vec<adw::NavigationPage> = sections.iter().map(content_page).collect();
    let texts: Rc<Vec<String>> = Rc::new(sections.iter().map(search_text).collect());
    for section in &sections {
        list.append(&sidebar_row(section));
    }

    let search = gtk::SearchEntry::builder()
        .placeholder_text("Search")
        .margin_start(10)
        .margin_end(10)
        .margin_bottom(6)
        .build();
    crate::ui::press::named(&search, "Search Preferences");
    let query = Rc::new(RefCell::new(flaccy_shared::library_search::Query::default()));
    {
        let (texts, query) = (Rc::clone(&texts), Rc::clone(&query));
        list.set_filter_func(move |row| {
            texts
                .get(row.index().max(0) as usize)
                .is_none_or(|text| query.borrow().matches_haystack(text))
        });
    }
    {
        let (list, query) = (list.clone(), Rc::clone(&query));
        search.connect_search_changed(move |entry| {
            *query.borrow_mut() = flaccy_shared::library_search::Query::new(&entry.text());
            list.invalidate_filter();
        });
    }
    {
        let list = list.clone();
        search.connect_activate(move |_| {
            let first = (0..).map_while(|index| list.row_at_index(index)).find(|row| row.is_child_visible());
            if let Some(row) = first {
                list.select_row(Some(&row));
                row.activate();
            }
        });
    }

    {
        let (pages, split) = (pages.clone(), split.clone());
        let roots = roots.clone();
        list.connect_row_selected(move |_, row| {
            let Some(root) = row.and_then(|row| roots.get(row.index().max(0) as usize)) else {
                return;
            };
            if pages.visible_page().as_ref() != Some(root) {
                pages.replace(std::slice::from_ref(root));
            }
        });
        list.connect_row_activated(move |_, _| split.set_show_content(true));
    }

    let sidebar_scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&list)
        .build();
    let sidebar_body = gtk::Box::new(gtk::Orientation::Vertical, 0);
    sidebar_body.append(&search);
    sidebar_body.append(&sidebar_scroll);
    let sidebar_toolbar = adw::ToolbarView::new();
    sidebar_toolbar.add_top_bar(&adw::HeaderBar::new());
    sidebar_toolbar.set_content(Some(&sidebar_body));
    split.set_sidebar(Some(
        &adw::NavigationPage::builder()
            .title("Preferences")
            .child(&sidebar_toolbar)
            .build(),
    ));
    split.set_content(Some(
        &adw::NavigationPage::builder()
            .title("Preferences")
            .child(&pages)
            .build(),
    ));
    let narrow = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
        adw::BreakpointConditionLengthType::MaxWidth,
        COLLAPSE_BELOW,
        adw::LengthUnit::Sp,
    ));
    narrow.add_setter(&split, "collapsed", Some(&true.to_value()));
    dialog.add_breakpoint(narrow);

    let opening = match page {
        Some("song-volumes") => Some("sound"),
        other => other,
    };
    let start = opening.and_then(|id| sections.iter().position(|section| section.id == id));
    list.select_row(list.row_at_index(start.unwrap_or(0) as i32).as_ref());
    split.set_show_content(start.is_some());
    if page == Some("song-volumes") {
        crate::ui::prefs_sound::seed_demo_song_volumes(ui);
        let (ui, handle) = (Rc::clone(ui), handle.clone());
        glib::timeout_add_local_once(std::time::Duration::from_millis(600), move || {
            crate::ui::prefs_sound::push_song_volumes(&ui, &handle);
        });
    }
    if let Ok(text) = std::env::var("FLACCY_DEMO_PREFS_SEARCH") {
        search.set_text(&text);
    }
    dialog.set_focus(Some(&list));
    dialog.present(Some(&ui.window));
    republish_job_progress(ui);
}

/// The Metadata rows are fed by the job's own event rather than by whatever it
/// happened to be when the page was built, so opening Preferences mid-pass
/// re-reads the countdown from the database instead of showing a stale one.
fn republish_job_progress(ui: &Rc<Ui>) {
    let weak = Rc::downgrade(&ui.core);
    glib::idle_add_local_once(move || {
        if let Some(core) = weak.upgrade() {
            core.refresh_job_progress();
        }
    });
}

/// A branded banner atop Preferences: an app glyph, the wordmark, and a live
/// dashboard of the library — Albums, Tracks and all-time Plays. Its background
/// keys off the same accent tokens as the rest of the app, so it retints with
/// the active theme.
fn hero_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::new();
    group.add(&build_hero(ui));
    group
}

fn build_hero(ui: &Rc<Ui>) -> gtk::Box {
    let hero = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(20)
        .build();
    hero.add_css_class("flaccy-hero");
    hero.append(&hero_identity());

    let (albums, tracks) = {
        let library = ui.core.library.borrow().clone();
        (library.albums.len(), library.tracks.len())
    };
    let plays = ui.core.db.scrobble_count().max(0) as u64;

    let (albums_col, albums_value) = stat_column(&group_thousands(albums as i64), "Albums");
    let (tracks_col, tracks_value) = stat_column(&group_thousands(tracks as i64), "Tracks");
    let (plays_col, plays_value) = stat_column(&group_thousands(plays as i64), "Plays");

    let stats = gtk::Box::new(gtk::Orientation::Horizontal, 0);
    stats.add_css_class("flaccy-hero-stats");
    stats.append(&albums_col);
    stats.append(&hero_divider());
    stats.append(&tracks_col);
    stats.append(&hero_divider());
    stats.append(&plays_col);
    hero.append(&stats);

    let counter = Rc::new(PlayCounter {
        db_path: ui.core.db_path.clone(),
        label: plays_value.downgrade(),
        in_flight: Cell::new(false),
        stale: Cell::new(false),
    });
    let dirty = Rc::new(Cell::new(false));
    {
        let counter = Rc::clone(&counter);
        let dirty = Rc::clone(&dirty);
        hero.connect_map(move |_| {
            if dirty.replace(false) {
                counter.refresh();
            }
        });
    }
    let hero_ui = Rc::clone(ui);
    ui.core.hub.subscribe_widget(&hero, move |hero, event| {
        let changed = matches!(
            event,
            AppEvent::LibraryReloaded
                | AppEvent::ScanFinished { .. }
                | AppEvent::NaturalEnd(_)
                | AppEvent::HistorySynced { .. }
        );
        if !changed {
            return;
        }
        let library = hero_ui.core.library.borrow().clone();
        albums_value.set_label(&group_thousands(library.albums.len() as i64));
        tracks_value.set_label(&group_thousands(library.tracks.len() as i64));
        if hero.is_mapped() {
            counter.refresh();
        } else {
            dirty.set(true);
        }
    });

    hero
}

/// Keeps the Plays figure in step with the scrobble table. Counting 160,000
/// rows is the database's job on a thread of its own, never the window's, and
/// a count asked for while one is running just runs once more when it lands.
struct PlayCounter {
    db_path: std::path::PathBuf,
    label: glib::WeakRef<gtk::Label>,
    in_flight: Cell<bool>,
    stale: Cell<bool>,
}

impl PlayCounter {
    fn refresh(self: &Rc<Self>) {
        if self.in_flight.replace(true) {
            self.stale.set(true);
            return;
        }
        let db_path = self.db_path.clone();
        let (tx, rx) = async_channel::bounded::<i64>(1);
        std::thread::Builder::new()
            .name("flaccy-play-count".into())
            .spawn(move || {
                let count = crate::db::Db::open(&db_path)
                    .map(|db| db.scrobble_count())
                    .unwrap_or(0);
                let _ = tx.send_blocking(count);
            })
            .ok();
        let counter = Rc::clone(self);
        glib::spawn_future_local(async move {
            let count = rx.recv().await.unwrap_or(0);
            counter.in_flight.set(false);
            if let Some(label) = counter.label.upgrade() {
                label.set_label(&group_thousands(count.max(0) as i64));
            }
            if counter.stale.replace(false) {
                counter.refresh();
            }
        });
    }
}

fn hero_identity() -> gtk::Box {
    let icon = gtk::Image::from_icon_name("cc.midgarcorp.Flaccy");
    icon.set_pixel_size(56);
    icon.set_valign(gtk::Align::Center);

    let wordmark = gtk::Label::builder().label("Flaccy").xalign(0.0).build();
    wordmark.add_css_class("flaccy-hero-title");
    let tagline = gtk::Label::builder()
        .label("Your lossless library")
        .xalign(0.0)
        .build();
    tagline.add_css_class("flaccy-hero-tagline");

    let labels = gtk::Box::new(gtk::Orientation::Vertical, 1);
    labels.set_valign(gtk::Align::Center);
    labels.append(&wordmark);
    labels.append(&tagline);

    let row = gtk::Box::new(gtk::Orientation::Horizontal, 14);
    row.append(&icon);
    row.append(&labels);
    row
}

/// One dashboard column: a big count over a letterspaced caption. Returns the
/// value label so the count can be refreshed live.
fn stat_column(value: &str, caption: &str) -> (gtk::Box, gtk::Label) {
    let column = gtk::Box::new(gtk::Orientation::Vertical, 3);
    column.set_hexpand(true);
    column.set_halign(gtk::Align::Center);
    let value_label = gtk::Label::new(Some(value));
    value_label.add_css_class("stat-value");
    let caption_label = gtk::Label::new(Some(caption));
    caption_label.add_css_class("stat-caption");
    column.append(&value_label);
    column.append(&caption_label);
    (column, value_label)
}

fn hero_divider() -> gtk::Box {
    let divider = gtk::Box::new(gtk::Orientation::Vertical, 0);
    divider.add_css_class("flaccy-hero-divider");
    divider.set_valign(gtk::Align::Center);
    divider
}

/// Formats an integer with thousands separators (locale-agnostic commas), so
/// the dashboard reads "6,945" rather than "6945".

/// Which page a launch opens on: Home, or the page the last session ended on.
fn startup_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    use flaccy_shared::home_copy;
    let group = adw::PreferencesGroup::new();
    let model = gtk::StringList::new(&[
        home_copy::LAUNCH_HOME,
        home_copy::LAUNCH_WHERE_YOU_LEFT_OFF,
    ]);
    let row = adw::ComboRow::builder()
        .title(home_copy::OPEN_AT_LAUNCH)
        .model(&model)
        .build();
    row.set_selected(if ui.core.config.borrow().opens_on_home() { 0 } else { 1 });
    press::say_choice(&row);
    {
        let ui = Rc::clone(ui);
        row.connect_selected_notify(move |row| {
            let launch = if row.selected() == 1 {
                crate::config::LAUNCH_LAST
            } else {
                crate::config::LAUNCH_HOME
            };
            ui.core.config.borrow_mut().launch_page = launch.to_string();
            ui.core.save_config();
            crate::logger::info("ui", &format!("open at launch set to {launch}"));
        });
    }
    group.add(&row);
    group
}

/// What playback does without being asked.
fn playback_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title("Playback").build();
    let autoplay_row = adw::SwitchRow::builder()
        .title("Autoplay Similar Music")
        .subtitle("Keep the music going when the queue ends")
        .active(ui.core.config.borrow().autoplay_continuation)
        .build();
    {
        let ui = Rc::clone(ui);
        autoplay_row.connect_active_notify(move |row| {
            ui.core.config.borrow_mut().autoplay_continuation = row.is_active();
            ui.core.save_config();
            crate::logger::info(
                "ui",
                &format!("autoplay continuation set to {}", row.is_active()),
            );
        });
    }
    group.add(&autoplay_row);
    group
}

/// Interface zoom in percent. Same config key as Ctrl+= / Ctrl+-, so the
/// spinner and the shortcuts stay in step, and every window restyles live.
pub(crate) fn ui_scale_row(ui: &Rc<Ui>) -> adw::SpinRow {
    let row = adw::SpinRow::with_range(
        ui_scale::percent(config::UI_SCALE_MIN) as f64,
        ui_scale::percent(config::UI_SCALE_MAX) as f64,
        ui_scale::percent(config::UI_SCALE_STEP) as f64,
    );
    row.set_title("Interface Scale");
    row.set_subtitle("Zoom the whole app — Ctrl+= and Ctrl+- work anywhere");
    row.set_value(ui_scale::percent(ui.core.config.borrow().ui_scale()) as f64);
    {
        let ui = Rc::clone(ui);
        row.connect_value_notify(move |row| {
            let scale = row.value().round() / 100.0;
            if (ui.core.config.borrow().ui_scale() - scale).abs() < 0.001 {
                return;
            }
            crate::ui::window::set_ui_scale(&ui, scale);
        });
    }
    row
}

/// Lyrics typography. Applying is live — every open lyrics view (sidebar and
/// the Now Playing column) restyles through the shared CSS provider.
fn lyrics_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Lyrics")
        .description("Synced lyrics from your own .lrc files and tags, falling back to lrclib.net")
        .build();
    let row = adw::SpinRow::with_range(
        config::LYRICS_FONT_MIN as f64,
        config::LYRICS_FONT_MAX as f64,
        1.0,
    );
    row.set_title("Text Size");
    row.set_subtitle("How large lyric lines are drawn");
    row.set_value(ui.core.config.borrow().lyrics_font_size as f64);
    {
        let ui = Rc::clone(ui);
        row.connect_value_notify(move |row| {
            let size = row.value().round() as i32;
            if ui.core.config.borrow().lyrics_font_size == size {
                return;
            }
            ui.core.config.borrow_mut().lyrics_font_size = size;
            ui.core.save_config();
            crate::ui::lyrics_style::apply(size);
            crate::logger::info("ui", &format!("lyrics text size set to {size}"));
        });
    }
    group.add(&row);
    add_meaning_rows(ui, &group);
    group
}

/// Where Explain This Line is answered: the address of a model server on this
/// computer or the network, and which of its models reads the lyrics.
fn add_meaning_rows(ui: &Rc<Ui>, group: &adw::PreferencesGroup) {
    let server = adw::EntryRow::builder()
        .title("Meaning Model Server")
        .text(ui.core.config.borrow().meaning_server.as_str())
        .show_apply_button(true)
        .build();
    let picker = Rc::new(MeaningPicker {
        row: adw::ComboRow::builder().title("Meaning Model").build(),
        names: RefCell::new(Vec::new()),
        models: RefCell::new(Vec::new()),
        server: RefCell::new(String::new()),
        filling: Cell::new(false),
    });
    press::say_choice(&picker.row);
    {
        let ui = Rc::clone(ui);
        let picker = Rc::clone(&picker);
        server.connect_apply(move |row| {
            let stored = meaning::local_model::normalize(&row.text()).unwrap_or_default();
            row.set_text(&stored);
            ui.core.config.borrow_mut().meaning_server = stored;
            ui.core.save_config();
            picker.probe(&ui);
        });
    }
    {
        let ui = Rc::clone(ui);
        let weak = Rc::downgrade(&picker);
        picker.row.connect_selected_notify(move |_| {
            let Some(picker) = weak.upgrade() else { return };
            if picker.filling.get() {
                return;
            }
            let chosen = picker.chosen_name();
            picker.describe(&chosen);
            if ui.core.config.borrow().meaning_model == chosen {
                return;
            }
            ui.core.config.borrow_mut().meaning_model = chosen;
            ui.core.save_config();
        });
    }
    group.add(&server);
    group.add(&picker.row);
    picker.probe(ui);
}

/// The row choosing which of the meaning server's models reads the lyrics,
/// refilled whenever the server changes.
struct MeaningPicker {
    row: adw::ComboRow,
    names: RefCell<Vec<String>>,
    models: RefCell<Vec<meaning::local_model::Model>>,
    server: RefCell<String>,
    filling: Cell<bool>,
}

impl MeaningPicker {
    /// Asks the server for its models off the main thread, then offers them
    /// and says which one will answer.
    fn probe(self: &Rc<Self>, ui: &Rc<Ui>) {
        let server = meaning::local_model::server_url(&ui.core.config.borrow().meaning_server);
        self.row.set_subtitle("Looking for models…");
        let (tx, rx) = async_channel::bounded(1);
        {
            let server = server.clone();
            std::thread::Builder::new()
                .name("flaccy-meaning-probe".into())
                .spawn(move || {
                    let _ = tx.send_blocking(meaning::local_model::models(&server));
                })
                .ok();
        }
        let configured = ui.core.config.borrow().meaning_model.clone();
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Ok(answer) = rx.recv().await else { return };
            let Some(picker) = weak.upgrade() else { return };
            picker.fill(&server, answer, &configured);
        });
    }

    fn fill(
        &self,
        server: &str,
        answer: Result<Vec<meaning::local_model::Model>, meaning::local_model::ModelFailure>,
        configured: &str,
    ) {
        self.filling.set(true);
        *self.server.borrow_mut() = server.to_string();
        let models = answer.unwrap_or_default();
        let mut names = vec!["Automatic".to_string()];
        names.extend(models.iter().map(|model| model.id.clone()));
        self.row.set_model(Some(&gtk::StringList::new(
            &names.iter().map(String::as_str).collect::<Vec<_>>(),
        )));
        self.row
            .set_selected(names.iter().position(|name| name == configured).unwrap_or(0) as u32);
        self.row.set_sensitive(!models.is_empty());
        *self.names.borrow_mut() = names;
        *self.models.borrow_mut() = models;
        self.filling.set(false);
        self.describe(configured);
    }

    fn chosen_name(&self) -> String {
        let selected = self.row.selected() as usize;
        if selected == 0 {
            return String::new();
        }
        self.names.borrow().get(selected).cloned().unwrap_or_default()
    }

    /// Which model will answer, or why none can.
    fn describe(&self, configured: &str) {
        let server = self.server.borrow();
        let models = self.models.borrow();
        let subtitle = match meaning::local_model::choose(configured, &models) {
            Some(model) => format!("Explains lyrics with {model} at {server}"),
            None => format!(
                "No model answered at {server}, so Explain This Line can't answer; Grokipedia still does"
            ),
        };
        self.row.set_subtitle(&subtitle);
    }
}

/// Music videos: how tall a stream Now Playing asks for, who decides which
/// video is the right one, and whether the picture is aligned to the audio by
/// ear.
fn music_video_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Music Videos")
        .description("Each song's music video, in sync with your audio; Now Playing's options turn one song's off")
        .build();

    let auto = adw::SwitchRow::builder()
        .title("Play Music Videos Automatically")
        .subtitle("Off keeps the cover and the lyrics, and no video is looked up, fetched or shown")
        .active(ui.core.config.borrow().music_video_auto)
        .build();
    group.add(&auto);

    let quality = adw::ComboRow::builder()
        .title("Quality")
        .subtitle("The highest resolution Now Playing asks for")
        .sensitive(auto.is_active())
        .model(&gtk::StringList::new(
            &musicvideo::QUALITY_HEIGHTS
                .iter()
                .map(|height| musicvideo::quality_label(*height))
                .collect::<Vec<_>>()
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
        ))
        .build();
    press::say_choice(&quality);
    let configured = ui.core.config.borrow().music_video_quality;
    quality.set_selected(
        musicvideo::QUALITY_HEIGHTS
            .iter()
            .position(|height| *height == configured)
            .unwrap_or(2) as u32,
    );
    {
        let ui = Rc::clone(ui);
        quality.connect_selected_notify(move |row| {
            let Some(height) = musicvideo::QUALITY_HEIGHTS.get(row.selected() as usize) else {
                return;
            };
            if ui.core.config.borrow().music_video_quality == *height {
                return;
            }
            ui.core.config.borrow_mut().music_video_quality = *height;
            ui.core.save_config();
            musicvideo::requality(&ui.core);
        });
    }
    group.add(&quality);

    let align = adw::SwitchRow::builder()
        .title("Align to Your Audio")
        .subtitle("Listens to both recordings once and works out the video's head start")
        .active(ui.core.config.borrow().music_video_align)
        .sensitive(auto.is_active())
        .build();
    {
        let ui = Rc::clone(ui);
        align.connect_active_notify(move |row| {
            ui.core.config.borrow_mut().music_video_align = row.is_active();
            ui.core.save_config();
        });
    }
    group.add(&align);

    let judge = adw::SwitchRow::builder()
        .title("Let a Local Model Decide")
        .subtitle("Looking for Ollama…")
        .active(ui.core.config.borrow().music_video_llm)
        .sensitive(false)
        .build();
    {
        let ui = Rc::clone(ui);
        judge.connect_active_notify(move |row| {
            ui.core.config.borrow_mut().music_video_llm = row.is_active();
            ui.core.save_config();
        });
    }
    group.add(&judge);

    let model = adw::ComboRow::builder()
        .title("Model")
        .visible(false)
        .sensitive(auto.is_active())
        .build();
    group.add(&model);
    press::say_choice(&model);
    let ollama = Rc::new(Cell::new(false));
    probe_models(ui, &judge, &model, &ollama);

    {
        let ui = Rc::clone(ui);
        let rows = [
            quality.clone().upcast::<gtk::Widget>(),
            align.clone().upcast(),
            model.clone().upcast(),
        ];
        let judge = judge.clone();
        let ollama = Rc::clone(&ollama);
        auto.connect_active_notify(move |row| {
            let active = row.is_active();
            ui.core.config.borrow_mut().music_video_auto = active;
            ui.core.save_config();
            musicvideo::set_auto(&ui.core, active);
            for widget in &rows {
                widget.set_sensitive(active);
            }
            judge.set_sensitive(active && ollama.get());
        });
    }

    let matched = ui.core.db.music_video_count();
    let remembered = adw::ActionRow::builder()
        .title("Remembered Matches")
        .subtitle(match matched {
            0 => "Nothing matched yet".to_string(),
            1 => "1 song has a video".to_string(),
            count => format!("{count} songs have a video"),
        })
        .build();
    let forget = gtk::Button::with_label("Forget All");
    forget.set_valign(gtk::Align::Center);
    forget.add_css_class("destructive-action");
    forget.set_sensitive(matched > 0);
    {
        let ui = Rc::clone(ui);
        let remembered = remembered.clone();
        forget.connect_clicked(move |button| {
            let cleared = ui.core.db.clear_music_videos();
            remembered.set_subtitle("Nothing matched yet");
            button.set_sensitive(false);
            ui.core
                .toast(&format!("Forgot {cleared} music video matches"));
            musicvideo::refresh(&ui.core);
        });
    }
    remembered.add_suffix(&forget);
    group.add(&remembered);

    let hidden = ui.core.db.hidden_music_video_count();
    let turned_off = adw::ActionRow::builder()
        .title("Videos Turned Off")
        .subtitle(match hidden {
            0 => "No song's video is turned off".to_string(),
            1 => "1 song keeps its cover".to_string(),
            count => format!("{count} songs keep their cover"),
        })
        .build();
    let show_all = gtk::Button::with_label("Show All Videos");
    show_all.set_valign(gtk::Align::Center);
    show_all.set_sensitive(hidden > 0);
    {
        let ui = Rc::clone(ui);
        let turned_off = turned_off.clone();
        show_all.connect_clicked(move |button| {
            let shown = ui.core.db.clear_hidden_music_videos();
            turned_off.set_subtitle("No song's video is turned off");
            button.set_sensitive(false);
            ui.core.toast(&match shown {
                1 => "Showing the video again for 1 song".to_string(),
                count => format!("Showing videos again for {count} songs"),
            });
            musicvideo::refresh(&ui.core);
        });
    }
    turned_off.add_suffix(&show_all);
    group.add(&turned_off);

    group
}

fn lyrics_groups(ui: &Rc<Ui>) -> Vec<adw::PreferencesGroup> {
    let mut groups = vec![lyrics_group(ui)];
    if crate::ui::floating_lyrics::is_available() {
        groups.push(crate::ui::floating_lyrics::preferences(ui));
    }
    groups
}

/// Lyrics and music videos fetched before they are asked for: what is allowed,
/// how much disk the videos may take, and what the background lanes are doing
/// right now, refreshed while the page is open.
fn prepare_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Prepare Ahead")
        .description("Fetches lyrics and videos for the songs coming up")
        .build();

    let whole_library = adw::SwitchRow::builder()
        .title("Lyrics for My Whole Library")
        .subtitle("Sends every song's title and artist to lrclib in the background")
        .active(ui.core.config.borrow().lyrics_whole_library)
        .build();
    {
        let ui = Rc::clone(ui);
        whole_library.connect_active_notify(move |row| {
            ui.core.config.borrow_mut().lyrics_whole_library = row.is_active();
            ui.core.save_config();
            crate::precache::refresh(&ui.core);
        });
    }
    group.add(&whole_library);

    let lyrics_status = adw::ActionRow::builder().title("Lyrics").build();
    group.add(&lyrics_status);

    if !musicvideo::available() {
        return group;
    }

    let videos = adw::SwitchRow::builder()
        .title("Prepare Music Videos")
        .subtitle("Downloads the videos of the songs coming up, so each one starts with its song")
        .active(ui.core.config.borrow().precache_video)
        .sensitive(ui.core.config.borrow().music_video_auto)
        .build();
    {
        let ui = Rc::clone(ui);
        videos.connect_active_notify(move |row| {
            ui.core.config.borrow_mut().precache_video = row.is_active();
            ui.core.save_config();
            crate::precache::refresh(&ui.core);
        });
    }
    group.add(&videos);

    let limit = adw::SpinRow::with_range(
        f64::from(crate::config::PRECACHE_VIDEO_CAP_MIN_GB),
        f64::from(crate::config::PRECACHE_VIDEO_CAP_MAX_GB),
        1.0,
    );
    limit.set_title("Video Limit (GB)");
    limit.set_subtitle("The least likely to play go first once it is reached");
    limit.set_value(f64::from(ui.core.config.borrow().precache_video_cap_gb));
    limit.set_sensitive(ui.core.config.borrow().music_video_auto);
    {
        let ui = Rc::clone(ui);
        limit.connect_value_notify(move |row| {
            ui.core.config.borrow_mut().precache_video_cap_gb = row.value().round() as u32;
            ui.core.save_config();
            crate::precache::refresh(&ui.core);
        });
    }
    group.add(&limit);

    let video_status = adw::ActionRow::builder().title("Videos").build();
    let clear = gtk::Button::with_label("Clear");
    clear.set_valign(gtk::Align::Center);
    clear.add_css_class("destructive-action");
    {
        let ui = Rc::clone(ui);
        clear.connect_clicked(move |_| {
            musicvideo::clear_prepared(&ui.core);
            ui.core.toast("Removing prepared music videos");
        });
    }
    video_status.add_suffix(&clear);
    group.add(&video_status);

    render_prepare_status(ui, &lyrics_status, &video_status, &clear);
    {
        let ui = Rc::clone(ui);
        let lyrics_status = lyrics_status.clone();
        let video_status = video_status.clone();
        glib::timeout_add_seconds_local(2, move || {
            if lyrics_status.root().is_none() {
                return glib::ControlFlow::Break;
            }
            render_prepare_status(&ui, &lyrics_status, &video_status, &clear);
            glib::ControlFlow::Continue
        });
    }
    group
}

fn render_prepare_status(ui: &Rc<Ui>, lyrics: &adw::ActionRow, videos: &adw::ActionRow, clear: &gtk::Button) {
    let status = crate::precache::status::snapshot();
    clear.set_sensitive(status.video_files > 0);
    let now = chrono::Utc::now().timestamp();
    lyrics.set_subtitle(&crate::precache::status::lyrics_line(&status, now));
    let enabled = {
        let config = ui.core.config.borrow();
        config.precache_video && config.music_video_auto
    };
    let line = crate::precache::status::video_line(&status, enabled, now);
    let size = crate::ui::servers::format_bytes(status.video_bytes);
    videos.set_subtitle(&match status.video_files {
        0 => line,
        1 => format!("{line}\n1 video, {size}"),
        count => format!("{line}\n{count} videos, {size}"),
    });
}

/// Asks Ollama for its models off the main thread — a slow or unreachable
/// host must not freeze Preferences while it opens — then says which model
/// will judge, and offers the choice when there is one to make.
fn probe_models(
    ui: &Rc<Ui>,
    judge: &adw::SwitchRow,
    model: &adw::ComboRow,
    ollama: &Rc<Cell<bool>>,
) {
    let (tx, rx) = async_channel::bounded::<Vec<String>>(1);
    std::thread::Builder::new()
        .name("flaccy-ollama-probe".into())
        .spawn(move || {
            let _ = tx.send_blocking(musicvideo::llm::installed_models());
        })
        .ok();
    let ui = Rc::clone(ui);
    let judge = judge.downgrade();
    let model = model.downgrade();
    let ollama = Rc::clone(ollama);
    glib::spawn_future_local(async move {
        let Ok(models) = rx.recv().await else { return };
        let (Some(judge), Some(model)) = (judge.upgrade(), model.upgrade()) else {
            return;
        };
        let chosen =
            musicvideo::llm::choose_model(&ui.core.config.borrow().music_video_llm_model, &models);
        let ready = chosen.is_some();
        ollama.set(ready);
        judge.set_subtitle(&match &chosen {
            Some(model) => format!("Ollama breaks ties between close results using {model}"),
            None => "No Ollama model found — the scorer decides on its own".to_string(),
        });
        judge.set_sensitive(ready && ui.core.config.borrow().music_video_auto);
        if models.len() > 1 {
            fill_model_row(&ui, &model, &models);
            model.set_visible(true);
            model.set_sensitive(ui.core.config.borrow().music_video_auto);
        }
    });
}

/// Fills the row choosing which installed Ollama model gets the casting vote.
fn fill_model_row(ui: &Rc<Ui>, row: &adw::ComboRow, models: &[String]) {
    let mut names = vec!["Automatic".to_string()];
    names.extend(models.iter().cloned());
    row.set_model(Some(&gtk::StringList::new(
        &names.iter().map(String::as_str).collect::<Vec<_>>(),
    )));
    let configured = ui.core.config.borrow().music_video_llm_model.clone();
    row.set_selected(
        names
            .iter()
            .position(|name| *name == configured)
            .unwrap_or(0) as u32,
    );
    let ui = Rc::clone(ui);
    row.connect_selected_notify(move |row| {
        let selected = row.selected() as usize;
        let chosen = if selected == 0 {
            String::new()
        } else {
            names.get(selected).cloned().unwrap_or_default()
        };
        if ui.core.config.borrow().music_video_llm_model == chosen {
            return;
        }
        ui.core.config.borrow_mut().music_video_llm_model = chosen;
        ui.core.save_config();
    });
}

/// Asks for the folder the music lives in, then makes it the library's folder and rescans; `chosen` hears the new path.
pub(crate) fn choose_music_folder(ui: &Rc<Ui>, chosen: impl Fn(&std::path::Path) + 'static) {
    let dialog = gtk::FileDialog::builder().title("Choose Music Folder").build();
    let ui = Rc::clone(ui);
    let window = ui.window.clone();
    dialog.select_folder(Some(&window), None::<&gio::Cancellable>, move |result| {
        let Ok(folder) = result else { return };
        let Some(path) = folder.path() else { return };
        ui.core.choose_music_folder(&path);
        chosen(&path);
    });
}

fn library_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title("Library").build();
    group.add(&crate::ui::prefs_sound::library_overview_row(ui));

    let folder_row = adw::ActionRow::builder()
        .title("Music Folder")
        .subtitle(ui.core.music_root().display().to_string())
        .build();
    let choose = gtk::Button::with_label("Choose…");
    choose.set_valign(gtk::Align::Center);
    {
        let ui = Rc::clone(ui);
        let folder_row = folder_row.clone();
        choose.connect_clicked(move |_| {
            let folder_row = folder_row.clone();
            choose_music_folder(&ui, move |path| folder_row.set_subtitle(&path.display().to_string()));
        });
    }
    folder_row.add_suffix(&choose);
    group.add(&folder_row);

    let clean_library_row = adw::SwitchRow::builder()
        .title("Clean Library")
        .subtitle("Show each song once, wherever its copies live, and each album's editions as one album. Nothing is deleted.")
        .active(ui.core.config.borrow().clean_library)
        .build();
    {
        let ui = Rc::clone(ui);
        clean_library_row.connect_active_notify(move |row| {
            ui.core.set_clean_library(row.is_active());
        });
    }
    group.add(&clean_library_row);

    let rescan_row = adw::ActionRow::builder()
        .title("Rescan Library")
        .subtitle("Look for songs added, changed or removed in your music folder")
        .build();
    let rescan = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-refresh-symbolic")
                .label("Rescan")
                .build(),
        )
        .valign(gtk::Align::Center)
        .build();
    {
        let ui = Rc::clone(ui);
        rescan.connect_clicked(move |_| ui.core.rescan());
    }
    rescan_row.add_suffix(&rescan);
    group.add(&rescan_row);

    let cleanup_row = adw::ActionRow::builder()
        .title("Clean Up Library…")
        .subtitle("Trash duplicate files and merge album editions")
        .build();
    let cleanup = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-clean-symbolic")
                .label("Clean Up…")
                .build(),
        )
        .valign(gtk::Align::Center)
        .build();
    cleanup.add_css_class("destructive-action");
    {
        let ui = Rc::clone(ui);
        cleanup.connect_clicked(move |_| crate::ui::cleanup::present(&ui));
    }
    cleanup_row.add_suffix(&cleanup);
    group.add(&cleanup_row);

    let versions_row = adw::ActionRow::builder()
        .title("Song Versions…")
        .subtitle("Choose which copy of a song plays from artist pages, the Songs list and stations")
        .build();
    let versions = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-copy-symbolic")
                .label("Review…")
                .build(),
        )
        .valign(gtk::Align::Center)
        .build();
    {
        let ui = Rc::clone(ui);
        versions.connect_clicked(move |_| crate::ui::song_versions::present(&ui));
    }
    versions_row.add_suffix(&versions);
    group.add(&versions_row);
    group.add(&hidden_songs_row(ui));

    group
}

/// How many songs are hidden, and the way to the list that shows them again.
fn hidden_songs_row(ui: &Rc<Ui>) -> adw::ActionRow {
    let row = adw::ActionRow::builder()
        .title("Hidden Songs…")
        .subtitle(crate::ui::hidden_songs::summary(&ui.core))
        .build();
    let review = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-hide-symbolic")
                .label("Review…")
                .build(),
        )
        .valign(gtk::Align::Center)
        .build();
    {
        let ui = Rc::clone(ui);
        review.connect_clicked(move |_| crate::ui::hidden_songs::present(&ui));
    }
    row.add_suffix(&review);
    {
        let core = Rc::clone(&ui.core);
        ui.core.hub.subscribe_widget(&row, move |row, event| {
            if matches!(event, AppEvent::LibraryReloaded) {
                row.set_subtitle(&crate::ui::hidden_songs::summary(&core));
            }
        });
    }
    row
}

/// What the durable enrichment job is holding, on demand. It reads as a
/// countdown and a tally, never as a bar: the work is unbounded network work,
/// and `exhausted` is genuinely terminal, so **Try Again** is one of only two
/// ways an album Flaccy gave up on is ever looked at again.
fn metadata_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Metadata")
        .description("Re-fetch artwork and release dates for albums Flaccy gave up on.")
        .build();

    let counts_row = adw::ActionRow::builder().build();
    let retry = gtk::Button::builder()
        .label(job_copy::TRY_AGAIN)
        .valign(gtk::Align::Center)
        .build();
    counts_row.add_suffix(&retry);
    group.add(&counts_row);
    let job = ui.core.job_progress();
    render_metadata_counts(ui, &counts_row);
    retry.set_sensitive(can_retry_albums(ui, &job));

    {
        let ui = Rc::clone(ui);
        retry.connect_clicked(move |button| {
            button.set_sensitive(false);
            let queued = crate::ui::retry_missing_artwork(&ui);
            ui.core
                .toast(&format!("Looking up artwork for {queued} albums…"));
        });
    }
    let gave_up = adw::ExpanderRow::builder()
        .title(job_copy::GAVE_UP_LIST)
        .build();
    press::named_by_title(&gave_up);
    let listed: Rc<RefCell<Vec<adw::ActionRow>>> = Rc::new(RefCell::new(Vec::new()));
    group.add(&gave_up);
    fill_gave_up(ui, &gave_up, &listed);

    {
        let ui = Rc::clone(ui);
        let retry = retry.clone();
        let gave_up = gave_up.clone();
        let listed = Rc::clone(&listed);
        ui.core
            .hub
            .clone()
            .subscribe_widget(&counts_row, move |row, event| {
                let AppEvent::EnrichmentProgress(job) = event else {
                    return;
                };
                render_metadata_counts(&ui, row);
                retry.set_sensitive(can_retry_albums(&ui, job));
                fill_gave_up(&ui, &gave_up, &listed);
            });
    }

    if let Some(summary) = ui.core.db.library_debut() {
        let built = summary
            .completed_at
            .with_timezone(&chrono::Local)
            .format("%-d %b")
            .to_string();
        let line = debut_copy::settings_permanent_line(
            &built,
            summary.track_count,
            summary.ai_cleaned_tracks,
        );
        group.add(
            &adw::ActionRow::builder()
                .title(line.as_str())
                .subtitle(debut_copy::SETTINGS_CAVEAT_FOOTER)
                .build(),
        );
    }

    group
}

/// Names every album the job gave up on, the way iOS's enrichment report does.
/// The stored key is normalized and lower-cased by design, so a row is titled
/// from the live library where the key still matches one, and from the key's own
/// two halves where it does not — a renamed album is still counted and named
/// rather than silently dropped from a list that claims to be complete.
fn fill_gave_up(ui: &Rc<Ui>, row: &adw::ExpanderRow, listed: &RefCell<Vec<adw::ActionRow>>) {
    for old in listed.borrow_mut().drain(..) {
        row.remove(&old);
    }

    let records = ui.core.db.exhausted_entities(Scope::Album);
    row.set_visible(!records.is_empty());
    row.set_subtitle(&records.len().to_string());

    let names = exhausted_display_names(ui);
    for record in records.iter().take(GAVE_UP_LIST_LIMIT) {
        let when = record
            .last_attempt_at
            .map(|at| {
                at.with_timezone(&chrono::Local)
                    .format("%-d %b")
                    .to_string()
            })
            .unwrap_or_default();
        let title = names
            .get(&record.key)
            .cloned()
            .unwrap_or_else(|| name_from_key(&record.key));
        let entry = adw::ActionRow::builder()
            .title(glib::markup_escape_text(&title).as_str())
            .subtitle(dots_kept(&job_copy::report_row(
                record.fields,
                record.attempts.max(0) as usize,
                &when,
            )))
            .build();
        row.add_row(&entry);
        listed.borrow_mut().push(entry);
    }
}

/// The longest list worth building eagerly inside a preferences dialog; a
/// library that gave up on more albums than this has a systemic problem the
/// counts row already reports.
const GAVE_UP_LIST_LIMIT: usize = 50;

fn exhausted_display_names(ui: &Rc<Ui>) -> std::collections::HashMap<String, String> {
    let library = ui.core.library.borrow();
    library
        .albums
        .iter()
        .map(|album| {
            (
                flaccy_shared::enrichment_job::key_album(&album.title, &album.artist),
                format!("{} — {}", album.title, album.artist),
            )
        })
        .collect()
}

fn name_from_key(key: &str) -> String {
    let mut parts = key.split('\u{1F}');
    let title = parts.next().unwrap_or_default();
    match parts.next() {
        Some(artist) if !artist.is_empty() => format!("{title} — {artist}"),
        _ => title.to_string(),
    }
}

/// macOS pins its Try Again to `countExhausted(scope: .album)`; Linux's
/// `JobProgress.exhausted` follows `outstanding_scope`, which flips to artists
/// as soon as no album is due — precisely the idle state a user retries from.
/// Ask the database for the album count directly, so a library with nothing to
/// revive shows a greyed-out button rather than a control that does nothing.
fn can_retry_albums(ui: &Rc<Ui>, job: &JobProgress) -> bool {
    job.activity != Activity::Running && ui.core.db.count_exhausted(Scope::Album) > 0
}

/// `Complete · In progress · Gave up` for the library's albums, as on the Mac,
/// where "in progress" counts what waits for another try as well as what is due,
/// and "complete" is what is left once the two counts the database can answer
/// are taken off the albums the library actually holds: the report never invents
/// a total of its own.
fn render_metadata_counts(ui: &Rc<Ui>, row: &adw::ActionRow) {
    let unfinished = ui.core.db.count_unfinished(Scope::Album);
    let exhausted = ui.core.db.count_exhausted(Scope::Album);
    let complete = ui.core.library.borrow().albums.len().saturating_sub(unfinished + exhausted);
    row.set_title(&dots_kept(&job_copy::report_counts(complete, unfinished, exhausted)));
    row.set_subtitle(&job_copy::settled(unfinished, exhausted));
}

const LASTFM_DISCONNECTED_DESCRIPTION: &str = "Optional. Scrobble your plays and bring your Last.fm history into Stats.";

/// Where signing in to Last.fm stands while no account is connected.
#[derive(Default)]
struct SignIn {
    /// What the person approves in the browser, kept until Last.fm hands over a
    /// session for it.
    token: Option<String>,
    /// Why the last step did not work, said until the next one begins.
    problem: Option<&'static str>,
    /// A step is waiting for an answer.
    asking: bool,
}

impl SignIn {
    const NOT_STARTED: &'static str =
        "Couldn’t start the sign-in: Last.fm or Flaccy’s signing service didn’t answer. Check your connection and try again.";
    const NO_BROWSER: &'static str =
        "Couldn’t open your browser, so nothing was approved. Set a default browser and try again.";
    const NOT_APPROVED: &'static str =
        "Last.fm says Flaccy isn’t approved yet. Approve it in your browser, then confirm here.";
    const NOT_CONFIRMED: &'static str =
        "Last.fm didn’t confirm the sign-in, so you’re not connected. Check your connection and try again.";

    /// The row's title and subtitle and what its button says.
    fn copy(&self) -> (&'static str, &'static str, &'static str) {
        let (title, subtitle, action) = match self.token {
            Some(_) => (
                "Waiting for authorization…",
                "Approve Flaccy in your browser, then confirm here",
                "I’ve Authorized",
            ),
            None => ("Not Connected", "Authorize Flaccy with your Last.fm account", "Connect…"),
        };
        (title, self.problem.unwrap_or(subtitle), action)
    }

    /// A step begins: what the last one said is over.
    fn ask(&mut self) {
        self.problem = None;
        self.asking = true;
    }

    /// The step ended with `token` to approve, and with `problem` when it did not work.
    fn answered(&mut self, token: Option<String>, problem: Option<&'static str>) {
        *self = Self { token, problem, asking: false };
    }
}

fn lastfm_group(ui: &Rc<Ui>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title("Last.fm").build();

    let row = adw::ActionRow::builder().build();
    let button = gtk::Button::new();
    button.set_valign(gtk::Align::Center);
    row.add_suffix(&button);
    group.add(&row);
    let sync_row = history_sync_row(ui);
    group.add(&sync_row);

    let sign_in = Rc::new(RefCell::new(SignIn::default()));

    let refresh: Rc<dyn Fn()> = {
        let ui = Rc::clone(ui);
        let group = group.clone();
        let row = row.clone();
        let sync_row = sync_row.clone();
        let button = button.clone();
        let sign_in = Rc::clone(&sign_in);
        Rc::new(move || {
            let session = ui.core.session.borrow().clone();
            group.set_description(session.is_none().then_some(LASTFM_DISCONNECTED_DESCRIPTION));
            sync_row.set_visible(session.is_some());
            button.set_sensitive(!sign_in.borrow().asking);
            match session {
                Some(session) => {
                    row.set_title(&format!("Connected as {}", session.username));
                    row.set_subtitle("Scrobbling and loved tracks are live");
                    button.set_label("Disconnect");
                    button.remove_css_class("suggested-action");
                    button.add_css_class("destructive-action");
                }
                None => {
                    let (title, subtitle, action) = sign_in.borrow().copy();
                    row.set_title(title);
                    row.set_subtitle(subtitle);
                    button.set_label(action);
                    button.remove_css_class("destructive-action");
                    button.add_css_class("suggested-action");
                }
            }
        })
    };
    refresh();

    {
        let ui = Rc::clone(ui);
        let sign_in = Rc::clone(&sign_in);
        let refresh = Rc::clone(&refresh);
        button.connect_clicked(move |_| {
            let connected = ui.core.session.borrow().is_some();
            if connected {
                *ui.core.session.borrow_mut() = None;
                config::delete_session();
                crate::scrobbler::disconnect_cleanup(&ui.core);
                *sign_in.borrow_mut() = SignIn::default();
                refresh();
                return;
            }
            let token = sign_in.borrow().token.clone();
            match token {
                None => begin_auth(&ui, &sign_in, &refresh),
                Some(token) => finish_auth(&ui, token, &sign_in, &refresh),
            }
        });
    }

    group
}

/// The "History Sync" row: how the Last.fm history sync stands, kept current
/// while the row is on screen, and a button to sync now.
fn history_sync_row(ui: &Rc<Ui>) -> adw::ActionRow {
    let row = adw::ActionRow::builder().title("History Sync").build();
    let spinner = gtk::Spinner::builder().valign(gtk::Align::Center).build();
    let button = gtk::Button::builder()
        .label("Sync Now")
        .valign(gtk::Align::Center)
        .build();
    row.add_suffix(&spinner);
    row.add_suffix(&button);
    let render = {
        let ui = Rc::clone(ui);
        let row = row.downgrade();
        let spinner = spinner.downgrade();
        let button = button.downgrade();
        move || -> bool {
            let (Some(row), Some(spinner), Some(button)) = (row.upgrade(), spinner.upgrade(), button.upgrade()) else {
                return false;
            };
            let status = ui.core.history_status.borrow().clone();
            row.set_subtitle(&dots_kept(&status.line(chrono::Utc::now().timestamp())));
            let running = status.is_running();
            spinner.set_visible(running);
            spinner.set_spinning(running);
            button.set_sensitive(!running);
            true
        }
    };
    render();
    {
        let ui = Rc::clone(ui);
        button.connect_clicked(move |_| {
            crate::history_sync::start(&ui.core, crate::history_sync::Trigger::Requested);
        });
    }
    {
        let render = render.clone();
        ui.core.hub.subscribe_widget(&row, move |_, event| {
            if matches!(event, AppEvent::HistorySyncStatus) {
                render();
            }
        });
    }
    glib::timeout_add_seconds_local(30, move || {
        if render() {
            glib::ControlFlow::Continue
        } else {
            glib::ControlFlow::Break
        }
    });
    row
}

fn begin_auth(ui: &Rc<Ui>, sign_in: &Rc<RefCell<SignIn>>, refresh: &Rc<dyn Fn()>) {
    let Some(client) = LastFmClient::new(None) else {
        return;
    };
    sign_in.borrow_mut().ask();
    refresh();
    let (tx, rx) = async_channel::bounded::<Result<String, String>>(1);
    std::thread::spawn(move || {
        let _ = tx.send_blocking(client.get_token());
    });
    let ui = Rc::clone(ui);
    let sign_in = Rc::clone(sign_in);
    let refresh = Rc::clone(refresh);
    glib::spawn_future_local(async move {
        match rx.recv().await {
            Ok(Ok(token)) => {
                let key = lastfm::api_key().unwrap_or("");
                let url = lastfm::auth_url(key, &token);
                sign_in.borrow_mut().answered(Some(token), None);
                refresh();
                gtk::UriLauncher::new(&url).launch(
                    Some(&ui.window),
                    None::<&gio::Cancellable>,
                    move |result| {
                        if let Err(err) = result {
                            crate::logger::warn("auth", &format!("browser launch failed: {err}"));
                            sign_in.borrow_mut().answered(None, Some(SignIn::NO_BROWSER));
                            refresh();
                        }
                    },
                );
                crate::logger::info("auth", "last.fm auth token requested, browser opened");
            }
            Ok(Err(err)) => {
                crate::logger::error("auth", &format!("auth.getToken failed: {err}"));
                sign_in.borrow_mut().answered(None, Some(SignIn::NOT_STARTED));
                refresh();
            }
            Err(_) => {}
        }
    });
}

fn finish_auth(
    ui: &Rc<Ui>,
    token: String,
    sign_in: &Rc<RefCell<SignIn>>,
    refresh: &Rc<dyn Fn()>,
) {
    let Some(client) = LastFmClient::new(None) else {
        return;
    };
    sign_in.borrow_mut().ask();
    refresh();
    let (tx, rx) = async_channel::bounded::<Result<(String, String), SessionRefusal>>(1);
    let asked = token.clone();
    std::thread::spawn(move || {
        let _ = tx.send_blocking(client.get_session(&asked));
    });
    let ui = Rc::clone(ui);
    let sign_in = Rc::clone(sign_in);
    let refresh = Rc::clone(refresh);
    glib::spawn_future_local(async move {
        match rx.recv().await {
            Ok(Ok((key, username))) => {
                let session = Session {
                    key,
                    username: username.clone(),
                };
                config::save_session(&session);
                *ui.core.session.borrow_mut() = Some(session);
                *sign_in.borrow_mut() = SignIn::default();
                crate::logger::info("auth", &format!("last.fm connected as {username}"));
                ui.core.hub.emit(&AppEvent::LastFmChanged);
                crate::scrobbler::startup_maintenance(&ui.core);
                refresh();
            }
            Ok(Err(SessionRefusal::NotApproved)) => {
                crate::logger::info("auth", "last.fm says the token is not approved yet");
                sign_in.borrow_mut().answered(Some(token), Some(SignIn::NOT_APPROVED));
                refresh();
            }
            Ok(Err(SessionRefusal::Failed(err))) => {
                crate::logger::error("auth", &format!("auth.getSession failed: {err}"));
                sign_in.borrow_mut().answered(None, Some(SignIn::NOT_CONFIRMED));
                refresh();
            }
            Err(_) => {}
        }
    });
}

fn about_group() -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title("About").build();
    let version_row = adw::ActionRow::builder()
        .title("Flaccy for Linux")
        .subtitle(dots_kept(&format!(
            "Version {} · GTK4 + GStreamer · sibling of the iOS FLAC player",
            env!("CARGO_PKG_VERSION")
        )))
        .build();
    group.add(&version_row);
    group
}
