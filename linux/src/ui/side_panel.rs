use crate::app::AppCore;
use crate::events::AppEvent;
use gtk::glib;
use std::cell::Cell;
use std::rc::Rc;

/// The least the panel takes, and what the library beside it and the page between them need to stand whole.
const PANEL_WIDTH: i32 = 260;
const PANEL_WIDTH_OVER_THE_PAGE: i32 = 300;
const LIBRARY_WIDTH: i32 = 168;
const PAGE_WIDTH: i32 = 440;

const NAMES: [&str; 3] = ["lyrics", "queue", "notes"];

/// The panel at the window's end: the lyrics, the queue or Behind the Song, one at a time. It stands beside the page. In a
/// window with no room for both, an open one makes way, and one opened there lies over the page.
pub struct SidePanel {
    core: Rc<AppCore>,
    split: adw::OverlaySplitView,
    stack: gtk::Stack,
    /// The panel that made way. It counts as open, and is back as soon as there is room for it again.
    made_way: Cell<Option<&'static str>>,
    /// Set while an event is being answered, so the panel's own opening and closing is not announced a second time.
    answering: Cell<bool>,
}

impl SidePanel {
    pub fn install(
        core: &Rc<AppCore>,
        split: &adw::OverlaySplitView,
        stack: &gtk::Stack,
        window: &adw::ApplicationWindow,
        library: &adw::OverlaySplitView,
    ) -> Rc<Self> {
        let panel = Rc::new(Self {
            core: Rc::clone(core),
            split: split.clone(),
            stack: stack.clone(),
            made_way: Cell::new(None),
            answering: Cell::new(false),
        });
        split.set_pin_sidebar(true);
        split.set_min_sidebar_width(PANEL_WIDTH.into());
        {
            let panel = Rc::clone(&panel);
            core.hub.clone().subscribe_widget(split, move |_, event| panel.answer(event));
        }
        {
            let panel = Rc::clone(&panel);
            split.connect_show_sidebar_notify(move |_| panel.announce());
        }
        {
            let (panel, library) = (Rc::clone(&panel), library.clone());
            crate::ui::resize::watch_width(window, move |width, _| panel.fit(width, !library.is_collapsed()));
        }
        panel.restore();
        panel
    }

    /// Whether the panel called `name` is on screen.
    pub fn shows(&self, name: &str) -> bool {
        self.shown() == Some(name)
    }

    /// Runs `set_active` whenever the panel called `name` comes on screen or leaves it, so a closed queue or Behind the
    /// Song never rebuilds on a new song; opening one reads once.
    pub fn follow(self: &Rc<Self>, name: &'static str, set_active: Rc<dyn Fn(bool)>) {
        let shown = Rc::new(Cell::new(false));
        let panel = Rc::downgrade(self);
        let sync = Rc::new(move || {
            let visible = panel.upgrade().is_some_and(|panel| panel.shows(name));
            if shown.replace(visible) != visible {
                set_active(visible);
            }
        });
        {
            let sync = Rc::clone(&sync);
            self.split.connect_show_sidebar_notify(move |_| sync());
        }
        self.stack.connect_visible_child_name_notify(move |_| sync());
    }

    fn chosen(&self) -> Option<&'static str> {
        let name = self.stack.visible_child_name()?;
        NAMES.into_iter().find(|known| *known == name.as_str())
    }

    fn shown(&self) -> Option<&'static str> {
        self.chosen().filter(|_| self.split.shows_sidebar())
    }

    fn answer(&self, event: &AppEvent) {
        let Some((name, show)) = toggled(event) else {
            return;
        };
        let before = self.answering.replace(true);
        if show {
            self.made_way.set(None);
            let replaced = self.shown().filter(|open| *open != name);
            self.stack.set_visible_child_name(name);
            self.split.set_show_sidebar(true);
            if let Some(closed) = replaced {
                self.core.hub.emit(&event_for(closed, false));
            }
        } else if self.chosen() == Some(name) {
            self.split.set_show_sidebar(false);
        }
        self.answering.set(before);
        self.remember();
    }

    /// Tells the buttons when the panel opened or closed by itself: a click beside it, Escape or a swipe does that where it
    /// lies over the page.
    fn announce(&self) {
        if self.answering.get() {
            return;
        }
        if let Some(name) = self.chosen() {
            self.core.hub.emit(&event_for(name, self.split.shows_sidebar()));
        }
    }

    fn fit(&self, width: i32, beside_library: bool) {
        let room = has_room(width, beside_library);
        if room != self.split.is_collapsed() {
            return;
        }
        if room {
            self.split.set_collapsed(false);
            self.split.set_min_sidebar_width(PANEL_WIDTH.into());
            if let Some(name) = self.made_way.take() {
                self.core.hub.emit(&event_for(name, true));
            }
        } else {
            let open = self.shown();
            self.made_way.set(open);
            if let Some(name) = open {
                self.core.hub.emit(&event_for(name, false));
            }
            self.split.set_collapsed(true);
            self.split.set_min_sidebar_width(PANEL_WIDTH_OVER_THE_PAGE.into());
        }
    }

    /// Records which panel is open, so the next launch opens it again.
    fn remember(&self) {
        let panel = self.shown().or(self.made_way.get()).unwrap_or_default();
        if self.core.config.borrow().side_panel == panel {
            return;
        }
        self.core.config.borrow_mut().side_panel = panel.to_string();
        self.core.save_config();
    }

    /// Reopens the panel the window was left with, or keeps it for when there is room. Deferred so the panels are realized
    /// and the window has its width before one slides in.
    fn restore(self: &Rc<Self>) {
        let saved = self.core.config.borrow().side_panel.clone();
        let Some(name) = NAMES.into_iter().find(|known| *known == saved) else {
            return;
        };
        let panel = Rc::clone(self);
        glib::timeout_add_local_once(std::time::Duration::from_millis(150), move || {
            if panel.split.is_collapsed() {
                panel.made_way.set(Some(name));
            } else {
                panel.core.hub.emit(&event_for(name, true));
            }
        });
    }
}

fn has_room(width: i32, beside_library: bool) -> bool {
    width - PANEL_WIDTH - if beside_library { LIBRARY_WIDTH } else { 0 } >= PAGE_WIDTH
}

/// The panel an event opens or closes.
fn toggled(event: &AppEvent) -> Option<(&'static str, bool)> {
    match event {
        AppEvent::LyricsToggled(show) => Some(("lyrics", *show)),
        AppEvent::QueueToggled(show) => Some(("queue", *show)),
        AppEvent::BehindTheSongToggled(show) => Some(("notes", *show)),
        _ => None,
    }
}

/// The event that opens or closes the panel called `name`.
pub fn event_for(name: &str, show: bool) -> AppEvent {
    match name {
        "lyrics" => AppEvent::LyricsToggled(show),
        "queue" => AppEvent::QueueToggled(show),
        _ => AppEvent::BehindTheSongToggled(show),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_panel_has_an_event_that_names_it() {
        for name in NAMES {
            for show in [true, false] {
                assert_eq!(toggled(&event_for(name, show)), Some((name, show)));
            }
        }
        assert_eq!(toggled(&AppEvent::ShuffleChanged(true)), None);
    }

    #[test]
    fn the_panel_stands_beside_the_page_only_where_the_page_stays_whole() {
        assert!(has_room(1200, true));
        assert!(has_room(868, true));
        assert!(!has_room(867, true));
        assert!(has_room(700, false));
        assert!(!has_room(699, false));
        assert!(!has_room(420, false));
    }
}
