pub mod album_layouts;
pub mod album_views;
pub mod ambient;
pub mod albums;
pub mod artist_page;
pub mod artists;
pub mod artwork;
pub mod artwork_crop;
pub mod artwork_demo;
pub mod artwork_editor;
pub mod cleanup;
pub mod chart_share;
pub mod comments_panel;
pub mod context;
pub mod cover_shelf;
pub mod controls;
pub mod cut_labels;
pub mod debut;
pub mod delete;
pub mod discover;
pub mod downloads;
pub mod edge_fade;
pub mod equalizer;
pub mod filter_chips;
pub mod frame_look;
pub mod flaccy_server;
pub mod floating_lyrics;
pub mod flaccy_server_detail;
pub mod flaccy_server_dialog;
pub mod flaccy_server_join;
pub mod flaccy_server_merge;
pub mod genres;
pub mod guide;
pub mod hidden_songs;
pub mod home;
pub mod icons;
pub mod home_backdrop;
pub mod home_customize;
pub mod home_parts;
pub mod home_wait;
pub mod behind_the_song;
pub mod keep;
pub mod kept_dialogs;
pub mod keyboard;
pub mod look;
pub mod lyric_captions;
pub mod lyric_share_dialog;
pub mod lyrics_fade;
pub mod lyrics_panel;
pub mod lyrics_plain;
pub mod lyric_line;
pub mod lyrics_style;
pub mod meaning_dialog;
pub mod no_matches;
pub mod mosaic;
pub mod now_playing;
pub mod player_drill;
pub mod playlist_cover;
pub mod playlist_cover_demo;
pub mod playlist_folders;
pub mod playlist_import;
pub mod playlist_suggestions;
pub mod playlists;
pub mod smart_playlists;
pub mod prefs;
pub mod press;
pub mod prefs_appearance;
pub mod prefs_sound;
pub mod queue_panel;
pub mod ranked_row;
pub mod resize;
pub mod screen;
pub mod search;
pub mod search_scope;
pub mod seek_bar;
pub mod side_panel;
pub mod servers;
pub mod slider;
pub mod song_volume;
pub mod song_versions;
pub mod songlink_dialog;
pub mod songs;
pub mod stage_layout;
pub mod stage_swipe;
pub mod stats;
pub mod tab_drill;
pub mod theme_preview;
pub mod toasts;
pub mod track_info;
pub mod track_page;
pub mod transport;
pub mod ui_scale;
pub mod versions_dialog;
pub mod video_stage;
pub mod video_surface;
pub mod video_view;
pub mod wantlist;
pub mod wantlist_lines;
pub mod window;
pub mod year_in_music;

use crate::app::AppCore;
use adw::prelude::*;
use flaccy_shared::enrichment_job::Scope;
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// Frame deltas are clamped before anything integrates against them, so a
/// stalled frame can't blow a spring up.
pub const MAX_FRAME_DELTA: f64 = 1.0 / 30.0;

/// Runs a step function once per frame off a widget's own frame clock, which is
/// the only clock that stays in step with what is actually being painted.
/// Re-arming a running driver is a no-op, and `stop` tears the callback down so
/// a settled animation costs nothing.
#[derive(Default)]
pub struct FrameDriver {
    handle: RefCell<Option<gtk::TickCallbackId>>,
}

impl FrameDriver {
    pub fn start(&self, widget: &impl IsA<gtk::Widget>, step: impl Fn(f64) + 'static) {
        if self.handle.borrow().is_some() {
            return;
        }
        let previous: Cell<i64> = Cell::new(0);
        let handle = widget.as_ref().add_tick_callback(move |_, clock| {
            let now = clock.frame_time();
            let last = previous.replace(now);
            let delta = if last == 0 {
                MAX_FRAME_DELTA
            } else {
                ((now - last) as f64 / 1_000_000.0).clamp(0.0, MAX_FRAME_DELTA)
            };
            step(delta);
            glib::ControlFlow::Continue
        });
        *self.handle.borrow_mut() = Some(handle);
    }

    pub fn stop(&self) {
        if let Some(handle) = self.handle.borrow_mut().take() {
            handle.remove();
        }
    }
}

/// Revives every album the job wrote off and re-queues everything the database
/// then says is due, returning that count so the caller can name it. `exhausted`
/// is otherwise terminal by design, so this — and a producer version bump — are
/// the only two ways back.
pub fn retry_missing_artwork(ui: &Rc<Ui>) -> usize {
    ui.core.db.reset_exhausted(Scope::Album);
    let queued = ui.core.db.count_due(
        Scope::Album,
        Scope::Album.current_version(),
        chrono::Utc::now(),
    );
    crate::enrichment::schedule_background_pass(&ui.core);
    ui.core.refresh_job_progress();
    queued
}

/// One move of the vim-style navigation keys, for a page that steps through
/// its items instead of scrolling.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Step {
    Forward,
    Back,
    First,
    Last,
}

pub type Stepper = Rc<dyn Fn(Step)>;

pub struct Ui {
    pub core: Rc<AppCore>,
    pub nav: adw::NavigationView,
    pub shell: adw::NavigationView,
    pub window: adw::ApplicationWindow,
    pub query: Rc<RefCell<String>>,
    pub scrollers: RefCell<Vec<glib::WeakRef<gtk::ScrolledWindow>>>,
    pub steppers: RefCell<Vec<(glib::WeakRef<gtk::Widget>, Stepper)>>,
    /// True while a hidden sidebar page is laid out ahead of its first visit,
    /// so a page's map handler can tell that nobody is looking at it.
    pub warming: Cell<bool>,
}

impl Ui {
    /// Enrolls a library page's vertical scroller as a target for the vim-style
    /// navigation keys (j/k/gg/G); registration order doubles as specificity,
    /// so detail pages pushed later win over the base page while both are
    /// briefly mapped during transitions.
    pub fn register_scroller(&self, scroll: &gtk::ScrolledWindow) {
        self.scrollers.borrow_mut().push(scroll.downgrade());
    }

    /// Enrolls a page that has no scroller to step: while `widget` is on
    /// screen, j/k/gg/G are handed to `step` instead.
    pub fn register_stepper(&self, widget: &impl IsA<gtk::Widget>, step: impl Fn(Step) + 'static) {
        self.steppers
            .borrow_mut()
            .push((widget.as_ref().downgrade(), Rc::new(step)));
    }

    pub fn active_stepper(&self) -> Option<Stepper> {
        let mut steppers = self.steppers.borrow_mut();
        steppers.retain(|(weak, _)| weak.upgrade().is_some());
        steppers
            .iter()
            .rev()
            .find(|(weak, _)| weak.upgrade().is_some_and(|widget| widget.is_mapped()))
            .map(|(_, step)| Rc::clone(step))
    }

    pub fn active_scroller(&self) -> Option<gtk::ScrolledWindow> {
        let mut scrollers = self.scrollers.borrow_mut();
        scrollers.retain(|weak| weak.upgrade().is_some());
        scrollers
            .iter()
            .rev()
            .filter_map(|weak| weak.upgrade())
            .find(|scroll| scroll.is_mapped())
    }
}

/// Closes the full-window Now Playing lens if it is covering the library so a
/// freshly pushed artist/album page is actually visible.
pub fn leave_now_playing(ui: &Rc<Ui>) {
    if ui
        .shell
        .visible_page()
        .and_then(|page| page.tag())
        .as_deref()
        == Some("now-playing")
    {
        ui.shell.pop();
    }
}

/// Opens the artist page for any artist credit, under the name the Artists
/// list shows. Toasts instead when the artist has nothing in the library —
/// reachable from Last.fm-sourced stats rows.
pub fn goto_artist(ui: &Rc<Ui>, artist: &str) {
    let (name, known) = {
        let library = ui.core.library.borrow();
        (library.artist_name(artist), library.owns_artist(artist))
    };
    if !known {
        ui.core.toast(&format!(
            "“{name}” has no songs in your library, so there is no artist page to open."
        ));
        return;
    }
    leave_now_playing(ui);
    artist_page::push_artist_page(ui, &name);
}

/// Opens the page of the album `album` by `artist`, as another device names the song it plays.
pub fn goto_album_named(ui: &Rc<Ui>, album: &str, artist: &str) {
    let found = ui.core.library.borrow().album_named(album, &[artist]).cloned();
    match found {
        Some(found) => {
            leave_now_playing(ui);
            albums::push_album_detail(ui, &found);
        }
        None => ui.core.toast(&format!("“{album}” isn't in your library on this computer, so there is no album page to open.")),
    }
}

/// Opens the album detail page for the album containing `rel_path`, falling
/// back to the song's names for one whose copy was folded into a better one.
pub fn goto_album_of_track(ui: &Rc<Ui>, rel_path: &str) {
    match album_of_track(ui, rel_path) {
        Some(album) => {
            leave_now_playing(ui);
            albums::push_album_detail(ui, &album);
        }
        None => ui.core.toast(NO_ALBUM_FOR_SONG),
    }
}

const NO_ALBUM_FOR_SONG: &str =
    "No album found for that song — its file is no longer in the library. Rescan to refresh the list.";

pub fn album_of_track(ui: &Rc<Ui>, rel_path: &str) -> Option<crate::library::Album> {
    let library = ui.core.library.borrow();
    library
        .albums
        .iter()
        .find(|album| album.tracks.iter().any(|track| track.rel_path == rel_path))
        .or_else(|| {
            library
                .track_by_rel_path(rel_path)
                .and_then(|track| library.album_named(&track.album, &[track.credit(), &track.artist]))
        })
        .cloned()
}

/// The album of the song playing on this computer.
pub fn playing_album(ui: &Rc<Ui>) -> Option<crate::library::Album> {
    album_of_track(ui, &ui.core.player.current_track()?.rel_path)
}

/// Opens the artwork editor for the album a song is on, over whatever page asked.
pub fn edit_artwork_of_track(ui: &Rc<Ui>, rel_path: &str) {
    match album_of_track(ui, rel_path) {
        Some(album) => drop(artwork_editor::present(ui, &album, None)),
        None => ui.core.toast(NO_ALBUM_FOR_SONG),
    }
}
