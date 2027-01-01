use crate::events::AppEvent;
use crate::library::Track;
use crate::lyrics::{Lyrics, LyricsResult, Pace};
use crate::ui::lyric_captions::CaptionStrip;
use crate::ui::lyric_line::{Look, LyricLine};
use crate::ui::lyrics_fade::LyricsFade;
use crate::ui::lyrics_plain::PlainPage;
use crate::ui::screen::is_watched;
use crate::ui::{press, Ui};
use adw::prelude::*;
use flaccy_shared::lyrics::{
    failure_status, idle_status, instrumental_status, missing_status, searching_status,
    timing_note, Document, Line, LineProgress, LyricsStatus, TimingNote, INTERLUDE_BEATS,
};
use crate::lyric_share::copy;
use crate::meaning::copy as meaning_copy;
use flaccy_shared::meaning::sung_lines;
use gtk::gdk;
use gtk::glib;
use gtk::pango;
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// How long the view stays out of the way after the user scrolls by hand.
const USER_SCROLL_GRACE: f64 = 6.0;
/// Where the active line sits in the viewport — slightly above center, the way
/// every good lyrics view frames the line you are about to sing.
const ACTIVE_LINE_ANCHOR: f64 = 0.42;
/// A leading spacer row pads the top of the list, so ListBox row N holds
/// synced line N - 1.
const LINE_ROW_OFFSET: i32 = 1;
/// How far a tap on a line seeks before the line's own start, so the first
/// syllable is not clipped.
const SEEK_LEAD_IN: f64 = 0.15;
/// The corner controls' distance from the top of the lines.
const CORNER_MARGIN: i32 = 6;
/// How much more room a line set twice as large gets above and below it.
const LINE_ROOM: f64 = 5.0;
/// One press of Earlier or Later, and the most the correction may reach.
const OFFSET_STEP_MS: i64 = 100;
const OFFSET_LIMIT_MS: i64 = 10_000;
/// How far ahead of the clock a line lights up. The audio sink reports the
/// position it has rendered, not the one you are hearing, and CSS still has to
/// fade the highlight in — without a lead the line always arrives late.
const LYRIC_LEAD: f64 = 0.22;
/// Angular frequency of the critically damped auto-scroll spring, in rad/s.
/// ~0.35 s to settle: fast enough to keep up with a busy verse, slow enough to
/// read as a glide rather than a jump.
const SCROLL_RESPONSE: f64 = 15.0;
/// Frame deltas are clamped before integrating so a stalled frame can't blow
/// the spring up.
const MAX_FRAME_DELTA: f64 = 1.0 / 30.0;
/// The longest a settled column sleeps between looks at the clock, the least
/// it ever does, and the margin past a boundary it wakes at so the boundary
/// has really passed.
const LONGEST_NAP: f64 = 1.0;
const SHORTEST_NAP: f64 = 0.008;
const NAP_SLACK: f64 = 0.002;

/// Placement options so the sidebar and the in-view (Now Playing lens) share
/// one implementation instead of forking. The in-view instance hides its own
/// header (the ViewStack switcher labels it) and ignores the global
/// `LyricsToggled` event so it doesn't double-fetch with the sidebar instance.
pub struct LyricsOptions {
    pub show_header: bool,
    pub bottom_margin: i32,
    pub react_to_global_toggle: bool,
    /// Whether the words are set as large as the column they stand in allows, over what the person chose, and pass softly
    /// under whatever reaches over it.
    pub on_stage: bool,
}

impl LyricsOptions {
    pub fn sidebar() -> Self {
        Self {
            show_header: true,
            bottom_margin: 120,
            react_to_global_toggle: true,
            on_stage: false,
        }
    }
    pub fn in_view() -> Self {
        Self {
            show_header: false,
            bottom_margin: 8,
            react_to_global_toggle: false,
            on_stage: true,
        }
    }
}

pub struct LyricsPanel {
    pub widget: gtk::Widget,
    /// Activate/deactivate the panel: activating fetches lyrics for the current
    /// track. Drive it from the ViewStack lens switch for the in-view instance.
    pub set_active: Rc<dyn Fn(bool)>,
    /// A scrolling column, or captions over a music video.
    pub set_presentation: Rc<dyn Fn(Presentation)>,
    /// How large captions are set and how far above the panel's foot.
    pub set_caption_layout: Rc<dyn Fn(f64, f64)>,
    /// How far a header and a dock reach over the panel while they show, so its corner
    /// controls and the Jump to Current pill stay clear of them, and whether the line being
    /// sung stands in the middle of what they leave rather than of the whole panel.
    pub set_insets: Rc<dyn Fn(i32, i32, bool)>,
    /// How far they reach right now, where no line shows through them.
    pub set_covered: Rc<dyn Fn(f64, f64)>,
    /// Takes the corner controls away while the chrome rests and gives their place to the words.
    pub set_corner_rests: Rc<dyn Fn(bool)>,
    /// Finds the words of the song that plays and lays them out while nobody looks, so that opening the panel only has to
    /// show it.
    pub prepare: Rc<dyn Fn()>,
    pub words: Words,
}

/// Whether the panel holds lines that follow the song, which is when a listener may just be watching them, and whether one
/// of its own menus is open.
#[derive(Clone, Default)]
pub struct Words {
    timed: Rc<Cell<bool>>,
    changed: Rc<RefCell<Option<Rc<dyn Fn()>>>>,
    menus: Rc<RefCell<Vec<gtk::MenuButton>>>,
}

impl Words {
    pub fn are_timed(&self) -> bool {
        self.timed.get()
    }

    pub fn have_a_menu_open(&self) -> bool {
        self.menus.borrow().iter().any(|menu| menu.is_active())
    }

    pub fn connect_changed(&self, f: impl Fn() + 'static) {
        *self.changed.borrow_mut() = Some(Rc::new(f));
    }

    fn set_timed(&self, timed: bool) {
        if self.timed.replace(timed) == timed {
            return;
        }
        let changed = self.changed.borrow().clone();
        if let Some(changed) = changed {
            changed();
        }
    }
}

/// How large the words are set over the size the person chose, in a column `width` wide.
fn stage_scale(width: i32) -> f64 {
    let zoom = crate::ui::ui_scale::current();
    let size = flaccy_shared::player_stage::lyric_size(f64::from(width) / zoom).round();
    size / f64::from(crate::config::LYRICS_FONT_DEFAULT)
}

/// Where the line being sung stands on a page this high, `top` and `foot` of it covered.
fn anchor_line(page: f64, (top, foot): (f64, f64)) -> f64 {
    top + (page - top - foot).max(0.0) * ACTIVE_LINE_ANCHOR
}

/// How the panel shows synced lyrics.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Presentation {
    Column,
    Captions,
}

/// What the panel has to show, whichever way it shows it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Content {
    Status,
    Synced,
    Plain,
}

/// The page for `content` shown as `presentation`. Captions only ever show
/// synced lines; anything else leaves the picture clear.
fn page_for(content: Content, presentation: Presentation) -> &'static str {
    match (presentation, content) {
        (Presentation::Captions, Content::Synced) => "captions",
        (Presentation::Captions, _) => "none",
        (Presentation::Column, Content::Status) => "status",
        (Presentation::Column, Content::Synced) => "synced",
        (Presentation::Column, Content::Plain) => "plain",
    }
}

fn show_status(page: &adw::StatusPage, status: &LyricsStatus) {
    page.set_title(&status.title);
    page.set_description(Some(&status.body));
}

pub fn build(ui: &Rc<Ui>, opts: LyricsOptions) -> LyricsPanel {
    let header = gtk::Label::builder()
        .label("Lyrics")
        .xalign(0.0)
        .hexpand(true)
        .build();
    header.add_css_class("title-4");
    let subtitle = gtk::Label::builder()
        .label("")
        .xalign(0.0)
        .margin_start(16)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    subtitle.add_css_class("dim");
    subtitle.add_css_class("caption");

    let list = gtk::ListBox::builder()
        .tab_behavior(gtk::ListTabBehavior::Item)
        .margin_top(8)
        .margin_bottom(opts.bottom_margin)
        .margin_start(12)
        .margin_end(12)
        .build();
    list.add_css_class("lyrics-list");

    let idle = idle_status();
    let status = adw::StatusPage::builder()
        .icon_name("flaccy-lyrics-symbolic")
        .title(idle.title)
        .description(idle.body)
        .build();
    status.add_css_class("compact");
    let retry = gtk::Button::with_label("Try Again");
    retry.add_css_class("pill");
    retry.add_css_class("suggested-action");
    retry.set_halign(gtk::Align::Center);
    retry.set_visible(false);
    status.set_child(Some(&retry));

    let synced_scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .child(&list)
        .vexpand(true)
        .build();

    let head_spacer = spacer_row();
    let tail_spacer = spacer_row();
    let covered = Rc::new(Cell::new((0.0, 0.0)));
    let make_room: Rc<dyn Fn(f64)> = {
        let head_spacer = head_spacer.clone();
        let tail_spacer = tail_spacer.clone();
        let covered = Rc::clone(&covered);
        Rc::new(move |page: f64| {
            let anchor = anchor_line(page, covered.get());
            head_spacer.set_height_request(spacer_height(anchor));
            tail_spacer.set_height_request(spacer_height(page - anchor));
        })
    };

    let resume = gtk::Button::builder()
        .child(
            &adw::ButtonContent::builder()
                .icon_name("flaccy-chevron-down-symbolic")
                .label("Jump to Current")
                .build(),
        )
        .halign(gtk::Align::Center)
        .valign(gtk::Align::End)
        .margin_bottom(14)
        .build();
    resume.add_css_class("pill");
    resume.add_css_class("osd");
    let resume_reveal = gtk::Revealer::builder()
        .transition_type(gtk::RevealerTransitionType::Crossfade)
        .transition_duration(180)
        .halign(gtk::Align::Center)
        .valign(gtk::Align::End)
        .can_target(true)
        .child(&resume)
        .build();

    let timing = Timing::new();
    let synced_note = NoteChip::new();
    let plain_note = NoteChip::new();
    let synced_share = share_button();
    let plain_share = share_button();
    let synced_meaning = meaning_button();
    let float = crate::ui::floating_lyrics::button();
    let plain_meaning = meaning_button();
    let synced_corner = corner_cluster(&[
        synced_meaning.upcast_ref(),
        synced_share.upcast_ref(),
        float.upcast_ref(),
        synced_note.button.upcast_ref(),
        timing.button.upcast_ref(),
    ]);
    let plain_corner = corner_cluster(&[
        plain_meaning.upcast_ref(),
        plain_share.upcast_ref(),
        plain_note.button.upcast_ref(),
    ]);
    let plain_page = PlainPage::new(&plain_corner);
    let synced_fade = LyricsFade::new(&synced_scroll, &synced_corner);
    let plain_fade = LyricsFade::new(&plain_page.scroll, &plain_corner);
    let synced_overlay = gtk::Overlay::new();
    synced_overlay.set_child(Some(&synced_fade));
    synced_overlay.add_overlay(&resume_reveal);
    synced_overlay.add_overlay(&synced_corner);
    let plain_overlay = gtk::Overlay::new();
    plain_overlay.set_child(Some(&plain_fade));
    plain_overlay.add_overlay(&plain_corner);

    let captions = Rc::new(CaptionStrip::new());
    let stack = gtk::Stack::new();
    stack.add_named(&status, Some("status"));
    stack.add_named(&synced_overlay, Some("synced"));
    stack.add_named(&plain_overlay, Some("plain"));
    stack.add_named(&captions.widget, Some("captions"));
    stack.add_named(&gtk::Box::new(gtk::Orientation::Vertical, 0), Some("none"));
    stack.set_vexpand(true);

    let panel = gtk::Box::new(gtk::Orientation::Vertical, 4);
    if opts.show_header {
        let header_row = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(4)
            .margin_top(14)
            .margin_start(16)
            .margin_end(10)
            .build();
        header_row.append(&header);
        header_row.append(&font_size_controls(ui));
        panel.append(&header_row);
        panel.append(&subtitle);
    }
    panel.append(&stack);

    let presentation = Rc::new(Cell::new(Presentation::Column));
    let content = Rc::new(Cell::new(Content::Status));
    let show_content: Rc<dyn Fn(Content)> = {
        let stack = stack.clone();
        let panel = panel.clone();
        let content = Rc::clone(&content);
        let presentation = Rc::clone(&presentation);
        Rc::new(move |shown: Content| {
            content.set(shown);
            let page = page_for(shown, presentation.get());
            stack.set_visible_child_name(page);
            if page == "captions" {
                panel.add_css_class("lyrics-caption-band");
            } else {
                panel.remove_css_class("lyrics-caption-band");
            }
        })
    };

    let words = Words::default();
    *words.menus.borrow_mut() = vec![timing.button.clone(), synced_note.button.clone(), plain_note.button.clone()];
    let state: Rc<RefCell<PanelState>> = Rc::new(RefCell::new(PanelState::default()));
    let visible = Rc::new(Cell::new(false));
    let last_user_scroll: Rc<Cell<Option<Instant>>> = Rc::new(Cell::new(None));
    let scroller = Rc::new(SmoothScroller::new(&synced_scroll, Rc::clone(&covered)));
    let refresh = Rc::new(Cell::new(false));
    let scale = Rc::new(Cell::new(1.0));
    let follower = Rc::new(Follower {
        ui: Rc::clone(ui),
        list: list.clone(),
        panel: panel.downgrade(),
        state: Rc::clone(&state),
        visible: Rc::clone(&visible),
        last_user_scroll: Rc::clone(&last_user_scroll),
        resume_reveal: resume_reveal.clone(),
        scroller: Rc::clone(&scroller),
        refresh: Rc::clone(&refresh),
        driver: FrameDriver::default(),
        pace: FillPace::default(),
        filling: Cell::new(false),
        nap: RefCell::new(None),
        captions: Rc::clone(&captions),
        presentation: Rc::clone(&presentation),
    });
    let sync_driver: Rc<dyn Fn()> = {
        let follower = Rc::clone(&follower);
        Rc::new(move || follower.sync())
    };
    let land_on_the_line: Rc<dyn Fn()> = {
        let scroller = Rc::clone(&scroller);
        let refresh = Rc::clone(&refresh);
        let sync_driver = Rc::clone(&sync_driver);
        let last_user_scroll = Rc::clone(&last_user_scroll);
        Rc::new(move || {
            let reading = last_user_scroll.get().is_some_and(|at| at.elapsed().as_secs_f64() < USER_SCROLL_GRACE);
            if !reading {
                scroller.land();
                refresh.set(true);
                sync_driver();
            }
        })
    };
    {
        let make_room = Rc::clone(&make_room);
        let land_on_the_line = Rc::clone(&land_on_the_line);
        crate::ui::resize::watch_height(&synced_scroll, move |height, _| {
            make_room(f64::from(height));
            land_on_the_line();
        });
    }
    if opts.on_stage {
        let state = Rc::clone(&state);
        let scale = Rc::clone(&scale);
        let plain_page = Rc::clone(&plain_page);
        let land_on_the_line = Rc::clone(&land_on_the_line);
        crate::ui::resize::watch_width(&stack, move |width, _| {
            let wanted = stage_scale(width);
            if scale.replace(wanted) != wanted {
                for row in &state.borrow().rows {
                    row.set_scale(wanted);
                }
                plain_page.set_scale(wanted);
            }
            land_on_the_line();
        });
    }

    {
        let last_user_scroll = Rc::clone(&last_user_scroll);
        let resume_reveal = resume_reveal.clone();
        let scroller = Rc::clone(&scroller);
        let read_ahead = Rc::new(move || {
            last_user_scroll.set(Some(Instant::now()));
            scroller.cancel();
            resume_reveal.set_reveal_child(true);
        });
        let scroll_controller =
            gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::VERTICAL);
        {
            let read_ahead = Rc::clone(&read_ahead);
            scroll_controller.connect_scroll(move |_, _, _| {
                read_ahead();
                glib::Propagation::Proceed
            });
        }
        synced_scroll.add_controller(scroll_controller);
        list.connect_move_cursor(move |_, _, _, _, _| read_ahead());
    }

    let follow_now: Rc<dyn Fn()> = {
        let last_user_scroll = Rc::clone(&last_user_scroll);
        let resume_reveal = resume_reveal.clone();
        let state = Rc::clone(&state);
        let list = list.clone();
        let scroller = Rc::clone(&scroller);
        let sync_driver = Rc::clone(&sync_driver);
        Rc::new(move || {
            last_user_scroll.set(None);
            resume_reveal.set_reveal_child(false);
            if let Some(index) = state.borrow().current_line {
                if let Some(row) = line_row(&list, index) {
                    scroller.aim_at(&list, &row);
                }
            }
            sync_driver();
        })
    };
    {
        let follow_now = Rc::clone(&follow_now);
        resume.connect_clicked(move |_| follow_now());
    }

    {
        let ui = Rc::clone(ui);
        let state = Rc::clone(&state);
        let follow_now = Rc::clone(&follow_now);
        list.connect_row_activated(move |_, row| {
            let index = (row.index() - LINE_ROW_OFFSET).max(0) as usize;
            let target = {
                let state = state.borrow();
                state
                    .lyrics
                    .document
                    .lines
                    .get(index)
                    .map(|line| line.start + state.lyrics.offset_seconds())
            };
            if let Some(target) = target {
                ui.core.player.seek((target - SEEK_LEAD_IN).max(0.0));
                follow_now();
            }
        });
    }

    let share_from: Rc<dyn Fn(Option<usize>)> = {
        let ui = Rc::clone(ui);
        let state = Rc::clone(&state);
        Rc::new(move |line: Option<usize>| {
            let (track, lyrics) = {
                let state = state.borrow();
                (state.track.clone(), state.lyrics.clone())
            };
            let Some(track) = track else { return };
            if !is_playing_track(&ui, &track) {
                return;
            }
            crate::ui::lyric_share_dialog::present(&ui, track, lyrics, line);
        })
    };
    for button in [&synced_share, &plain_share] {
        let share_from = Rc::clone(&share_from);
        button.connect_clicked(move |_| share_from(None));
    }
    let explain: Rc<dyn Fn(Option<usize>)> = {
        let ui = Rc::clone(ui);
        let state = Rc::clone(&state);
        Rc::new(move |line: Option<usize>| {
            let (track, document) = {
                let state = state.borrow();
                (state.track.clone(), state.lyrics.document.clone())
            };
            let Some(track) = track else { return };
            crate::ui::meaning_dialog::present(&ui, track, document, line);
        })
    };
    for button in [&synced_meaning, &plain_meaning] {
        let explain = Rc::clone(&explain);
        button.connect_clicked(move |_| explain(None));
    }
    {
        let ui = Rc::clone(ui);
        let state = Rc::clone(&state);
        let share_from = Rc::clone(&share_from);
        let explain = Rc::clone(&explain);
        let list_ref = list.clone();
        let press = gtk::GestureClick::builder().button(gdk::BUTTON_SECONDARY).build();
        press.connect_pressed(move |gesture, _, x, y| {
            let Some(row) = list_ref.row_at_y(y as i32) else { return };
            let index = row.index() - LINE_ROW_OFFSET;
            let Ok(index) = usize::try_from(index) else { return };
            let (sung, playing) = {
                let state = state.borrow();
                let sung = state
                    .lyrics
                    .document
                    .lines
                    .get(index)
                    .is_some_and(|line| !line.is_interlude() && !line.text.trim().is_empty());
                let playing = state.track.as_ref().is_some_and(|track| is_playing_track(&ui, track));
                (sung, playing)
            };
            if !sung {
                return;
            }
            gesture.set_state(gtk::EventSequenceState::Claimed);
            let share_from = playing.then(|| Rc::clone(&share_from));
            line_menu(&list_ref, x, y, index, share_from, Rc::clone(&explain));
        });
        list.add_controller(press);
    }

    let apply_offset: Rc<dyn Fn(i64)> = {
        let ui = Rc::clone(ui);
        let state = Rc::clone(&state);
        let refresh = Rc::clone(&refresh);
        let sync_driver = Rc::clone(&sync_driver);
        let label = timing.value.clone();
        Rc::new(move |offset_ms: i64| {
            let offset_ms = offset_ms.clamp(-OFFSET_LIMIT_MS, OFFSET_LIMIT_MS);
            let track = {
                let mut state = state.borrow_mut();
                state.lyrics.offset_ms = offset_ms;
                state.track.clone()
            };
            label.set_label(&offset_text(offset_ms));
            ui.core.set_lyric_offset_ms(offset_ms);
            if let Some(track) = track {
                let db_path = ui.core.db_path.clone();
                std::thread::spawn(move || crate::lyrics::save_offset(&db_path, &track, offset_ms));
            }
            refresh.set(true);
            sync_driver();
        })
    };
    {
        let state = Rc::clone(&state);
        let apply_offset = Rc::clone(&apply_offset);
        timing.earlier.connect_clicked(move |_| {
            let current = state.borrow().lyrics.offset_ms;
            apply_offset(current - OFFSET_STEP_MS);
        });
    }
    {
        let state = Rc::clone(&state);
        let apply_offset = Rc::clone(&apply_offset);
        timing.later.connect_clicked(move |_| {
            let current = state.borrow().lyrics.offset_ms;
            apply_offset(current + OFFSET_STEP_MS);
        });
    }
    {
        let apply_offset = Rc::clone(&apply_offset);
        timing.reset.connect_clicked(move |_| apply_offset(0));
    }

    let apply_lyrics = {
        let list = list.clone();
        let show_content = Rc::clone(&show_content);
        let captions = Rc::clone(&captions);
        let plain_page = Rc::clone(&plain_page);
        let status = status.clone();
        let retry = retry.clone();
        let state = Rc::clone(&state);
        let resume_reveal = resume_reveal.clone();
        let scroller = Rc::clone(&scroller);
        let refresh = Rc::clone(&refresh);
        let sync_driver = Rc::clone(&sync_driver);
        let offset_label = timing.value.clone();
        let timing_button = timing.button.clone();
        let synced_note = synced_note.clone();
        let plain_note = plain_note.clone();
        let synced_share = synced_share.clone();
        let plain_share = plain_share.clone();
        let synced_meaning = synced_meaning.clone();
        let float = float.clone();
        let plain_meaning = plain_meaning.clone();
        let ui_for_share = Rc::clone(ui);
        let words = words.clone();
        let scale = Rc::clone(&scale);
        Rc::new(move |result: &LyricsResult| {
            words.set_timed(matches!(
                result,
                LyricsResult::Found(lyrics) if lyrics.document.has_synced() && !lyrics.document.instrumental
            ));
            refresh.set(true);
            while let Some(child) = list.first_child() {
                list.remove(&child);
            }
            {
                let mut state = state.borrow_mut();
                state.current_line = None;
                state.highlighted.clear();
                state.rows.clear();
            }
            resume_reveal.set_reveal_child(false);
            scroller.reset();
            captions.reset();
            retry.set_visible(false);
            timing_button.set_visible(false);
            let song = state
                .borrow()
                .track
                .as_ref()
                .map(|track| track.title.clone())
                .unwrap_or_default();
            synced_note.show(None);
            plain_note.show(None);
            let playing = state
                .borrow()
                .track
                .as_ref()
                .is_some_and(|track| is_playing_track(&ui_for_share, track));
            synced_share.set_visible(playing);
            plain_share.set_visible(playing);
            float.set_visible(playing && crate::ui::floating_lyrics::is_available());
            synced_meaning.set_visible(false);
            plain_meaning.set_visible(false);
            let lyrics = match result {
                LyricsResult::Found(lyrics) => lyrics,
                LyricsResult::Missing => {
                    show_status(&status, &missing_status(&song));
                    show_content(Content::Status);
                    sync_driver();
                    return;
                }
                LyricsResult::Failed(failure) => {
                    show_status(&status, &failure_status(*failure));
                    retry.set_visible(true);
                    show_content(Content::Status);
                    sync_driver();
                    return;
                }
            };
            let document = &lyrics.document;
            if document.instrumental {
                show_status(&status, &instrumental_status());
                show_content(Content::Status);
            } else if document.has_synced() {
                list.append(&head_spacer);
                let rows: Vec<LineRow> = document.lines.iter().map(LineRow::new).collect();
                for row in &rows {
                    row.set_scale(scale.get());
                    list.append(&row.row);
                }
                scroller.land();
                list.append(&tail_spacer);
                state.borrow_mut().rows = rows;
                offset_label.set_label(&offset_text(lyrics.offset_ms));
                timing_button.set_visible(true);
                synced_note.show(timing_note(document));
                synced_meaning.set_visible(!sung_lines(document).is_empty());
                show_content(Content::Synced);
            } else if let Some(plain) = document.plain.as_deref() {
                plain_page.show(plain);
                plain_note.show(timing_note(document));
                plain_meaning.set_visible(!sung_lines(document).is_empty());
                show_content(Content::Plain);
            } else {
                show_status(&status, &missing_status(&song));
                show_content(Content::Status);
            }
            sync_driver();
        })
    };

    let fetch_for = {
        let ui = Rc::clone(ui);
        let state = Rc::clone(&state);
        let apply_lyrics = Rc::clone(&apply_lyrics);
        let subtitle = subtitle.clone();
        let status = status.clone();
        let show_content = Rc::clone(&show_content);
        let retry = retry.clone();
        let words = words.clone();
        Rc::new(move |track: &Track, pace: Pace| {
            let (generation, stop) = {
                let mut state = state.borrow_mut();
                state.found_for = None;
                state.stop.store(true, Ordering::Relaxed);
                state.stop = Arc::new(AtomicBool::new(false));
                state.generation += 1;
                state.lyrics = Lyrics::default();
                (state.generation, Arc::clone(&state.stop))
            };
            subtitle.set_label(&format!("{} — {}", track.title, track.artist));
            show_status(&status, &searching_status());
            retry.set_visible(false);
            words.set_timed(false);
            show_content(Content::Status);

            crate::lyrics::want(track);
            let ui = Rc::clone(&ui);
            let state = Rc::clone(&state);
            let apply_lyrics = Rc::clone(&apply_lyrics);
            let track = track.clone();
            glib::spawn_future_local(async move {
                let mut rx = lookup_channel(&ui, &track, pace, Arc::clone(&stop));
                while let Ok(outcome) = rx.recv().await {
                    if state.borrow().generation != generation {
                        return;
                    }
                    let Some(result) = outcome else {
                        if !ui.core.player.is_current_path(&track.rel_path) {
                            return;
                        }
                        rx = lookup_channel(&ui, &track, Pace::Immediate, Arc::clone(&stop));
                        continue;
                    };
                    if let LyricsResult::Found(lyrics) = &result {
                        let mut state = state.borrow_mut();
                        state.lyrics = lyrics.clone();
                        state.found_for = Some(track.rel_path.clone());
                    }
                    apply_lyrics(&result);
                }
            });
        })
    };
    let rest = {
        let state = Rc::clone(&state);
        let subtitle = subtitle.clone();
        let status = status.clone();
        let show_content = Rc::clone(&show_content);
        let retry = retry.clone();
        let sync_driver = Rc::clone(&sync_driver);
        let words = words.clone();
        move || {
            words.set_timed(false);
            {
                let mut state = state.borrow_mut();
                state.stop.store(true, Ordering::Relaxed);
                state.found_for = None;
                state.generation += 1;
                state.lyrics = Lyrics::default();
            }
            subtitle.set_label("");
            show_status(&status, &idle_status());
            retry.set_visible(false);
            show_content(Content::Status);
            sync_driver();
        }
    };
    {
        let fetch_for = Rc::clone(&fetch_for);
        let state = Rc::clone(&state);
        let ui = Rc::clone(ui);
        retry.connect_clicked(move |_| {
            let track = state
                .borrow()
                .track
                .clone()
                .or_else(|| ui.core.player.current_track());
            if let Some(track) = track {
                fetch_for(&track, Pace::Immediate);
            }
        });
    }

    let set_active: Rc<dyn Fn(bool)> = {
        let visible = Rc::clone(&visible);
        let state = Rc::clone(&state);
        let fetch_for = Rc::clone(&fetch_for);
        let ui = Rc::clone(ui);
        let land_on_the_line = Rc::clone(&land_on_the_line);
        let sync_driver = Rc::clone(&sync_driver);
        let last_user_scroll = Rc::clone(&last_user_scroll);
        Rc::new(move |active: bool| {
            visible.set(active);
            if !active {
                state.borrow().stop.store(true, Ordering::Relaxed);
            }
            if active {
                let track = state
                    .borrow()
                    .track
                    .clone()
                    .or_else(|| ui.core.player.current_track());
                last_user_scroll.set(None);
                if let Some(track) = track.filter(|track| !state.borrow().has_words_of(track)) {
                    state.borrow_mut().track = Some(track.clone());
                    fetch_for(&track, Pace::Settled);
                } else {
                    land_on_the_line();
                }
            }
            sync_driver();
        })
    };
    let prepare: Rc<dyn Fn()> = {
        let visible = Rc::clone(&visible);
        let state = Rc::clone(&state);
        let fetch_for = Rc::clone(&fetch_for);
        let ui = Rc::clone(ui);
        Rc::new(move || {
            let playing = ui.core.player.current_track();
            if let Some(track) = playing.filter(|track| !visible.get() && !state.borrow().has_words_of(track)) {
                state.borrow_mut().track = Some(track.clone());
                fetch_for(&track, Pace::Settled);
            }
        })
    };

    {
        let sync_driver = Rc::clone(&sync_driver);
        panel.connect_map(move |_| sync_driver());
    }
    {
        let follower = Rc::clone(&follower);
        panel.connect_unmap(move |_| follower.stop());
    }

    {
        let state = Rc::clone(&state);
        let visible = Rc::clone(&visible);
        let fetch_for = Rc::clone(&fetch_for);
        let sync_driver = Rc::clone(&sync_driver);
        let refresh = Rc::clone(&refresh);
        let react_to_global_toggle = opts.react_to_global_toggle;
        let toggle_set_active = Rc::clone(&set_active);
        let panel_map = panel.clone();
        ui.core
            .hub
            .subscribe_widget(&panel, move |_, event| match event {
                AppEvent::TrackChanged(track) | AppEvent::PlayingDetailsChanged(track) => {
                    state.borrow_mut().track = track.clone();
                    match track {
                        Some(track) if visible.get() && panel_map.is_mapped() => fetch_for(track, Pace::Settled),
                        Some(_) => {}
                        None => rest(),
                    }
                }
                AppEvent::LyricsToggled(shown) => {
                    if react_to_global_toggle {
                        toggle_set_active(*shown);
                    }
                }
                AppEvent::PlayingChanged(_) | AppEvent::WindowSuspended(_) => sync_driver(),
                AppEvent::Seeked(_) => {
                    refresh.set(true);
                    sync_driver();
                }
                _ => {}
            });
    }

    let set_presentation: Rc<dyn Fn(Presentation)> = {
        let scroller = Rc::clone(&scroller);
        let presentation = Rc::clone(&presentation);
        let content = Rc::clone(&content);
        let show_content = Rc::clone(&show_content);
        let captions = Rc::clone(&captions);
        let refresh = Rc::clone(&refresh);
        let sync_driver = Rc::clone(&sync_driver);
        Rc::new(move |chosen: Presentation| {
            if presentation.replace(chosen) == chosen {
                return;
            }
            captions.reset();
            show_content(content.get());
            scroller.land();
            refresh.set(true);
            sync_driver();
        })
    };
    let set_caption_layout: Rc<dyn Fn(f64, f64)> = {
        let captions = Rc::clone(&captions);
        Rc::new(move |scale, margin| captions.set_layout(scale, margin))
    };
    let set_insets: Rc<dyn Fn(i32, i32, bool)> = {
        let synced_corner = synced_corner.clone();
        let plain_corner = plain_corner.clone();
        let synced_scroll = synced_scroll.clone();
        let status = status.clone();
        Rc::new(move |top, bottom, centred: bool| {
            synced_corner.set_margin_top(CORNER_MARGIN + top);
            plain_corner.set_margin_top(CORNER_MARGIN + top);
            plain_page.keep_clear_of_dock(bottom);
            resume_reveal.set_margin_bottom(bottom);
            status.set_margin_top(if centred { top } else { 0 });
            status.set_margin_bottom(if centred { bottom } else { 0 });
            let room = if centred { (f64::from(top), f64::from(bottom)) } else { (0.0, 0.0) };
            if covered.replace(room) != room {
                make_room(f64::from(synced_scroll.height()));
                land_on_the_line();
            }
        })
    };
    let set_covered: Rc<dyn Fn(f64, f64)> = {
        let fades = [synced_fade.clone(), plain_fade.clone()];
        Rc::new(move |top, foot| fades.iter().for_each(|fade| fade.set_covered(top, foot)))
    };
    let set_corner_rests: Rc<dyn Fn(bool)> = Rc::new(move |rests| {
        for (fade, corner) in [(&synced_fade, &synced_corner), (&plain_fade, &plain_corner)] {
            fade.set_buttons_rest(rests);
            corner.set_can_target(!rests);
        }
        list.set_cursor_from_name(Some(if rests { "none" } else { "pointer" }));
    });

    LyricsPanel {
        widget: panel.upcast(),
        set_active,
        set_presentation,
        set_caption_layout,
        set_insets,
        set_covered,
        set_corner_rests,
        prepare,
        words,
    }
}

/// Starts a lookup for the track on its own thread, joining one that is
/// already running for it, and returns the channel its answers arrive on: the
/// lyrics, or a failure that outlasted the quiet retries followed later by the
/// lyrics once lrclib answers (`None` when the track was skipped away from
/// before the network was used). Raising `stop` ends the lookup.
pub(crate) fn lookup_channel(
    ui: &Rc<Ui>,
    track: &Track,
    pace: Pace,
    stop: Arc<AtomicBool>,
) -> async_channel::Receiver<Option<LyricsResult>> {
    let (tx, rx) = async_channel::unbounded::<Option<LyricsResult>>();
    let db_path = ui.core.db_path.clone();
    let music_root = ui.core.music_root();
    let track = track.clone();
    std::thread::spawn(move || {
        crate::lyrics::fetch_patient(&db_path, &music_root, &track, pace, &stop, &tx);
    });
    rx
}

/// The timing control: a small button over the lines that opens a popover with
/// Earlier and Later, the current correction and a reset.
struct Timing {
    button: gtk::MenuButton,
    earlier: gtk::Button,
    later: gtk::Button,
    reset: gtk::Button,
    value: gtk::Label,
}

impl Timing {
    fn new() -> Self {
        let earlier = gtk::Button::with_label("Earlier");
        let later = gtk::Button::with_label("Later");
        let value = gtk::Label::builder()
            .label(offset_text(0))
            .width_chars(9)
            .build();
        value.add_css_class("numeric");
        let stepper = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        stepper.append(&earlier);
        stepper.append(&value);
        stepper.append(&later);
        let reset = gtk::Button::with_label("Reset");
        reset.add_css_class("flat");
        let caption = gtk::Label::builder()
            .label("Shift the lyrics if they run ahead of or behind the singing.")
            .wrap(true)
            .max_width_chars(30)
            .xalign(0.0)
            .build();
        caption.add_css_class("dim");
        caption.add_css_class("caption");
        let content = gtk::Box::new(gtk::Orientation::Vertical, 10);
        content.set_margin_top(12);
        content.set_margin_bottom(12);
        content.set_margin_start(12);
        content.set_margin_end(12);
        let title = gtk::Label::builder()
            .label("Lyrics Timing")
            .xalign(0.0)
            .build();
        title.add_css_class("heading");
        content.append(&title);
        content.append(&stepper);
        content.append(&caption);
        content.append(&reset);
        let popover = gtk::Popover::builder().child(&content).build();
        let button = gtk::MenuButton::builder()
            .icon_name("flaccy-timing-symbolic")
            .tooltip_text("Lyrics timing")
            .popover(&popover)
            .valign(gtk::Align::Center)
            .visible(false)
            .build();
        button.add_css_class("flat");
        button.add_css_class("circular");
        button.add_css_class("lyrics-timing");
        Self {
            button,
            earlier,
            later,
            reset,
            value,
        }
    }
}

/// The quiet chip beside the timing control that names why a song's lyrics are
/// not filled in word by word, and opens a popover with the reason.
#[derive(Clone)]
struct NoteChip {
    button: gtk::MenuButton,
    label: gtk::Label,
    title: gtk::Label,
    body: gtk::Label,
}

impl NoteChip {
    fn new() -> Self {
        let label = gtk::Label::new(None);
        label.add_css_class("caption");
        let face = gtk::Box::new(gtk::Orientation::Horizontal, 5);
        face.append(&gtk::Image::from_icon_name("flaccy-info-symbolic"));
        face.append(&label);
        let title = gtk::Label::builder().xalign(0.0).wrap(true).build();
        title.add_css_class("heading");
        let body = gtk::Label::builder()
            .xalign(0.0)
            .wrap(true)
            .max_width_chars(34)
            .build();
        let content = gtk::Box::new(gtk::Orientation::Vertical, 8);
        content.set_margin_top(12);
        content.set_margin_bottom(12);
        content.set_margin_start(12);
        content.set_margin_end(12);
        content.append(&title);
        content.append(&body);
        let button = gtk::MenuButton::builder()
            .child(&face)
            .popover(&gtk::Popover::builder().child(&content).build())
            .valign(gtk::Align::Center)
            .visible(false)
            .build();
        button.add_css_class("flat");
        button.add_css_class("lyrics-note");
        Self {
            button,
            label,
            title,
            body,
        }
    }

    /// Words the chip for `note`, or hides it when the document needs none.
    fn show(&self, note: Option<TimingNote>) {
        if let Some(note) = note {
            self.label.set_label(note.label);
            self.title.set_label(note.title);
            self.body.set_label(note.body);
            self.button.set_tooltip_text(Some(note.title));
        }
        self.button.set_visible(note.is_some());
    }
}

/// Sharing reads the song's audio, so it is offered only for the track that is
/// playing.
fn is_playing_track(ui: &Ui, track: &Track) -> bool {
    ui.core
        .player
        .current_track()
        .is_some_and(|current| current.rel_path == track.rel_path)
}

/// The corner button that opens the Share Lyrics dialog on the lines being
/// sung.
fn share_button() -> gtk::Button {
    let button = gtk::Button::builder()
        .icon_name("flaccy-share-symbolic")
        .tooltip_text(copy::SHEET_TITLE)
        .valign(gtk::Align::Center)
        .visible(false)
        .build();
    button.add_css_class("flat");
    button.add_css_class("circular");
    button.add_css_class("lyrics-timing");
    button
}

/// The corner button that opens the Meaning dialog on the whole song.
fn meaning_button() -> gtk::Button {
    let button = gtk::Button::builder()
        .icon_name("flaccy-meaning-symbolic")
        .tooltip_text(meaning_copy::BUTTON_TOOLTIP)
        .valign(gtk::Align::Center)
        .visible(false)
        .build();
    button.add_css_class("flat");
    button.add_css_class("circular");
    button.add_css_class("lyrics-timing");
    button
}

/// The right-click menu of a lyric line: what it means, and for the song that
/// is playing a clip starting from it. A plain popover of buttons, since a
/// `GtkPopoverMenu` clips its last items on GTK 4.22.
fn line_menu(
    list: &gtk::ListBox,
    x: f64,
    y: f64,
    index: usize,
    share_from: Option<Rc<dyn Fn(Option<usize>)>>,
    explain: Rc<dyn Fn(Option<usize>)>,
) {
    let items = gtk::Box::new(gtk::Orientation::Vertical, 0);
    let popover = gtk::Popover::builder().child(&items).has_arrow(true).build();
    let mut actions: Vec<(&str, &str, Rc<dyn Fn(Option<usize>)>)> = vec![(
        "flaccy-meaning-symbolic",
        meaning_copy::EXPLAIN_LINE,
        explain,
    )];
    if let Some(share_from) = share_from {
        actions.push(("flaccy-share-symbolic", copy::FROM_LINE, share_from));
    }
    for (icon, label, action) in actions {
        let item = gtk::Button::builder()
            .child(
                &adw::ButtonContent::builder()
                    .icon_name(icon)
                    .label(label)
                    .halign(gtk::Align::Start)
                    .build(),
            )
            .build();
        item.add_css_class("flat");
        let popover = popover.downgrade();
        item.connect_clicked(move |_| {
            if let Some(popover) = popover.upgrade() {
                popover.popdown();
            }
            action(Some(index));
        });
        items.append(&item);
    }
    popover.set_parent(list);
    popover.set_pointing_to(Some(&gdk::Rectangle::new(x as i32, y as i32, 1, 1)));
    popover.connect_closed(|popover| {
        let popover = popover.clone();
        glib::idle_add_local_once(move || popover.unparent());
    });
    popover.popup();
}

/// The top-end corner of a lyrics page: its small controls side by side, taking
/// only the room they need so a click anywhere else still reaches the lines.
fn corner_cluster(children: &[&gtk::Widget]) -> gtk::Box {
    let cluster = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .halign(gtk::Align::End)
        .valign(gtk::Align::Start)
        .margin_top(CORNER_MARGIN)
        .margin_end(6)
        .build();
    cluster.add_css_class("lyrics-corner");
    for child in children {
        cluster.append(*child);
    }
    cluster
}

/// "In sync", or the correction as a signed number of seconds.
fn offset_text(offset_ms: i64) -> String {
    if offset_ms == 0 {
        return "In sync".to_string();
    }
    let sign = if offset_ms > 0 { "+" } else { "\u{2212}" };
    format!("{sign}{:.1} s", offset_ms.abs() as f64 / 1000.0)
}

/// A–/A+ buttons on the panel header. Same config key as the Preferences
/// spinner, so both surfaces stay in step and every open lyrics view resizes at
/// once.
fn font_size_controls(ui: &Rc<Ui>) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 0);
    row.add_css_class("linked");
    row.set_valign(gtk::Align::Center);
    let step = |ui: &Rc<Ui>, delta: i32| {
        let size = {
            let mut config = ui.core.config.borrow_mut();
            config.lyrics_font_size = (config.lyrics_font_size + delta).clamp(
                crate::config::LYRICS_FONT_MIN,
                crate::config::LYRICS_FONT_MAX,
            );
            config.lyrics_font_size
        };
        ui.core.save_config();
        crate::ui::lyrics_style::apply(size);
    };
    for (icon, tooltip, delta) in [
        ("flaccy-zoom-out-symbolic", "Smaller lyrics", -1),
        ("flaccy-zoom-in-symbolic", "Larger lyrics", 1),
    ] {
        let button = gtk::Button::from_icon_name(icon);
        button.add_css_class("flat");
        button.set_tooltip_text(Some(tooltip));
        let ui = Rc::clone(ui);
        button.connect_clicked(move |_| step(&ui, delta));
        row.append(&button);
    }
    row
}

/// What a row of the list holds for one line of the document.
enum Body {
    Text(LyricLine),
    Beats(Vec<gtk::Label>),
}

/// One row of the lyrics list, with the widget inside it kept to hand so the
/// follower can light it without searching the list.
struct LineRow {
    row: gtk::ListBoxRow,
    body: Body,
}

impl LineRow {
    fn new(line: &Line) -> Self {
        let (child, body): (gtk::Widget, Body) = if line.is_interlude() {
            let beats = interlude_beats();
            let holder = gtk::Box::builder()
                .orientation(gtk::Orientation::Horizontal)
                .spacing(14)
                .halign(gtk::Align::Start)
                .margin_start(4)
                .build();
            holder.add_css_class("lyric-beats");
            for beat in &beats {
                holder.append(beat);
            }
            (holder.upcast(), Body::Beats(beats))
        } else {
            let text = LyricLine::new(&line.text, &line.words);
            if line.background {
                text.add_css_class("lyric-line-backing");
            }
            (text.clone().upcast(), Body::Text(text))
        };
        let row = gtk::ListBoxRow::builder().child(&child).selectable(false).build();
        let said = if line.is_interlude() { "Instrumental" } else { line.text.as_str() };
        row.update_property(&[gtk::accessible::Property::Label(said)]);
        Self { row, body }
    }

    /// Sets the line `scale` times as large as the stylesheet has it, with room around it to match.
    fn set_scale(&self, scale: f64) {
        match &self.body {
            Body::Text(text) => {
                text.set_look(Look { scale, ..Look::default() });
                let room = ((scale - 1.0) * LINE_ROOM).round().max(0.0) as i32;
                text.set_margin_top(room);
                text.set_margin_bottom(room);
            }
            Body::Beats(beats) => {
                let attributes = pango::AttrList::new();
                attributes.insert(pango::AttrFloat::new_scale(scale));
                beats.iter().for_each(|beat| beat.set_attributes(Some(&attributes)));
            }
        }
    }

    fn widget(&self) -> gtk::Widget {
        self.row.child().expect("every lyrics row has a child")
    }

    fn set_state(&self, lit: bool, near: bool) {
        let widget = self.widget();
        widget.remove_css_class("lyric-line-current");
        widget.remove_css_class("lyric-line-near");
        if lit {
            widget.add_css_class("lyric-line-current");
        } else if near {
            widget.add_css_class("lyric-line-near");
        }
    }

    fn show(&self, line: &Line, time: f64) {
        match &self.body {
            Body::Text(text) => text.set_progress(line.progress(time)),
            Body::Beats(beats) => set_lit_beats(beats, line.lit_beats(time)),
        }
    }

    fn clear(&self) {
        match &self.body {
            Body::Text(text) => text.set_progress(None),
            Body::Beats(beats) => set_lit_beats(beats, 0),
        }
    }
}

fn interlude_beats() -> Vec<gtk::Label> {
    (0..INTERLUDE_BEATS)
        .map(|_| {
            let beat = gtk::Label::new(Some("\u{25CF}"));
            beat.add_css_class("lyric-beat");
            beat
        })
        .collect()
}

fn set_lit_beats(beats: &[gtk::Label], lit: usize) {
    for (index, beat) in beats.iter().enumerate() {
        if index < lit {
            beat.add_css_class("lyric-beat-lit");
        } else {
            beat.remove_css_class("lyric-beat-lit");
        }
    }
}

/// The ListBox row holding line `index`, past the leading spacer.
fn line_row(list: &gtk::ListBox, index: usize) -> Option<gtk::ListBoxRow> {
    list.row_at_index(index as i32 + LINE_ROW_OFFSET)
}

/// Padding at both ends so the first and last lines can actually reach the
/// anchor point instead of being pinned to an edge. Sized from the viewport at
/// runtime; the constant is only what shows before the first allocation.
fn spacer_row() -> gtk::ListBoxRow {
    let filler = gtk::Box::new(gtk::Orientation::Vertical, 0);
    filler.add_css_class("lyrics-spacer");
    let row = press::room(&filler);
    row.set_cursor_from_name(Some("default"));
    row.set_height_request(96);
    row
}

fn spacer_height(request: f64) -> i32 {
    (request.max(24.0)) as i32
}

/// Repaints the depth ramp: every lit line at full weight, the neighbours of
/// the primary line part-way, everything else receded. Only rows whose state
/// can have changed are touched.
fn repaint_depth(
    rows: &[LineRow],
    document: &Document,
    previous: (&[usize], Option<usize>),
    current: (&[usize], Option<usize>),
    time: f64,
) {
    let mut touched: Vec<usize> = Vec::new();
    for (lit, primary) in [previous, current] {
        touched.extend_from_slice(lit);
        if let Some(anchor) = primary {
            for offset in -1i64..=1 {
                let index = anchor as i64 + offset;
                if index >= 0 && (index as usize) < rows.len() {
                    touched.push(index as usize);
                }
            }
        }
    }
    touched.sort_unstable();
    touched.dedup();
    let (lit, primary) = current;
    for index in touched {
        let Some(row) = rows.get(index) else { continue };
        let near = primary.is_some_and(|anchor| anchor.abs_diff(index) == 1);
        let is_lit = lit.contains(&index);
        row.set_state(is_lit, near);
        match document.lines.get(index) {
            Some(line) if is_lit => row.show(line, time),
            _ => row.clear(),
        }
    }
}

/// Keeps the lyrics column on the line being sung. The line is looked up when
/// it can change, not on every frame: a settled column sleeps until the next
/// boundary is due, and a frame callback only runs while a word is being filled
/// or a scroll is finishing. Leaving a frame callback on for the whole song
/// held the window's frame clock running at the display's full rate for as
/// long as the lyrics were on screen.
struct Follower {
    ui: Rc<Ui>,
    list: gtk::ListBox,
    panel: glib::WeakRef<gtk::Box>,
    state: Rc<RefCell<PanelState>>,
    visible: Rc<Cell<bool>>,
    last_user_scroll: Rc<Cell<Option<Instant>>>,
    resume_reveal: gtk::Revealer,
    scroller: Rc<SmoothScroller>,
    /// A seek or a fresh set of lyrics has to re-find the line even when
    /// nothing is playing, so the next frame runs one more pass.
    refresh: Rc<Cell<bool>>,
    driver: FrameDriver,
    pace: FillPace,
    /// Whether a word was mid-fill when the clock was last followed.
    filling: Cell<bool>,
    nap: RefCell<Option<glib::SourceId>>,
    captions: Rc<CaptionStrip>,
    presentation: Rc<Cell<Presentation>>,
}

impl Follower {
    fn wanted(&self) -> bool {
        let idle =
            !self.ui.core.player.is_playing() && !self.scroller.is_busy() && !self.refresh.get();
        self.visible.get()
            && self.panel.upgrade().is_some_and(|panel| is_watched(&panel))
            && self.state.borrow().lyrics.document.has_synced()
            && !idle
    }

    /// Re-evaluates what the column should be doing after anything that could
    /// change it: the panel shown or hidden, a play state change, a seek, new
    /// lyrics. A frame is enough to find the line; the callback stops itself
    /// as soon as nothing is moving.
    fn sync(self: &Rc<Self>) {
        self.cancel_nap();
        if !self.wanted() {
            self.driver.stop();
            return;
        }
        self.pace.restart();
        let weak = Rc::downgrade(self);
        self.driver.start(&self.list, move |delta| {
            if let Some(follower) = weak.upgrade() {
                follower.step(delta);
            }
        });
    }

    fn stop(&self) {
        self.driver.stop();
        self.cancel_nap();
    }

    fn cancel_nap(&self) {
        if let Some(id) = self.nap.borrow_mut().take() {
            id.remove();
        }
    }

    fn step(self: &Rc<Self>, delta: f64) {
        if !self.visible.get() {
            self.driver.stop();
            return;
        }
        let playing = self.ui.core.player.is_playing();
        let stale = self.refresh.replace(false);
        if stale || (playing && self.is_fill_due()) {
            self.filling.set(self.follow_clock());
        }
        self.land();
        self.scroller.advance(delta);
        let busy = self.scroller.is_busy() || (self.filling.get() && playing);
        if !busy {
            self.driver.stop();
            if playing {
                self.nap_until_next_change();
            }
        }
    }

    /// Whether the fill moves on this frame. While the column scrolls every frame is painted anyway.
    fn is_fill_due(&self) -> bool {
        let now = self.list.frame_clock().map_or(0, |clock| clock.frame_time());
        self.pace.is_due(now, self.ui.core.music_video.pictures()) || self.scroller.is_busy()
    }

    /// Stands a page that was just opened, filled or resized at the line being sung.
    fn land(&self) {
        if self.presentation.get() == Presentation::Captions {
            self.scroller.landing.set(false);
            return;
        }
        let line = self.state.borrow().current_line;
        match line.and_then(|line| line_row(&self.list, line)) {
            Some(row) => self.scroller.land_at(&self.list, &row),
            None if self.scroller.landing.get() => self.scroller.reset(),
            None => {}
        }
    }

    /// The moment of the song the clock is on, with the listener's correction
    /// applied and a small lead so the line arrives with the singer.
    fn song_time(&self) -> f64 {
        let position = self.ui.core.player.position().unwrap_or(0.0) + LYRIC_LEAD;
        self.state.borrow().lyrics.song_time(position)
    }

    /// Lights the lines the clock is on, advances the fill inside them, and
    /// aims the scroll at the primary line unless the person has scrolled by
    /// hand a moment ago. Returns whether a fill is mid-word and needs frames.
    fn follow_clock(&self) -> bool {
        let time = self.song_time();
        if self.presentation.get() == Presentation::Captions {
            let state = self.state.borrow();
            let document = &state.lyrics.document;
            return self
                .captions
                .follow(document, document.primary_index(time), time);
        }
        let (primary, lit) = {
            let state = self.state.borrow();
            let document = &state.lyrics.document;
            (document.primary_index(time), document.highlighted(time))
        };
        let (primary_changed, lit_changed) = {
            let state = self.state.borrow();
            (state.current_line != primary, state.highlighted != lit)
        };
        if primary_changed || lit_changed {
            {
                let state = self.state.borrow();
                repaint_depth(
                    &state.rows,
                    &state.lyrics.document,
                    (&state.highlighted, state.current_line),
                    (&lit, primary),
                    time,
                );
            }
            let mut state = self.state.borrow_mut();
            state.current_line = primary;
            state.highlighted = lit.clone();
        }
        let filling = {
            let state = self.state.borrow();
            let document = &state.lyrics.document;
            let mut filling = false;
            for index in &lit {
                let (Some(line), Some(row)) = (document.lines.get(*index), state.rows.get(*index))
                else {
                    continue;
                };
                row.show(line, time);
                if matches!(line.progress(time), Some(LineProgress::Singing { .. })) {
                    filling = true;
                }
            }
            filling
        };
        if primary_changed {
            if let Some(current) = primary {
                if let Some(row) = line_row(&self.list, current) {
                    press::enter_at(&self.list, &row);
                }
                let user_recent = self
                    .last_user_scroll
                    .get()
                    .is_some_and(|at| at.elapsed().as_secs_f64() < USER_SCROLL_GRACE);
                if user_recent {
                    self.resume_reveal.set_reveal_child(true);
                } else if let Some(row) = line_row(&self.list, current) {
                    self.scroller.aim_at(&self.list, &row);
                }
            }
        }
        filling
    }

    fn nap_until_next_change(self: &Rc<Self>) {
        let time = self.song_time();
        let delay = next_delay(&self.state.borrow().lyrics.document, time);
        let weak = Rc::downgrade(self);
        let id = glib::timeout_add_local_once(delay, move || {
            let Some(follower) = weak.upgrade() else {
                return;
            };
            follower.nap.borrow_mut().take();
            follower.sync();
        });
        *self.nap.borrow_mut() = Some(id);
    }
}

/// How long a fill rests between two of its own repaints, in microseconds: a little under a 60 Hz frame, so a 60 Hz
/// display moves it on every frame and a faster one on every second or third.
const FILL_REST: i64 = 15_000;

/// Decides which frames a word's fill moves on. Every move repaints the window, the music video behind the words
/// included, so a display at 165 Hz drew a 30 fps video more than a hundred times a second for as long as someone sang.
/// The fill moves with each new frame of the video, which is painted anyway, and otherwise at most about 60 times a
/// second.
#[derive(Default)]
struct FillPace {
    moved_at: Cell<Option<i64>>,
    picture: Cell<u64>,
}

impl FillPace {
    fn restart(&self) {
        self.moved_at.set(None);
    }

    fn is_due(&self, now: i64, picture: u64) -> bool {
        let is_painted_anyway = self.picture.replace(picture) != picture;
        let is_due = is_painted_anyway || self.moved_at.get().is_none_or(|at| now - at >= FILL_REST);
        if is_due {
            self.moved_at.set(Some(now));
        }
        is_due
    }
}

/// How long a settled column can sleep: until anything on screen next changes,
/// never longer than a second, so a position that jumped for a reason nobody
/// told the panel about is still caught.
fn next_delay(document: &Document, time: f64) -> Duration {
    let until = document
        .next_boundary(time)
        .map_or(LONGEST_NAP, |at| at - time);
    Duration::from_secs_f64((until + NAP_SLACK).clamp(SHORTEST_NAP, LONGEST_NAP))
}

#[derive(Default)]
struct PanelState {
    track: Option<Track>,
    lyrics: Lyrics,
    generation: u64,
    stop: Arc<AtomicBool>,
    current_line: Option<usize>,
    highlighted: Vec<usize>,
    rows: Vec<LineRow>,
    /// The song the words shown were found for.
    found_for: Option<String>,
}

impl PanelState {
    fn has_words_of(&self, track: &Track) -> bool {
        self.found_for.as_ref() == Some(&track.rel_path)
    }
}

/// Runs a closure on the widget's frame clock — every frame the compositor
/// draws, so 60 Hz or whatever the display actually is, rather than the 250 ms
/// player tick. Started and stopped on demand so an idle panel forces no
/// wakeups; the closure hands back the seconds elapsed since the last frame.
#[derive(Default)]
struct FrameDriver {
    handle: RefCell<Option<gtk::TickCallbackId>>,
}

impl FrameDriver {
    fn start(&self, widget: &impl IsA<gtk::Widget>, step: impl Fn(f64) + 'static) {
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

    fn stop(&self) {
        if let Some(handle) = self.handle.borrow_mut().take() {
            handle.remove();
        }
    }
}

/// Frame-clock auto-scroll: a critically damped spring integrated once per
/// frame toward the anchor. Targets come from real row geometry rather than an
/// index fraction — wrapped lines make every line a different height, so a
/// fractional estimate drifts further out of step the longer a song runs.
/// Retargeting mid-flight keeps the existing velocity, so consecutive lines
/// read as one continuous glide instead of a restart per line.
struct SmoothScroller {
    adjustment: gtk::Adjustment,
    target: Cell<Option<f64>>,
    velocity: Cell<f64>,
    /// How far a header and a dock reach over the page.
    covered: Rc<Cell<(f64, f64)>>,
    /// The page has to stand at the line being sung, without a glide on the way: it was just opened, filled or resized.
    landing: Cell<bool>,
}

impl SmoothScroller {
    fn new(scroll: &gtk::ScrolledWindow, covered: Rc<Cell<(f64, f64)>>) -> Self {
        Self {
            adjustment: scroll.vadjustment(),
            target: Cell::new(None),
            velocity: Cell::new(0.0),
            covered,
            landing: Cell::new(false),
        }
    }

    fn is_busy(&self) -> bool {
        self.target.get().is_some() || self.landing.get()
    }

    fn land(&self) {
        self.landing.set(true);
    }

    /// Stands the page at `row` where that is still owed and the row has its place.
    fn land_at(&self, list: &gtk::ListBox, row: &gtk::ListBoxRow) {
        if !self.landing.get() || row.height() <= 1 {
            return;
        }
        self.aim_at(list, row);
        if let Some(target) = self.target.get() {
            self.cancel();
            self.adjustment.set_value(target);
        }
    }

    fn cancel(&self) {
        self.target.set(None);
        self.velocity.set(0.0);
        self.landing.set(false);
    }

    fn reset(&self) {
        self.cancel();
        self.adjustment.set_value(0.0);
    }

    fn aim_at(&self, list: &gtk::ListBox, row: &gtk::ListBoxRow) {
        let Some(bounds) = row.compute_bounds(list) else {
            return;
        };
        let page = self.adjustment.page_size();
        if page <= 1.0 {
            return;
        }
        let target = bounds.y() as f64 + bounds.height() as f64 / 2.0 - anchor_line(page, self.covered.get());
        let max = (self.adjustment.upper() - page).max(0.0);
        self.target.set(Some(target.clamp(0.0, max)));
    }

    fn advance(&self, delta: f64) {
        let Some(target) = self.target.get() else {
            return;
        };
        let value = self.adjustment.value();
        let distance = target - value;
        let velocity = self.velocity.get();
        if distance.abs() < 0.5 && velocity.abs() < 4.0 {
            self.adjustment.set_value(target);
            self.cancel();
            return;
        }
        let response = SCROLL_RESPONSE;
        let velocity =
            velocity + (response * response * distance - 2.0 * response * velocity) * delta;
        self.velocity.set(velocity);
        self.adjustment.set_value(value + velocity * delta);
    }
}

#[cfg(test)]
mod tests {
    use super::{anchor_line, next_delay, offset_text, FillPace, LONGEST_NAP, NAP_SLACK, SHORTEST_NAP};
    use flaccy_shared::lyrics::{parse_lrc, Document};

    fn song() -> Document {
        parse_lrc("[00:01.00]one\n[00:11.00]two\n[00:21.00]three")
    }

    fn moves_in_a_second(display: f64, video: f64) -> usize {
        let pace = FillPace::default();
        (0..display as i64)
            .filter(|frame| {
                let seconds = *frame as f64 / display;
                pace.is_due((seconds * 1_000_000.0) as i64, (seconds * video + 1e-6) as u64)
            })
            .count()
    }

    #[test]
    fn a_fill_moves_about_sixty_times_a_second_on_any_display() {
        assert_eq!(moves_in_a_second(60.0, 0.0), 60);
        assert_eq!(moves_in_a_second(120.0, 0.0), 60);
        assert_eq!(moves_in_a_second(165.0, 0.0), 55);
    }

    #[test]
    fn a_fill_over_a_video_moves_with_its_frames() {
        for video in [24.0, 25.0, 30.0, 60.0] {
            let moves = moves_in_a_second(165.0, video);
            assert!((video as usize..=75).contains(&moves), "{video} fps: {moves}");
        }
    }

    #[test]
    fn a_restarted_fill_moves_at_once() {
        let pace = FillPace::default();
        assert!(pace.is_due(1_000, 0));
        assert!(!pace.is_due(7_000, 0));
        pace.restart();
        assert!(pace.is_due(8_000, 0));
    }

    #[test]
    fn a_settled_column_sleeps_until_the_next_change_is_due() {
        let delay = next_delay(&song(), 4.0).as_secs_f64();
        assert!((delay - (7.0 + NAP_SLACK).min(LONGEST_NAP)).abs() < 1e-9);
        let delay = next_delay(&song(), 10.5).as_secs_f64();
        assert!((delay - (0.5 + NAP_SLACK)).abs() < 1e-9);
    }

    #[test]
    fn the_nap_never_outlasts_the_ceiling_or_dips_under_the_floor() {
        assert_eq!(next_delay(&song(), 999.0).as_secs_f64(), LONGEST_NAP);
        assert_eq!(
            next_delay(&song(), 11.0 - 0.001).as_secs_f64(),
            SHORTEST_NAP
        );
        assert_eq!(
            next_delay(&Document::default(), 5.0).as_secs_f64(),
            LONGEST_NAP
        );
    }

    #[test]
    fn the_line_being_sung_stands_in_what_the_dock_leaves() {
        assert_eq!(anchor_line(1000.0, (0.0, 0.0)), 420.0);
        assert_eq!(anchor_line(1000.0, (50.0, 150.0)), 386.0);
        assert_eq!(anchor_line(100.0, (60.0, 80.0)), 60.0);
    }

    #[test]
    fn the_offset_reads_as_a_signed_number_of_seconds() {
        assert_eq!(offset_text(0), "In sync");
        assert_eq!(offset_text(300), "+0.3 s");
        assert_eq!(offset_text(-1200), "\u{2212}1.2 s");
    }
}
