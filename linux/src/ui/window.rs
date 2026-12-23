use crate::app::AppCore;
use crate::config;
use crate::events::{AppEvent, ScanFailure};
use crate::load_progress::{group_digits, LoadPhase};
use crate::ui::{self, toasts, Ui};
use adw::prelude::*;
use flaccy_shared::enrichment_job::{copy as job_copy, Activity};
use flaccy_shared::home_copy::song_count;
use flaccy_shared::track_revision::copy;
use gtk::glib;
use gtk::{gdk, gio};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// One entry of the library sidebar. The saved page is its `name`, never its
/// position, so adding a page cannot send a returning person somewhere else.
pub struct SidebarPage {
    pub name: &'static str,
    pub icon: &'static str,
    pub label: &'static str,
}

pub const SIDEBAR_PAGES: [SidebarPage; 10] = [
    SidebarPage { name: "home", icon: "flaccy-home-symbolic", label: "Home" },
    SidebarPage { name: "albums", icon: "flaccy-album-symbolic", label: "Albums" },
    SidebarPage { name: "songs", icon: "flaccy-song-symbolic", label: "Songs" },
    SidebarPage { name: "artists", icon: "flaccy-artists-symbolic", label: "Artists" },
    SidebarPage { name: "genres", icon: ui::genres::ICON, label: "Genres" },
    SidebarPage { name: "playlists", icon: "flaccy-playlist-symbolic", label: "Playlists" },
    SidebarPage { name: "stats", icon: "flaccy-stats-symbolic", label: "Stats" },
    SidebarPage { name: "wantlist", icon: "flaccy-wantlist-symbolic", label: "Wantlist" },
    SidebarPage { name: "downloads", icon: "flaccy-download-symbolic", label: "Downloads" },
    SidebarPage { name: "guide", icon: "flaccy-guide-symbolic", label: "Guide" },
];

/// The sidebar position of the page called `name`.
pub fn page_index(name: &str) -> Option<i32> {
    SIDEBAR_PAGES
        .iter()
        .position(|page| page.name == name)
        .map(|index| index as i32)
}

/// Selects the sidebar row of page `name`, which shows the page. A row that
/// is already selected is activated instead, so a page the search results
/// stand in front of comes back.
pub fn show_page(sidebar: &gtk::ListBox, name: &str) {
    if let Some(row) = page_index(name).and_then(|index| sidebar.row_at_index(index)) {
        if row.is_selected() {
            row.activate();
        } else {
            sidebar.select_row(Some(&row));
        }
    }
}

/// Puts the search results in front of a page that has no list of its own to
/// filter, for as long as the search box holds a query, then gives the page
/// back. Typing over a page pushed onto the library returns to the list the
/// query applies to. A search belongs to the place it was typed in: choosing
/// any page in the sidebar, the current one included, clears it and opens
/// that page whole.
fn attach_search_results(
    ui: &Rc<Ui>,
    stack: &gtk::Stack,
    nav: &adw::NavigationView,
    sidebar: &gtk::ListBox,
    search: &gtk::SearchEntry,
) {
    let behind: Rc<RefCell<Option<String>>> = Rc::new(RefCell::new(None));
    {
        let nav = nav.clone();
        let behind = Rc::clone(&behind);
        ui.core.hub.subscribe_widget(stack, move |stack, event| {
            let AppEvent::SearchChanged(query) = event else {
                return;
            };
            let visible = stack.visible_child_name().map(|name| name.to_string());
            let on_results = visible.as_deref() == Some(ui::search::PAGE);
            if query.trim().is_empty() {
                if on_results {
                    let page = behind.borrow_mut().take();
                    stack.set_visible_child_name(page.as_deref().unwrap_or("home"));
                }
                return;
            }
            let Some(visible) = visible else { return };
            if nav.visible_page().and_then(|page| page.tag()).as_deref() != Some("root") {
                nav.pop_to_tag("root");
            }
            if !on_results && !ui::search::page_filters_itself(&visible) {
                *behind.borrow_mut() = Some(visible);
                stack.set_visible_child_name(ui::search::PAGE);
            }
        });
    }
    {
        let action = gio::SimpleAction::new(
            ui::no_matches::SEARCH_EVERYTHING.trim_start_matches("win."),
            None,
        );
        let stack = stack.clone();
        let behind = Rc::clone(&behind);
        action.connect_activate(move |_, _| {
            let Some(visible) = stack.visible_child_name() else { return };
            if visible.as_str() == ui::search::PAGE {
                return;
            }
            *behind.borrow_mut() = Some(visible.to_string());
            stack.set_visible_child_name(ui::search::PAGE);
        });
        ui.window.add_action(&action);
    }
    let leave_search: Rc<dyn Fn(&gtk::ListBoxRow)> = {
        let stack = stack.clone();
        let search = search.clone();
        Rc::new(move |row| {
            let Some(page) = SIDEBAR_PAGES.get(row.index().max(0) as usize) else {
                return;
            };
            behind.borrow_mut().take();
            stack.set_visible_child_name(page.name);
            if !search.text().is_empty() {
                search.set_text("");
            }
        })
    };
    {
        let leave_search = Rc::clone(&leave_search);
        let nav = nav.clone();
        sidebar.connect_row_activated(move |_, row| {
            if nav.visible_page().and_then(|page| page.tag()).as_deref() != Some("root") {
                nav.pop_to_tag("root");
            }
            leave_search(row);
        });
    }
    sidebar.connect_row_selected(move |_, row| {
        if let Some(row) = row {
            leave_search(row);
        }
    });
}

/// Lays out every sidebar page the stack is not showing, one at a time and
/// only while the person has left the window alone for a moment, so GTK
/// builds, styles and sizes their widgets ahead of time and the first switch
/// to a page costs no more than the next. Songs is left out: its column view
/// opens in 14 ms cold but in 54 ms after being laid out unseen.
fn warm_hidden_pages(ui: &Rc<Ui>, stack: &gtk::Stack) {
    let last_input = Rc::new(Cell::new(std::time::Instant::now()));
    let watcher = gtk::EventControllerLegacy::new();
    watcher.set_propagation_phase(gtk::PropagationPhase::Capture);
    {
        let last_input = Rc::clone(&last_input);
        watcher.connect_event(move |_, _| {
            last_input.set(std::time::Instant::now());
            glib::Propagation::Proceed
        });
    }
    ui.window.add_controller(watcher.clone());
    let ui = Rc::clone(ui);
    let stack = stack.clone();
    let mut pending: Vec<&'static str> = SIDEBAR_PAGES.iter().rev().map(|page| page.name).collect();
    glib::timeout_add_local(std::time::Duration::from_millis(250), move || {
        let quiet = last_input.get().elapsed() >= std::time::Duration::from_secs(2);
        if !quiet || !stack.is_mapped() || stack.width() <= 0 {
            return glib::ControlFlow::Continue;
        }
        let Some(name) = pending.pop() else {
            ui.window.remove_controller(&watcher);
            return glib::ControlFlow::Break;
        };
        if name != "songs" && stack.visible_child_name().as_deref() != Some(name) {
            if let Some(page) = stack.child_by_name(name) {
                lay_out_unseen(&ui, &page, stack.width(), stack.height());
            }
        }
        glib::ControlFlow::Continue
    });
}

/// Maps `page` without showing it, sizes it to `width` by `height` and hides
/// it again, with `Ui::warming` set throughout.
fn lay_out_unseen(ui: &Ui, page: &gtk::Widget, width: i32, height: i32) {
    ui.warming.set(true);
    page.set_child_visible(true);
    let (min_width, ..) = page.measure(gtk::Orientation::Horizontal, -1);
    let width = width.max(min_width);
    let (min_height, ..) = page.measure(gtk::Orientation::Vertical, width);
    page.allocate(width, height.max(min_height), -1, None);
    page.set_child_visible(false);
    ui.warming.set(false);
}

/// The page a launch opens on: Home unless the person asked to be put back
/// where they left off. A demo run names its own page.
fn launch_page(core: &AppCore) -> String {
    if config::demo_mode() {
        return demo_start_page().to_string();
    }
    let config = core.config.borrow();
    if config.opens_on_home() {
        "home".to_string()
    } else {
        config.sidebar_page.clone()
    }
}

/// Coming back to Flaccy pulls whatever was scrobbled elsewhere meanwhile, so
/// the plays from a phone or another player are there on arrival.
fn sync_history_when_focused(window: &adw::ApplicationWindow, core: &Rc<AppCore>) {
    let weak = Rc::downgrade(core);
    window.connect_is_active_notify(move |window| {
        if !window.is_active() {
            return;
        }
        if let Some(core) = weak.upgrade() {
            crate::history_sync::start(&core, crate::history_sync::Trigger::Automatic);
        }
    });
}

pub fn build(app: &adw::Application, core: &Rc<AppCore>) -> adw::ApplicationWindow {
    ui::ui_scale::apply(core.config.borrow().ui_scale());
    prepare_icons();
    {
        let hub = Rc::clone(&core.hub);
        crate::theme::ThemeController::install(&core.config.borrow(), move || {
            hub.emit(&AppEvent::LookChanged);
        });
    }
    ui::lyrics_style::apply(core.config.borrow().lyrics_font_size);

    let (width, height) = demo_window_size().unwrap_or_else(|| {
        let config = core.config.borrow();
        (config.window_width.max(900), config.window_height.max(600))
    });
    let window = adw::ApplicationWindow::builder()
        .application(app)
        .title("Flaccy")
        .default_width(width)
        .default_height(height)
        .build();
    // Soft floor only — content reflows so the window can shrink well below
    // the desktop default without clipping into unusable chrome.
    window.set_size_request(320, 400);
    window.add_css_class("flaccy-window");
    sync_history_when_focused(&window, core);

    let nav = adw::NavigationView::new();
    nav.set_hexpand(true);
    nav.set_vexpand(true);
    let shell = adw::NavigationView::new();
    shell.set_hexpand(true);
    shell.set_vexpand(true);
    let ui = Rc::new(Ui {
        core: Rc::clone(core),
        nav: nav.clone(),
        shell: shell.clone(),
        window: window.clone(),
        query: Rc::new(RefCell::new(String::new())),
        scrollers: RefCell::new(Vec::new()),
        steppers: RefCell::new(Vec::new()),
        warming: Cell::new(false),
    });

    let header = adw::HeaderBar::builder()
        .title_widget(&adw::WindowTitle::new("Flaccy", ""))
        .build();

    let sidebar_toggle = gtk::ToggleButton::builder()
        .icon_name("flaccy-sidebar-symbolic")
        .tooltip_text("Show Sidebar")
        .visible(false)
        .build();
    sidebar_toggle.add_css_class("flat");
    header.pack_start(&sidebar_toggle);

    let rescan_button = gtk::Button::from_icon_name("flaccy-refresh-symbolic");
    rescan_button.set_tooltip_text(Some("Rescan Library"));
    {
        let core = Rc::clone(core);
        rescan_button.connect_clicked(move |_| core.rescan());
    }
    header.pack_start(&rescan_button);

    header.pack_start(&build_job_status(&ui));

    let menu = gio::Menu::new();
    menu.append(Some(flaccy_shared::home_copy::CUSTOMIZE_HOME), Some("app.customize-home"));
    menu.append(Some("Download from Link"), Some("app.downloads"));
    menu.append(Some(ui::playlist_import::TITLE), Some(ui::playlist_import::ACTION));
    menu.append(Some("Equalizer"), Some("app.equalizer"));
    menu.append(Some("Rescan Library"), Some("app.rescan"));
    menu.append(Some("Preferences"), Some("app.preferences"));
    let zoom = gio::Menu::new();
    zoom.append(Some("Zoom In"), Some("app.zoom-in"));
    zoom.append(Some("Zoom Out"), Some("app.zoom-out"));
    zoom.append(Some("Actual Size"), Some("app.zoom-reset"));
    menu.append_section(None, &zoom);
    menu.append(Some("About Flaccy"), Some("app.about"));
    menu.append(Some("Quit"), Some("app.quit"));
    let menu_button = gtk::MenuButton::builder()
        .icon_name("flaccy-menu-symbolic")
        .menu_model(&menu)
        .build();
    header.pack_end(&menu_button);

    let search = gtk::SearchEntry::builder()
        .placeholder_text("Search")
        .hexpand(true)
        .build();
    search.add_css_class("flaccy-search");
    // Cap search growth so a wide window still leaves room for the title/menu;
    // min width is intentionally soft so narrow windows can reclaim the bar.
    let search_clamp = adw::Clamp::builder()
        .maximum_size(260)
        .tightening_threshold(140)
        .child(&search)
        .build();
    search_clamp.set_hexpand(false);
    {
        let ui = Rc::clone(&ui);
        search.connect_search_changed(move |entry| {
            let text = entry.text().to_string();
            *ui.query.borrow_mut() = text.clone();
            ui.core.hub.emit(&AppEvent::SearchChanged(text));
        });
    }
    {
        let hub = Rc::clone(&core.hub);
        search.connect_activate(move |_| hub.emit(&AppEvent::SearchSubmitted));
    }
    header.pack_end(&search_clamp);

    let progress = gtk::ProgressBar::builder()
        .hexpand(true)
        .show_text(true)
        .text(LoadPhase::FindingFiles.headline())
        .build();
    progress.add_css_class("osd");
    let progress_revealer = gtk::Revealer::builder()
        .child(&progress)
        .transition_type(gtk::RevealerTransitionType::SlideDown)
        .build();
    {
        let progress = progress.clone();
        let rescan_button = rescan_button.clone();
        let show_scan = {
            let (progress, rescan_button) = (progress.clone(), rescan_button.clone());
            move |revealer: &gtk::Revealer| {
                progress.set_fraction(0.0);
                progress.set_text(Some(LoadPhase::OpeningLibrary.headline()));
                revealer.set_reveal_child(true);
                rescan_button.set_sensitive(false);
                let spinner = gtk::Spinner::new();
                spinner.start();
                rescan_button.set_child(Some(&spinner));
                rescan_button.set_tooltip_text(Some("Scanning…"));
            }
        };
        core.hub
            .subscribe_widget(&progress_revealer, move |revealer, event| match event {
                AppEvent::ScanStarted { is_asked: true } => show_scan(revealer),
                AppEvent::ScanProgress(state) => {
                    if state.phase == LoadPhase::ReadingTags && state.is_determinate() && !revealer.reveals_child() {
                        show_scan(revealer);
                    }
                    let detail = state.detail();
                    let headline = state.phase.headline();
                    progress.set_text(Some(&if detail.is_empty() {
                        headline.to_string()
                    } else {
                        format!("{headline} — {detail}")
                    }));
                    if state.is_determinate() || !state.is_active() {
                        progress.set_fraction(state.fraction_completed());
                    } else {
                        progress.pulse();
                    }
                }
                AppEvent::ScanFinished { .. } => {
                    revealer.set_reveal_child(false);
                    rescan_button.set_sensitive(true);
                    rescan_button.set_icon_name("flaccy-refresh-symbolic");
                    rescan_button.set_tooltip_text(Some("Rescan Library"));
                }
                _ => {}
            });
    }

    let stack = gtk::Stack::builder()
        .transition_type(gtk::StackTransitionType::None)
        .hexpand(true)
        .vexpand(true)
        // Only the visible page sizes the shell — otherwise Songs' wide
        // ColumnView (and other pages) permanently floor the window width.
        .hhomogeneous(false)
        .vhomogeneous(false)
        .build();
    stack.add_named(&ui::home::build(&ui), Some("home"));
    stack.add_named(&ui::albums::build(&ui), Some("albums"));
    stack.add_named(&ui::songs::build(&ui), Some("songs"));
    stack.add_named(&ui::artists::build(&ui), Some("artists"));
    stack.add_named(&ui::genres::build(&ui), Some("genres"));
    stack.add_named(&ui::playlists::build(&ui), Some("playlists"));
    stack.add_named(&ui::stats::build(&ui), Some("stats"));
    stack.add_named(&ui::wantlist::build(&ui), Some("wantlist"));
    stack.add_named(&ui::downloads::build(&ui), Some("downloads"));
    stack.add_named(&ui::guide::build(&ui), Some("guide"));
    stack.add_named(&ui::search::build(&ui), Some(ui::search::PAGE));

    let sidebar = gtk::ListBox::builder()
        .selection_mode(gtk::SelectionMode::Single)
        .build();
    sidebar.add_css_class("navigation-sidebar");
    sidebar.add_css_class("flaccy-sidebar");
    for page in &SIDEBAR_PAGES {
        sidebar.append(&sidebar_row(page.icon, page.label));
    }
    attach_wantlist_badge(core, &sidebar);
    attach_downloads_badge(core, &sidebar);
    let restoring_launch_page = Rc::new(Cell::new(true));
    {
        let sidebar = sidebar.clone();
        let wanted = launch_page(core);
        let restoring_launch_page = Rc::clone(&restoring_launch_page);
        glib::idle_add_local_once(move || {
            let index = page_index(&wanted)
                .or_else(|| page_index(config::DEFAULT_SIDEBAR_PAGE))
                .unwrap_or(0);
            if let Some(row) = sidebar.row_at_index(index) {
                sidebar.select_row(Some(&row));
                row.grab_focus();
            }
            restoring_launch_page.set(false);
        });
    }

    let root_page = adw::NavigationPage::builder()
        .title("Flaccy")
        .tag("root")
        .child(&stack)
        .build();
    nav.add(&root_page);

    let sidebar_scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&sidebar)
        .build();
    // Library nav as an OverlaySplitView so it can collapse into a hamburger
    // drawer below the desktop breakpoint without reserving permanent width.
    let library_split = adw::OverlaySplitView::builder()
        .content(&nav)
        .sidebar(&sidebar_scroll)
        .sidebar_position(gtk::PackType::Start)
        .show_sidebar(true)
        .collapsed(false)
        .max_sidebar_width(240.0)
        .min_sidebar_width(168.0)
        .enable_hide_gesture(true)
        // Edge-swipe open fights the hamburger at phone widths and can leave
        // the drawer stuck open with the toggle out of sync.
        .enable_show_gesture(false)
        .build();
    library_split.add_css_class("library-split");

    // Single source of truth between the hamburger and OverlaySplitView.
    // Without this, set_active ↔ show-sidebar notifies re-enter and can force
    // the drawer open (or permanent) at the narrowest widths.
    let sidebar_sync = Rc::new(Cell::new(false));
    {
        let stack = stack.clone();
        let nav = nav.clone();
        let core_for_rows = Rc::clone(core);
        let library_split = library_split.clone();
        let sidebar_sync = Rc::clone(&sidebar_sync);
        let sidebar_toggle = sidebar_toggle.clone();
        let restoring_launch_page = Rc::clone(&restoring_launch_page);
        sidebar.connect_row_selected(move |_, row| {
            let Some(row) = row else { return };
            let Some(page) = SIDEBAR_PAGES.get(row.index().max(0) as usize) else {
                return;
            };
            if !restoring_launch_page.get() {
                core_for_rows.config.borrow_mut().sidebar_page = page.name.to_string();
                core_for_rows.save_config();
            }
            crate::logger::info("ui", &format!("sidebar selected: {}", page.name));
            let restoring = restoring_launch_page.get();
            if !restoring && nav.visible_page().and_then(|p| p.tag()).as_deref() != Some("root") {
                nav.pop_to_tag("root");
            }
            stack.set_visible_child_name(page.name);
            // Drawer mode: pick a destination then get out of the way.
            if library_split.is_collapsed() && library_split.shows_sidebar() {
                sidebar_sync.set(true);
                library_split.set_show_sidebar(false);
                sidebar_toggle.set_active(false);
                sidebar_sync.set(false);
            }
        });
    }

    {
        let library_split = library_split.clone();
        let sidebar_sync = Rc::clone(&sidebar_sync);
        sidebar_toggle.connect_toggled(move |button| {
            if sidebar_sync.get() {
                return;
            }
            sidebar_sync.set(true);
            library_split.set_show_sidebar(button.is_active());
            sidebar_sync.set(false);
        });
    }
    {
        let sidebar_toggle = sidebar_toggle.clone();
        let sidebar_sync = Rc::clone(&sidebar_sync);
        library_split.connect_show_sidebar_notify(move |split| {
            if sidebar_sync.get() {
                return;
            }
            let shown = split.shows_sidebar();
            if sidebar_toggle.is_active() != shown {
                sidebar_sync.set(true);
                sidebar_toggle.set_active(shown);
                sidebar_sync.set(false);
            }
        });
    }

    attach_search_results(&ui, &stack, &nav, &sidebar, &search);
    warm_hidden_pages(&ui, &stack);

    let side_stack = gtk::Stack::builder()
        .transition_type(gtk::StackTransitionType::Crossfade)
        .build();
    side_stack.add_css_class("side-panel");
    side_stack.add_named(
        &ui::lyrics_panel::build(&ui, ui::lyrics_panel::LyricsOptions::sidebar()).widget,
        Some("lyrics"),
    );
    let queue_panel = ui::queue_panel::build(&ui, ui::queue_panel::QueueOptions::sidebar());
    side_stack.add_named(&queue_panel.widget, Some("queue"));
    let notes_panel = ui::behind_the_song::build(
        &ui,
        ui::behind_the_song::BehindTheSongOptions {
            show_title: true,
            open_lyrics: {
                let hub = Rc::clone(&core.hub);
                Rc::new(move || hub.emit(&AppEvent::LyricsToggled(true)))
            },
            open_queue: {
                let hub = Rc::clone(&core.hub);
                Rc::new(move || hub.emit(&AppEvent::QueueToggled(true)))
            },
        },
    );
    side_stack.add_named(&notes_panel.widget, Some("notes"));

    let panel_split = adw::OverlaySplitView::builder()
        .content(&library_split)
        .sidebar(&side_stack)
        .sidebar_position(gtk::PackType::End)
        .show_sidebar(false)
        .max_sidebar_width(360.0)
        .min_sidebar_width(260.0)
        .build();
    {
        let side_stack = side_stack.clone();
        let hub = Rc::clone(&core.hub);
        let core = Rc::clone(core);
        core.hub
            .clone()
            .subscribe_widget(&panel_split, move |split, event| {
                let Some((name, show)) = side_panel_toggle(event) else {
                    return;
                };
                if show {
                    let replaced = side_stack
                        .visible_child_name()
                        .filter(|open| open.as_str() != name && split.shows_sidebar());
                    side_stack.set_visible_child_name(name);
                    split.set_show_sidebar(true);
                    if let Some(closed) = replaced.and_then(|open| side_panel_event(&open, false)) {
                        hub.emit(&closed);
                    }
                } else if side_stack.visible_child_name().as_deref() == Some(name) {
                    split.set_show_sidebar(false);
                }
                remember_side_panel(&core, split, &side_stack);
            });
    }
    follow_panel_visibility(&panel_split, &side_stack, "queue", queue_panel.set_active);
    follow_panel_visibility(&panel_split, &side_stack, "notes", notes_panel.set_active);
    install_behind_the_song_action(app, &ui, &panel_split, &side_stack);
    restore_side_panel(core);
    {
        let core = Rc::clone(core);
        core.hub
            .clone()
            .subscribe_widget(&panel_split, move |_, event| {
                match event {
                    AppEvent::ShuffleChanged(_) | AppEvent::RepeatChanged(_) => {
                        core.persist_transport_modes()
                    }
                    // Warm the lyrics cache while the song plays, so opening the
                    // panel on the current track never spins.
                    AppEvent::TrackChanged(Some(track)) => core.prefetch_lyrics(track),
                    _ => {}
                }
            });
    }

    let inner = gtk::Box::new(gtk::Orientation::Vertical, 0);
    inner.append(&progress_revealer);
    inner.append(&panel_split);

    install_shell_breakpoints(
        &window,
        &library_split,
        &panel_split,
        &sidebar_toggle,
        &search_clamp,
        &search,
        &sidebar_sync,
    );

    let toast_overlay = adw::ToastOverlay::new();
    toast_overlay.set_child(Some(&inner));
    let live_toast: Rc<RefCell<Option<adw::Toast>>> = Rc::new(RefCell::new(None));
    let toast_core = Rc::clone(core);
    core.hub
        .subscribe_widget(&toast_overlay, move |overlay, event| {
            if let AppEvent::Toast(message) = event {
                show_toast(overlay, &live_toast, message);
            }
            if let AppEvent::PlaylistSongsRemoved { playlist_id, removed } = event {
                toasts::show(overlay, removed_toast(&toast_core, *playlist_id, removed.clone()));
            }
            if let AppEvent::NewMixPlaying { rel_path, title } = event {
                toasts::show(overlay, new_mix_toast(&toast_core, rel_path, title));
            }
            if let AppEvent::ScanFinished { added, removed, failure, is_asked } = event {
                let library_empty = toast_core.library.borrow().tracks.is_empty();
                if let Some(message) = scan_message(*added, *removed, failure.as_ref(), *is_asked, library_empty, &toast_core.music_root()) {
                    toasts::show(overlay, toasts::toast(&message));
                }
            }
        });

    let bubble_host = gtk::Overlay::new();
    let toolbar_view = adw::ToolbarView::new();
    toolbar_view.add_top_bar(&header);
    toolbar_view.set_content(Some(&toast_overlay));
    toolbar_view.add_bottom_bar(&ui::transport::build(&ui, &bubble_host));
    bubble_host.set_child(Some(&toolbar_view));

    let shell_root = adw::NavigationPage::builder()
        .title("Flaccy")
        .tag("shell")
        .child(&bubble_host)
        .build();
    shell.add(&shell_root);
    shell.set_pop_on_escape(true);

    window.set_content(Some(&shell));
    adopt_toolkit_icons(&window);
    crate::frame_stats::install(&window);
    announce_suspension(&window, &core.hub);

    register_actions(app, &ui, &search);
    {
        let core = Rc::clone(core);
        app.connect_shutdown(move |_| core.save_session_now(false));
    }
    {
        let downloads_action = gio::SimpleAction::new("downloads", None);
        let sidebar_for_action = sidebar.clone();
        downloads_action.connect_activate(move |_, _| {
            show_page(&sidebar_for_action, "downloads");
        });
        app.add_action(&downloads_action);
        app.set_accels_for_action("app.downloads", &["<Control>d"]);
    }
    {
        let show_page_action = gio::SimpleAction::new("show-page", Some(glib::VariantTy::STRING));
        let sidebar_for_action = sidebar.clone();
        show_page_action.connect_activate(move |_, name| {
            if let Some(name) = name.and_then(|name| name.str()) {
                show_page(&sidebar_for_action, name);
            }
        });
        window.add_action(&show_page_action);
    }
    {
        let locate_action = gio::SimpleAction::new("locate-current", None);
        let sidebar_for_action = sidebar.clone();
        let hub_core = Rc::clone(core);
        locate_action.connect_activate(move |_, _| {
            show_page(&sidebar_for_action, "songs");
            hub_core.hub.emit(&AppEvent::LocateCurrent);
        });
        app.add_action(&locate_action);
        app.set_accels_for_action("app.locate-current", &["<Control>j"]);
    }
    attach_space_handler(&ui);
    attach_playback_keys(&ui);
    attach_list_navigation(&ui);
    attach_search_reset(&ui, &search);
    schedule_demo_search(&search);
    ui::tab_drill::schedule(&window, &sidebar);
    attach_file_drop(&ui, &toast_overlay);
    attach_paste_to_download(&ui, &sidebar);
    ui::equalizer::install(&ui);
    schedule_demo_detail(&ui);
    {
        let ui = Rc::clone(&ui);
        glib::idle_add_local_once(move || crate::server_sync::register_ui(&ui));
    }

    {
        let core = Rc::clone(core);
        window.connect_close_request(move |window| {
            {
                let mut config = core.config.borrow_mut();
                config.window_width = window.width();
                config.window_height = window.height();
            }
            core.save_config();
            core.save_session_now(false);
            close_secondary_windows(window);
            crate::logger::info("lifecycle", "window closed, config saved");
            glib::Propagation::Proceed
        });
    }

    window
}

/// Closing the player ends the application, so every other window it owns goes
/// with it. A hidden equalizer window left behind would keep the process alive
/// with nothing on screen, and the next launch would then bring up that window
/// instead of the player.
fn close_secondary_windows(player: &adw::ApplicationWindow) {
    let Some(application) = player.application() else { return };
    for window in application.windows() {
        if &window != player.upcast_ref::<gtk::Window>() {
            window.destroy();
        }
    }
}

/// The ambient enrichment surface: one line in the header that counts down and
/// dismisses itself at zero. It is a `MenuButton` rather than a bare label
/// because while the job runs this is the only place it is visible, so it also
/// has to be the way in to the two things a reader can do about it. There is
/// deliberately no bar and no percentage — the work is unbounded network work,
/// so it is quoted as what is left.
fn build_job_status(ui: &Rc<Ui>) -> gtk::Revealer {
    let spinner = gtk::Spinner::new();
    let label = gtk::Label::new(None);
    label.add_css_class("caption");
    label.add_css_class("dim");
    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(6)
        .build();
    content.append(&spinner);
    content.append(&label);

    let summary = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .max_width_chars(30)
        .build();
    summary.add_css_class("caption");
    summary.add_css_class("dim");

    let find = gtk::Button::with_label(job_copy::FIND_MISSING_ARTWORK);
    find.add_css_class("flat");
    let settings = gtk::Button::with_label(job_copy::OPEN_LIBRARY_SETTINGS);
    settings.add_css_class("flat");

    let menu = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(8)
        .margin_top(10)
        .margin_bottom(10)
        .margin_start(10)
        .margin_end(10)
        .build();
    menu.append(&summary);
    menu.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
    menu.append(&find);
    menu.append(&settings);
    let popover = gtk::Popover::builder().child(&menu).build();

    let button = gtk::MenuButton::builder()
        .child(&content)
        .popover(&popover)
        .margin_start(4)
        .build();
    button.add_css_class("flat");

    {
        let ui = Rc::clone(ui);
        let popover = popover.clone();
        find.connect_clicked(move |_| {
            popover.popdown();
            let queued = crate::ui::retry_missing_artwork(&ui);
            ui.core
                .toast(&format!("Looking up artwork for {queued} albums…"));
        });
    }
    {
        let ui = Rc::clone(ui);
        let popover = popover.clone();
        settings.connect_clicked(move |_| {
            popover.popdown();
            crate::ui::prefs::present(&ui);
        });
    }

    let revealer = gtk::Revealer::builder()
        .child(&button)
        .transition_type(gtk::RevealerTransitionType::SlideRight)
        .build();
    {
        let button = button.clone();
        ui.core
            .hub
            .subscribe_widget(&revealer, move |revealer, event| {
                let AppEvent::EnrichmentProgress(job) = event else {
                    return;
                };
                summary.set_label(&job_copy::settled(job.remaining, job.exhausted));
                let Some(line) = job_copy::ambient(job) else {
                    spinner.stop();
                    revealer.set_reveal_child(false);
                    return;
                };
                label.set_label(&line);
                button.update_property(&[gtk::accessible::Property::Label(
                    &job_copy::accessibility(job),
                )]);
                if job.activity == Activity::Running {
                    spinner.start();
                } else {
                    spinner.stop();
                }
                revealer.set_reveal_child(true);
            });
    }
    revealer
}

/// Tells everything that animates on a timer when the window is suspended or
/// brought back, and wakes the shared equalizer metronome on resume.
/// Keeps the window's own buttons, and every dialog it presents, in Flaccy's
/// glyphs: when the window first shows, when maximizing rebuilds its buttons,
/// and when a dialog opens (once more a moment later, for the pages a dialog
/// builds after it is shown).
fn adopt_toolkit_icons(window: &adw::ApplicationWindow) {
    ui::icons::keep_adopted(window);
    window.connect_maximized_notify(|window| {
        let window = window.clone();
        glib::idle_add_local_once(move || ui::icons::adopt(&window));
    });
    window.connect_visible_dialog_notify(|window| {
        let Some(dialog) = window.visible_dialog() else {
            return;
        };
        ui::icons::adopt(&dialog);
        glib::timeout_add_local_once(std::time::Duration::from_millis(120), move || {
            ui::icons::adopt(&dialog);
        });
    });
}

fn announce_suspension(window: &adw::ApplicationWindow, hub: &Rc<crate::events::EventHub>) {
    let announcer = Rc::clone(hub);
    window.connect_suspended_notify(move |window| {
        let suspended = window.is_suspended();
        announcer.emit(&AppEvent::WindowSuspended(suspended));
        if !suspended {
            crate::ui::controls::resume_bars();
            if let Some(theme) = crate::theme::ThemeController::current() {
                theme.resume();
            }
        }
    });
}

const SHELL_COLLAPSE_WIDTH: f64 = 820.0;

/// If layout thrashing uncollapses the library while the window is still
/// phone-narrow, forces drawer mode again so the sidebar never gets stuck
/// permanent without a close affordance. A library that is already collapsed
/// (drawer open or closed) is left to the person.
fn force_compact_when_narrow(
    window: &adw::ApplicationWindow,
    library_split: &adw::OverlaySplitView,
    enter_compact: &Rc<impl Fn() + 'static>,
) {
    let library_split = library_split.clone();
    let enter_compact = Rc::clone(enter_compact);
    crate::ui::resize::watch_width(window, move |width, _| {
        if (width as f64) <= SHELL_COLLAPSE_WIDTH && !library_split.is_collapsed() {
            enter_compact();
        }
    });
}

/// Collapse the library nav and shrink secondary chrome once the window leaves
/// the comfortable desktop width. All toggle ↔ split writes go through
/// `sidebar_sync` so apply/unapply never fights the hamburger.
fn install_shell_breakpoints(
    window: &adw::ApplicationWindow,
    library_split: &adw::OverlaySplitView,
    panel_split: &adw::OverlaySplitView,
    sidebar_toggle: &gtk::ToggleButton,
    search_clamp: &adw::Clamp,
    search: &gtk::SearchEntry,
    sidebar_sync: &Rc<Cell<bool>>,
) {
    let enter_compact = {
        let library_split = library_split.clone();
        let sidebar_toggle = sidebar_toggle.clone();
        let search_clamp = search_clamp.clone();
        let sidebar_sync = Rc::clone(sidebar_sync);
        Rc::new(move || {
            sidebar_sync.set(true);
            library_split.set_collapsed(true);
            library_split.set_show_sidebar(false);
            sidebar_toggle.set_visible(true);
            sidebar_toggle.set_active(false);
            sidebar_sync.set(false);
            search_clamp.set_maximum_size(180);
            crate::logger::info("ui", "shell compact: library sidebar collapsed");
        })
    };
    let enter_comfortable = {
        let library_split = library_split.clone();
        let sidebar_toggle = sidebar_toggle.clone();
        let search_clamp = search_clamp.clone();
        let sidebar_sync = Rc::clone(sidebar_sync);
        Rc::new(move || {
            sidebar_sync.set(true);
            library_split.set_collapsed(false);
            library_split.set_show_sidebar(true);
            sidebar_toggle.set_visible(false);
            sidebar_toggle.set_active(false);
            sidebar_sync.set(false);
            search_clamp.set_maximum_size(260);
            crate::logger::info("ui", "shell comfortable: library sidebar restored");
        })
    };

    let collapse = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
        adw::BreakpointConditionLengthType::MaxWidth,
        SHELL_COLLAPSE_WIDTH,
        adw::LengthUnit::Px,
    ));
    {
        let enter_compact = Rc::clone(&enter_compact);
        collapse.connect_apply(move |_| enter_compact());
    }
    {
        let enter_comfortable = Rc::clone(&enter_comfortable);
        collapse.connect_unapply(move |_| enter_comfortable());
    }
    window.add_breakpoint(collapse);

    force_compact_when_narrow(window, library_split, &enter_compact);

    let narrow = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
        adw::BreakpointConditionLengthType::MaxWidth,
        520.0,
        adw::LengthUnit::Px,
    ));
    {
        let window = window.clone();
        let panel_split = panel_split.clone();
        let search_clamp = search_clamp.clone();
        let search = search.clone();
        narrow.connect_apply(move |_| {
            panel_split.set_min_sidebar_width(200.0);
            panel_split.set_max_sidebar_width(260.0);
            search_clamp.set_maximum_size(120);
            search.set_placeholder_text(Some(""));
            window.add_css_class("flaccy-narrow");
        });
    }
    {
        let window = window.clone();
        let panel_split = panel_split.clone();
        let search_clamp = search_clamp.clone();
        let search = search.clone();
        narrow.connect_unapply(move |_| {
            panel_split.set_min_sidebar_width(260.0);
            panel_split.set_max_sidebar_width(360.0);
            search.set_placeholder_text(Some("Search"));
            if (window.width() as f64) > SHELL_COLLAPSE_WIDTH {
                search_clamp.set_maximum_size(260);
            } else {
                search_clamp.set_maximum_size(180);
            }
            window.remove_css_class("flaccy-narrow");
        });
    }
    window.add_breakpoint(narrow);
}

/// Keeps an unseen-count badge on the Wantlist sidebar row, cleared when the
/// page is opened (WantlistSeen) and refreshed after every wantlist change.
fn attach_wantlist_badge(core: &Rc<AppCore>, sidebar: &gtk::ListBox) {
    let Some(row) = page_index("wantlist").and_then(|index| sidebar.row_at_index(index)) else {
        return;
    };
    let Some(row_box) = row.child().and_downcast::<gtk::Box>() else {
        return;
    };
    let badge = gtk::Label::new(None);
    badge.add_css_class("wantlist-badge");
    badge.set_hexpand(true);
    badge.set_halign(gtk::Align::End);
    badge.set_visible(false);
    row_box.append(&badge);

    let update = {
        let core = Rc::clone(core);
        let badge = badge.clone();
        move || {
            let count = core.db.unseen_wanted_count();
            badge.set_visible(count > 0);
            if count > 0 {
                badge.set_label(&count.to_string());
            }
        }
    };
    update();
    core.hub
        .subscribe_widget(&badge, move |_, event| match event {
            AppEvent::WantlistChanged | AppEvent::WantlistSeen => update(),
            _ => {}
        });
}

/// Keeps an active-count badge on the Downloads sidebar row so queued work is
/// visible from anywhere in the app.
fn attach_downloads_badge(core: &Rc<AppCore>, sidebar: &gtk::ListBox) {
    let Some(row) = page_index("downloads").and_then(|index| sidebar.row_at_index(index)) else {
        return;
    };
    let Some(row_box) = row.child().and_downcast::<gtk::Box>() else {
        return;
    };
    let badge = gtk::Label::new(None);
    badge.add_css_class("wantlist-badge");
    badge.set_hexpand(true);
    badge.set_halign(gtk::Align::End);
    badge.set_visible(false);
    row_box.append(&badge);

    let update = {
        let core = Rc::clone(core);
        let badge = badge.clone();
        move || {
            let count = core.db.active_download_count();
            badge.set_visible(count > 0);
            if count > 0 {
                badge.set_label(&count.to_string());
            }
        }
    };
    update();
    core.hub.subscribe_widget(&badge, move |_, event| {
        if let AppEvent::DownloadsChanged = event {
            update();
        }
    });
}

/// Ctrl+V anywhere outside a text field: if the clipboard holds a link, jump
/// to Downloads and queue it in one stroke.
fn attach_paste_to_download(ui: &Rc<Ui>, sidebar: &gtk::ListBox) {
    let controller = gtk::EventControllerKey::new();
    controller.set_propagation_phase(gtk::PropagationPhase::Capture);
    let window = ui.window.clone();
    let ui = Rc::clone(ui);
    let sidebar = sidebar.clone();
    controller.connect_key_pressed(move |_, key, _, modifiers| {
        if key != gdk::Key::v || !modifiers.contains(gdk::ModifierType::CONTROL_MASK) {
            return glib::Propagation::Proceed;
        }
        let editing = gtk::prelude::GtkWindowExt::focus(&ui.window)
            .map(|widget| widget.is::<gtk::Text>() || widget.is::<gtk::Entry>())
            .unwrap_or(false);
        if editing || ui.window.visible_dialog().is_some() {
            return glib::Propagation::Proceed;
        }
        let ui = Rc::clone(&ui);
        let sidebar = sidebar.clone();
        ui.window
            .clipboard()
            .read_text_async(None::<&gtk::gio::Cancellable>, move |result| {
                let Ok(Some(text)) = result else { return };
                if !crate::downloads::looks_like_url(text.trim()) {
                    return;
                }
                show_page(&sidebar, "downloads");
                crate::downloads::enqueue(&ui.core, text.trim());
            });
        glib::Propagation::Stop
    });
    window.add_controller(controller);
}

fn sidebar_row(icon: &str, label: &str) -> gtk::ListBoxRow {
    let row_box = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(12)
        .margin_top(8)
        .margin_bottom(8)
        .margin_start(6)
        .margin_end(6)
        .build();
    row_box.append(&gtk::Image::from_icon_name(icon));
    row_box.append(&gtk::Label::new(Some(label)));
    gtk::ListBoxRow::builder().child(&row_box).build()
}

fn register_actions(app: &adw::Application, ui: &Rc<Ui>, search: &gtk::SearchEntry) {
    let window = &ui.window;

    let rescan = gio::SimpleAction::new("rescan", None);
    {
        let core = Rc::clone(&ui.core);
        rescan.connect_activate(move |_, _| core.rescan());
    }
    app.add_action(&rescan);

    let import_playlist = gio::SimpleAction::new("import-playlist", None);
    {
        let ui = Rc::clone(ui);
        import_playlist.connect_activate(move |_, _| ui::playlist_import::choose(&ui));
    }
    app.add_action(&import_playlist);

    let preferences = gio::SimpleAction::new("preferences", None);
    {
        let ui = Rc::clone(ui);
        preferences.connect_activate(move |_, _| ui::prefs::present(&ui));
    }
    app.add_action(&preferences);

    let about = gio::SimpleAction::new("about", None);
    {
        let window = window.clone();
        about.connect_activate(move |_, _| present_about(&window));
    }
    app.add_action(&about);

    let quit = gio::SimpleAction::new("quit", None);
    {
        let app = app.clone();
        quit.connect_activate(move |_, _| app.quit());
    }
    app.add_action(&quit);

    let focus_search = gio::SimpleAction::new("focus-search", None);
    {
        let search = search.clone();
        focus_search.connect_activate(move |_, _| {
            search.grab_focus();
        });
    }
    ui.window.add_action(&focus_search);

    app.set_accels_for_action("win.focus-search", &["<Control>f"]);

    let playing_info = gio::SimpleAction::new("playing-info", None);
    {
        let ui = Rc::clone(ui);
        playing_info.connect_activate(move |_, _| ui::track_info::present_for_playing(&ui));
    }
    ui.window.add_action(&playing_info);
    app.set_accels_for_action("win.playing-info", &["<Control>i"]);
    app.set_accels_for_action("app.preferences", &["<Control>comma"]);

    let customize_home = gio::SimpleAction::new("customize-home", None);
    {
        let ui = Rc::clone(ui);
        customize_home.connect_activate(move |_, _| ui::home_customize::present(&ui));
    }
    app.add_action(&customize_home);

    let equalizer = gio::SimpleAction::new("equalizer", None);
    {
        let ui = Rc::clone(ui);
        equalizer.connect_activate(move |_, _| ui::equalizer::toggle(&ui));
    }
    app.add_action(&equalizer);
    app.set_accels_for_action("app.equalizer", &["<Control>e"]);
    app.set_accels_for_action("app.quit", &["<Control>q"]);

    add_string_action(ui, "play-album", |ui, key| {
        ui.core.play_album_key(key, false);
    });
    add_string_action(ui, "shuffle-album", |ui, key| {
        ui.core.play_album_key(key, true);
    });
    add_string_action(ui, "home-jump-remove", |ui, key| {
        ui.core.dismiss_jump_back_in(key);
    });
    add_string_action(ui, "album-play-next", |ui, key| {
        let library = ui.core.library.borrow().clone();
        if let Some(album) = library.album_by_key(key) {
            for track in album.tracks.iter().rev() {
                ui.core.player.insert_next(track.clone());
            }
        }
    });
    add_string_action(ui, "album-queue", |ui, key| {
        let library = ui.core.library.borrow().clone();
        if let Some(album) = library.album_by_key(key) {
            for track in &album.tracks {
                ui.core.player.add_to_queue(track.clone());
            }
        }
    });
    add_string_action(ui, "track-play-next", |ui, rel| {
        let library = ui.core.library.borrow().clone();
        if let Some(track) = library.track_by_rel_path(rel) {
            ui.core.player.insert_next(track.clone());
        }
    });
    add_string_action(ui, "track-queue", |ui, rel| {
        let library = ui.core.library.borrow().clone();
        if let Some(track) = library.track_by_rel_path(rel) {
            ui.core.player.add_to_queue(track.clone());
        }
    });
    add_string_action(ui, "track-love", |ui, rel| {
        ui.core.toggle_love(rel);
    });
    add_string_action(ui, "track-station", |ui, rel| {
        ui.core.start_track_station(rel);
    });
    add_string_action(ui, "track-info", |ui, rel| {
        ui::track_info::present_for_track(ui, rel);
    });
    add_string_action(ui, "track-song-volume", |ui, rel| {
        let track = ui.core.library.borrow().track_by_rel_path(rel).cloned();
        if let Some(track) = track.or_else(|| ui.core.player.current_track().filter(|track| track.rel_path == rel)) {
            ui::song_volume::present(ui, &track);
        }
    });
    add_string_action(ui, "track-preferred-version", |ui, rel| {
        ui::song_versions::present_for_track(ui, rel);
    });
    add_string_action(ui, "playlist-choose", |ui, rel| {
        ui::playlists::present_add_to_playlist(ui, rel);
    });
    add_string_action(ui, "track-delete", |ui, rel| {
        let library = ui.core.library.borrow().clone();
        if let Some(track) = library.track_by_rel_path(rel) {
            ui::delete::present_delete_tracks(ui, vec![track.clone()]);
        }
    });
    add_string_action(ui, "track-pin", |ui, rel| keep_songs(ui, vec![rel.to_string()], true));
    add_string_action(ui, "track-unpin", |ui, rel| keep_songs(ui, vec![rel.to_string()], false));
    add_string_action(ui, "album-pin", |ui, key| {
        keep_songs(ui, album_song_paths(ui, key), true);
    });
    add_string_action(ui, "album-unpin", |ui, key| {
        keep_songs(ui, album_song_paths(ui, key), false);
    });
    add_string_action(ui, "album-delete", |ui, key| {
        ui::delete::present_delete_album(ui, key);
    });
    add_string_action(ui, "artist-station", |ui, artist| {
        ui.core.start_artist_station(artist);
    });
    add_string_action(ui, "artist-go", |ui, artist| {
        ui::goto_artist(ui, artist);
    });
    add_string_action(ui, "artist-play", |ui, artist| {
        ui.core.play_artist(artist, false);
    });
    add_string_action(ui, "artist-shuffle", |ui, artist| {
        ui.core.play_artist(artist, true);
    });
    add_string_action(ui, "artist-play-next", |ui, artist| {
        for track in ui.core.artist_tracks(artist).into_iter().rev() {
            ui.core.player.insert_next(track);
        }
    });
    add_string_action(ui, "artist-queue", |ui, artist| {
        for track in ui.core.artist_tracks(artist) {
            ui.core.player.add_to_queue(track);
        }
    });
    add_string_action(ui, "genre-play", |ui, key| ui::genres::play(ui, key, false));
    add_string_action(ui, "genre-shuffle", |ui, key| ui::genres::play(ui, key, true));
    add_string_action(ui, "genre-play-next", |ui, key| ui::genres::queue(ui, key, true));
    add_string_action(ui, "genre-queue", |ui, key| ui::genres::queue(ui, key, false));
    add_string_action(ui, "track-go-album", |ui, rel| {
        ui::goto_album_of_track(ui, rel);
    });
    add_string_action(ui, "track-go-artist", |ui, rel| {
        let artist = ui
            .core
            .library
            .borrow()
            .track_by_rel_path(rel)
            .map(|track| track.artist.clone());
        if let Some(artist) = artist {
            ui::goto_artist(ui, &artist);
        }
    });
    add_string_action(ui, "album-go-artist", |ui, key| {
        let artist = ui
            .core
            .library
            .borrow()
            .album_by_key(key)
            .map(|album| album.artist.clone());
        if let Some(artist) = artist {
            ui::goto_artist(ui, &artist);
        }
    });
    add_string_action(ui, "track-restore", |ui, rel| {
        ui.core.restore_previous_version(rel);
    });
    add_string_action(ui, "track-reveal", |ui, rel| {
        let path = ui
            .core
            .library
            .borrow()
            .track_by_rel_path(rel)
            .map(|track| track.abs_path(&ui.core.music_root()));
        if let Some(path) = path {
            reveal_in_files(ui, path);
        }
    });
    add_string_action(ui, "album-reveal", |ui, key| {
        let path = ui
            .core
            .library
            .borrow()
            .album_by_key(key)
            .and_then(|album| {
                album
                    .tracks
                    .iter()
                    .find(|track| !crate::remote::is_remote(&track.rel_path))
            })
            .map(|track| track.abs_path(&ui.core.music_root()));
        if let Some(path) = path {
            reveal_in_files(ui, path);
        }
    });
    add_string_action(ui, "track-songlink", |ui, rel| {
        let library = ui.core.library.borrow().clone();
        if let Some(track) = library.track_by_rel_path(rel) {
            crate::songlink::copy_link(&ui.core, track.title.clone(), track.artist.clone(), false);
        }
    });
    add_string_action(ui, "track-share", |ui, rel| {
        let library = ui.core.library.borrow().clone();
        if let Some(track) = library.track_by_rel_path(rel) {
            ui::songlink_dialog::share(ui, track.title.clone(), track.artist.clone(), false);
        }
    });
    add_string_action(ui, "album-share", |ui, key| {
        let library = ui.core.library.borrow().clone();
        if let Some(album) = library.album_by_key(key) {
            ui::songlink_dialog::share(ui, album.title.clone(), album.artist.clone(), true);
        }
    });
    add_string_action(ui, "album-songlink", |ui, key| {
        let library = ui.core.library.borrow().clone();
        if let Some(album) = library.album_by_key(key) {
            crate::songlink::copy_link(&ui.core, album.title.clone(), album.artist.clone(), true);
        }
    });
    add_string_action(ui, "album-enrich", |ui, key| {
        let library = ui.core.library.borrow().clone();
        let Some(album) = library.album_by_key(key) else {
            return;
        };
        let complete = ui
            .core
            .db
            .album_info_status(&album.title, &album.artist)
            .is_some_and(|status| status.year_known && status.genre_known && status.has_cover);
        if complete {
            ui.core.toast("Metadata already complete");
            return;
        }
        crate::enrichment::request_album(&ui.core, &album.title, &album.artist);
        ui.core.toast(&format!("Enriching {}…", album.title));
    });
    add_string_action(ui, "album-info", |ui, key| {
        ui::track_info::present_for_album(ui, key);
    });
    add_string_action(ui, "album-artwork", |ui, key| {
        let library = ui.core.library.borrow().clone();
        if let Some(album) = library.album_by_key(key) {
            ui::artwork_editor::present(ui, album, None);
        }
    });
    add_string_action(ui, "album-station", |ui, key| {
        let library = ui.core.library.borrow().clone();
        if let Some(album) = library.album_by_key(key) {
            ui.core.start_artist_station(&album.artist.clone());
        }
    });

    let sleep_minutes = gio::SimpleAction::new("sleep-minutes", Some(glib::VariantTy::INT32));
    {
        let core = Rc::clone(&ui.core);
        sleep_minutes.connect_activate(move |_, parameter| {
            if let Some(minutes) = parameter.and_then(|v| v.get::<i32>()) {
                let request = flaccy_shared::play_on::SleepRequest::Minutes(minutes as i64);
                if !core.play_on.get().is_some_and(|play_on| play_on.sleep(request)) {
                    core.set_sleep_timer_minutes(minutes as i64);
                }
            }
        });
    }
    app.add_action(&sleep_minutes);

    let sleep_eot = gio::SimpleAction::new("sleep-end-of-track", None);
    {
        let core = Rc::clone(&ui.core);
        sleep_eot.connect_activate(move |_, _| {
            let request = flaccy_shared::play_on::SleepRequest::EndOfSong;
            if !core.play_on.get().is_some_and(|play_on| play_on.sleep(request)) {
                core.set_sleep_timer_end_of_track();
            }
        });
    }
    app.add_action(&sleep_eot);

    let sleep_cancel = gio::SimpleAction::new("sleep-cancel", None);
    {
        let core = Rc::clone(&ui.core);
        sleep_cancel.connect_activate(move |_, _| {
            let request = flaccy_shared::play_on::SleepRequest::Cancel;
            if !core.play_on.get().is_some_and(|play_on| play_on.sleep(request)) {
                core.cancel_sleep_timer();
            }
        });
    }
    app.add_action(&sleep_cancel);

    let next_track = gio::SimpleAction::new("next-track", None);
    {
        let core = Rc::clone(&ui.core);
        next_track.connect_activate(move |_, _| {
            core.next();
        });
    }
    app.add_action(&next_track);

    let previous_track = gio::SimpleAction::new("previous-track", None);
    {
        let core = Rc::clone(&ui.core);
        previous_track.connect_activate(move |_, _| core.previous());
    }
    app.add_action(&previous_track);

    let love_current = gio::SimpleAction::new("love-current", None);
    {
        let core = Rc::clone(&ui.core);
        love_current.connect_activate(move |_, _| {
            if let Some(track) = core.player.current_track() {
                core.toggle_love(&track.rel_path);
            }
        });
    }
    app.add_action(&love_current);

    let shortcuts = gio::SimpleAction::new("shortcuts", None);
    {
        let window = ui.window.clone();
        shortcuts.connect_activate(move |_, _| present_shortcuts(&window));
    }
    app.add_action(&shortcuts);

    app.set_accels_for_action("app.next-track", &["<Control>Right"]);
    app.set_accels_for_action("app.previous-track", &["<Control>Left"]);
    app.set_accels_for_action("app.love-current", &["<Control>l"]);
    app.set_accels_for_action("app.shortcuts", &["<Control>question"]);
    install_zoom_actions(app, ui);
    add_string_action(ui, "playlist-new-with-track", |ui, rel| {
        ui::playlists::prompt_new_playlist(ui, Some(rel.to_string()));
    });

    let playlist_add = gio::SimpleAction::new(
        "playlist-add",
        Some(&glib::VariantTy::new("(xs)").expect("valid variant type")),
    );
    {
        let ui = Rc::clone(ui);
        playlist_add.connect_activate(move |_, parameter| {
            let Some((playlist_id, rel)) = parameter.and_then(|v| v.get::<(i64, String)>()) else {
                return;
            };
            if let Err(err) = ui.core.db.add_track_to_playlist(playlist_id, &rel) {
                crate::logger::error("database", &format!("playlist add failed: {err}"));
            }
            ui.core.hub.emit(&AppEvent::LibraryReloaded);
        });
    }
    ui.window.add_action(&playlist_add);

    let playlist_remove = gio::SimpleAction::new(
        "playlist-remove-row",
        Some(&glib::VariantTy::new("(xx)").expect("valid variant type")),
    );
    {
        let ui = Rc::clone(ui);
        playlist_remove.connect_activate(move |_, parameter| {
            let Some((playlist_id, row_id)) = parameter.and_then(|v| v.get::<(i64, i64)>()) else {
                return;
            };
            ui::playlists::remove_entries(&ui, playlist_id, &[row_id]);
        });
    }
    ui.window.add_action(&playlist_remove);

    add_int64_action(ui, "smart-playlist-play", |ui, id| {
        ui::smart_playlists::play(ui, id, false);
    });
    add_int64_action(ui, "smart-playlist-shuffle", |ui, id| {
        ui::smart_playlists::play(ui, id, true);
    });
    add_int64_action(ui, "smart-playlist-play-next", |ui, id| {
        ui::smart_playlists::queue(ui, id, true);
    });
    add_int64_action(ui, "smart-playlist-queue", |ui, id| {
        ui::smart_playlists::queue(ui, id, false);
    });
    add_int64_action(ui, "smart-playlist-edit", |ui, id| {
        ui::smart_playlists::edit(ui, id);
    });
    add_int64_action(ui, "smart-playlist-save", |ui, id| {
        ui::smart_playlists::save_copy(ui, id);
    });
    add_int64_action(ui, "smart-playlist-delete", |ui, id| {
        ui::smart_playlists::confirm_delete(ui, id);
    });
    add_int64_action(ui, "playlist-play", |ui, id| {
        ui::playlists::play_playlist(ui, id, false);
    });
    add_int64_action(ui, "playlist-shuffle", |ui, id| {
        ui::playlists::play_playlist(ui, id, true);
    });
    add_int64_action(ui, "playlist-rename", |ui, id| {
        ui::playlists::prompt_rename_playlist(ui, id);
    });
    add_int64_action(ui, "playlist-play-next", |ui, id| {
        ui::playlists::queue_playlist(ui, id, true);
    });
    add_int64_action(ui, "playlist-copy-text", |ui, id| {
        ui::playlists::copy_playlist_text(ui, id);
    });
    add_int64_action(ui, "playlist-save-m3u", |ui, id| {
        ui::playlists::save_playlist_m3u(ui, id);
    });
    add_int64_action(ui, "playlist-household", |ui, id| {
        ui::playlists::toggle_household(ui, id);
    });
    add_int64_action(ui, "playlist-queue", |ui, id| {
        ui::playlists::queue_playlist(ui, id, false);
    });
    add_int64_action(ui, "playlist-duplicate", |ui, id| {
        ui::playlists::duplicate_playlist(ui, id);
    });
    add_int64_action(ui, "playlist-remove-missing", |ui, id| {
        ui::playlists::remove_missing(ui, id);
    });
    add_int64_action(ui, "playlist-suggestions-toggle", |ui, _| {
        let shown = ui::playlist_suggestions::is_shown(&ui.core);
        ui::playlist_suggestions::set_shown(&ui.core, !shown);
    });
    add_int64_action(ui, "playlist-pin", |ui, id| {
        keep_songs(ui, playlist_song_paths(ui, id), true);
    });
    add_int64_action(ui, "playlist-unpin", |ui, id| {
        keep_songs(ui, playlist_song_paths(ui, id), false);
    });
    add_int64_action(ui, "playlist-delete", |ui, id| {
        ui::playlists::confirm_delete_playlist(ui, id);
    });
    add_int64_action(ui, "playlist-cover-edit", |ui, id| {
        ui::artwork_editor::present_playlist(ui, id, None);
    });
    add_int64_action(ui, "playlist-cover-reset", |ui, id| {
        ui::playlist_cover::confirm_reset(ui, id);
    });
}

/// The paths of an album's songs.
fn album_song_paths(ui: &Rc<Ui>, key: &str) -> Vec<String> {
    ui.core
        .library
        .borrow()
        .album_by_key(key)
        .map(|album| album.tracks.iter().map(|track| track.rel_path.clone()).collect())
        .unwrap_or_default()
}

/// The paths of a playlist's songs.
fn playlist_song_paths(ui: &Rc<Ui>, playlist_id: i64) -> Vec<String> {
    ui.core
        .db
        .playlist_tracks(playlist_id)
        .into_iter()
        .map(|row| row.rel_path)
        .collect()
}

/// Keeps the remote songs among `paths` on this computer, or stops keeping
/// them. Local songs are left as they are.
pub(crate) fn keep_songs(ui: &Rc<Ui>, paths: Vec<String>, keep: bool) {
    let remote_paths = crate::remote::remote_paths(paths.iter().map(String::as_str));
    let Some(remote) = crate::remote::handle().filter(|_| !remote_paths.is_empty()) else {
        return;
    };
    if keep {
        remote.pin(&remote_paths);
    } else {
        remote.unpin(&remote_paths);
        let noun = if remote_paths.len() == 1 { "song" } else { "songs" };
        ui.core.toast(&format!(
            "Removed the download of {} {noun}. They stream from the server again.",
            remote_paths.len()
        ));
    }
}

/// Opens the system file manager with the given file selected (portal
/// OpenURI.OpenDirectory via gtk::FileLauncher).
fn reveal_in_files(ui: &Rc<Ui>, path: std::path::PathBuf) {
    let launcher = gtk::FileLauncher::new(Some(&gio::File::for_path(&path)));
    launcher.open_containing_folder(Some(&ui.window), gio::Cancellable::NONE, |result| {
        if let Err(err) = result {
            crate::logger::warn("ui", &format!("reveal in files failed: {err}"));
        }
    });
}

/// Accepts audio files, folders and playlists dropped anywhere on the window.
fn attach_file_drop(ui: &Rc<Ui>, host: &impl IsA<gtk::Widget>) {
    let drop = gtk::DropTarget::new(gdk::FileList::static_type(), gdk::DragAction::COPY);
    let ui = Rc::clone(ui);
    drop.connect_drop(move |_, value, _, _| {
        let Ok(files) = value.get::<gdk::FileList>() else {
            return false;
        };
        let paths: Vec<std::path::PathBuf> =
            files.files().iter().filter_map(|f| f.path()).collect();
        if paths.is_empty() {
            return false;
        }
        crate::logger::info(
            "library",
            &format!("drag-drop received {} item(s)", paths.len()),
        );
        import_dropped(&ui, paths);
        true
    });
    host.add_controller(drop);
}

/// Copies music into the library root and rescans. Playlists among `paths` come
/// last, so they find the music they came with.
fn import_dropped(ui: &Rc<Ui>, paths: Vec<std::path::PathBuf>) {
    let (playlists, music): (Vec<_>, Vec<_>) =
        paths.into_iter().partition(|path| ui::playlist_import::is_playlist(path));
    if music.is_empty() {
        return ui::playlist_import::run(ui, playlists);
    }
    let after = Rc::clone(ui);
    ui.core.import_dropped_paths(
        music,
        crate::ui::versions_dialog::confirm_replace(ui),
        Box::new(move |is_music_in| ui::playlist_import::run_after_music(&after, playlists, is_music_in)),
    );
}

fn present_about(window: &adw::ApplicationWindow) {
    let dialog = adw::AboutDialog::builder()
        .application_name("Flaccy")
        .application_icon("cc.midgarcorp.Flaccy")
        .developer_name("Midgar Oy")
        .version(env!("CARGO_PKG_VERSION"))
        .comments("Lossless music, in your color.")
        .website("https://midgarcorp.cc/flaccy")
        .issue_url("https://github.com/guitaripod/flaccy/issues")
        .copyright("© 2026 Midgar Oy")
        .license_type(gtk::License::Gpl30)
        .release_notes_version(env!("CARGO_PKG_VERSION"))
        .release_notes(
            "<p>A seek bar that never stops the music, and shows where a click \
             will land.</p>\
             <ul>\
             <li>Dragging the seek bar could freeze playback outright. Seeks \
             are now paced so the audio stream keeps up, and a stream that \
             ever stalls is reopened where it stopped.</li>\
             <li>Hover the seek bar to see the time a click would jump to — \
             and the lyric line sung there, when the song has synced \
             lyrics.</li>\
             <li>The seek and volume sliders were redrawn: a slim bar that \
             thickens and grows a knob under the pointer, a readout while \
             you drag, and the time remaining on the right, as on iPhone and \
             Mac.</li>\
             <li>Now Playing gains back and forward 15 seconds buttons; \
             Shift+← and Shift+→ do the same anywhere, and Ctrl+↑ and Ctrl+↓ \
             set the volume.</li>\
             <li>Click the speaker to mute and unmute. A focused slider \
             answers the arrow keys, Page Up and Down, Home, End and the \
             scroll wheel.</li>\
             </ul>",
        )
        .build();
    dialog.add_link("Flaccy for iPhone and Mac", crate::apple_apps::APP_STORE_URL);
    dialog.present(Some(window));
}

/// Tells the person the song they are hearing has a new mix on disk, and
/// offers to start it over so the player reads the new file.
fn new_mix_toast(core: &Rc<AppCore>, rel_path: &str, title: &str) -> adw::Toast {
    let toast = toasts::toast(&copy::fill(copy::NEW_MIX_OF, &[title]));
    toast.set_button_label(Some(copy::PLAY_FROM_START));
    toast.set_timeout(10);
    let core = Rc::clone(core);
    let rel_path = rel_path.to_string();
    toast.connect_button_clicked(move |_| core.reopen_if_playing(&rel_path, true));
    toast
}

/// Says how many songs left a playlist and offers to put them back where they
/// stood.
fn removed_toast(core: &Rc<AppCore>, playlist_id: i64, removed: Vec<crate::db::RemovedPlaylistEntry>) -> adw::Toast {
    let message = match removed.len() {
        1 => "Removed 1 song".to_string(),
        count => format!("Removed {count} songs"),
    };
    let toast = toasts::toast(&message);
    toast.set_button_label(Some("Undo"));
    toast.set_timeout(10);
    let core = Rc::clone(core);
    toast.connect_button_clicked(move |_| {
        if let Err(err) = core.db.restore_playlist_entries(playlist_id, &removed) {
            crate::logger::error("database", &format!("playlist restore failed: {err}"));
            core.toast("Couldn't put the songs back — the library database couldn't be written. Check free disk space and try again.");
        }
        core.hub.emit(&AppEvent::LibraryReloaded);
    });
    toast
}

/// One toast at a time: a new message retitles the one on screen instead of
/// queueing behind it, so a burst of Ctrl+= presses reads the final value the
/// moment the key goes up rather than replaying every step for three seconds each.
fn show_toast(overlay: &adw::ToastOverlay, live: &Rc<RefCell<Option<adw::Toast>>>, message: &str) {
    if let Some(toast) = live.borrow().as_ref() {
        toasts::say_instead(overlay, toast, message);
        return;
    }
    let toast = toasts::toast(message);
    {
        let live = Rc::clone(live);
        toast.connect_dismissed(move |_| {
            live.borrow_mut().take();
        });
    }
    *live.borrow_mut() = Some(toast.clone());
    toasts::show(overlay, toast);
}

/// Ctrl+= / Ctrl++ / Ctrl+- / Ctrl+0 zoom the whole interface, persisted in
/// `ui_scale` and mirrored by the Preferences spinner. Each step toasts the new
/// percentage so the reader can see where they landed.
fn install_zoom_actions(app: &adw::Application, ui: &Rc<Ui>) {
    let bind = |name: &str, accels: &[&str], delta: Option<f64>| {
        let action = gio::SimpleAction::new(name, None);
        let ui = Rc::clone(ui);
        action.connect_activate(move |_, _| {
            let current = ui.core.config.borrow().ui_scale();
            let target = match delta {
                Some(delta) => current + delta,
                None => config::UI_SCALE_DEFAULT,
            };
            set_ui_scale(&ui, target);
        });
        app.add_action(&action);
        app.set_accels_for_action(&format!("app.{name}"), accels);
    };
    bind(
        "zoom-in",
        &["<Control>equal", "<Control>plus", "<Control>KP_Add"],
        Some(config::UI_SCALE_STEP),
    );
    bind(
        "zoom-out",
        &["<Control>minus", "<Control>KP_Subtract"],
        Some(-config::UI_SCALE_STEP),
    );
    bind("zoom-reset", &["<Control>0", "<Control>KP_0"], None);
}

/// The one place the interface zoom changes: clamps, persists, restyles and
/// reports. Returns the scale that was actually applied.
pub fn set_ui_scale(ui: &Rc<Ui>, scale: f64) -> f64 {
    let scale = config::clamp_ui_scale(scale.clamp(config::UI_SCALE_MIN, config::UI_SCALE_MAX));
    let changed = {
        let mut config = ui.core.config.borrow_mut();
        let changed = (config.ui_scale() - scale).abs() > f64::EPSILON;
        config.ui_scale = scale;
        changed
    };
    if changed {
        ui.core.save_config();
        ui::ui_scale::apply(scale);
        crate::logger::info(
            "ui",
            &format!("interface scale set to {}%", ui::ui_scale::percent(scale)),
        );
    }
    ui.core
        .toast(&format!("Interface {}%", ui::ui_scale::percent(scale)));
    scale
}

fn present_shortcuts(window: &adw::ApplicationWindow) {
    let groups: [(&str, &[(&str, &str)]); 5] = [
        (
            "Playback",
            &[
                ("Space", "Play / Pause"),
                ("Ctrl+→", "Next track"),
                ("Ctrl+←", "Previous track"),
                ("Shift+→", "Forward 15 seconds"),
                ("Shift+←", "Back 15 seconds"),
                ("Ctrl+↑", "Volume up"),
                ("Ctrl+↓", "Volume down"),
                ("Ctrl+Shift+↑", "This song louder by 0.5 dB"),
                ("Ctrl+Shift+↓", "This song quieter by 0.5 dB"),
                ("Ctrl+L", "Love current track"),
                ("Ctrl+J", "Show the playing song in Songs"),
            ],
        ),
        (
            "Navigation",
            &[
                ("J / K", "Scroll the list"),
                ("G G", "Jump to top"),
                ("Shift+G", "Jump to bottom"),
            ],
        ),
        (
            "View",
            &[
                ("Ctrl++", "Zoom in"),
                ("Ctrl+-", "Zoom out"),
                ("Ctrl+0", "Actual size"),
                ("Ctrl+Shift+N", "Show or hide Behind the Song"),
            ],
        ),
        (
            "Equalizer",
            &[
                ("Ctrl+E", "Show or hide the equalizer"),
                ("← →", "Select a band"),
                ("↑ ↓", "Raise or lower by 0.5 dB"),
                ("Shift+↑ ↓", "Raise or lower by 2 dB"),
                ("Alt+↑ ↓", "Raise or lower by 0.1 dB"),
                ("0", "Reset the band"),
                ("Space", "Hold to compare"),
                ("Ctrl+Z", "Undo"),
                ("Ctrl+Shift+Z", "Redo"),
            ],
        ),
        (
            "Library",
            &[
                ("Ctrl+F", "Search"),
                ("Ctrl+D", "Downloads"),
                ("Ctrl+V", "Download link from clipboard"),
                ("Ctrl+,", "Preferences"),
                ("Ctrl+?", "Keyboard shortcuts"),
                ("Ctrl+Q", "Quit"),
            ],
        ),
    ];
    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(18)
        .margin_top(20)
        .margin_bottom(24)
        .margin_start(24)
        .margin_end(24)
        .build();
    for (title, entries) in groups {
        let section = gtk::Box::new(gtk::Orientation::Vertical, 8);
        let heading = gtk::Label::builder().label(title).xalign(0.0).build();
        heading.add_css_class("heading");
        section.append(&heading);
        for (accel, description) in entries {
            let row = gtk::Box::new(gtk::Orientation::Horizontal, 16);
            let description_label = gtk::Label::builder()
                .label(*description)
                .xalign(0.0)
                .hexpand(true)
                .build();
            row.append(&description_label);
            let accel_label = gtk::Label::new(Some(accel));
            accel_label.add_css_class("keycap");
            row.append(&accel_label);
            section.append(&row);
        }
        content.append(&section);
    }
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(
        &adw::HeaderBar::builder()
            .title_widget(&adw::WindowTitle::new("Keyboard Shortcuts", ""))
            .build(),
    );
    toolbar.set_content(Some(&content));
    let dialog = adw::Dialog::builder()
        .content_width(420)
        .child(&toolbar)
        .build();
    dialog.present(Some(window));
}

fn add_string_action(ui: &Rc<Ui>, name: &str, handler: impl Fn(&Rc<Ui>, &str) + 'static) {
    let action = gio::SimpleAction::new(name, Some(glib::VariantTy::STRING));
    let ui_for_handler = Rc::clone(ui);
    action.connect_activate(move |_, parameter| {
        if let Some(value) = parameter.and_then(|v| v.get::<String>()) {
            handler(&ui_for_handler, &value);
        }
    });
    ui.window.add_action(&action);
}

fn add_int64_action(ui: &Rc<Ui>, name: &str, handler: impl Fn(&Rc<Ui>, i64) + 'static) {
    let action = gio::SimpleAction::new(name, Some(glib::VariantTy::INT64));
    let ui_for_handler = Rc::clone(ui);
    action.connect_activate(move |_, parameter| {
        if let Some(value) = parameter.and_then(|v| v.get::<i64>()) {
            handler(&ui_for_handler, value);
        }
    });
    ui.window.add_action(&action);
}

/// Vim-style navigation for the visible library page, run in the capture phase
/// so it beats the views' own type-ahead. Space is left to the play/pause
/// handler, modifier combos fall through to accelerators (search is Ctrl+F),
/// and nothing fires while a dialog is open or a text field is being edited.
fn attach_list_navigation(ui: &Rc<Ui>) {
    let controller = gtk::EventControllerKey::new();
    controller.set_propagation_phase(gtk::PropagationPhase::Capture);
    let key_ui = Rc::clone(ui);
    let key_shell = ui.shell.clone();
    let pending_g: Rc<Cell<Option<std::time::Instant>>> = Rc::new(Cell::new(None));
    controller.connect_key_pressed(move |_, key, _, modifiers| {
        if key_shell
            .visible_page()
            .and_then(|page| page.tag())
            .as_deref()
            == Some("now-playing")
        {
            return glib::Propagation::Proceed;
        }
        if key_ui.window.visible_dialog().is_some() || is_editing(&key_ui) {
            return glib::Propagation::Proceed;
        }
        if modifiers.intersects(
            gdk::ModifierType::CONTROL_MASK
                | gdk::ModifierType::ALT_MASK
                | gdk::ModifierType::SUPER_MASK,
        ) {
            return glib::Propagation::Proceed;
        }
        if handle_vim_navigation(&key_ui, key, &pending_g) {
            return glib::Propagation::Stop;
        }
        glib::Propagation::Proceed
    });
    ui.window.add_controller(controller);
}

/// Escape in the search field clears the query and hands focus back to the
/// library so the vim keys work again immediately.
fn attach_search_reset(ui: &Rc<Ui>, search: &gtk::SearchEntry) {
    let stop_window = ui.window.clone();
    search.connect_stop_search(move |entry| {
        entry.set_text("");
        gtk::prelude::GtkWindowExt::set_focus(&stop_window, gtk::Widget::NONE);
    });
}

const CHORD_WINDOW: std::time::Duration = std::time::Duration::from_millis(600);

/// Vim-style scrolling for the visible library page: j/k step the list,
/// gg jumps to the top, Shift+G to the bottom. A lone g is swallowed while the
/// chord window is open; returns whether the key was consumed.
fn handle_vim_navigation(
    ui: &Rc<Ui>,
    key: gdk::Key,
    pending_g: &Cell<Option<std::time::Instant>>,
) -> bool {
    let chord_open = pending_g
        .take()
        .is_some_and(|since| since.elapsed() < CHORD_WINDOW);
    match key {
        gdk::Key::j | gdk::Key::k | gdk::Key::G => {}
        gdk::Key::g if chord_open => {}
        gdk::Key::g => {
            pending_g.set(Some(std::time::Instant::now()));
            return true;
        }
        _ => return false,
    }
    if let Some(step) = ui.active_stepper() {
        step(match key {
            gdk::Key::j => ui::Step::Forward,
            gdk::Key::k => ui::Step::Back,
            gdk::Key::G => ui::Step::Last,
            _ => ui::Step::First,
        });
        return true;
    }
    let Some(scroll) = ui.active_scroller() else {
        return true;
    };
    let vadj = scroll.vadjustment();
    let step = vadj.step_increment().max(48.0);
    let target = match key {
        gdk::Key::j => vadj.value() + step,
        gdk::Key::k => vadj.value() - step,
        gdk::Key::G => vadj.upper(),
        _ => vadj.lower(),
    };
    vadj.set_value(target);
    true
}

fn attach_space_handler(ui: &Rc<Ui>) {
    let controller = gtk::EventControllerKey::new();
    let ui_ref = Rc::clone(ui);
    controller.connect_key_pressed(move |_, key, _, _| {
        if key == gdk::Key::space && !is_editing(&ui_ref) && ui_ref.window.visible_dialog().is_none() {
            ui_ref.core.toggle_play_pause();
            return glib::Propagation::Stop;
        }
        glib::Propagation::Proceed
    });
    ui.window.add_controller(controller);
}

/// Whether the keyboard is typing into a text field, where every key belongs
/// to the text rather than to playback or navigation.
fn is_editing(ui: &Ui) -> bool {
    gtk::prelude::GtkWindowExt::focus(&ui.window)
        .map(|widget| widget.is::<gtk::Text>() || widget.is::<gtk::Entry>())
        .unwrap_or(false)
}

/// Ctrl+↑/↓ move the volume by a sixteenth, as ⌘↑/↓ do on the Mac.
const VOLUME_KEY_STEP: f64 = 1.0 / 16.0;
/// Ctrl+Shift+↑/↓ move the playing song's own volume by half a decibel.
const SONG_VOLUME_MODIFIERS: gdk::ModifierType =
    gdk::ModifierType::CONTROL_MASK.union(gdk::ModifierType::SHIFT_MASK);

#[derive(Clone, Copy, Debug, PartialEq)]
enum PlaybackKey {
    Skip(f64),
    Volume(f64),
    SongVolume(i32),
}

fn playback_key(key: gdk::Key, modifiers: gdk::ModifierType) -> Option<PlaybackKey> {
    let held = modifiers
        & (gdk::ModifierType::SHIFT_MASK
            | gdk::ModifierType::CONTROL_MASK
            | gdk::ModifierType::ALT_MASK
            | gdk::ModifierType::SUPER_MASK);
    let skip = ui::now_playing::SKIP_SECONDS;
    match key {
        gdk::Key::Left | gdk::Key::KP_Left if held == gdk::ModifierType::SHIFT_MASK => {
            Some(PlaybackKey::Skip(-skip))
        }
        gdk::Key::Right | gdk::Key::KP_Right if held == gdk::ModifierType::SHIFT_MASK => {
            Some(PlaybackKey::Skip(skip))
        }
        gdk::Key::Up | gdk::Key::KP_Up if held == gdk::ModifierType::CONTROL_MASK => {
            Some(PlaybackKey::Volume(VOLUME_KEY_STEP))
        }
        gdk::Key::Down | gdk::Key::KP_Down if held == gdk::ModifierType::CONTROL_MASK => {
            Some(PlaybackKey::Volume(-VOLUME_KEY_STEP))
        }
        gdk::Key::Up | gdk::Key::KP_Up if held == SONG_VOLUME_MODIFIERS => {
            Some(PlaybackKey::SongVolume(1))
        }
        gdk::Key::Down | gdk::Key::KP_Down if held == SONG_VOLUME_MODIFIERS => {
            Some(PlaybackKey::SongVolume(-1))
        }
        _ => None,
    }
}

/// Shift+←/→ skip 15 seconds, Ctrl+↑/↓ step the volume and Ctrl+Shift+↑/↓
/// the playing song's own volume from anywhere in the window, Now Playing included. Caught in the capture phase so a focused
/// list can't swallow them, and left alone while a text field is being edited
/// or a dialog is open.
fn attach_playback_keys(ui: &Rc<Ui>) {
    let controller = gtk::EventControllerKey::new();
    controller.set_propagation_phase(gtk::PropagationPhase::Capture);
    let key_ui = Rc::clone(ui);
    controller.connect_key_pressed(move |_, key, _, modifiers| {
        let Some(action) = playback_key(key, modifiers) else {
            return glib::Propagation::Proceed;
        };
        if key_ui.window.visible_dialog().is_some() || is_editing(&key_ui) {
            return glib::Propagation::Proceed;
        }
        match action {
            PlaybackKey::Skip(seconds) => key_ui.core.skip_by(seconds),
            PlaybackKey::Volume(delta) => key_ui.core.nudge_volume(delta),
            PlaybackKey::SongVolume(steps) => key_ui.core.nudge_song_gain(steps),
        }
        glib::Propagation::Stop
    });
    ui.window.add_controller(controller);
}

/// Lets GTK find Flaccy's own glyphs and its app icon wherever this copy was
/// started from (`ui::icons::folders_around`). Copies installed for the person
/// or the system are on the default search path already; extra entries are
/// harmless.
fn prepare_icons() {
    let Some(display) = gdk::Display::default() else {
        return;
    };
    let theme = gtk::IconTheme::for_display(&display);
    for folder in std::env::current_exe().map(|exe| ui::icons::folders_around(&exe)).unwrap_or_default() {
        theme.add_search_path(&folder);
    }
    ui::icons::name_window_icon(&theme);
}

/// Records which side panel the shell is showing so the next launch reopens it.
fn remember_side_panel(core: &Rc<AppCore>, split: &adw::OverlaySplitView, side_stack: &gtk::Stack) {
    let panel = if split.shows_sidebar() {
        side_stack.visible_child_name().map(|name| name.to_string())
    } else {
        None
    };
    let panel = panel.unwrap_or_default();
    if core.config.borrow().side_panel == panel {
        return;
    }
    core.config.borrow_mut().side_panel = panel;
    core.save_config();
}

/// Keeps a side panel live only while it is the one showing, so a closed
/// queue or Behind the Song (the default) never rebuild on track changes; opening
/// one reads once.
fn follow_panel_visibility(
    split: &adw::OverlaySplitView,
    side_stack: &gtk::Stack,
    name: &'static str,
    set_active: Rc<dyn Fn(bool)>,
) {
    let shown = Rc::new(Cell::new(false));
    let sync = {
        let split = split.clone();
        let side_stack = side_stack.clone();
        Rc::new(move || {
            let visible = split.shows_sidebar()
                && side_stack.visible_child_name().as_deref() == Some(name);
            if shown.replace(visible) != visible {
                set_active(visible);
            }
        })
    };
    {
        let sync = Rc::clone(&sync);
        split.connect_show_sidebar_notify(move |_| sync());
    }
    side_stack.connect_visible_child_name_notify(move |_| sync());
}

/// Ctrl+Shift+N shows or hides Behind the Song: Now Playing's own column
/// while that view is open, else the side panel.
fn install_behind_the_song_action(
    app: &adw::Application,
    ui: &Rc<Ui>,
    split: &adw::OverlaySplitView,
    side_stack: &gtk::Stack,
) {
    let action = gio::SimpleAction::new("behind-the-song", None);
    let shell = ui.shell.clone();
    let split = split.clone();
    let side_stack = side_stack.clone();
    let hub = Rc::clone(&ui.core.hub);
    action.connect_activate(move |_, _| {
        let now_playing = shell
            .visible_page()
            .filter(|page| page.tag().as_deref() == Some("now-playing"));
        if let Some(page) = now_playing {
            let _ = page.activate_action("np.behind-the-song", None);
            return;
        }
        let shown = split.shows_sidebar() && side_stack.visible_child_name().as_deref() == Some("notes");
        hub.emit(&AppEvent::BehindTheSongToggled(!shown));
    });
    ui.window.add_action(&action);
    app.set_accels_for_action("win.behind-the-song", &["<Control><Shift>n"]);
}

/// The side panel an event shows or hides, by its name in the side stack.
fn side_panel_toggle(event: &AppEvent) -> Option<(&'static str, bool)> {
    match event {
        AppEvent::LyricsToggled(show) => Some(("lyrics", *show)),
        AppEvent::QueueToggled(show) => Some(("queue", *show)),
        AppEvent::BehindTheSongToggled(show) => Some(("notes", *show)),
        _ => None,
    }
}

/// The event that shows or hides the side panel called `name`.
fn side_panel_event(name: &str, show: bool) -> Option<AppEvent> {
    match name {
        "lyrics" => Some(AppEvent::LyricsToggled(show)),
        "queue" => Some(AppEvent::QueueToggled(show)),
        "notes" => Some(AppEvent::BehindTheSongToggled(show)),
        _ => None,
    }
}

/// Reopens the side panel the shell was left on. Deferred so the panels are
/// realized (and the shell breakpoints have run) before one slides in.
fn restore_side_panel(core: &Rc<AppCore>) {
    let panel = core.config.borrow().side_panel.clone();
    if panel.is_empty() {
        return;
    }
    let hub = Rc::clone(&core.hub);
    glib::timeout_add_local_once(std::time::Duration::from_millis(150), move || {
        if let Some(event) = side_panel_event(&panel, true) {
            hub.emit(&event);
        }
    });
}

/// Demo mode helper: FLACCY_DEMO_SEARCH types its value into the search box
/// once the library has had time to load, and FLACCY_DEMO_SEARCH_ENTER then
/// presses Enter in it.
fn schedule_demo_search(search: &gtk::SearchEntry) {
    if !config::demo_mode() {
        return;
    }
    let Ok(query) = std::env::var("FLACCY_DEMO_SEARCH") else {
        return;
    };
    let search = search.clone();
    glib::timeout_add_local_once(std::time::Duration::from_millis(2500), move || {
        search.set_text(&query);
        crate::logger::info("ui", &format!("demo search: {query}"));
        if std::env::var_os("FLACCY_DEMO_SEARCH_ENTER").is_some() {
            glib::timeout_add_local_once(std::time::Duration::from_millis(1200), move || {
                search.emit_activate();
            });
        }
    });
}

/// Demo mode helper: FLACCY_DEMO_DETAIL pushes the named album's detail page
/// once the library is loaded, so marketing screenshots can show album detail
/// without input automation; FLACCY_DEMO_PLAYLIST_PAGE does the same for the
/// named playlist.
fn schedule_demo_detail(ui: &Rc<Ui>) {
    if !config::demo_mode() {
        return;
    }
    if let Some(wanted) = std::env::var("FLACCY_DEMO_DETAIL").ok() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local(std::time::Duration::from_millis(700), move || {
            let library = ui.core.library.borrow().clone();
            let Some(album) = library.albums.iter().find(|a| a.title == wanted).cloned() else {
                return glib::ControlFlow::Continue;
            };
            crate::ui::albums::push_album_detail(&ui, &album);
            glib::ControlFlow::Break
        });
    }
    if let Some(wanted) = std::env::var("FLACCY_DEMO_PLAYLIST_PAGE").ok() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local(std::time::Duration::from_millis(700), move || {
            let Some(id) = ui
                .core
                .db
                .fetch_playlists()
                .into_iter()
                .find(|row| row.name == wanted)
                .map(|row| row.id)
            else {
                return glib::ControlFlow::Continue;
            };
            crate::ui::playlists::push_playlist_detail(&ui, id);
            glib::ControlFlow::Break
        });
    }
    if let Some(artist) = std::env::var("FLACCY_DEMO_ARTIST").ok() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local(std::time::Duration::from_millis(700), move || {
            let name = {
                let library = ui.core.library.borrow();
                library.owns_artist(&artist).then(|| library.artist_name(&artist))
            };
            let Some(name) = name else {
                return glib::ControlFlow::Continue;
            };
            crate::ui::artist_page::push_artist_page(&ui, &name);
            glib::ControlFlow::Break
        });
    }
    if std::env::var_os("FLACCY_DEMO_LYRICS").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui.core.hub.emit(&AppEvent::LyricsToggled(true));
        });
    }
    if std::env::var_os("FLACCY_DEMO_NOTES").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui.core.hub.emit(&AppEvent::BehindTheSongToggled(true));
        });
    }
    if std::env::var_os("FLACCY_DEMO_NOWPLAYING").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1500), move || {
            ui::now_playing::present(&ui);
        });
    }
    if let Ok(position) = std::env::var("FLACCY_DEMO_GUIDE") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(3000), move || {
            ui::guide::show(&ui, position.parse().ok());
        });
    }
    if std::env::var_os("FLACCY_DEMO_PREFS").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui::prefs::present(&ui);
        });
    }
    if let Ok(spec) = std::env::var("FLACCY_DEMO_ADD_SERVER") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui::servers::present_add_tested(&ui, &spec);
        });
    }
    if std::env::var_os("FLACCY_DEMO_SONG_VERSIONS").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(5000), move || {
            ui::song_versions::present(&ui);
        });
    }
    if let Some(spec) = std::env::var("FLACCY_DEMO_SHARE").ok() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            let (artist, title) = spec.split_once('|').unwrap_or(("Pantera", "Domination"));
            ui::songlink_dialog::share(&ui, title.to_string(), artist.to_string(), false);
        });
    }
    if std::env::var_os("FLACCY_DEMO_LYRIC_SHARE").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(2500), move || {
            let line = std::env::var("FLACCY_DEMO_LYRIC_SHARE_LINE")
                .ok()
                .and_then(|line| line.parse().ok());
            ui::lyric_share_dialog::present_for_current(&ui, line);
        });
    }
    if let Ok(spec) = std::env::var("FLACCY_DEMO_MEANING") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(2500), move || {
            ui::meaning_dialog::present_for_current(&ui, spec.trim().parse().ok());
        });
    }
    if std::env::var_os("FLACCY_DEMO_SAMPLE").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            crate::samples::download(&ui.core);
        });
    }
    if std::env::var_os("FLACCY_DEMO_ZOOM_BURST").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            for _ in 0..5 {
                let current = ui.core.config.borrow().ui_scale();
                set_ui_scale(&ui, current + config::UI_SCALE_STEP);
            }
        });
    }
    if std::env::var_os("FLACCY_DEMO_SCRUB_DRILL").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local(std::time::Duration::from_millis(500), move || {
            if ui.core.player.current_track().is_none() {
                return glib::ControlFlow::Continue;
            }
            let core = Rc::clone(&ui.core);
            glib::timeout_add_local_once(std::time::Duration::from_millis(1500), move || {
                crate::scrub_drill::run(&core);
            });
            glib::ControlFlow::Break
        });
    }
    if std::env::var_os("FLACCY_DEMO_REEXPORT").is_some() {
        let core = Rc::clone(&ui.core);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            crate::reexport_drill::run(&core);
        });
    }
    if let Ok(spec) = std::env::var("FLACCY_DEMO_REMOTE") {
        let core = Rc::clone(&ui.core);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            crate::remote_drill::run(&core, &spec);
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_SMART") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(2500), move || {
            ui::smart_playlists::demo(&ui, &mode);
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_GENRES") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(2500), move || {
            ui::genres::demo(&ui, &mode);
        });
    }
    if std::env::var("FLACCY_DEMO_SOUND_CHECK").is_ok_and(|mode| mode == "drill") {
        let core = Rc::clone(&ui.core);
        glib::timeout_add_local_once(std::time::Duration::from_millis(3000), move || {
            crate::sound_check::drill(&core);
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_TRACK_INFO") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(2500), move || {
            ui::track_info::demo(&ui, &mode);
        });
    }
    if let Some(dropped) = std::env::var_os("FLACCY_DEMO_DROP") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(3000), move || {
            import_dropped(&ui, std::env::split_paths(&dropped).collect());
        });
    }
    if let Ok(spec) = std::env::var("FLACCY_DEMO_ARTWORK") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui::artwork_demo::open(&ui, &spec);
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_PLAYLIST_COVER") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui::playlist_cover_demo::open(&ui, &mode);
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_SERVER_UI") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(3000), move || {
            crate::server_sync::open_demo_ui(&ui, &mode);
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_PLAY_ON") {
        crate::play_on::demo::start(ui, &mode);
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_EQ_UI") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui::equalizer::demo::open(&ui, &mode);
        });
    }
    if std::env::var_os("FLACCY_DEMO_EQ_UI_DRIVE").is_some() {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            ui::equalizer::demo::drive(&ui);
        });
    }
    if let Ok(level) = std::env::var("FLACCY_DEMO_SONG_VOLUME") {
        let ui = Rc::clone(ui);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1800), move || {
            let first = ui.core.library.borrow().tracks.first().cloned();
            if let Some(track) = first {
                ui.core.player.play_queue(vec![track.clone()], 0);
                ui.core.set_song_gain(&track, level.parse().unwrap_or(35));
                ui::song_volume::present(&ui, &track);
            }
        });
    }
    if let Ok(mode) = std::env::var("FLACCY_DEMO_EQ") {
        let core = Rc::clone(&ui.core);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            crate::eq::exercise::run(&core, &mode);
        });
    }
    if std::env::var_os("FLACCY_DEMO_ABOUT").is_some() {
        let window = ui.window.clone();
        glib::timeout_add_local_once(std::time::Duration::from_millis(1400), move || {
            present_about(&window);
        });
    }
}

/// Demo mode helper: FLACCY_DEMO_VIEW picks the initially selected sidebar page
/// (home, albums, songs, artists, playlists, stats, wantlist, downloads, guide)
/// so marketing screenshots can be captured without input automation.
/// FLACCY_DEMO_HOME opens Home. Defaults to albums.
fn demo_start_page() -> &'static str {
    if std::env::var_os("FLACCY_DEMO_HOME").is_some() {
        return "home";
    }
    let wanted = std::env::var("FLACCY_DEMO_VIEW").unwrap_or_default();
    SIDEBAR_PAGES
        .iter()
        .find(|page| page.name == wanted)
        .map(|page| page.name)
        .unwrap_or(config::DEFAULT_SIDEBAR_PAGE)
}

/// A narrow Home demo opens at phone width so the compact arrangement shows.
fn demo_window_size() -> Option<(i32, i32)> {
    if !config::demo_mode() {
        return None;
    }
    if let Some((width, height)) = std::env::var("FLACCY_DEMO_SIZE")
        .ok()
        .and_then(|size| size.split_once('x').map(|(w, h)| (w.to_string(), h.to_string())))
    {
        if let (Ok(width), Ok(height)) = (width.parse(), height.parse()) {
            return Some((width, height));
        }
    }
    match std::env::var("FLACCY_DEMO_HOME").ok().as_deref() {
        Some("narrow") => Some((420, 900)),
        Some(_) => Some((1440, 900)),
        None => None,
    }
}

/// What the end of a scan says: a failure with its cause and the fix, the counts when something changed, the folders that
/// could not be read, nothing for an empty library (its page already says where the music goes), a missing folder (an
/// unplugged drive) by name, and a short "up to date" otherwise, for the person who asked.
fn scan_message(
    added: usize,
    removed: usize,
    failure: Option<&ScanFailure>,
    is_asked: bool,
    library_empty: bool,
    folder: &std::path::Path,
) -> Option<String> {
    let changes = match (added, removed) {
        (0, 0) => None,
        (0, _) => Some(format!("{} removed", song_count(removed))),
        (_, 0) => Some(format!("{} added", song_count(added))),
        _ => Some(format!("{} added · {} removed", song_count(added), group_digits(removed))),
    };
    let message = match failure {
        Some(ScanFailure::Folders(said)) => changes.map_or_else(|| said.clone(), |changes| format!("{changes}. {said}")),
        Some(ScanFailure::FolderAway) if library_empty => return None,
        Some(ScanFailure::FolderAway) => crate::music_folder::away_message(folder),
        Some(ScanFailure::Folder(cause)) => format!("Couldn't read the music folder: {cause}. Choose another one in Preferences."),
        Some(ScanFailure::Library(cause)) => format!("Couldn't update the library: {cause}. Restart Flaccy to try again."),
        None if changes.is_none() && (library_empty || !is_asked) => return None,
        None => changes.unwrap_or_else(|| "Library up to date".to_owned()),
    };
    Some(message)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    fn said(added: usize, removed: usize) -> Option<String> {
        scan_message(added, removed, None, true, false, Path::new("/"))
    }

    #[test]
    fn a_scan_says_only_what_changed() {
        assert_eq!(said(1_500, 0).as_deref(), Some("1\u{202f}500 songs added"));
        assert_eq!(said(0, 1).as_deref(), Some("1 song removed"));
        assert_eq!(said(12, 3).as_deref(), Some("12 songs added · 3 removed"));
        assert_eq!(said(0, 0).as_deref(), Some("Library up to date"));
    }

    #[test]
    fn a_scan_nobody_asked_for_speaks_up_only_with_news() {
        let said = |added, failure| scan_message(added, 0, failure, false, false, Path::new("/run/media/ada/Drive"));
        assert_eq!(said(0, None), None);
        assert_eq!(said(1, None).as_deref(), Some("1 song added"));
        assert!(said(0, Some(&ScanFailure::FolderAway)).is_some_and(|said| said.starts_with("Can't find ")));
    }

    #[test]
    fn an_empty_library_is_left_to_its_own_page() {
        assert_eq!(scan_message(0, 0, None, true, true, Path::new("/")), None);
        assert_eq!(scan_message(0, 0, Some(&ScanFailure::FolderAway), true, true, Path::new("/")), None);
    }

    #[test]
    fn a_folder_that_could_not_be_read_is_named_beside_what_changed() {
        let unread = ScanFailure::Folders("Couldn't read Band: Permission denied.".to_owned());
        assert_eq!(scan_message(0, 0, Some(&unread), true, false, Path::new("/")).as_deref(), Some("Couldn't read Band: Permission denied."));
        assert_eq!(scan_message(3, 0, Some(&unread), true, false, Path::new("/")).as_deref(), Some("3 songs added. Couldn't read Band: Permission denied."));
    }

    #[test]
    fn a_library_without_its_drive_says_so() {
        let said = scan_message(0, 0, Some(&ScanFailure::FolderAway), true, false, Path::new("/run/media/ada/Drive"));
        assert_eq!(said.as_deref(), Some("Can't find /run/media/ada/Drive. Reconnect its drive, or choose another music folder in Preferences."));
    }
}
