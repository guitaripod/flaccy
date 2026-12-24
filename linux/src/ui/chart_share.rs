//! The Share Chart dialog: a live card preview on the left; what the card
//! shows, the period, story or post and the colour on the right; Save PNG…,
//! Copy Image and Copy Link at the foot. Mirrors the iPhone composer
//! (`Features/Recap/ChartShareViewController.swift`) and the Mac sheet; Linux
//! saves or copies where the Apple clients open a share sheet.

use crate::chart_card::{self, CardKind, ALL_KINDS, THEMES};
use crate::recap::{self, Period, RecapData, ALL_PERIODS};
use crate::ui::Ui;
use adw::prelude::*;
use crate::db::Db;
use gtk::{gdk, glib};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::time::Instant;

/// How wide the preview column is.
const PREVIEW_WIDTH: i32 = 320;
/// From this width on, the card stands beside its choices.
const SIDE_BY_SIDE_WIDTH: f64 = 700.0;
const STACKED_PREVIEW_HEIGHT: i32 = 420;
/// How long a render may take before the preview shows a spinner, so a
/// cached or quick card never flashes one.
const SPINNER_DELAY_MS: u64 = 120;

type CardKey = (CardKind, Period, bool, usize);

/// What the dialog asks of the Stats page: the period's numbers as the page
/// shows them, when it has them.
pub type Snapshot = Rc<dyn Fn(Period) -> Option<RecapData>>;

struct Dialog {
    ui: Rc<Ui>,
    dialog: adw::Dialog,
    snapshot: Snapshot,
    kind: Cell<CardKind>,
    period: Cell<Period>,
    story: Cell<bool>,
    theme: Cell<usize>,
    data: RefCell<HashMap<Period, Rc<RecapData>>>,
    loading: RefCell<std::collections::HashSet<Period>>,
    cards: RefCell<HashMap<CardKey, Rc<Vec<u8>>>>,
    generation: Cell<u64>,
    picture: gtk::Picture,
    aspect: gtk::AspectFrame,
    spinner: adw::Spinner,
    empty: gtk::Label,
    kinds: adw::ToggleGroup,
    periods: adw::ToggleGroup,
    formats: adw::ToggleGroup,
    actions: Vec<gtk::Button>,
}

/// Opens the dialog on `kind` for `period`, whose numbers are `data`.
pub fn present(ui: &Rc<Ui>, data: RecapData, period: Period, kind: CardKind, snapshot: Snapshot) {
    let this = build(ui, snapshot);
    this.data.borrow_mut().insert(period, Rc::new(data));
    this.kind.set(kind);
    this.period.set(period);
    this.kinds.set_active_name(Some(kind.label()));
    this.periods.set_active_name(Some(period.api_value()));
    this.connect();
    this.show();
    this.dialog.present(Some(&ui.window));
    if let Some(path) = std::env::var_os("FLACCY_DEMO_CHART_SHARE_SHOT") {
        capture_window_later(ui, path.into());
    }
}

/// Demo mode helper: draws the whole window, dialog included, into a PNG at
/// `path` once the card has had time to draw, then logs where it went.
fn capture_window_later(ui: &Rc<Ui>, path: std::path::PathBuf) {
    let window = ui.window.clone();
    glib::timeout_add_local_once(std::time::Duration::from_secs(3), move || {
        let (width, height) = (window.width(), window.height());
        let paintable = gtk::WidgetPaintable::new(Some(&window));
        let snapshot = gtk::Snapshot::new();
        paintable.snapshot(&snapshot, width as f64, height as f64);
        let saved = snapshot
            .to_node()
            .zip(window.native().map(|native| native.renderer()))
            .and_then(|(node, renderer)| renderer.map(|renderer| renderer.render_texture(&node, None)))
            .map(|texture| texture.save_to_png(&path));
        crate::logger::info("ui", &format!("chart share capture {}: {saved:?}", path.display()));
    });
}

fn build(ui: &Rc<Ui>, snapshot: Snapshot) -> Rc<Dialog> {
    let dialog = adw::Dialog::builder()
        .title("Share Chart")
        .content_width(900)
        .content_height(700)
        .build();

    let picture = gtk::Picture::builder()
        .content_fit(gtk::ContentFit::Contain)
        .can_shrink(true)
        .build();
    picture.add_css_class("card");
    let spinner = adw::Spinner::builder()
        .halign(gtk::Align::Center)
        .valign(gtk::Align::Center)
        .width_request(32)
        .height_request(32)
        .visible(false)
        .build();
    let empty = gtk::Label::builder()
        .wrap(true)
        .justify(gtk::Justification::Center)
        .visible(false)
        .margin_start(24)
        .margin_end(24)
        .build();
    empty.add_css_class("dim-label");
    let stage = gtk::Overlay::new();
    stage.set_child(Some(&picture));
    stage.add_overlay(&spinner);
    stage.add_overlay(&empty);
    let aspect = gtk::AspectFrame::builder()
        .ratio(9.0 / 16.0)
        .obey_child(false)
        .child(&stage)
        .width_request(PREVIEW_WIDTH)
        .vexpand(true)
        .build();

    let save = gtk::Button::with_label("Save PNG…");
    save.add_css_class("suggested-action");
    save.add_css_class("pill");
    let copy = gtk::Button::with_label("Copy Image");
    copy.add_css_class("pill");
    let link = gtk::Button::with_label("Copy Link");
    link.add_css_class("pill");
    link.set_tooltip_text(Some("Copy a link to this chart's page on flaccy.link"));

    let this = Rc::new(Dialog {
        ui: Rc::clone(ui),
        dialog,
        snapshot,
        kind: Cell::new(CardKind::Artists),
        period: Cell::new(Period::Month),
        story: Cell::new(true),
        theme: Cell::new(0),
        data: RefCell::new(HashMap::new()),
        loading: RefCell::new(Default::default()),
        cards: RefCell::new(HashMap::new()),
        generation: Cell::new(0),
        picture,
        aspect,
        spinner,
        empty,
        kinds: toggle_group(&ALL_KINDS, CardKind::label, CardKind::label, |_| None),
        periods: toggle_group(&ALL_PERIODS, Period::api_value, Period::label, |period| {
            Some(chart_card::share_title(period))
        }),
        formats: toggle_group(&[true, false], story_key, story_label, |_| None),
        actions: vec![save, copy, link],
    });
    this.layout();
    this
}

impl Dialog {
    fn layout(self: &Rc<Self>) {
        let controls = gtk::Box::builder()
            .orientation(gtk::Orientation::Vertical)
            .spacing(18)
            .hexpand(true)
            .build();
        let heading = gtk::Label::builder().label("Share Your Chart").xalign(0.0).build();
        heading.add_css_class("title-1");
        controls.append(&heading);
        controls.append(&self.section("Show", &self.kinds));
        controls.append(&self.section("Period", &self.periods));
        controls.append(&self.section("Shape", &self.formats));
        controls.append(&self.section("Theme", &self.swatches()));
        let spacer = gtk::Box::builder().vexpand(true).build();
        controls.append(&spacer);
        let buttons = adw::WrapBox::builder().child_spacing(8).line_spacing(8).align(1.0).halign(gtk::Align::End).build();
        for button in self.actions.iter().rev() {
            buttons.append(button);
        }
        controls.append(&buttons);

        let body = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(28)
            .margin_top(12)
            .margin_bottom(24)
            .margin_start(24)
            .margin_end(24)
            .build();
        body.append(&self.aspect);
        body.append(&controls);
        let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).child(&body).build();
        let toolbar = adw::ToolbarView::new();
        toolbar.add_top_bar(&adw::HeaderBar::new());
        toolbar.set_content(Some(&scroll));
        self.dialog.set_child(Some(&toolbar));
        self.dialog.add_breakpoint(self.one_under_the_other(&body, &buttons));
    }

    /// Where the card and its choices have no room side by side, the choices go under it and the dialog scrolls.
    fn one_under_the_other(&self, body: &gtk::Box, buttons: &adw::WrapBox) -> adw::Breakpoint {
        let narrow = adw::Breakpoint::new(adw::BreakpointCondition::new_length(
            adw::BreakpointConditionLengthType::MaxWidth,
            SIDE_BY_SIDE_WIDTH,
            adw::LengthUnit::Sp,
        ));
        narrow.add_setter(body, "orientation", Some(&gtk::Orientation::Vertical.to_value()));
        narrow.add_setter(body, "margin-start", Some(&16.to_value()));
        narrow.add_setter(body, "margin-end", Some(&16.to_value()));
        narrow.add_setter(&self.aspect, "width-request", Some(&(-1).to_value()));
        narrow.add_setter(&self.aspect, "height-request", Some(&STACKED_PREVIEW_HEIGHT.to_value()));
        narrow.add_setter(buttons, "halign", Some(&gtk::Align::Fill.to_value()));
        narrow
    }

    fn section(&self, title: &str, content: &impl IsA<gtk::Widget>) -> gtk::Box {
        let column = gtk::Box::new(gtk::Orientation::Vertical, 8);
        let label = gtk::Label::builder().label(title.to_uppercase()).xalign(0.0).build();
        label.add_css_class("caption-heading");
        label.add_css_class("dim-label");
        column.append(&label);
            column.append(content);
        column
    }

    fn swatches(self: &Rc<Self>) -> gtk::Box {
        let row = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        let mut leader: Option<gtk::ToggleButton> = None;
        for (index, color) in THEMES.into_iter().enumerate() {
            let area = gtk::DrawingArea::builder().content_width(30).content_height(30).build();
            area.set_draw_func(move |area, cr, width, height| {
                let selected = area
                    .parent()
                    .and_then(|parent| parent.downcast::<gtk::ToggleButton>().ok())
                    .is_some_and(|button| button.is_active());
                let (cx, cy) = (width as f64 / 2.0, height as f64 / 2.0);
                let radius = width.min(height) as f64 / 2.0;
                let fg = area.color();
                if selected {
                    cr.arc(cx, cy, radius - 1.0, 0.0, std::f64::consts::TAU);
                    cr.set_source_rgba(fg.red() as f64, fg.green() as f64, fg.blue() as f64, 0.9);
                    cr.set_line_width(2.0);
                    let _ = cr.stroke();
                }
                cr.arc(cx, cy, radius - 4.5, 0.0, std::f64::consts::TAU);
                cr.set_source_rgb(color.0, color.1, color.2);
                let _ = cr.fill_preserve();
                cr.set_source_rgba(fg.red() as f64, fg.green() as f64, fg.blue() as f64, 0.18);
                cr.set_line_width(1.0);
                let _ = cr.stroke();
            });
            let button = gtk::ToggleButton::builder().child(&area).build();
            button.add_css_class("flat");
            button.add_css_class("circular");
            button.set_tooltip_text(Some(&format!("Theme {}", index + 1)));
            match &leader {
                Some(leader) => button.set_group(Some(leader)),
                None => {
                    button.set_active(true);
                    leader = Some(button.clone());
                }
            }
            let weak = Rc::downgrade(self);
            button.connect_toggled(move |button| {
                if let Some(area) = button.child() {
                    area.queue_draw();
                }
                let Some(this) = weak.upgrade() else { return };
                if button.is_active() && this.theme.get() != index {
                    this.theme.set(index);
                    this.show();
                }
            });
            row.append(&button);
        }
        row
    }

    fn connect(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        self.kinds.connect_active_name_notify(move |group| {
            let (Some(this), Some(name)) = (weak.upgrade(), group.active_name()) else { return };
            if let Some(kind) = ALL_KINDS.into_iter().find(|kind| kind.label() == name) {
                if kind != this.kind.get() {
                    this.kind.set(kind);
                    this.show();
                }
            }
        });
        let weak = Rc::downgrade(self);
        self.periods.connect_active_name_notify(move |group| {
            let (Some(this), Some(name)) = (weak.upgrade(), group.active_name()) else { return };
            if let Some(period) = ALL_PERIODS.into_iter().find(|period| period.api_value() == name) {
                if period != this.period.get() {
                    this.period.set(period);
                    this.show();
                }
            }
        });
        let weak = Rc::downgrade(self);
        self.formats.connect_active_name_notify(move |group| {
            let Some(this) = weak.upgrade() else { return };
            let story = group.active_name().as_deref() != Some(story_key(false));
            if story != this.story.get() {
                this.story.set(story);
                this.aspect.set_ratio(if story { 9.0 / 16.0 } else { 4.0 / 5.0 });
                this.show();
            }
        });
        let [save, copy, link] = &self.actions[..] else { return };
        let weak = Rc::downgrade(self);
        save.connect_clicked(move |_| {
            let Some(this) = weak.upgrade() else { return };
            if let Some(bytes) = this.current_card() {
                let name = chart_card::file_name(this.kind.get(), this.period.get());
                crate::ui::year_in_music::save_card(&this.ui, bytes.as_ref().clone(), &name);
            }
        });
        let weak = Rc::downgrade(self);
        copy.connect_clicked(move |_| {
            let Some(this) = weak.upgrade() else { return };
            let Some(bytes) = this.current_card() else { return };
            match gdk::Texture::from_bytes(&glib::Bytes::from(bytes.as_slice())) {
                Ok(texture) => {
                    this.ui.window.clipboard().set_texture(&texture);
                    this.ui.core.toast("Card copied");
                }
                Err(err) => {
                    crate::logger::error("ui", &format!("chart card copy failed: {err}"));
                    this.ui.core.toast(&format!(
                        "Couldn't copy the card — the clipboard rejected the image ({err}). Save it as a PNG instead."
                    ));
                }
            }
        });
        let weak = Rc::downgrade(self);
        link.connect_clicked(move |_| {
            let Some(this) = weak.upgrade() else { return };
            let period = this.period.get();
            let Some(data) = this.data.borrow().get(&period).cloned() else { return };
            match chart_card::link(this.kind.get(), &data, period) {
                Some(long) => {
                    let (tx, rx) = async_channel::bounded::<String>(1);
                    std::thread::Builder::new()
                        .name("flaccy-chart-link".into())
                        .spawn(move || {
                            let _ = tx.send_blocking(chart_card::shorten(&long));
                        })
                        .ok();
                    let this = Rc::clone(&this);
                    glib::spawn_future_local(async move {
                        if let Ok(url) = rx.recv().await {
                            this.ui.window.clipboard().set_text(&url);
                            this.ui.core.toast("Link copied");
                        }
                    });
                }
                None => this.ui.core.toast("There's nothing in this chart to link to yet. Play some music in this period first."),
            }
        });
    }

    fn key(&self) -> CardKey {
        (self.kind.get(), self.period.get(), self.story.get(), self.theme.get())
    }

    fn current_card(&self) -> Option<Rc<Vec<u8>>> {
        self.cards.borrow().get(&self.key()).cloned()
    }

    /// Shows the card the controls describe: from the cache, else drawn on a
    /// worker thread once the period's numbers are in.
    fn show(self: &Rc<Self>) {
        let generation = self.generation.get() + 1;
        self.generation.set(generation);
        let key = self.key();
        if let Some(bytes) = self.current_card() {
            self.display(&bytes);
            return;
        }
        let period = key.1;
        let data = self.data.borrow().get(&period).cloned();
        let Some(data) = data.or_else(|| self.adopt_snapshot(period)) else {
            self.load(period);
            self.wait(generation);
            return;
        };
        if !chart_card::has_content(key.0, &data) {
            self.show_empty(&format!(
                "Nothing to show for {} yet. Play some music, or pick a longer period.",
                chart_card::share_title(period).to_lowercase()
            ));
            return;
        }
        self.wait(generation);
        let (tx, rx) = async_channel::bounded::<Option<Vec<u8>>>(1);
        let owned = (*data).clone();
        std::thread::Builder::new()
            .name("flaccy-chart-card".into())
            .spawn(move || {
                let started = Instant::now();
                let bytes = chart_card::render(key.0, &owned, key.1, key.2, key.3);
                crate::logger::info(
                    "charts",
                    &format!("chart card {:?} drawn in {} ms", key.0, started.elapsed().as_millis()),
                );
                let _ = tx.send_blocking(bytes);
            })
            .ok();
        let this = Rc::clone(self);
        glib::spawn_future_local(async move {
            let bytes = rx.recv().await.ok().flatten();
            match bytes {
                Some(bytes) => {
                    let bytes = Rc::new(bytes);
                    this.cards.borrow_mut().insert(key, Rc::clone(&bytes));
                    if this.generation.get() == generation {
                        this.display(&bytes);
                    }
                }
                None if this.generation.get() == generation => {
                    this.show_empty("Couldn't draw the card — the image couldn't be created or encoded as a PNG. Pick another option or try again.");
                }
                None => {}
            }
        });
    }

    fn adopt_snapshot(&self, period: Period) -> Option<Rc<RecapData>> {
        let data = Rc::new((self.snapshot)(period)?);
        self.data.borrow_mut().insert(period, Rc::clone(&data));
        Some(data)
    }

    /// Reads a period the Stats page has not loaded from the database.
    fn load(self: &Rc<Self>, period: Period) {
        if !self.loading.borrow_mut().insert(period) {
            return;
        }
        let db_path = self.ui.core.db_path.clone();
        let durations = self.ui.core.library.borrow().track_durations();
        let (tx, rx) = async_channel::bounded::<Option<RecapData>>(1);
        std::thread::Builder::new()
            .name("flaccy-chart-share".into())
            .spawn(move || {
                let data = Db::open(&db_path)
                    .ok()
                    .map(|db| recap::load(&db, period, chrono::Utc::now().timestamp(), &durations));
                let _ = tx.send_blocking(data);
            })
            .ok();
        let this = Rc::clone(self);
        glib::spawn_future_local(async move {
            let data = rx.recv().await.ok().flatten();
            this.loading.borrow_mut().remove(&period);
            match data {
                Some(data) => {
                    this.data.borrow_mut().insert(period, Rc::new(data));
                    if this.period.get() == period {
                        this.show();
                    }
                }
                None if this.period.get() == period => {
                    this.show_empty("Couldn't read your listening history — the library database didn't open. Close the dialog and try again.");
                }
                None => {}
            }
        });
    }

    fn wait(self: &Rc<Self>, generation: u64) {
        let weak = Rc::downgrade(self);
        glib::timeout_add_local_once(std::time::Duration::from_millis(SPINNER_DELAY_MS), move || {
            if let Some(this) = weak.upgrade() {
                if this.generation.get() == generation && this.current_card().is_none() {
                    this.spinner.set_visible(true);
                    this.set_actions(false);
                }
            }
        });
    }

    fn display(&self, bytes: &[u8]) {
        self.spinner.set_visible(false);
        self.empty.set_visible(false);
        match gdk::Texture::from_bytes(&glib::Bytes::from(bytes)) {
            Ok(texture) => {
                self.picture.set_paintable(Some(&texture));
                self.picture.set_alternative_text(Some(&format!(
                    "{} card, {}",
                    self.kind.get().label(),
                    chart_card::share_title(self.period.get())
                )));
                self.set_actions(true);
            }
            Err(err) => {
                crate::logger::error("ui", &format!("chart card decode failed: {err}"));
                self.show_empty("Couldn't show the card — its image didn't decode. Pick another option or try again.");
            }
        }
    }

    fn show_empty(&self, message: &str) {
        self.spinner.set_visible(false);
        self.picture.set_paintable(None::<&gdk::Paintable>);
        self.empty.set_label(message);
        self.empty.set_visible(true);
        self.set_actions(false);
    }

    fn set_actions(&self, enabled: bool) {
        for button in &self.actions {
            button.set_sensitive(enabled);
        }
    }
}

fn toggle_group<T: Copy + 'static>(
    items: &[T],
    key: fn(T) -> &'static str,
    label: fn(T) -> &'static str,
    tooltip: fn(T) -> Option<&'static str>,
) -> adw::ToggleGroup {
    let group = adw::ToggleGroup::new();
    for &item in items {
        let toggle = adw::Toggle::builder().name(key(item)).label(label(item)).build();
        if let Some(text) = tooltip(item) {
            toggle.set_tooltip(text);
        }
        group.add(toggle);
    }
    if let Some(&first) = items.first() {
        group.set_active_name(Some(key(first)));
    }
    group
}

fn story_key(story: bool) -> &'static str {
    if story { "story" } else { "post" }
}

fn story_label(story: bool) -> &'static str {
    if story { "Story 9:16" } else { "Post 4:5" }
}
