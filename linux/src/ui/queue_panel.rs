use crate::events::AppEvent;
use crate::library::{format_time, Track};
use crate::ui::lyrics_fade::LyricsFade;
use crate::ui::{press, Ui};
use adw::prelude::*;
use flaccy_shared::dotted_line::dots_kept;
use flaccy_shared::home_copy::remaining_text;
use flaccy_shared::load_progress::group_digits;
use gtk::gdk;
use gtk::glib;
use gtk::pango;
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::Duration;

/// Rendered queue window sizes — the queue can hold thousands of tracks, so
/// only a bounded slice around the now-playing row becomes widgets (the rest
/// is summarized), keeping every rebuild off the main-thread hot path.
const HISTORY_LIMIT: usize = 20;
const UP_NEXT_LIMIT: usize = 120;
/// How many songs up next a list that opens at them is given at once, more than any window shows, and how many are added
/// at a time after that, so that opening the list never costs a frame.
const UP_NEXT_AT_ONCE: usize = 24;
const UP_NEXT_AT_A_TIME: usize = 12;
const NEXT_ROWS: Duration = Duration::from_millis(60);

/// Queue side panel with History / Now Playing / Up Next sections: click a
/// history row to jump back, drag-reorder Up Next, per-row remove, Clear Up
/// Next, and a time-remaining summary. Live-updates from player events.
/// Placement options so the sidebar and the in-view (Now Playing lens) share
/// one implementation. The in-view instance leaves out the song that plays and
/// opens at the one after it. Both start inactive and are activated by
/// whoever reveals them, so a hidden panel never rebuilds its rows.
pub struct QueueOptions {
    pub title: &'static str,
    /// Whether the song that plays has a row of its own. Now Playing shows it beside the list, larger than any row could.
    pub shows_playing: bool,
    pub artwork: i32,
    pub bottom_margin: i32,
    /// Whether the panel starts live. Each instance starts inactive so it
    /// doesn't rebuild ~140 rows on every track change while it is hidden — its
    /// host activates it on reveal.
    pub initial_active: bool,
}

impl QueueOptions {
    pub fn sidebar() -> Self {
        Self {
            title: "Queue",
            shows_playing: true,
            artwork: 36,
            bottom_margin: 12,
            initial_active: false,
        }
    }
    pub fn in_view() -> Self {
        Self {
            title: "Up Next",
            shows_playing: false,
            artwork: 46,
            bottom_margin: 12,
            initial_active: false,
        }
    }
}

pub struct QueuePanel {
    pub widget: gtk::Widget,
    /// Activate/deactivate the panel: while inactive it ignores queue events;
    /// activating rebuilds and pins the now-playing row. Drive it from the
    /// reveal toggle for the in-view instance.
    pub set_active: Rc<dyn Fn(bool)>,
    /// Fills the list while nobody looks at it, so that opening it only has to show it.
    pub prepare: Rc<dyn Fn()>,
    /// How far a dock reaches over the panel's foot while it shows, which the last row can be scrolled clear of.
    pub set_foot: Rc<dyn Fn(i32)>,
    /// How far it reaches right now, where no row shows through it.
    pub set_covered: Rc<dyn Fn(f64)>,
}

pub fn build(ui: &Rc<Ui>, opts: QueueOptions) -> QueuePanel {
    let root = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(0)
        .build();

    let header = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(8)
        .margin_top(14)
        .margin_bottom(2)
        .margin_start(16)
        .margin_end(16)
        .build();
    let title = gtk::Label::builder()
        .label(opts.title)
        .xalign(0.0)
        .hexpand(true)
        .build();
    title.add_css_class(if opts.shows_playing { "title-4" } else { "title-2" });
    header.append(&title);
    let clear = gtk::Button::with_label(if opts.shows_playing { "Clear Up Next" } else { "Clear" });
    clear.set_tooltip_text(Some("Clear Up Next"));
    clear.set_valign(gtk::Align::Center);
    clear.set_halign(gtk::Align::End);
    clear.add_css_class("flat");
    clear.add_css_class("caption");
    {
        let ui = Rc::clone(ui);
        clear.connect_clicked(move |_| {
            ui.core.player.clear_up_next();
            crate::logger::info("ui", "queue: clear up next");
        });
    }
    header.append(&clear);
    root.append(&header);

    let summary = gtk::Label::builder()
        .xalign(0.0)
        .margin_start(16)
        .margin_end(16)
        .margin_bottom(8)
        .build();
    summary.add_css_class("dim");
    summary.add_css_class("caption");
    root.append(&summary);

    let list = gtk::ListBox::builder()
        .tab_behavior(gtk::ListTabBehavior::Item)
        .margin_top(10)
        .margin_bottom(opts.bottom_margin)
        .margin_start(10)
        .margin_end(10)
        .valign(gtk::Align::Start)
        .build();
    list.add_css_class(if opts.shows_playing { "boxed-list-separate" } else { "queue-open-list" });

    let empty = adw::StatusPage::builder()
        .icon_name("flaccy-queue-symbolic")
        .title("Nothing Queued")
        .description("Play an album, playlist or station and the queue shows up here.")
        .build();
    empty.add_css_class("compact");

    let stack = gtk::Stack::new();
    stack.add_named(&empty, Some("empty"));
    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&list)
        .build();
    let fade = (!opts.shows_playing).then(|| LyricsFade::over(&scroll));
    match &fade {
        Some(fade) => stack.add_named(fade, Some("list")),
        None => stack.add_named(&scroll, Some("list")),
    };
    root.append(&stack);

    let indices: Rc<RefCell<Vec<usize>>> = Rc::new(RefCell::new(Vec::new()));
    let pinner = Pinner::new(&scroll, &list, if opts.shows_playing { 0.0 } else { PINNED_BELOW_THE_FADE });
    let filling = Rc::new(Cell::new(0_u64));
    let (shows_playing, artwork) = (opts.shows_playing, opts.artwork);
    {
        let pinner = Rc::clone(&pinner);
        let scroll_controller =
            gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::VERTICAL);
        scroll_controller.connect_scroll(move |_, _, _| {
            pinner.abandon();
            glib::Propagation::Proceed
        });
        scroll.add_controller(scroll_controller);
    }

    let rebuild = {
        let list = list.clone();
        let stack = stack.clone();
        let scroll = scroll.clone();
        let summary = summary.clone();
        let clear = clear.clone();
        let indices = Rc::clone(&indices);
        let pinner = Rc::clone(&pinner);
        let ui = Rc::clone(ui);
        let filling = Rc::clone(&filling);
        Rc::new(move |pin_now_playing: bool| {
            let fill = filling.get().wrapping_add(1);
            filling.set(fill);
            if pin_now_playing {
                pinner.aim(Goal::PinNowPlaying);
            } else if !pinner.is_pinning() {
                pinner.aim(Goal::HoldOffset(scroll.vadjustment().value()));
            }
            let entered = press::entered_row(&list)
                .and_then(|row| indices.borrow().get(row.index().max(0) as usize).copied())
                .filter(|index| *index != usize::MAX);
            while let Some(child) = list.first_child() {
                list.remove(&child);
            }
            let window = ui.core.player.queue_window(HISTORY_LIMIT, UP_NEXT_LIMIT);
            let totals = window.summary;
            if totals.len == 0 {
                stack.set_visible_child_name("empty");
                summary.set_label("");
                clear.set_sensitive(false);
                indices.borrow_mut().clear();
                pinner.set_anchor(None);
                return;
            }
            stack.set_visible_child_name("list");
            let current = totals.current;
            let up_next_count = totals.up_next();
            clear.set_sensitive(up_next_count > 0);
            summary.set_label(&summary_line(current, up_next_count, totals.remaining_seconds));

            let history_start = window.start;
            let up_next_end = window.start + window.tracks.len();
            let queue_len = totals.len;

            let mut collected = Vec::new();
            let mut now_playing_anchor: Option<gtk::ListBoxRow> = None;
            let mut still_entered: Option<gtk::ListBoxRow> = None;
            if current > 0 {
                if history_start > 0 {
                    list.append(&info_row(&format!("{} earlier", history_start)));
                    collected.push(usize::MAX);
                }
                list.append(&section_row("HISTORY"));
                collected.push(usize::MAX);
            }
            let at_once = if pin_now_playing {
                (current - history_start + 1 + UP_NEXT_AT_ONCE).min(window.tracks.len())
            } else {
                window.tracks.len()
            };
            for (offset, track) in window.tracks[..at_once].iter().enumerate() {
                let index = history_start + offset;
                if index == current && !shows_playing {
                    continue;
                }
                if index == current {
                    let heading = section_row("NOW PLAYING");
                    now_playing_anchor = Some(heading.clone());
                    list.append(&heading);
                    collected.push(usize::MAX);
                } else if index == current + 1 && shows_playing {
                    list.append(&section_row("UP NEXT"));
                    collected.push(usize::MAX);
                }
                let row = queue_row(&ui, track, index, current, artwork);
                if index > current {
                    attach_reorder(&ui, &row, index);
                }
                list.append(&row);
                if index == current || (index == current + 1 && !shows_playing) {
                    press::enter_at(&list, &row);
                }
                if index == current + 1 && !shows_playing {
                    now_playing_anchor = Some(row.clone());
                }
                if entered.is_some_and(|entered| entered.min(queue_len - 1) == index) {
                    still_entered = Some(row);
                }
                collected.push(index);
            }
            if up_next_count == 0 && !shows_playing {
                let nothing = info_row("Nothing up next");
                now_playing_anchor = Some(nothing.clone());
                list.append(&nothing);
                collected.push(usize::MAX);
            }
            list.append(pinner.spacer());
            *indices.borrow_mut() = collected;
            let more = (up_next_end < queue_len).then(|| queue_len - up_next_end);
            let rest = Rest {
                ui: Rc::clone(&ui),
                list: list.clone(),
                indices: Rc::clone(&indices),
                filling: Rc::clone(&filling),
                fill,
                artwork,
                current,
                more,
            };
            rest.append_from(window.tracks, at_once, history_start);
            if let Some(row) = still_entered {
                row.grab_focus();
            }

            pinner.set_anchor(now_playing_anchor);
            pinner.drive();
        })
    };
    if opts.initial_active {
        rebuild(false);
    }

    {
        let ui_ref = Rc::clone(ui);
        let indices = Rc::clone(&indices);
        list.connect_row_activated(move |_, row| {
            let index = indices
                .borrow()
                .get(row.index().max(0) as usize)
                .copied()
                .unwrap_or(usize::MAX);
            if index == usize::MAX {
                return;
            }
            let (current, _) = ui_ref.core.player.current_index_and_len();
            if index != current {
                crate::scrobbler::checkpoint_skip(&ui_ref.core);
                ui_ref.core.player.jump_to(index);
            }
        });
    }

    let active = Rc::new(Cell::new(opts.initial_active));
    let stale = Rc::new(Cell::new(!opts.initial_active));
    let pending: Rc<Cell<Option<bool>>> = Rc::new(Cell::new(None));
    let request_rebuild = {
        let rebuild = Rc::clone(&rebuild);
        let active = Rc::clone(&active);
        let pending = Rc::clone(&pending);
        Rc::new(move |pin_now_playing: bool| {
            if let Some(already_pinning) = pending.get() {
                pending.set(Some(already_pinning || pin_now_playing));
                return;
            }
            pending.set(Some(pin_now_playing));
            let rebuild = Rc::clone(&rebuild);
            let active = Rc::clone(&active);
            let pending = Rc::clone(&pending);
            glib::idle_add_local_once(move || {
                if let Some(pin) = pending.take() {
                    if active.get() {
                        rebuild(pin);
                    }
                }
            });
        })
    };
    {
        let request_rebuild = Rc::clone(&request_rebuild);
        let active = Rc::clone(&active);
        let stale = Rc::clone(&stale);
        ui.core.hub.subscribe_widget(&root, move |_, event| {
            if !active.get() {
                if matches!(event, AppEvent::TrackChanged(_) | AppEvent::QueueChanged | AppEvent::LovedChanged { .. }) {
                    stale.set(true);
                }
                return;
            }
            match event {
                AppEvent::TrackChanged(_) => request_rebuild(true),
                AppEvent::QueueChanged | AppEvent::LovedChanged { .. } => request_rebuild(false),
                _ => {}
            }
        });
    }

    let set_active: Rc<dyn Fn(bool)> = {
        let rebuild = Rc::clone(&rebuild);
        let active = Rc::clone(&active);
        let pending = Rc::clone(&pending);
        let stale = Rc::clone(&stale);
        let pinner = Rc::clone(&pinner);
        Rc::new(move |now_active: bool| {
            active.set(now_active);
            if pending.take().is_some() {
                stale.set(true);
            }
            if !now_active {
                return;
            }
            if stale.replace(false) {
                rebuild(true);
            } else {
                pinner.aim(Goal::PinNowPlaying);
                pinner.drive();
            }
        })
    };
    let prepare: Rc<dyn Fn()> = {
        let active = Rc::clone(&active);
        Rc::new(move || {
            if !active.get() && stale.replace(false) {
                rebuild(true);
            }
        })
    };
    let bottom_margin = opts.bottom_margin;
    let empty_page = empty.clone();
    let set_foot: Rc<dyn Fn(i32)> = Rc::new(move |foot| {
        list.set_margin_bottom(bottom_margin + foot);
        empty_page.set_margin_bottom(foot);
    });
    let set_covered: Rc<dyn Fn(f64)> = Rc::new(move |foot| {
        if let Some(fade) = &fade {
            fade.set_covered(0.0, foot);
        }
    });
    QueuePanel {
        widget: root.upcast(),
        set_active,
        prepare,
        set_foot,
        set_covered,
    }
}

/// "3 in history · 12 up next · 48 min left", without what there is none of.
/// What a list that opens at the songs up next is still to be given of them.
struct Rest {
    ui: Rc<Ui>,
    list: gtk::ListBox,
    indices: Rc<RefCell<Vec<usize>>>,
    /// Which filling of the list is the latest one: a later one ends this.
    filling: Rc<Cell<u64>>,
    fill: u64,
    artwork: i32,
    current: usize,
    more: Option<usize>,
}

impl Rest {
    /// Adds the songs from `from` on above the room at the list's foot, a few at a time, and then says how many more the
    /// queue holds. `start` is the first song's place in the queue.
    fn append_from(self, tracks: Vec<Track>, from: usize, start: usize) {
        if from >= tracks.len() {
            self.close();
            return;
        }
        glib::timeout_add_local_once(NEXT_ROWS, move || {
            if self.filling.get() != self.fill {
                return;
            }
            let to = (from + UP_NEXT_AT_A_TIME).min(tracks.len());
            for (offset, track) in tracks[from..to].iter().enumerate() {
                let index = start + from + offset;
                let row = queue_row(&self.ui, track, index, self.current, self.artwork);
                attach_reorder(&self.ui, &row, index);
                self.append(&row, index);
            }
            self.append_from(tracks, to, start);
        });
    }

    fn close(&self) {
        if let Some(more) = self.more {
            self.append(&info_row(&format!("{more} more up next")), usize::MAX);
        }
    }

    fn append(&self, row: &gtk::ListBoxRow, index: usize) {
        let mut indices = self.indices.borrow_mut();
        self.list.insert(row, indices.len() as i32);
        indices.push(index);
    }
}

fn summary_line(played: usize, up_next: usize, remaining_seconds: f64) -> String {
    let mut facts = Vec::new();
    if played > 0 {
        facts.push(format!("{} in history", group_digits(played)));
    }
    if up_next > 0 {
        facts.push(format!("{} up next", group_digits(up_next)));
        facts.push(remaining_text(remaining_seconds));
    }
    dots_kept(&facts.join(" · "))
}

fn section_row(text: &str) -> gtk::ListBoxRow {
    let label = gtk::Label::builder()
        .label(text)
        .xalign(0.0)
        .margin_top(10)
        .margin_bottom(2)
        .margin_start(6)
        .build();
    label.add_css_class("stat-caption");
    let row = marker(&label);
    row.add_css_class("queue-heading");
    row
}

/// A row that tells something about the ones below it and does nothing by itself.
fn marker(label: &gtk::Label) -> gtk::ListBoxRow {
    let row = press::row(label);
    row.set_activatable(false);
    row.set_selectable(false);
    row
}

/// How far below the top of a list that fades out there the row it opens at stands, so that it is read in full.
const PINNED_BELOW_THE_FADE: f64 = 14.0;

/// Frames a scroll goal is allowed to converge over before giving up.
const SETTLE_FRAMES: u8 = 90;
/// Consecutive frames the viewport has to already be where it belongs before
/// the driver believes it and stops.
const AGREEING_FRAMES: u8 = 3;

/// Keeps the NOW PLAYING heading, or the first song up next where the song that plays has no row, at the top of the queue viewport, so what is
/// playing reads first and the history sits just above it, one scroll away.
///
/// One driver owns the queue's scroll position, because everything about this
/// is a race otherwise. A rebuilt list has no geometry for a frame or two, so
/// the first answer it gives is a stale one — reading that answer and stopping
/// is how the heading ended up parked at the top of the history instead. The
/// queue can also be rebuilt again (a track loved, a row removed) before any of
/// it resolves, which would strand a callback holding a row that no longer
/// exists.
///
/// So the goal is state, it outlives any single rebuild, and the driver never
/// trusts a single frame: it re-derives the target from live geometry every
/// frame and only stops once the viewport has agreed with it several frames
/// running. A hand scroll drops the goal rather than fighting the user.
struct Pinner {
    scroll: gtk::ScrolledWindow,
    list: gtk::ListBox,
    /// Grows to whatever is missing below the heading, so it can reach the top
    /// even when the current track is the last one in the queue.
    spacer: gtk::ListBoxRow,
    anchor: RefCell<Option<gtk::ListBoxRow>>,
    goal: Cell<Option<Goal>>,
    /// Bumped per driver. GTK drops a widget's tick callbacks when it is
    /// unrealized — a side-panel switch or a narrow-window collapse — so the
    /// driver can vanish mid-flight without ever reporting back. Counting
    /// generations means a new one can always be started and any survivor
    /// retires on its next tick; a "is one already running" flag would latch on
    /// a driver that no longer exists and never pin again.
    generation: Cell<u64>,
    frames: Cell<u8>,
    agreeing: Cell<u8>,
    /// How far below the viewport's top the heading stands.
    lead: f64,
}

#[derive(Clone, Copy, PartialEq)]
enum Goal {
    /// Put the NOW PLAYING heading at the top of the viewport.
    PinNowPlaying,
    /// Leave the reader where they were through a rebuild they didn't ask for.
    HoldOffset(f64),
}

impl Pinner {
    fn new(scroll: &gtk::ScrolledWindow, list: &gtk::ListBox, lead: f64) -> Rc<Self> {
        let spacer = press::room(&gtk::Box::new(gtk::Orientation::Vertical, 0));
        spacer.add_css_class("queue-tail-spacer");
        Rc::new(Self {
            scroll: scroll.clone(),
            list: list.clone(),
            spacer,
            anchor: RefCell::new(None),
            goal: Cell::new(None),
            generation: Cell::new(0),
            frames: Cell::new(0),
            agreeing: Cell::new(0),
            lead,
        })
    }

    fn spacer(&self) -> &gtk::ListBoxRow {
        &self.spacer
    }

    fn is_pinning(&self) -> bool {
        self.goal.get() == Some(Goal::PinNowPlaying)
    }

    fn aim(&self, goal: Goal) {
        self.goal.set(Some(goal));
        self.frames.set(0);
        self.agreeing.set(0);
    }

    fn abandon(&self) {
        self.goal.set(None);
    }

    fn set_anchor(&self, anchor: Option<gtk::ListBoxRow>) {
        *self.anchor.borrow_mut() = anchor;
    }

    fn drive(self: &Rc<Self>) {
        if self.goal.get().is_none() {
            return;
        }
        let generation = self.generation.get().wrapping_add(1);
        self.generation.set(generation);
        let pinner = Rc::clone(self);
        self.list.add_tick_callback(move |_, _| {
            if pinner.generation.get() != generation || pinner.step() {
                glib::ControlFlow::Break
            } else {
                glib::ControlFlow::Continue
            }
        });
    }

    /// One frame of work; true once the goal is done with (reached, abandoned,
    /// or out of patience).
    fn step(&self) -> bool {
        let Some(goal) = self.goal.get() else {
            return true;
        };
        self.frames.set(self.frames.get().saturating_add(1));
        if self.frames.get() > SETTLE_FRAMES {
            self.goal.set(None);
            return true;
        }
        let adjustment = self.scroll.vadjustment();
        let page = adjustment.page_size();
        if page <= 1.0 {
            return false;
        }
        let ceiling = (adjustment.upper() - page).max(0.0);
        let target = match goal {
            Goal::HoldOffset(offset) => offset.min(ceiling),
            Goal::PinNowPlaying => match self.now_playing_offset(page) {
                Some(offset) => (offset - self.lead).clamp(0.0, ceiling),
                None => return false,
            },
        };
        if (adjustment.value() - target).abs() > 0.5 {
            adjustment.set_value(target);
            self.agreeing.set(0);
            return false;
        }
        self.agreeing.set(self.agreeing.get() + 1);
        if self.agreeing.get() < AGREEING_FRAMES {
            return false;
        }
        self.goal.set(None);
        true
    }

    /// Where the viewport has to sit for the NOW PLAYING heading to be its top
    /// row, or `None` while the list is still being laid out — an unallocated
    /// row reports a position of zero, which is exactly the wrong answer.
    fn now_playing_offset(&self, page: f64) -> Option<f64> {
        let anchor = self.anchor.borrow().clone()?;
        if anchor.parent().is_none() || anchor.height() == 0 {
            return None;
        }
        let content = self.list.height() as f64;
        if content <= 1.0 {
            return None;
        }
        let origin = gtk::graphene::Point::new(0.0, 0.0);
        let top = anchor.compute_point(&self.list, &origin)?.y() as f64;
        let below = content - top - self.spacer.height() as f64;
        let needed = (page - below).max(0.0).ceil() as i32;
        if (needed - self.spacer.height_request()).abs() > 1 {
            self.spacer.set_height_request(needed);
            return None;
        }
        Some(top)
    }
}

/// Non-interactive "N earlier / N more up next" marker for the ends of a
/// queue too large to fully render.
fn info_row(text: &str) -> gtk::ListBoxRow {
    let label = gtk::Label::builder()
        .label(text)
        .xalign(0.0)
        .margin_top(6)
        .margin_bottom(6)
        .margin_start(10)
        .build();
    label.add_css_class("dim");
    label.add_css_class("caption");
    marker(&label)
}

fn queue_row(ui: &Rc<Ui>, track: &Track, index: usize, current: usize, artwork_size: i32) -> gtk::ListBoxRow {
    let row_box = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(10)
        .margin_top(6)
        .margin_bottom(6)
        .margin_start(6)
        .margin_end(6)
        .build();

    let artwork = gtk::Picture::builder()
        .width_request(artwork_size)
        .height_request(artwork_size)
        .content_fit(gtk::ContentFit::Cover)
        .build();
    artwork.set_overflow(gtk::Overflow::Hidden);
    artwork.add_css_class("cover");
    artwork.set_paintable(Some(
        &ui.core
            .artwork
            .placeholder(&format!("{}|{}", track.album, track.artist)),
    ));
    crate::ui::artwork::follow_picture(&ui.core, &artwork, &track.album, &track.artist, artwork_size as u32);
    row_box.append(&artwork);

    let text_box = gtk::Box::new(gtk::Orientation::Vertical, 1);
    text_box.set_hexpand(true);
    text_box.set_valign(gtk::Align::Center);
    let title = gtk::Label::builder()
        .label(&track.title)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    text_box.append(&title);
    let artist = gtk::Label::builder()
        .label(&track.artist)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    artist.add_css_class("dim");
    artist.add_css_class("caption");
    text_box.append(&artist);
    row_box.append(&text_box);

    if track.loved {
        let heart = gtk::Image::from_icon_name("flaccy-heart-symbolic");
        heart.add_css_class("loved-heart");
        row_box.append(&heart);
    }

    let duration = gtk::Label::new(Some(&format_time(track.duration)));
    duration.add_css_class("duration-label");
    row_box.append(&duration);

    if index != current {
        let remove = gtk::Button::from_icon_name("flaccy-close-symbolic");
        remove.add_css_class("flat");
        remove.add_css_class("circular");
        remove.set_tooltip_text(Some("Remove from queue"));
        let ui_ref = Rc::clone(ui);
        remove.connect_clicked(move |_| {
            ui_ref.core.player.remove_at(index);
        });
        row_box.append(&remove);
    } else {
        let indicator = crate::ui::controls::build_equalizer_indicator();
        indicator.set_valign(gtk::Align::Center);
        crate::ui::controls::drive_equalizer(&indicator, ui.core.player.is_playing());
        ui.core
            .hub
            .subscribe_widget(&indicator, |indicator, event| {
                if let AppEvent::PlayingChanged(playing) = event {
                    crate::ui::controls::drive_equalizer(indicator, *playing);
                }
            });
        row_box.append(&indicator);
    }

    let row = press::row(&row_box);
    row.set_selectable(false);
    if index < current {
        row.add_css_class("queue-history-row");
    } else if index == current {
        row.add_css_class("queue-current-row");
    }
    crate::ui::context::attach_track_context_menu(&row, &ui.core, track.rel_path.clone());
    row
}

fn attach_reorder(ui: &Rc<Ui>, row: &gtk::ListBoxRow, index: usize) {
    let drag = gtk::DragSource::builder()
        .actions(gdk::DragAction::MOVE)
        .build();
    drag.connect_prepare(move |_, _, _| {
        Some(gdk::ContentProvider::for_value(&(index as i32).to_value()))
    });
    row.add_controller(drag);

    let drop = gtk::DropTarget::new(i32::static_type(), gdk::DragAction::MOVE);
    {
        let ui = Rc::clone(ui);
        drop.connect_drop(move |_, value, _, _| {
            let Ok(source) = value.get::<i32>() else {
                return false;
            };
            if source < 0 || source as usize == index {
                return false;
            }
            ui.core.player.move_queue_entry(source as usize, index);
            crate::logger::info("ui", &format!("queue: reorder {} -> {}", source, index));
            true
        });
    }
    row.add_controller(drop);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_summary_leaves_out_what_there_is_none_of() {
        let line = |played, up_next, minutes: f64| summary_line(played, up_next, minutes * 60.0).replace('\u{a0}', " ");
        assert_eq!(line(0, 0, 0.0), "");
        assert_eq!(line(2, 0, 0.0), "2 in history");
        assert_eq!(line(0, 12, 48.0), "12 up next · 48 min left");
        assert_eq!(line(3, 1_250, 980.0), "3 in history · 1,250 up next · 16 hr 20 min left");
    }
}
