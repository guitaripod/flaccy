use crate::events::AppEvent;
use crate::musicvideo::playback::StageState;
use crate::ui::comments_panel;
use crate::ui::context;
use crate::ui::controls::{
    apply_repeat, build_volume_control, set_love_appearance,
};
use crate::ui::lyrics_panel::{self, LyricsOptions, LyricsPanel, Presentation, Words};
use crate::ui::press::{gone_while_empty, link};
use crate::ui::queue_panel::{self, QueueOptions};
use crate::ui::seek_bar;
use crate::ui::slider::SliderMetrics;
use crate::ui::stage_layout::{Arrangement, LyricsStyle, Placement, Rect, Side, DEFAULT_ASPECT};
use crate::ui::stage_swipe::{self, Swiped};
use crate::ui::video_stage::{Layer, Pulled, VideoStage};
use crate::ui::video_view::{self, VideoView};
use crate::ui::Ui;
use adw::prelude::*;
use crate::library::Track;
use flaccy_shared::track_revision::copy;
use gtk::gdk;
use gtk::gio;
use gtk::glib;
use gtk::pango;
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::Duration;

/// The skip buttons either side of previous/next, matching the ±15 s the
/// iPhone and Mac players offer, and the Shift+←/→ shortcuts.
pub const SKIP_SECONDS: f64 = 15.0;
/// The dock's side padding plus some slack: an optional control only comes
/// back once it fits with room to spare, so the dock never flickers at the edge.
const DOCK_CHROME: i32 = 64;
/// The space between the dock's controls, and in a window with no room for it.
const DOCK_SPACING: i32 = 16;
const TIGHT_DOCK_SPACING: i32 = 6;
/// The space between the panels' buttons, also between a button's symbol and
/// its word, the space in a window with no room for it, and the slack the
/// header keeps for a queue whose count grows by a digit.
const TOGGLE_SPACING: i32 = 8;
const TIGHT_TOGGLE_SPACING: i32 = 2;
const HEADER_SLACK: i32 = 16;
/// How long the header, the dock and the pointer stay up over a playing video
/// after the pointer last moved.
const CHROME_LINGER: Duration = Duration::from_millis(2500);
/// How long the title card stays up after a song starts on the stage.
const CARD_HOLD: Duration = Duration::from_secs(6);
/// The logical size the stage's cover is decoded at: its largest drawn size.
const COVER_SIZE: u32 = 600;
/// How long the page rests before its closed panels are filled.
const PANELS_WARM_AFTER: Duration = Duration::from_millis(700);
/// Below this width only one panel stays open beside the lyrics.
const ONE_PANEL_WIDTH: i32 = 640;

/// Full-window "focus" player pushed onto the outer nav (ui.shell): one stage
/// for every song. The music video, found and synced to the lossless file on
/// its own, fills it as far as the window allows, with its glow around it;
/// until its first frame, and for a song that has none, the cover stands in
/// its place, square, with the title under it, and opens out into the video
/// once it plays. Lyrics, and Up Next or the video's Comments (one side
/// panel, two toggles), are laid beside, under or over the picture, the side
/// they keep to is an option, and the header and dock float over a playing
/// video and step out of the way while the pointer rests. The artist and
/// album labels navigate to their library pages.
pub fn present(ui: &Rc<Ui>) {
    if ui
        .shell
        .visible_page()
        .and_then(|page| page.tag())
        .as_deref()
        == Some("now-playing")
    {
        return;
    }

    let backdrop = gtk::Picture::builder()
        .content_fit(gtk::ContentFit::Cover)
        .hexpand(true)
        .vexpand(true)
        .build();
    backdrop.add_css_class("np-backdrop");

    let scrim = gtk::Box::new(gtk::Orientation::Vertical, 0);
    scrim.add_css_class("np-scrim");
    scrim.set_hexpand(true);
    scrim.set_vexpand(true);

    let cover = gtk::Picture::builder()
        .content_fit(gtk::ContentFit::Cover)
        .build();
    cover.set_overflow(gtk::Overflow::Hidden);
    cover.add_css_class("np-poster");
    let poster = editable_poster(ui, &cover);

    let seek = seek_bar::build(ui, SliderMetrics::HERO, false);
    let transport = TransportControls::new(ui);
    let volume = build_volume_control(ui);

    let current_rel: Rc<RefCell<Option<String>>> = Rc::new(RefCell::new(None));
    {
        let ui = Rc::clone(ui);
        let current_rel = Rc::clone(&current_rel);
        transport.love.connect_clicked(move |_| {
            if let Some(rel) = current_rel.borrow().clone() {
                ui.core.toggle_love(&rel);
            }
        });
    }

    let lyrics = lyrics_panel::build(ui, LyricsOptions::in_view());
    lyrics.widget.add_css_class("np-view");
    lyrics.widget.add_css_class("np-stage-lyrics");

    let queue = queue_panel::build(ui, QueueOptions::in_view());
    queue.widget.add_css_class("np-view");
    let comments = comments_panel::build(ui);
    comments.widget.add_css_class("np-view");
    let side = gtk::Stack::builder()
        .transition_type(gtk::StackTransitionType::Crossfade)
        .transition_duration(160)
        .hhomogeneous(false)
        .vhomogeneous(false)
        .build();
    side.add_css_class("np-view");
    side.add_css_class("np-stage-queue");
    side.add_named(&queue.widget, Some("queue"));
    side.add_named(&comments.widget, Some("comments"));

    let video = video_view::build(ui);
    let card = title_card(ui);
    let stage = VideoStage::default();
    stage.set_zoom(crate::ui::ui_scale::current());
    stage.set_layer(Layer::Ambient, Some(&video.ambient));
    stage.set_layer(Layer::Poster, Some(&poster));
    stage.set_layer(Layer::Video, Some(&video.picture));
    context::attach_playing_context_menu(&video.picture, &ui.core, || false);
    stage.set_layer(Layer::Status, Some(&video.status));
    stage.set_layer(Layer::Lyrics, Some(&lyrics.widget));
    stage.set_layer(Layer::Card, Some(&card.widget));
    stage.set_layer(Layer::Queue, Some(&side));
    stage.set_picture(true, 1.0);

    // Suppresses the config write while the view restores saved panels or the
    // width adaptation folds one away, so a narrow window never overwrites the
    // panel layout the user actually chose.
    let syncing = Rc::new(Cell::new(true));

    let (lyrics_toggle, lyrics_label) = toggle_button("flaccy-lyrics-symbolic", "Lyrics");
    lyrics_toggle.set_tooltip_text(Some("Lyrics (Ctrl+Shift+L)"));
    let (queue_toggle, queue_label) = toggle_button("flaccy-queue-symbolic", "Up Next");
    queue_toggle.set_tooltip_text(Some("Up Next (Ctrl+K)"));
    let (notes_toggle, notes_label) = toggle_button("flaccy-behind-the-song-symbolic", "Behind the Song");
    notes_toggle.set_tooltip_text(Some("Behind the Song (Ctrl+Shift+N)"));
    let (comments_toggle, comments_label) = toggle_button("flaccy-comments-symbolic", "Comments");
    comments_toggle.set_tooltip_text(Some("What people say under the song\u{2019}s music video"));
    comments_toggle.set_visible(crate::musicvideo::available());

    let fullscreen = gtk::Button::from_icon_name("flaccy-fullscreen-symbolic");
    fullscreen.add_css_class("flat");
    fullscreen.set_tooltip_text(Some("Full Screen (F11)"));

    let toggles = gtk::Box::new(gtk::Orientation::Horizontal, TOGGLE_SPACING);
    toggles.set_halign(gtk::Align::Center);
    toggles.add_css_class("np-toggles");
    toggles.append(&lyrics_toggle);
    toggles.append(&notes_toggle);
    toggles.append(&queue_toggle);
    toggles.append(&comments_toggle);

    let notes = crate::ui::behind_the_song::build(
        ui,
        crate::ui::behind_the_song::BehindTheSongOptions {
            show_title: false,
            open_lyrics: {
                let toggle = lyrics_toggle.clone();
                Rc::new(move || toggle.set_active(true))
            },
            open_queue: {
                let toggle = queue_toggle.clone();
                Rc::new(move || toggle.set_active(true))
            },
        },
    );
    notes.widget.add_css_class("np-view");
    side.add_named(&notes.widget, Some("notes"));

    let controls_row = gtk::CenterBox::new();
    volume.container.set_margin_start(DOCK_SPACING);
    controls_row.set_center_widget(Some(&transport.container));
    controls_row.set_end_widget(Some(&volume.container));

    let np_transport = gtk::Box::new(gtk::Orientation::Vertical, 10);
    np_transport.add_css_class("np-transport");
    np_transport.append(&seek.container);
    np_transport.append(&controls_row);

    let header = adw::HeaderBar::builder()
        .title_widget(&toggles)
        .show_end_title_buttons(true)
        .build();
    header.add_css_class("flat");
    header.pack_end(&fullscreen);
    header.pack_end(&video.tools);

    let toolbar = adw::ToolbarView::new();
    toolbar.add_css_class("np-toolbar");
    toolbar.set_top_bar_style(adw::ToolbarStyle::Flat);
    toolbar.set_extend_content_to_top_edge(true);
    toolbar.set_extend_content_to_bottom_edge(true);
    toolbar.add_top_bar(&header);
    toolbar.set_content(Some(&stage));
    toolbar.add_bottom_bar(&np_transport);

    let overlay = gtk::Overlay::new();
    overlay.add_css_class("np-root");
    overlay.set_child(Some(&backdrop));
    overlay.add_overlay(&scrim);
    overlay.add_overlay(&toolbar);
    overlay.add_overlay(&seek.bubble);
    overlay.add_overlay(&volume.bubble);

    let chrome = StageChrome::new(
        ui,
        &toolbar,
        [header.upcast_ref(), np_transport.upcast_ref(), side.upcast_ref()],
        &stage,
        &card,
        &video,
        &lyrics,
    );
    chrome.install(&overlay);

    let layout = Rc::new(Layout {
        ui: Rc::clone(ui),
        stage: stage.clone(),
        toolbar: toolbar.clone(),
        side: side.clone(),
        lyrics_toggle: lyrics_toggle.clone(),
        queue_toggle: queue_toggle.clone(),
        notes_toggle: notes_toggle.clone(),
        comments_toggle: comments_toggle.clone(),
        set_presentation: Rc::clone(&lyrics.set_presentation),
        set_lyrics_insets: Rc::clone(&lyrics.set_insets),
        set_lyrics_covered: Rc::clone(&lyrics.set_covered),
        set_queue_foot: Rc::clone(&queue.set_foot),
        set_queue_covered: Rc::clone(&queue.set_covered),
        side_pages: [comments.widget.clone(), notes.widget.clone()],
        chrome,
    });
    stage_swipe::install(&stage, swiped(ui, &layout));
    follow_the_stage(&layout, &video, &lyrics.set_caption_layout, &cover, &card);

    {
        let layout = Rc::clone(&layout);
        let set_active = Rc::clone(&lyrics.set_active);
        let ui = Rc::clone(ui);
        let syncing = Rc::clone(&syncing);
        lyrics_toggle.connect_toggled(move |button| {
            let active = button.is_active();
            set_active(active);
            layout.apply();
            if !syncing.get() {
                ui.core.config.borrow_mut().np_show_lyrics = active;
                ui.core.save_config();
            }
        });
    }
    wire_side_toggle(
        ui,
        &layout,
        &queue_toggle,
        &[&notes_toggle, &comments_toggle],
        Rc::clone(&queue.set_active),
        remember_queue,
        &syncing,
    );
    wire_side_toggle(
        ui,
        &layout,
        &notes_toggle,
        &[&queue_toggle, &comments_toggle],
        Rc::clone(&notes.set_active),
        remember_notes,
        &syncing,
    );
    wire_side_toggle(
        ui,
        &layout,
        &comments_toggle,
        &[&queue_toggle, &notes_toggle],
        Rc::clone(&comments.set_active),
        remember_comments,
        &syncing,
    );
    {
        let layout = Rc::clone(&layout);
        let ui = Rc::clone(ui);
        video.lyrics_style.connect_active_name_notify(move |group| {
            let style = LyricsStyle::from_id(group.active_name().as_deref().unwrap_or_default());
            ui.core.config.borrow_mut().np_video_lyrics = style.id().to_string();
            ui.core.save_config();
            layout.apply();
        });
    }
    restore_chosen_panels(ui, &layout);
    let dock = DockFit {
        transport: transport.container.clone(),
        skips: transport.skips.to_vec(),
        volume: volume.container.clone(),
        skip_width: Cell::new(0),
        volume_width: Cell::new(0),
    };
    let head = HeaderFit::new(
        &header,
        &toggles,
        [
            (&lyrics_toggle, &lyrics_label),
            (&notes_toggle, &notes_label),
            (&queue_toggle, &queue_label),
            (&comments_toggle, &comments_label),
        ],
        &fullscreen,
        &video.tools,
    );
    install_now_playing_width_adaptation(ui, &overlay, &layout, dock, head, &syncing);

    {
        let layout = Rc::clone(&layout);
        layout.apply_sides(ui.core.config.borrow().np_swap_sides);
        let ui = Rc::clone(ui);
        video.lyrics_right.connect_active_notify(move |switch| {
            let swapped = switch.is_active();
            if ui.core.config.borrow().np_swap_sides == swapped {
                return;
            }
            ui.core.config.borrow_mut().np_swap_sides = swapped;
            ui.core.save_config();
            layout.apply_sides(swapped);
        });
    }
    install_fullscreen(ui, &overlay, &fullscreen, &video, &cover);

    let update = build_updater(ui, &cover, &backdrop, &transport.love, &current_rel);
    update();

    transport.sync_initial(ui);
    update_up_next_label(ui, &queue_label);

    wire_events(ui, &overlay, &transport, &current_rel, &queue_label, update);

    if crate::config::demo_mode() {
        if let Ok(which) = std::env::var("FLACCY_DEMO_NP_PANELS") {
            let all = which == "both" || which == "1";
            if all || which.contains("lyrics") {
                lyrics_toggle.set_active(true);
            }
            if all || which.contains("queue") {
                queue_toggle.set_active(true);
            }
            if which.contains("notes") {
                notes_toggle.set_active(true);
            }
            if which.contains("comments") {
                comments_toggle.set_active(true);
            }
        }
    }

    syncing.set(false);

    park_video_off_screen(ui, &overlay);

    let page = adw::NavigationPage::builder()
        .title("Now Playing")
        .tag("now-playing")
        .child(&overlay)
        .build();
    page.insert_action_group(
        "np",
        Some(&toggle_actions(&[
            ("lyrics", &lyrics_toggle),
            ("queue", &queue_toggle),
            ("behind-the-song", &notes_toggle),
        ])),
    );
    ui.shell.push(&page);
    warm_the_panels(&stage, [Rc::clone(&lyrics.prepare), Rc::clone(&queue.prepare)]);
    crate::ui::player_drill::schedule(
        ui,
        &overlay,
        &[("lyrics", &lyrics_toggle), ("queue", &queue_toggle), ("notes", &notes_toggle)],
    );
}

/// Fills the closed panels and lays them out once the page has come to rest, twice over because the frame after the first
/// layout settles the styles of what is new in them.
fn warm_the_panels(stage: &VideoStage, prepare: [Rc<dyn Fn()>; 2]) {
    let stage = stage.downgrade();
    glib::timeout_add_local_once(PANELS_WARM_AFTER, move || prepare.iter().for_each(|prepare| prepare()));
    for pass in 2..=3 {
        let stage = stage.clone();
        glib::timeout_add_local_once(PANELS_WARM_AFTER * pass, move || {
            if let Some(stage) = stage.upgrade().filter(|stage| stage.is_mapped()) {
                stage.warm();
            }
        });
    }
}

/// Writes whether a side panel is open into the config.
type Remember = fn(&mut crate::config::Config, bool);

/// The view's own actions: `np.lyrics`, `np.queue` and `np.behind-the-song` show or hide their column, which is what the
/// window's shortcuts do while the view is open.
fn toggle_actions(toggles: &[(&str, &gtk::ToggleButton)]) -> gio::SimpleActionGroup {
    let group = gio::SimpleActionGroup::new();
    for (name, toggle) in toggles {
        let action = gio::SimpleAction::new(name, None);
        let toggle = toggle.downgrade();
        action.connect_activate(move |_, _| {
            if let Some(toggle) = toggle.upgrade() {
                toggle.set_active(!toggle.is_active());
            }
        });
        group.add_action(&action);
    }
    group
}

/// Up Next, Behind the Song and Comments share the side of the stage the lyrics
/// leave free, so opening one closes the others.
fn wire_side_toggle(
    ui: &Rc<Ui>,
    layout: &Rc<Layout>,
    toggle: &gtk::ToggleButton,
    others: &[&gtk::ToggleButton],
    set_active: Rc<dyn Fn(bool)>,
    remember: Remember,
    syncing: &Rc<Cell<bool>>,
) {
    let layout = Rc::clone(layout);
    let ui = Rc::clone(ui);
    let others: Vec<gtk::ToggleButton> = others.iter().map(|other| (*other).clone()).collect();
    let syncing = Rc::clone(syncing);
    toggle.connect_toggled(move |button| {
        let active = button.is_active();
        if active {
            for other in others.iter().filter(|other| other.is_active()) {
                other.set_active(false);
            }
        }
        set_active(active);
        layout.apply();
        if !syncing.get() {
            remember(&mut ui.core.config.borrow_mut(), active);
            ui.core.save_config();
        }
    });
}

fn remember_queue(config: &mut crate::config::Config, shown: bool) {
    config.np_show_queue = shown;
    if shown {
        config.np_show_notes = false;
        config.np_show_comments = false;
    }
}

fn remember_notes(config: &mut crate::config::Config, shown: bool) {
    config.np_show_notes = shown;
    if shown {
        config.np_show_queue = false;
        config.np_show_comments = false;
    }
}

fn remember_comments(config: &mut crate::config::Config, shown: bool) {
    config.np_show_comments = shown;
    if shown {
        config.np_show_queue = false;
        config.np_show_notes = false;
    }
}

/// Where the lyrics and the side panel go on the stage, and which of Up Next,
/// Behind the Song and Comments the side panel shows.
struct Layout {
    ui: Rc<Ui>,
    stage: VideoStage,
    toolbar: adw::ToolbarView,
    side: gtk::Stack,
    lyrics_toggle: gtk::ToggleButton,
    queue_toggle: gtk::ToggleButton,
    notes_toggle: gtk::ToggleButton,
    comments_toggle: gtk::ToggleButton,
    set_presentation: Rc<dyn Fn(Presentation)>,
    set_lyrics_insets: Rc<dyn Fn(i32, i32, bool)>,
    set_lyrics_covered: Rc<dyn Fn(f64, f64)>,
    set_queue_foot: Rc<dyn Fn(i32)>,
    set_queue_covered: Rc<dyn Fn(f64)>,
    side_pages: [gtk::Widget; 2],
    chrome: Rc<StageChrome>,
}

/// What a swipe over the stage does: a panel pushed off it is closed by its own button, and the cover changes the song.
fn swiped(ui: &Rc<Ui>, layout: &Rc<Layout>) -> Swiped {
    let closing = Rc::downgrade(layout);
    let (changing, playing) = (Rc::clone(ui), Rc::clone(ui));
    Swiped {
        close: Box::new(move |what| {
            let Some(layout) = closing.upgrade() else { return };
            let toggles: &[&gtk::ToggleButton] = match what {
                Pulled::Lyrics => &[&layout.lyrics_toggle],
                Pulled::Queue => &[&layout.queue_toggle, &layout.notes_toggle, &layout.comments_toggle],
                Pulled::Song => &[],
            };
            if let Some(open) = toggles.iter().find(|toggle| toggle.is_active()) {
                crate::logger::info("ui", &format!("now playing: {what:?} swiped off the stage"));
                open.set_active(false);
            }
        }),
        change_song: Box::new(move |forward| {
            crate::logger::info("ui", if forward { "now playing: swiped to the next song" } else { "now playing: swiped back" });
            if forward {
                changing.core.next();
            } else {
                changing.core.previous();
            }
        }),
        has_song: Box::new(move || playing.core.player.current_track().is_some()),
    }
}

impl Layout {
    /// Brings the stage in line with the toggles.
    fn apply(&self) {
        let lyrics = self.lyrics_toggle.is_active();
        let queue = self.queue_toggle.is_active();
        let notes = self.notes_toggle.is_active();
        let comments = self.comments_toggle.is_active();
        let style = LyricsStyle::from_id(&self.ui.core.config.borrow().np_video_lyrics);
        if comments {
            self.side.set_visible_child_name("comments");
        } else if notes {
            self.side.set_visible_child_name("notes");
        } else if queue {
            self.side.set_visible_child_name("queue");
        }
        self.stage.set_lyrics(lyrics.then_some(style));
        self.stage.set_queue(queue || notes || comments);
        self.chrome.follow_the_words(lyrics);
    }

    /// Keeps the panels beside a cover, which reach to the window's foot, readable around the header and the dock: what
    /// they scroll to and their buttons stay clear of both, whether they show or rest, and what passes under them fades out
    /// at the edge they have right now.
    fn clear_the_chrome(&self, arrangement: &Arrangement) {
        let height = self.stage.height() as f64;
        let (top, bottom) = (self.toolbar.top_bar_height() as f64, self.toolbar.bottom_bar_height() as f64);
        let (chrome_top, chrome_bottom) = self.stage.chrome_insets();
        let reach = |rect: Rect, top: f64, bottom: f64| ((top - rect.y).max(0.0), (rect.bottom() - (height - bottom)).max(0.0));
        if let Some((_, rect)) = arrangement.lyrics {
            let (above, below) = if arrangement.framed { reach(rect, chrome_top, chrome_bottom) } else { reach(rect, top, bottom) };
            (self.set_lyrics_insets)(above as i32, below as i32, arrangement.framed);
            let (above, below) = if arrangement.framed { reach(rect, top, bottom) } else { (0.0, 0.0) };
            (self.set_lyrics_covered)(above, below);
        }
        if let Some((rect, _)) = arrangement.queue {
            let (_, foot) = if arrangement.framed { reach(rect, chrome_top, chrome_bottom) } else { (0.0, 0.0) };
            (self.set_queue_foot)(foot as i32);
            for page in &self.side_pages {
                page.set_margin_bottom(foot as i32);
            }
            (self.set_queue_covered)(if arrangement.framed { reach(rect, top, bottom).1 } else { 0.0 });
        }
    }

    /// Puts the lyrics on the left, or on the right with the side panel on
    /// the left.
    fn apply_sides(&self, swapped: bool) {
        self.stage
            .set_lyrics_side(if swapped { Side::Right } else { Side::Left });
    }
}

/// Keeps the stage and everything on it in step with the video: the video
/// once its first frame of this song is up (at its shape, bars cropped away),
/// the cover otherwise, which also brings the dark room, the resting chrome
/// and the title card's place with it; how far the header and dock reach; and
/// whether the lyrics are a column or captions wherever the stage put them.
fn follow_the_stage(
    layout: &Rc<Layout>,
    video: &VideoView,
    set_caption_layout: &Rc<dyn Fn(f64, f64)>,
    cover: &gtk::Picture,
    card: &TitleCard,
) {
    let stage = layout.stage.clone();
    let revealed = Rc::new(Cell::new(false));
    let show_picture: Rc<dyn Fn()> = {
        let surface = video.surface.clone();
        let card = card.clone();
        let layout = Rc::downgrade(layout);
        Rc::new(move || {
            let Some(layout) = layout.upgrade() else { return };
            let lens = &layout.ui.core.music_video;
            match lens.stage_state() {
                StageState::Playing => revealed.set(true),
                StageState::Buffering(_) => {}
                StageState::Idle | StageState::Opening | StageState::Failed(_) => {
                    revealed.set(false)
                }
            }
            let has_picture = lens.state().matched().is_some()
                && !lens.exhausted()
                && revealed.get()
                && surface.has_frame();
            let aspect = if has_picture {
                surface.aspect().unwrap_or(DEFAULT_ASPECT)
            } else {
                1.0
            };
            layout.stage.set_picture(!has_picture, aspect);
            card.set_cover(!has_picture);
            layout.chrome.set_stage(has_picture);
        })
    };
    show_picture();
    {
        let show_picture = Rc::clone(&show_picture);
        video.surface.connect_shape(move || show_picture());
    }
    {
        let show_picture = Rc::clone(&show_picture);
        layout
            .ui
            .core
            .hub
            .subscribe_widget(&stage, move |_, event| {
                if matches!(event, AppEvent::MusicVideoChanged | AppEvent::TrackChanged(_)) {
                    show_picture();
                }
            });
    }

    let insets: Rc<dyn Fn()> = {
        let layout = Rc::downgrade(layout);
        Rc::new(move || {
            let Some(layout) = layout.upgrade() else { return };
            let (top, bottom) = (
                layout.toolbar.top_bar_height() as f64,
                layout.toolbar.bottom_bar_height() as f64,
            );
            layout.stage.set_insets(top, bottom);
            if layout.chrome.is_shown() {
                layout.stage.set_chrome_insets(top, bottom);
            }
            if let Some(arrangement) = layout.stage.arrangement().filter(|arrangement| arrangement.framed) {
                layout.clear_the_chrome(&arrangement);
            }
        })
    };
    insets();
    {
        let insets = Rc::clone(&insets);
        layout
            .toolbar
            .connect_top_bar_height_notify(move |_| insets());
    }
    layout
        .toolbar
        .connect_bottom_bar_height_notify(move |_| insets());

    let weak = Rc::downgrade(layout);
    let picture = video.picture.clone();
    let cover = cover.clone();
    let set_caption_layout = Rc::clone(set_caption_layout);
    stage.connect_arranged(move |arrangement: &Arrangement| {
        let Some(layout) = weak.upgrade() else { return };
        let captions = arrangement.placement() == Some(Placement::Captions);
        (layout.set_presentation)(if captions {
            Presentation::Captions
        } else {
            Presentation::Column
        });
        if let Some(band) = arrangement.captions {
            set_caption_layout(band.scale, band.margin);
        }
        layout.clear_the_chrome(arrangement);
        set_class(&layout.side, "np-open", arrangement.framed);
        for widget in [picture.upcast_ref::<gtk::Widget>(), cover.upcast_ref()] {
            set_class(widget, "floating", arrangement.floating);
        }
    });
}

fn set_class(widget: &impl IsA<gtk::Widget>, class: &str, wanted: bool) {
    if wanted {
        widget.add_css_class(class);
    } else {
        widget.remove_css_class(class);
    }
}

/// The title card: artist, title (with the New mix chip), album and the
/// file's quality, and when the audio was last exported. Over a video it is
/// the music-television card in a corner, shown as a song starts and with
/// the chrome; under the cover it is the page's title, centred and always up.
#[derive(Clone)]
struct TitleCard {
    widget: gtk::Revealer,
    body: gtk::Box,
    lines: Vec<gtk::Label>,
    /// The title with its chip and the album: as wide as their text, at the edge the words start from. The artist has the
    /// card's whole width: Pango counts the space after a spaced-out last letter only when it cuts, so a line of them as wide
    /// as it asks for loses its end.
    rows: [gtk::Widget; 2],
}

impl TitleCard {
    /// Sets the card under the cover, centred, or over the video in a corner.
    fn set_cover(&self, cover: bool) {
        if cover == self.body.has_css_class("under-cover") {
            return;
        }
        set_class(&self.body, "under-cover", cover);
        let (xalign, justify, align) = if cover {
            (0.5, gtk::Justification::Center, gtk::Align::Center)
        } else {
            (0.0, gtk::Justification::Left, gtk::Align::Start)
        };
        for label in &self.lines {
            label.set_xalign(xalign);
            label.set_justify(justify);
        }
        for row in &self.rows {
            row.set_halign(align);
        }
    }
}

fn title_card(ui: &Rc<Ui>) -> TitleCard {
    let artist = gtk::Label::builder()
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    artist.add_css_class("np-card-artist");
    let title = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(pango::WrapMode::WordChar)
        .ellipsize(pango::EllipsizeMode::End)
        .lines(2)
        .max_width_chars(28)
        .build();
    title.add_css_class("np-card-title");
    let meta = gtk::Label::builder()
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    meta.add_css_class("np-card-meta");
    gone_while_empty(&artist);
    gone_while_empty(&meta);
    let artist_link = link(&artist, "Go to Artist");
    artist_link.set_halign(gtk::Align::Fill);
    artist_link.connect_clicked({
        let ui = Rc::clone(ui);
        move |_| {
            if let Some(track) = ui.core.player.current_track() {
                crate::ui::goto_artist(&ui, &track.artist);
            }
        }
    });
    let album_link = link(&meta, "Go to Album");
    album_link.connect_clicked({
        let ui = Rc::clone(ui);
        move |_| {
            if let Some(track) = ui.core.player.current_track() {
                crate::ui::goto_album_of_track(&ui, &track.rel_path);
            }
        }
    });
    let mix = VersionBadge::new();
    mix.chip.set_valign(gtk::Align::Center);
    let exported = mix.exported.clone();
    let title_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    title_row.append(&title);
    title_row.append(&mix.chip);
    let body = gtk::Box::new(gtk::Orientation::Vertical, 2);
    body.add_css_class("np-card");
    body.append(&artist_link);
    body.append(&title_row);
    body.append(&album_link);
    body.append(&mix.exported);
    let widget = gtk::Revealer::builder()
        .transition_type(gtk::RevealerTransitionType::Crossfade)
        .transition_duration(360)
        .reveal_child(true)
        .child(&body)
        .build();

    let fill = {
        let ui = Rc::clone(ui);
        let artist = artist.clone();
        let title = title.clone();
        let meta = meta.clone();
        move || {
            let Some(track) = ui.core.player.current_track() else {
                artist.set_label("");
                title.set_label("Not Playing");
                meta.set_label("");
                mix.hide();
                return;
            };
            artist.set_label(&track.artist);
            title.set_label(&track.title);
            let line = match track.quality_badge() {
                Some(badge) if !track.album.is_empty() => format!("{} · {badge}", track.album),
                Some(badge) => badge,
                None => track.album.clone(),
            };
            meta.set_label(&line);
            let fresh = ui
                .core
                .library
                .borrow()
                .track_by_rel_path(&track.rel_path)
                .cloned();
            mix.show(fresh.as_ref().unwrap_or(&track));
        }
    };
    fill();
    ui.core.hub.subscribe_widget(&widget, move |_, event| {
        if matches!(
            event,
            AppEvent::TrackChanged(_) | AppEvent::PlayingDetailsChanged(_) | AppEvent::LibraryReloaded
        ) {
            fill();
        }
    });
    let card = TitleCard {
        widget,
        body,
        lines: vec![artist, title, meta, exported],
        rows: [title_row.upcast(), album_link.upcast()],
    };
    card.set_cover(true);
    card
}

/// The header, the dock and the pointer over a playing video, or beside the
/// cover while its lyrics follow the song: shown while the
/// pointer moves, a key is pressed, the music pauses or a menu is open, and
/// out of the way once the pointer rests, the way a video player behaves.
/// Over the cover alone they never hide.
struct StageChrome {
    ui: Rc<Ui>,
    toolbar: adw::ToolbarView,
    stage: VideoStage,
    root: RefCell<Option<glib::WeakRef<gtk::Overlay>>>,
    /// The header, the dock and the side panel: the chrome stays while the
    /// pointer is over any of them.
    hovers: [gtk::EventControllerMotion; 3],
    tools: gtk::MenuButton,
    card: gtk::Revealer,
    /// A video plays, and the page is the dark room for it.
    active: Cell<bool>,
    /// The lyrics are open.
    lyrics: Cell<bool>,
    words: Words,
    set_corner_rests: Rc<dyn Fn(bool)>,
    shown: Cell<bool>,
    holding_card: Cell<bool>,
    linger: RefCell<Option<glib::SourceId>>,
    hold: RefCell<Option<glib::SourceId>>,
    pointer: Cell<(f64, f64)>,
}

impl StageChrome {
    fn new(
        ui: &Rc<Ui>,
        toolbar: &adw::ToolbarView,
        held: [&gtk::Widget; 3],
        stage: &VideoStage,
        card: &TitleCard,
        video: &VideoView,
        lyrics: &LyricsPanel,
    ) -> Rc<Self> {
        let hovers = held.map(|widget| {
            let hover = gtk::EventControllerMotion::new();
            widget.add_controller(hover.clone());
            hover
        });
        Rc::new(Self {
            ui: Rc::clone(ui),
            toolbar: toolbar.clone(),
            stage: stage.clone(),
            root: RefCell::new(None),
            hovers,
            tools: video.tools.clone(),
            card: card.widget.clone(),
            active: Cell::new(false),
            lyrics: Cell::new(false),
            words: lyrics.words.clone(),
            set_corner_rests: Rc::clone(&lyrics.set_corner_rests),
            shown: Cell::new(true),
            holding_card: Cell::new(false),
            linger: RefCell::new(None),
            hold: RefCell::new(None),
            pointer: Cell::new((f64::NAN, f64::NAN)),
        })
    }

    /// Listens on the page for the pointer and keys, and to the player for
    /// pauses and new songs.
    fn install(self: &Rc<Self>, root: &gtk::Overlay) {
        *self.root.borrow_mut() = Some(root.downgrade());
        let motion = gtk::EventControllerMotion::new();
        {
            let chrome = Rc::downgrade(self);
            motion.connect_motion(move |_, x, y| {
                let Some(chrome) = chrome.upgrade() else { return };
                if chrome.pointer.replace((x, y)) != (x, y) {
                    chrome.wake();
                }
            });
        }
        root.add_controller(motion);
        let keys = gtk::EventControllerKey::new();
        keys.set_propagation_phase(gtk::PropagationPhase::Capture);
        {
            let chrome = Rc::downgrade(self);
            keys.connect_key_pressed(move |_, _, _, _| {
                if let Some(chrome) = chrome.upgrade() {
                    chrome.wake();
                }
                glib::Propagation::Proceed
            });
        }
        root.add_controller(keys);
        {
            let chrome = Rc::downgrade(self);
            self.tools.connect_active_notify(move |_| {
                if let Some(chrome) = chrome.upgrade() {
                    chrome.wake();
                }
            });
        }
        {
            let chrome = Rc::downgrade(self);
            self.words.connect_changed(move || {
                if let Some(chrome) = chrome.upgrade() {
                    chrome.wake();
                }
            });
        }
        let chrome = Rc::downgrade(self);
        self.ui.core.hub.subscribe_widget(root, move |_, event| {
            let Some(chrome) = chrome.upgrade() else { return };
            match event {
                AppEvent::TrackChanged(_) => chrome.hold_card(),
                AppEvent::PlayingChanged(_) | AppEvent::MusicVideoChanged => chrome.reconsider(),
                _ => {}
            }
        });
    }

    /// Turns the page into the dark room a video plays in, with chrome that
    /// rests, or back into the cover's own light.
    fn set_stage(self: &Rc<Self>, active: bool) {
        if self.active.replace(active) == active {
            return;
        }
        if let Some(root) = self.root.borrow().as_ref().and_then(|root| root.upgrade()) {
            if active {
                root.add_css_class("np-stage");
            } else {
                root.remove_css_class("np-stage");
            }
        }
        if active {
            self.hold_card();
        }
        self.wake();
    }

    /// The lyrics were opened or closed.
    fn follow_the_words(self: &Rc<Self>, open: bool) {
        if self.lyrics.replace(open) != open {
            self.wake();
        }
    }

    /// Whether there is anything to watch that the chrome would step aside for.
    fn has_something_to_watch(&self) -> bool {
        self.active.get() || (self.lyrics.get() && self.words.are_timed())
    }

    fn wake(self: &Rc<Self>) {
        self.reveal(true);
        if let Some(source) = self.linger.borrow_mut().take() {
            source.remove();
        }
        if !self.has_something_to_watch() {
            return;
        }
        let chrome = Rc::downgrade(self);
        let source = glib::timeout_add_local_once(CHROME_LINGER, move || {
            let Some(chrome) = chrome.upgrade() else { return };
            chrome.linger.borrow_mut().take();
            if chrome.may_rest() {
                chrome.reveal(false);
            }
        });
        *self.linger.borrow_mut() = Some(source);
    }

    /// After a pause, a new song or a change in the video: the chrome comes
    /// back when the music stops or the picture goes, and a playing picture
    /// gets its rest timer if none is running. A buffering blip never brings
    /// the chrome back by itself.
    fn reconsider(self: &Rc<Self>) {
        if !self.has_something_to_watch() {
            return;
        }
        let picture = self.ui.core.music_video.state().matched().is_some();
        let stopped = !self.ui.core.player.is_playing() || (self.active.get() && !picture);
        let untimed = self.shown.get() && self.linger.borrow().is_none();
        if stopped || untimed {
            self.wake();
        }
    }

    /// The chrome steps aside only for a video or lyrics that are playing, with the
    /// pointer off the bars and the side panel and no menu open.
    fn may_rest(&self) -> bool {
        let plays = if self.active.get() {
            video_view::is_playing_video(&self.ui)
        } else {
            self.has_something_to_watch() && self.ui.core.player.is_playing()
        };
        plays
            && !self.words.have_a_menu_open()
            && !self.hovers.iter().any(|hover| hover.contains_pointer())
            && !self.tools.is_active()
    }

    fn is_shown(&self) -> bool {
        self.shown.get()
    }

    fn reveal(&self, shown: bool) {
        let shown = shown || !self.has_something_to_watch();
        if self.shown.replace(shown) != shown {
            self.toolbar.set_reveal_top_bars(shown);
            self.toolbar.set_reveal_bottom_bars(shown);
            if let Some(root) = self.root.borrow().as_ref().and_then(|root| root.upgrade()) {
                if shown {
                    root.remove_css_class("np-chrome-hidden");
                } else {
                    root.add_css_class("np-chrome-hidden");
                }
            }
            (self.set_corner_rests)(!shown);
            if shown {
                self.stage.set_cursor(None);
            } else {
                self.stage.set_cursor_from_name(Some("none"));
            }
        }
        self.show_card();
    }

    /// Keeps the title card up for a while as a song starts, chrome or not.
    fn hold_card(self: &Rc<Self>) {
        if let Some(source) = self.hold.borrow_mut().take() {
            source.remove();
        }
        self.holding_card.set(true);
        let chrome = Rc::downgrade(self);
        let source = glib::timeout_add_local_once(CARD_HOLD, move || {
            let Some(chrome) = chrome.upgrade() else { return };
            chrome.hold.borrow_mut().take();
            chrome.holding_card.set(false);
            chrome.show_card();
        });
        *self.hold.borrow_mut() = Some(source);
        self.show_card();
    }

    /// Under the cover the card is the page's title and always shows; over a
    /// video it comes and goes with the chrome.
    fn show_card(&self) {
        let wanted = !self.active.get() || self.shown.get() || self.holding_card.get();
        self.card.set_reveal_child(wanted);
    }
}

/// Full screen for the whole window from the header button, F11 or a double
/// click on the picture; Escape leaves it, and so does leaving Now Playing.
fn install_fullscreen(
    ui: &Rc<Ui>,
    root: &gtk::Overlay,
    button: &gtk::Button,
    video: &VideoView,
    cover: &gtk::Picture,
) {
    let made_full = Rc::new(Cell::new(false));
    let toggle: Rc<dyn Fn()> = {
        let window = ui.window.clone();
        let made_full = Rc::clone(&made_full);
        Rc::new(move || {
            if window.is_fullscreen() {
                window.unfullscreen();
            } else {
                made_full.set(true);
                window.fullscreen();
            }
        })
    };
    {
        let toggle = Rc::clone(&toggle);
        button.connect_clicked(move |_| toggle());
    }
    for surface in [video.picture.clone(), cover.clone().upcast()] {
        let click = gtk::GestureClick::new();
        let toggle = Rc::clone(&toggle);
        click.connect_pressed(move |gesture, presses, _, _| {
            if presses == 2 {
                gesture.set_state(gtk::EventSequenceState::Claimed);
                toggle();
            }
        });
        surface.add_controller(click);
    }
    let keys = gtk::EventControllerKey::new();
    {
        let window = ui.window.clone();
        let toggle = Rc::clone(&toggle);
        keys.connect_key_pressed(move |_, key, _, _| match key {
            gdk::Key::F11 => {
                toggle();
                glib::Propagation::Stop
            }
            gdk::Key::Escape if window.is_fullscreen() => {
                window.unfullscreen();
                glib::Propagation::Stop
            }
            _ => glib::Propagation::Proceed,
        });
    }
    root.add_controller(keys);

    let show_state = {
        let button = button.downgrade();
        move |window: &adw::ApplicationWindow| {
            let Some(button) = button.upgrade() else { return };
            let full = window.is_fullscreen();
            button.set_icon_name(if full {
                "flaccy-restore-symbolic"
            } else {
                "flaccy-fullscreen-symbolic"
            });
            button.set_tooltip_text(Some(if full {
                "Leave Full Screen (Esc)"
            } else {
                "Full Screen (F11)"
            }));
        }
    };
    show_state(&ui.window);
    let handler = ui.window.connect_fullscreened_notify(show_state);
    {
        let window = ui.window.clone();
        root.connect_unmap(move |_| {
            if made_full.replace(false) && window.is_fullscreen() {
                window.unfullscreen();
            }
        });
    }
    let window = ui.window.clone();
    let handler = RefCell::new(Some(handler));
    root.connect_destroy(move |_| {
        if let Some(handler) = handler.borrow_mut().take() {
            window.disconnect(handler);
        }
    });
}

/// Decides which optional dock controls fit a width, from what they actually
/// measure — the interface zoom changes every one of them. A widget measures
/// zero while hidden, so each is remembered from the last time it was shown.
struct DockFit {
    transport: gtk::Box,
    skips: Vec<gtk::Button>,
    volume: gtk::Box,
    skip_width: Cell<i32>,
    volume_width: Cell<i32>,
}

impl DockFit {
    /// Shows the skip buttons, then the volume cluster, only while they fit.
    /// Whatever is showing always fits the width it was decided for, so a
    /// window being narrowed is never held open by a control that should
    /// already have folded away.
    fn apply(&self, width: i32) {
        let horizontal = gtk::Orientation::Horizontal;
        self.transport.set_spacing(DOCK_SPACING);
        let skips_shown = self.skips.iter().all(|skip| skip.is_visible());
        if skips_shown {
            let skips = self
                .skips
                .iter()
                .map(|skip| skip.measure(horizontal, -1).0 + DOCK_SPACING)
                .sum();
            self.skip_width.set(skips);
        }
        if self.volume.is_visible() {
            self.volume_width.set(self.volume.measure(horizontal, -1).0);
        }
        let shown = if skips_shown { self.skip_width.get() } else { 0 };
        let core = self.transport.measure(horizontal, -1).0 - shown;
        let with_skips = core + self.skip_width.get() + DOCK_CHROME;
        let show_skips = width >= with_skips;
        let show_volume = show_skips && width >= with_skips + self.volume_width.get();
        for skip in &self.skips {
            skip.set_visible(show_skips);
        }
        self.volume.set_visible(show_volume);
        if width < core + DOCK_CHROME {
            self.transport.set_spacing(TIGHT_DOCK_SPACING);
        }
    }
}

/// What the header still shows in one of its arrangements.
#[derive(Clone, Copy)]
struct HeaderStep {
    words: bool,
    fullscreen: bool,
    roomy: bool,
}

/// What the header gives up as the window narrows, in this order: the words
/// beside the panels' symbols, since the tooltips say them too, the full
/// screen button, which F11 stands in for, and the air in and between the
/// panels' buttons.
const HEADER_STEPS: [HeaderStep; 4] = [
    HeaderStep { words: true, fullscreen: true, roomy: true },
    HeaderStep { words: false, fullscreen: true, roomy: true },
    HeaderStep { words: false, fullscreen: false, roomy: true },
    HeaderStep { words: false, fullscreen: false, roomy: false },
];

/// Fits the header into the window. A header bar never gets narrower than its
/// parts together, and the whole page, picture and transport included, is laid
/// out at the width of its widest part, so a header too wide for the window
/// pushes all of it past the right edge. It decides again when a music video
/// brings its tools into the header or the queue's count changes.
struct HeaderFit {
    header: adw::HeaderBar,
    row: gtk::Box,
    toggles: Vec<(gtk::ToggleButton, gtk::Label)>,
    fullscreen: gtk::Button,
    width: Cell<i32>,
}

impl HeaderFit {
    fn new(
        header: &adw::HeaderBar,
        row: &gtk::Box,
        toggles: [(&gtk::ToggleButton, &gtk::Label); 4],
        fullscreen: &gtk::Button,
        tools: &gtk::MenuButton,
    ) -> Rc<Self> {
        let this = Rc::new(Self {
            header: header.clone(),
            row: row.clone(),
            toggles: toggles.map(|(toggle, words)| (toggle.clone(), words.clone())).to_vec(),
            fullscreen: fullscreen.clone(),
            width: Cell::new(0),
        });
        let weak = Rc::downgrade(&this);
        let decide_again = move || {
            if let Some(this) = weak.upgrade().filter(|this| this.width.get() > 0) {
                this.apply(this.width.get());
            }
        };
        {
            let decide_again = decide_again.clone();
            tools.connect_visible_notify(move |_| decide_again());
        }
        for (_, words) in &this.toggles {
            let decide_again = decide_again.clone();
            words.connect_label_notify(move |_| decide_again());
        }
        this
    }

    fn apply(&self, width: i32) {
        self.width.set(width);
        for step in HEADER_STEPS {
            self.show(step);
            if self.needed() <= width {
                return;
            }
        }
    }

    fn needed(&self) -> i32 {
        self.header.measure(gtk::Orientation::Horizontal, -1).0 + HEADER_SLACK
    }

    fn show(&self, step: HeaderStep) {
        for (_, label) in &self.toggles {
            label.set_visible(step.words);
        }
        self.fullscreen.set_visible(step.fullscreen);
        self.row.set_spacing(if step.roomy { TOGGLE_SPACING } else { TIGHT_TOGGLE_SPACING });
        set_class(&self.row, "np-toggles-tight", !step.roomy);
    }
}

/// When Now Playing is squeezed, fold the side panel away while the lyrics
/// are open, so the picture is never crushed between two columns on a narrow
/// window, and fold away the volume cluster, then the skip buttons, so the
/// transport buttons keep their centerline.
fn install_now_playing_width_adaptation(
    ui: &Rc<Ui>,
    content: &impl IsA<gtk::Widget>,
    layout: &Rc<Layout>,
    dock: DockFit,
    head: Rc<HeaderFit>,
    syncing: &Rc<Cell<bool>>,
) {
    let ui = Rc::clone(ui);
    let layout = Rc::clone(layout);
    let dock = Rc::new(dock);
    let syncing = Rc::clone(syncing);
    crate::ui::resize::watch_width(content, move |width, previous| {
        let open_side = [&layout.queue_toggle, &layout.notes_toggle, &layout.comments_toggle]
            .into_iter()
            .find(|toggle| toggle.is_active());
        if width < ONE_PANEL_WIDTH && layout.lyrics_toggle.is_active() {
            if let Some(side) = open_side {
                syncing.set(true);
                side.set_active(false);
                syncing.set(false);
            }
        } else if width >= ONE_PANEL_WIDTH && previous > 0 && previous < ONE_PANEL_WIDTH {
            syncing.set(true);
            restore_chosen_panels(&ui, &layout);
            syncing.set(false);
        }
        dock.apply(width);
        head.apply(width);
    });
}

/// Opens the panels the person chose, at start and when widening again;
/// otherwise a panel folded away at phone width never returns.
fn restore_chosen_panels(ui: &Rc<Ui>, layout: &Layout) {
    let (lyrics, queue, notes, comments) = {
        let config = ui.core.config.borrow();
        (
            config.np_show_lyrics,
            config.np_show_queue,
            config.np_show_notes,
            config.np_show_comments,
        )
    };
    layout.lyrics_toggle.set_active(lyrics);
    if queue {
        layout.queue_toggle.set_active(true);
    } else if notes {
        layout.notes_toggle.set_active(true);
    } else if comments && layout.comments_toggle.is_visible() {
        layout.comments_toggle.set_active(true);
    }
}

/// Parks the video pipeline whenever Now Playing isn't on screen — another
/// page, or a window the compositor has minimised or hidden — so nothing is
/// decoded that nobody sees, and resumes it on the way back in.
fn park_video_off_screen(ui: &Rc<Ui>, host: &gtk::Overlay) {
    let update: Rc<dyn Fn()> = {
        let ui = Rc::clone(ui);
        let host = host.downgrade();
        Rc::new(move || {
            let Some(host) = host.upgrade() else {
                return;
            };
            let showing = host.is_mapped()
                && crate::musicvideo::available()
                && !ui.window.is_suspended();
            crate::musicvideo::set_visible(&ui.core, showing);
        })
    };
    {
        let update = Rc::clone(&update);
        host.connect_map(move |_| update());
    }
    {
        let ui = Rc::clone(ui);
        host.connect_unmap(move |_| crate::musicvideo::set_visible(&ui.core, false));
    }
    update();
    ui.window.connect_suspended_notify(move |_| update());
}

/// A pill toggle carrying an icon + label, returned with its label so a live
/// count can be appended.
fn toggle_button(icon: &str, text: &str) -> (gtk::ToggleButton, gtk::Label) {
    let image = gtk::Image::from_icon_name(icon);
    let label = gtk::Label::new(Some(text));
    let content = gtk::Box::new(gtk::Orientation::Horizontal, TOGGLE_SPACING);
    content.append(&image);
    content.append(&label);
    let button = gtk::ToggleButton::builder().child(&content).build();
    button.add_css_class("np-toggle");
    button.set_tooltip_text(Some(text));
    (button, label)
}

/// The persistent transport row: shuffle, back 15 s, prev, play/pause, next,
/// forward 15 s, repeat, love.
struct TransportControls {
    container: gtk::Box,
    play: gtk::Button,
    shuffle: gtk::ToggleButton,
    repeat: gtk::Button,
    love: gtk::Button,
    skips: [gtk::Button; 2],
}

impl TransportControls {
    fn new(ui: &Rc<Ui>) -> Self {
        let shuffle = gtk::ToggleButton::builder()
            .icon_name("flaccy-shuffle-symbolic")
            .tooltip_text("Shuffle")
            .build();
        shuffle.add_css_class("flat");
        {
            let ui = Rc::clone(ui);
            shuffle.connect_clicked(move |button| {
                if button.is_active() != ui.core.player.shuffle_enabled() {
                    ui.core.player.toggle_shuffle();
                }
            });
        }
        let back = skip_button(
            ui,
            "flaccy-skip-back-15-symbolic",
            -SKIP_SECONDS,
            "Back 15 seconds",
            "Shift+←",
        );
        let previous = icon_button("flaccy-skip-back-symbolic", "Previous");
        {
            let ui = Rc::clone(ui);
            previous.connect_clicked(move |_| ui.core.previous());
        }
        let play = gtk::Button::from_icon_name("flaccy-play-symbolic");
        play.add_css_class("suggested-action");
        play.add_css_class("circular");
        play.add_css_class("np-play");
        play.set_tooltip_text(Some("Play/Pause"));
        {
            let ui = Rc::clone(ui);
            play.connect_clicked(move |_| ui.core.toggle_play_pause());
        }
        let next = icon_button("flaccy-skip-forward-symbolic", "Next");
        {
            let ui = Rc::clone(ui);
            next.connect_clicked(move |_| ui.core.next());
        }
        let forward = skip_button(
            ui,
            "flaccy-skip-forward-15-symbolic",
            SKIP_SECONDS,
            "Forward 15 seconds",
            "Shift+→",
        );
        let repeat = gtk::Button::from_icon_name("flaccy-repeat-symbolic");
        repeat.add_css_class("flat");
        repeat.set_opacity(0.5);
        repeat.set_tooltip_text(Some("Repeat"));
        {
            let ui = Rc::clone(ui);
            repeat.connect_clicked(move |_| ui.core.player.cycle_repeat());
        }
        let love = gtk::Button::from_icon_name("flaccy-heart-symbolic");
        love.add_css_class("flat");
        love.set_tooltip_text(Some("Love on Last.fm"));

        let container = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(DOCK_SPACING)
            .halign(gtk::Align::Center)
            .build();
        container.append(&shuffle);
        container.append(&back);
        container.append(&previous);
        container.append(&play);
        container.append(&next);
        container.append(&forward);
        container.append(&repeat);
        container.append(&love);
        Self {
            container,
            play,
            shuffle,
            repeat,
            love,
            skips: [back, forward],
        }
    }

    fn sync_initial(&self, ui: &Rc<Ui>) {
        self.play.set_icon_name(if ui.core.player.is_playing() {
            "flaccy-pause-symbolic"
        } else {
            "flaccy-play-symbolic"
        });
        self.shuffle.set_active(ui.core.player.shuffle_enabled());
        apply_repeat(&self.repeat, ui.core.player.repeat_mode());
    }
}

fn icon_button(icon: &str, tooltip: &str) -> gtk::Button {
    let button = gtk::Button::from_icon_name(icon);
    button.add_css_class("flat");
    button.add_css_class("np-skip");
    button.set_tooltip_text(Some(tooltip));
    button
}

fn skip_button(ui: &Rc<Ui>, icon: &str, seconds: f64, name: &str, shortcut: &str) -> gtk::Button {
    let button = gtk::Button::from_icon_name(icon);
    button.add_css_class("flat");
    button.add_css_class("np-skip-seconds");
    button.set_tooltip_text(Some(&format!("{name} ({shortcut})")));
    button.update_property(&[gtk::accessible::Property::Label(name)]);
    let ui = Rc::clone(ui);
    button.connect_clicked(move |_| ui.core.skip_by(seconds));
    button
}

/// Refreshes the "Up Next" toggle label with the live up-next count.
fn update_up_next_label(ui: &Rc<Ui>, label: &gtk::Label) {
    let count = ui.core.player.queue_summary().up_next();
    if count > 0 {
        label.set_label(&format!("Up Next · {count}"));
    } else {
        label.set_label("Up Next");
    }
}

/// What Now Playing says about the playing file's versions: the New mix chip
/// beside the title, and under it when the audio was last exported.
#[derive(Clone)]
struct VersionBadge {
    chip: gtk::Label,
    exported: gtk::Label,
}

impl VersionBadge {
    fn new() -> Self {
        let exported = gtk::Label::builder()
            .xalign(0.5)
            .visible(false)
            .build();
        exported.add_css_class("np-meta");
        exported.add_css_class("dim");
        exported.add_css_class("caption");
        Self {
            chip: crate::ui::controls::new_mix_chip(),
            exported,
        }
    }

    /// Shows the chip while the re-export is recent, and the export time once
    /// the song has been re-exported at all.
    fn show(&self, track: &Track) {
        self.chip.set_visible(crate::ui::controls::shows_new_mix(track));
        match exported_text(track) {
            Some(text) => {
                self.exported.set_label(&text);
                self.exported.set_visible(true);
            }
            None => self.exported.set_visible(false),
        }
    }

    fn hide(&self) {
        self.chip.set_visible(false);
        self.exported.set_visible(false);
    }
}

/// `Exported 25 Oct 2026 at 14:02` in local time, for a song whose audio has
/// been replaced at least once.
fn exported_text(track: &Track) -> Option<String> {
    if track.revision <= 1 {
        return None;
    }
    let modified = chrono::DateTime::<chrono::Utc>::from_timestamp_millis(track.file_modified_ms?)?
        .with_timezone(&chrono::Local);
    Some(copy::fill(
        copy::EXPORTED_AT,
        &[
            &modified.format("%-d %b %Y").to_string(),
            &flaccy_shared::listening_hour::time(chrono::Timelike::hour(&modified), chrono::Timelike::minute(&modified)),
        ],
    ))
}

/// The cover with what it offers: the song's menu on a right click, and the
/// album's artwork to edit from the pencil or by dropping a picture on it.
fn editable_poster(ui: &Rc<Ui>, cover: &gtk::Picture) -> gtk::Overlay {
    let host = gtk::Overlay::new();
    host.set_child(Some(cover));
    let editing = Rc::clone(ui);
    context::artwork_pencil(&host, move || {
        if let Some(track) = editing.core.player.current_track() {
            crate::ui::edit_artwork_of_track(&editing, &track.rel_path);
        }
    });
    context::attach_playing_context_menu(&host, &ui.core, || false);
    let resolver = Rc::clone(ui);
    crate::ui::artwork_editor::attach_image_drop(&host, ui, move || crate::ui::playing_album(&resolver));
    host
}

type Updater = Rc<dyn Fn()>;

/// Repaints the cover (sharp, plus the pre-blurred backdrop) and the love
/// button for the current track; reused on open and on every TrackChanged.
fn build_updater(
    ui: &Rc<Ui>,
    art: &gtk::Picture,
    backdrop: &gtk::Picture,
    love: &gtk::Button,
    current_rel: &Rc<RefCell<Option<String>>>,
) -> Updater {
    let ui = Rc::clone(ui);
    let art = art.clone();
    let backdrop = backdrop.clone();
    let love = love.clone();
    let current_rel = Rc::clone(current_rel);
    Rc::new(move || {
        let Some(track) = ui.core.player.current_track() else {
            love.set_sensitive(false);
            *current_rel.borrow_mut() = None;
            return;
        };
        love.set_sensitive(true);
        set_love_appearance(&love, track.loved);
        *current_rel.borrow_mut() = Some(track.rel_path.clone());

        let seed = format!("{}|{}", track.album, track.artist);
        let placeholder = ui.core.artwork.placeholder(&seed);
        art.set_paintable(Some(&placeholder));
        backdrop.set_paintable(Some(&placeholder));
        let art_weak = art.downgrade();
        ui.core
            .artwork
            .request(&track.album, &track.artist, COVER_SIZE, move |texture, _| {
                if let (Some(texture), Some(art)) = (texture, art_weak.upgrade()) {
                    art.set_paintable(Some(texture));
                }
            });
        let backdrop_weak = backdrop.downgrade();
        ui.core
            .artwork
            .request_backdrop(&track.album, &track.artist, move |texture| {
                if let (Some(texture), Some(backdrop)) = (texture, backdrop_weak.upgrade()) {
                    backdrop.set_paintable(Some(texture));
                }
            });
    })
}

fn wire_events(
    ui: &Rc<Ui>,
    host: &gtk::Overlay,
    transport: &TransportControls,
    current_rel: &Rc<RefCell<Option<String>>>,
    queue_label: &gtk::Label,
    update: Updater,
) {
    let hub = Rc::clone(&ui.core.hub);
    let ui = Rc::clone(ui);
    let play = transport.play.clone();
    let shuffle = transport.shuffle.clone();
    let repeat = transport.repeat.clone();
    let love = transport.love.clone();
    let current_rel = Rc::clone(current_rel);
    let queue_label = queue_label.clone();
    hub.subscribe_widget(host, move |_, event| match event {
        AppEvent::TrackChanged(None) => crate::ui::leave_now_playing(&ui),
        AppEvent::TrackChanged(Some(_)) | AppEvent::PlayingDetailsChanged(_) => {
            update();
            update_up_next_label(&ui, &queue_label);
        }
        AppEvent::QueueChanged => update_up_next_label(&ui, &queue_label),
        AppEvent::AlbumArtworkChanged { title, artist } => {
            let playing_this = ui
                .core
                .player
                .current_track()
                .is_some_and(|track| &track.album == title && &track.artist == artist);
            if playing_this {
                update();
            }
        }
        AppEvent::PlayingChanged(playing) => {
            play.set_icon_name(if *playing {
                "flaccy-pause-symbolic"
            } else {
                "flaccy-play-symbolic"
            });
        }
        AppEvent::ShuffleChanged(enabled) => shuffle.set_active(*enabled),
        AppEvent::RepeatChanged(mode) => apply_repeat(&repeat, *mode),
        AppEvent::LovedChanged { rel_path, loved } => {
            if current_rel.borrow().as_deref() == Some(rel_path.as_str()) {
                set_love_appearance(&love, *loved);
            }
        }
        _ => {}
    });
}
