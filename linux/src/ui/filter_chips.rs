use crate::filters::{LibraryFilter, LOCAL_SOURCE};
use crate::recap::{Period, ALL_PERIODS};
use crate::ui::edge_fade::{self, EdgeFade};
use adw::prelude::*;
use gtk::glib;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// The row of quick-pivot chips over the Songs and Albums pages: one is always
/// selected. A lit chip other than All shows a cross, and clicking it again
/// goes back to All, so the way out is always the chip in view; the row scrolls
/// to whichever chip lights. When the set includes Most Played its chip names
/// the time range it counts over and carries a small menu to change it.
pub struct ChipBar {
    pub widget: gtk::Widget,
    chips: Vec<Chip>,
    range: Cell<Period>,
    range_checks: Vec<(Period, gtk::Image)>,
    silent: Cell<bool>,
    selected: Cell<LibraryFilter>,
    just_lit: Cell<bool>,
}

struct Chip {
    filter: LibraryFilter,
    button: gtk::ToggleButton,
    label: gtk::Label,
    cross: gtk::Image,
}

/// A row of chips in a strip that scrolls sideways where the page has no room for all of it, and fades out at the edge that
/// hides some.
pub fn strip(row: &impl IsA<gtk::Widget>) -> EdgeFade {
    let strip = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::External)
        .vscrollbar_policy(gtk::PolicyType::Never)
        .child(row)
        .build();
    strip.add_css_class("chip-scroller");
    if let Some(viewport) = strip.child().and_downcast::<gtk::Viewport>() {
        viewport.set_scroll_to_focus(false);
    }
    let scroller = EdgeFade::new(&strip);
    scroller.set_hexpand(true);
    scroller.set_margin_end(8);
    scroller
}

impl ChipBar {
    pub fn scroller(&self) -> EdgeFade {
        strip(&self.widget)
    }

    pub fn new(
        filters: &[LibraryFilter],
        selected: LibraryFilter,
        range: Period,
        on_filter: impl Fn(LibraryFilter) + 'static,
        on_range: impl Fn(Period) + 'static,
    ) -> Rc<ChipBar> {
        let row = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(8)
            .margin_top(10)
            .margin_bottom(4)
            .margin_start(12)
            .margin_end(12)
            .build();

        let on_filter: Rc<dyn Fn(LibraryFilter)> = Rc::new(on_filter);
        let on_range: Rc<dyn Fn(Period)> = Rc::new(on_range);
        let mut chips: Vec<Chip> = Vec::new();
        let mut range_checks: Vec<(Period, gtk::Image)> = Vec::new();
        let mut range_menu: Option<gtk::MenuButton> = None;

        for filter in filters {
            let chip = make_chip(*filter);
            if let Some(leader) = chips.first() {
                chip.button.set_group(Some(&leader.button));
            }
            chip.button.set_active(*filter == selected);
            chips.push(chip);
        }

        if filters.contains(&LibraryFilter::MostPlayed) {
            let (menu, checks) = range_picker(range);
            range_menu = Some(menu);
            range_checks = checks;
        }

        for chip in &chips {
            match (chip.filter, &range_menu) {
                (LibraryFilter::MostPlayed, Some(menu)) => {
                    let pair = gtk::Box::builder()
                        .orientation(gtk::Orientation::Horizontal)
                        .spacing(2)
                        .build();
                    pair.append(&chip.button);
                    pair.append(menu);
                    show_when_focused(&pair);
                    row.append(&pair);
                }
                _ => {
                    show_when_focused(&chip.button);
                    row.append(&chip.button);
                }
            }
        }

        let bar = Rc::new(ChipBar {
            widget: row.clone().upcast(),
            chips,
            range: Cell::new(range),
            range_checks,
            silent: Cell::new(false),
            selected: Cell::new(selected),
            just_lit: Cell::new(false),
        });
        bar.refresh_range_label();
        bar.refresh_crosses();
        bar.reveal_selected();

        for chip in &bar.chips {
            let filter = chip.filter;
            let bar_ref = Rc::clone(&bar);
            let on_filter = Rc::clone(&on_filter);
            chip.button.connect_toggled(move |button| {
                if bar_ref.silent.get() || !button.is_active() {
                    return;
                }
                bar_ref.just_lit.set(true);
                bar_ref.light(filter);
                on_filter(filter);
            });
            let bar_ref = Rc::clone(&bar);
            chip.button.connect_clicked(move |_| {
                if bar_ref.just_lit.replace(false) || filter == LibraryFilter::All {
                    return;
                }
                bar_ref.clear_to_all();
            });
        }

        if let Some(menu) = range_menu {
            wire_range_choices(&bar, &menu, on_range);
        }
        bar
    }

    /// Shows or hides one chip. A hidden chip that was lit gives way to All,
    /// which reports the change like a click.
    pub fn set_offered(&self, filter: LibraryFilter, offered: bool) {
        let Some(chip) = self.chips.iter().find(|chip| chip.filter == filter) else {
            return;
        };
        chip.button.set_visible(offered);
        if !offered && self.selected.get() == filter {
            self.clear_to_all();
        }
    }

    pub fn set_selected(&self, filter: LibraryFilter) {
        self.silent.set(true);
        for chip in &self.chips {
            if chip.filter == filter {
                chip.button.set_active(true);
            }
        }
        self.silent.set(false);
        if self.selected.get() != filter {
            self.light(filter);
        }
    }

    /// A click on the chip that was already lit: the group would keep it lit,
    /// so All is lit instead, which reports the change like any other click.
    fn clear_to_all(&self) {
        if let Some(all) = self.chips.iter().find(|chip| chip.filter == LibraryFilter::All) {
            all.button.set_active(true);
        }
        self.just_lit.set(false);
    }

    fn light(&self, filter: LibraryFilter) {
        self.selected.set(filter);
        self.refresh_crosses();
        self.reveal_selected();
    }

    fn refresh_crosses(&self) {
        let selected = self.selected.get();
        for chip in &self.chips {
            let clears = chip.filter == selected && chip.filter != LibraryFilter::All;
            chip.cross.set_visible(clears);
            chip.button
                .set_tooltip_text(clears.then_some("Click again to show everything"));
        }
    }

    fn reveal_selected(&self) {
        let selected = self.selected.get();
        if let Some(chip) = self.chips.iter().find(|chip| chip.filter == selected) {
            show(chip.button.upcast_ref());
        }
    }

    pub fn set_range(&self, range: Period) {
        self.range.set(range);
        self.refresh_range_label();
    }

    fn refresh_range_label(&self) {
        let range = self.range.get();
        for chip in &self.chips {
            if chip.filter == LibraryFilter::MostPlayed {
                chip.label
                    .set_label(&format!("{} · {}", chip.filter.label(), range.label()));
            }
        }
        for (period, check) in &self.range_checks {
            check.set_opacity(if *period == range { 1.0 } else { 0.0 });
        }
    }
}

fn make_chip(filter: LibraryFilter) -> Chip {
    let (button, label, cross) = chip(filter.label());
    Chip {
        filter,
        button,
        label,
        cross,
    }
}

/// A chip that says `words`, with the label they are in and the cross it shows
/// while it is lit and a click would put it out.
pub fn chip(words: &str) -> (gtk::ToggleButton, gtk::Label, gtk::Image) {
    let label = gtk::Label::new(Some(words));
    let cross = gtk::Image::from_icon_name("flaccy-close-symbolic");
    cross.set_pixel_size(12);
    cross.set_visible(false);
    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(6)
        .build();
    content.append(&label);
    content.append(&cross);
    let button = gtk::ToggleButton::builder().child(&content).build();
    crate::ui::press::named_by_content(&button);
    button.add_css_class("pill");
    button.add_css_class("chip");
    (button, label, cross)
}

/// The small arrow beside Most Played and the popover it opens. A plain
/// popover, not a menu model: GTK 4.22's `PopoverMenu` clips trailing rows.
fn range_picker(current: Period) -> (gtk::MenuButton, Vec<(Period, gtk::Image)>) {
    let menu = gtk::MenuButton::builder()
        .icon_name("flaccy-chevron-down-symbolic")
        .tooltip_text("Choose the time range Most Played counts over")
        .valign(gtk::Align::Center)
        .build();
    menu.add_css_class("flat");
    menu.add_css_class("circular");

    let list = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(2)
        .margin_top(6)
        .margin_bottom(6)
        .margin_start(6)
        .margin_end(6)
        .build();
    let mut checks = Vec::new();
    for period in ALL_PERIODS {
        let button = gtk::Button::new();
        button.add_css_class("flat");
        let content = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(12)
            .build();
        let name = gtk::Label::builder()
            .label(period.display_name())
            .xalign(0.0)
            .hexpand(true)
            .build();
        let check = gtk::Image::from_icon_name("flaccy-check-symbolic");
        check.set_opacity(if period == current { 1.0 } else { 0.0 });
        content.append(&name);
        content.append(&check);
        button.set_child(Some(&content));
        button.set_widget_name(period.api_value());
        list.append(&button);
        checks.push((period, check));
    }
    let popover = gtk::Popover::new();
    popover.set_child(Some(&list));
    menu.set_popover(Some(&popover));
    (menu, checks)
}

fn wire_range_choices(bar: &Rc<ChipBar>, menu: &gtk::MenuButton, on_range: Rc<dyn Fn(Period)>) {
    let Some(popover) = menu.popover() else {
        return;
    };
    let Some(list) = popover.child().and_downcast::<gtk::Box>() else {
        return;
    };
    let mut child = list.first_child();
    while let Some(button) = child.clone().and_downcast::<gtk::Button>() {
        child = button.next_sibling();
        let Some(period) = ALL_PERIODS
            .into_iter()
            .find(|period| period.api_value() == button.widget_name())
        else {
            continue;
        };
        let bar = Rc::clone(bar);
        let popover = popover.clone();
        let on_range = Rc::clone(&on_range);
        button.connect_clicked(move |_| {
            popover.popdown();
            bar.set_range(period);
            bar.set_selected(LibraryFilter::MostPlayed);
            on_range(period);
        });
    }
}

/// Scrolls the strip just far enough for a chip to stand clear of the fade at either edge, once it has a size.
pub fn show(chip: &gtk::Widget) {
    let chip = chip.clone();
    glib::idle_add_local_once(move || {
        let strip = chip.ancestor(gtk::ScrolledWindow::static_type()).and_downcast::<gtk::ScrolledWindow>();
        let row = chip.ancestor(gtk::Viewport::static_type()).and_then(|viewport| viewport.first_child());
        let (Some(strip), Some(row)) = (strip, row) else { return };
        if let Some(place) = chip.compute_bounds(&row) {
            let (start, end) = (place.x() - edge_fade::REACH, place.x() + place.width() + edge_fade::REACH);
            strip.hadjustment().clamp_page(start.into(), end.into());
        }
    });
}

/// Brings `chip` into view when the keyboard reaches it.
pub fn show_when_focused(chip: &impl IsA<gtk::Widget>) {
    let focus = gtk::EventControllerFocus::new();
    focus.connect_enter(|focus| {
        if let Some(chip) = focus.widget() {
            show(&chip);
        }
    });
    chip.add_controller(focus);
}

/// Where a row holds the chips and the page's controls side by side; in a narrower one the controls go under the chips.
const BESIDE_CONTROLS_WIDTH: i32 = 520;

/// Whether the page's controls stand under the chips in a row this wide, where they have to be short.
pub fn is_narrow(width: i32) -> bool {
    width < BESIDE_CONTROLS_WIDTH
}

/// Gives the chips in `row` a line of their own while there is no room for them beside `controls`.
pub fn make_way(row: &gtk::Box, controls: &gtk::Box) {
    let (weak_row, weak_controls) = (row.downgrade(), controls.downgrade());
    crate::ui::resize::watch_width(row, move |width, _| {
        let (Some(row), Some(controls)) = (weak_row.upgrade(), weak_controls.upgrade()) else {
            return;
        };
        let (orientation, place) = if is_narrow(width) {
            (gtk::Orientation::Vertical, gtk::Align::End)
        } else {
            (gtk::Orientation::Horizontal, gtk::Align::Fill)
        };
        row.set_orientation(orientation);
        controls.set_halign(place);
    });
}

/// Chips naming where songs come from: this computer and each server. At most
/// one is on; turning the lit one off shows every source again. The bar hides
/// itself while no server is saved, since there is then only one source.
pub struct SourceBar {
    pub widget: gtk::Box,
    chips: RefCell<Vec<(String, gtk::ToggleButton)>>,
    selected: RefCell<String>,
    listed: RefCell<Option<Vec<(String, String)>>>,
    silent: Cell<bool>,
    on_change: Rc<dyn Fn(String)>,
}

impl SourceBar {
    pub fn new(on_change: impl Fn(String) + 'static) -> Rc<SourceBar> {
        let widget = gtk::Box::builder()
            .orientation(gtk::Orientation::Horizontal)
            .spacing(8)
            .visible(false)
            .build();
        Rc::new(SourceBar {
            widget,
            chips: RefCell::new(Vec::new()),
            selected: RefCell::new(String::new()),
            listed: RefCell::new(None),
            silent: Cell::new(false),
            on_change: Rc::new(on_change),
        })
    }

    /// Rebuilds the chips for `servers` (id and name) with `selected` lit; an
    /// id that is no longer a source lights nothing. Returns the source now lit.
    pub fn refresh(self: &Rc<Self>, servers: &[(String, String)], selected: &str) -> String {
        let unchanged = self.listed.borrow().as_deref() == Some(servers)
            && *self.selected.borrow() == selected;
        if unchanged {
            return selected.to_string();
        }
        *self.listed.borrow_mut() = Some(servers.to_vec());
        while let Some(child) = self.widget.first_child() {
            self.widget.remove(&child);
        }
        self.chips.borrow_mut().clear();
        self.widget.set_visible(!servers.is_empty());
        if servers.is_empty() {
            self.selected.borrow_mut().clear();
            return String::new();
        }
        let mut sources: Vec<(String, String)> = vec![(LOCAL_SOURCE.to_string(), "On this computer".to_string())];
        sources.extend(servers.iter().cloned());
        let lit = sources
            .iter()
            .find(|(id, _)| id == selected)
            .map(|(id, _)| id.clone())
            .unwrap_or_default();
        *self.selected.borrow_mut() = lit.clone();
        for (id, name) in sources {
            let chip = gtk::ToggleButton::builder().label(&name).build();
            chip.add_css_class("pill");
            chip.add_css_class("chip");
            chip.set_active(id == lit);
            let bar = Rc::clone(self);
            let chip_id = id.clone();
            chip.connect_toggled(move |chip| bar.toggled(&chip_id, chip.is_active()));
            self.widget.append(&chip);
            self.chips.borrow_mut().push((id, chip));
        }
        lit
    }

    fn toggled(&self, id: &str, active: bool) {
        if self.silent.get() {
            return;
        }
        let next = if active { id.to_string() } else { String::new() };
        if !active && *self.selected.borrow() != id {
            return;
        }
        self.silent.set(true);
        for (chip_id, chip) in self.chips.borrow().iter() {
            chip.set_active(*chip_id == next);
        }
        self.silent.set(false);
        *self.selected.borrow_mut() = next.clone();
        (self.on_change)(next);
    }
}
