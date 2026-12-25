//! Walks Discover's screens for pictures of them. `FLACCY_DEMO_DISCOVER` names
//! them, with a semicolon between two: `page[:family]`, `album[:title]`,
//! `wall:<wall>`, `filters:<wall>`, `search:<words>`, `get[:title]`, `home` for
//! the day's album there, `artist:<name>` for what the library lacks of theirs,
//! `own[:title]` for one marked as owned on its page (it logs `OWN DRILL PASSED` or what went wrong),
//! `wantlist[:<number>]`, which opens that line of it, `hear` for the drill of the previews (it logs
//! `PREVIEWS DRILL PASSED` or what went wrong and leaves one on over the library's albums), and `find:<page> <words>`
//! for a search typed on another page, each with `@0.5` after it to stand
//! halfway down.
//! A wall is `everything`, `decade 1970`, `prize 3`, `artist Portishead` or the
//! key of a shelf.
//! `FLACCY_DEMO_DISCOVER_SIZES=1000x700,1440x900` shows them all at each size,
//! and with `FLACCY_DEMO_DISCOVER_SHOTS=<folder>` each is written there.

use super::deeds::Deeds;
use crate::config;
use crate::logger;
use crate::ui::{artist_page, Ui};
use adw::prelude::*;
use flaccy_shared::discover::album::{Album, Family};
use flaccy_shared::discover::person::Place;
use flaccy_shared::discover::shelves::Page;
use flaccy_shared::discover::wall::Wall;
use gtk::{gio, glib, graphene};
use std::cell::RefCell;
use std::path::PathBuf;
use std::rc::Rc;
use std::time::Duration;

/// How long the catalogue may take, in tenths of a second.
const PATIENCE: usize = 600;

/// Shows what was asked for once the page is there. Nothing outside a demo.
pub fn follow(deeds: &Rc<Deeds>, narrow: impl Fn(Option<Family>) + 'static) {
    let asked = |name: &str| std::env::var(name).ok().filter(|value| config::demo_mode() && !value.is_empty());
    let Some(screens) = asked("FLACCY_DEMO_DISCOVER") else { return };
    let (sizes, folder) = (asked("FLACCY_DEMO_DISCOVER_SIZES"), asked("FLACCY_DEMO_DISCOVER_SHOTS").map(PathBuf::from));
    let demo = Demo { deeds: Rc::clone(deeds), narrow: Box::new(narrow), folder };
    glib::spawn_future_local(async move {
        demo.settle().await;
        for size in sizes.as_deref().unwrap_or("window").split(',') {
            demo.resize(size).await;
            for (at, screen) in screens.split(';').enumerate() {
                demo.show(screen).await;
                demo.shoot(&format!("{size}-{at}-{}", screen.to_lowercase().replace(|letter: char| !letter.is_alphanumeric(), "-"))).await;
            }
        }
        let is_there = demo.deeds.discover.store.edition().is_some();
        logger::info("discover", if is_there { "DISCOVER SHOTS DONE" } else { "DISCOVER SHOTS DONE WITHOUT A CATALOGUE" });
    });
}

struct Demo {
    deeds: Rc<Deeds>,
    narrow: Box<dyn Fn(Option<Family>)>,
    folder: Option<PathBuf>,
}

/// What this client's own media controls say of `property` on the session bus.
async fn desktop(property: &str) -> String {
    let Ok(bus) = gio::bus_get_future(gio::BusType::Session).await else { return String::new() };
    let asked = ("org.mpris.MediaPlayer2.Player", property).to_variant();
    let answer = bus.call_future(
        Some("org.mpris.MediaPlayer2.cc.midgarcorp.Flaccy.Demo"), "/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties", "Get",
        Some(&asked), None, gio::DBusCallFlags::NONE, 2_000,
    );
    answer.await.map(|answer| answer.print(false).to_string()).unwrap_or_default()
}

async fn wait(millis: u64) {
    glib::timeout_future(Duration::from_millis(millis)).await;
}

impl Demo {
    fn ui(&self) -> &Rc<Ui> {
        &self.deeds.ui
    }

    /// Waits for the whole catalogue, or for the reason there is none.
    async fn settle(&self) {
        let store = &self.deeds.discover.store;
        for _ in 0..PATIENCE {
            if !store.is_reading() && (store.edition().is_some_and(|edition| edition.is_whole) || store.failure().is_some()) {
                break;
            }
            wait(100).await;
        }
        wait(1_500).await;
    }

    async fn resize(&self, size: &str) {
        if let Some((width, height)) = size.split_once('x').and_then(|(width, height)| Some((width.parse().ok()?, height.parse().ok()?))) {
            self.ui().window.set_default_size(width, height);
            wait(900).await;
        }
    }

    async fn show(&self, screen: &str) {
        let (what, share) = screen.split_once('@').unwrap_or((screen, ""));
        let (kind, value) = what.split_once(':').unwrap_or((what, ""));
        self.search_for("");
        if let Some(dialog) = self.ui().window.visible_dialog() {
            dialog.force_close();
        }
        self.ui().nav.pop_to_tag("root");
        let (page, words) = match kind {
            "home" | "wantlist" => (kind, ""),
            "find" => value.split_once(' ').unwrap_or((value, "")),
            "search" => ("discover", value),
            _ => ("discover", ""),
        };
        let _ = WidgetExt::activate_action(&self.ui().window, "win.show-page", Some(&page.to_variant()));
        (self.narrow)(Family::from_key(if kind == "page" { value } else { "" }));
        wait(700).await;
        match kind {
            "album" | "get" | "own" => {
                let Some(album) = self.album(value) else { return logger::error("discover", &format!("no album for {screen}")) };
                self.deeds.open(&album);
                wait(1_800).await;
                match kind {
                    "get" => self.deeds.get(&album),
                    "own" => match self.own(&album) {
                        Ok(()) => logger::info("discover", "OWN DRILL PASSED"),
                        Err(wrong) => logger::error("discover", &format!("OWN DRILL FAILED: {wrong}")),
                    },
                    _ => {}
                }
            }
            "wall" | "filters" => {
                let Some(wall) = self.wall(value) else { return logger::error("discover", &format!("no wall for {screen}")) };
                self.deeds.open_wall(wall);
            }
            "hear" => match self.hear().await {
                Ok(()) => logger::info("discover", "PREVIEWS DRILL PASSED"),
                Err(wrong) => logger::error("discover", &format!("PREVIEWS DRILL FAILED: {wrong}")),
            },
            "search" | "find" => {
                self.search_for(words);
                wait(1_800).await;
            }
            "wantlist" => {
                if let Ok(number) = value.parse::<usize>() {
                    self.open_line(number);
                    wait(1_800).await;
                }
            }
            "artist" => {
                artist_page::push_artist_page(self.ui(), value);
                wait(4_000).await;
                self.show_lacking();
            }
            _ => {}
        }
        wait(1_200).await;
        if kind == "filters" {
            self.each(&self.sight(), &|widget| {
                if let Some(button) = widget.downcast_ref::<gtk::MenuButton>() {
                    button.popup();
                }
            });
            wait(500).await;
        }
        if let Ok(share) = share.parse::<f64>() {
            self.each(&self.sight(), &|widget| {
                if let Some(scroll) = widget.downcast_ref::<gtk::ScrolledWindow>() {
                    let adjustment = scroll.vadjustment();
                    adjustment.set_value((adjustment.upper() - adjustment.page_size()) * share);
                }
            });
        }
        wait(1_500).await;
        logger::info("discover", &format!("demo shows {screen}"));
    }

    /// Marks a wanted album as owned, undoes it, takes the mark off and undoes
    /// that, and leaves it marked with the toast in sight.
    fn own(&self, album: &Rc<Album>) -> Result<(), String> {
        let store = &self.deeds.discover.store;
        let stands = |wanted: Place, after: &str| {
            let place = store.standing(album);
            if place == wanted { Ok(()) } else { Err(format!("{place:?} and not {wanted:?} {after}")) }
        };
        self.deeds.want(album, true);
        let marked = store.own(album, true).ok_or("it was not written down")?;
        stands(Place::Held, "once marked")?;
        store.undo(&marked);
        stands(Place::Wanted, "once that was undone")?;
        store.own(album, true);
        let taken_back = store.own(album, false).ok_or("it was not taken back")?;
        stands(Place::None, "once taken back")?;
        store.undo(&taken_back);
        stands(Place::Held, "once that was undone too")?;
        self.deeds.own(album, true);
        stands(Place::Held, "at the end")
    }

    /// Plays an album's half minutes over the library's own music, leaves the page, works them from the player's controls as
    /// the desktop sees them, and gives the player back. Ends with one on.
    async fn hear(&self) -> Result<(), String> {
        let (core, previews) = (&self.ui().core, &self.deeds.discover.previews);
        let expect = |holds: bool, what: &str| if holds { Ok(()) } else { Err(what.to_string()) };
        let own = core.library.borrow().albums.first().cloned().ok_or("an empty library")?;
        core.play_album_key(&own.key(), false);
        wait(1_500).await;
        expect(core.player.is_playing(), "the library's own song does not play")?;
        let song = core.player.current_track().map(|track| track.title).unwrap_or_default();
        let album = self.album("").ok_or("no album to hear")?;
        self.deeds.open(&album);
        wait(1_500).await;
        self.deeds.hear(&album);
        wait(2_500).await;
        let first = previews.clip().ok_or("no preview is on")?;
        expect(previews.is_playing() && previews.position() > 0.5, "the preview does not run")?;
        expect(!core.player.is_playing(), "the queue plays under the preview")?;
        expect((previews.duration() - 30.0).abs() < 1.0, "the preview's length is not known")?;
        let _ = WidgetExt::activate_action(&self.ui().window, "win.show-page", Some(&"albums".to_variant()));
        wait(1_000).await;
        expect(previews.is_playing(), "leaving the page stopped the preview")?;
        expect(desktop("Metadata").await.contains(&first.title), "the desktop does not name the preview")?;
        expect(desktop("Metadata").await.contains("artUrl"), "the desktop has no cover of the preview")?;
        expect(desktop("PlaybackStatus").await.contains("Playing"), "the desktop does not see the preview play")?;
        core.toggle_play_pause();
        wait(500).await;
        let rested = previews.position();
        wait(500).await;
        expect(!previews.is_playing() && previews.position() == rested, "Pause does not hold the preview")?;
        expect(desktop("PlaybackStatus").await.contains("Paused"), "the desktop does not see the preview paused")?;
        core.toggle_play_pause();
        wait(700).await;
        expect(previews.position() > rested, "Play does not go on with the preview")?;
        core.skip_by(10.0);
        wait(500).await;
        expect(previews.position() > rested + 9.0, "the preview does not skip")?;
        core.next();
        wait(1_200).await;
        expect(previews.clip().is_some_and(|clip| clip != first), "Next does not take the next preview")?;
        core.previous();
        wait(1_200).await;
        expect(previews.clip().as_ref() == Some(&first), "Previous does not take the one before")?;
        previews.stop();
        wait(700).await;
        expect(!previews.is_on() && desktop("Metadata").await.contains(&song), "the player does not come back after the preview")?;
        core.toggle_play_pause();
        wait(700).await;
        expect(core.player.is_playing(), "the queue does not go on after the preview")?;
        self.deeds.hear(&album);
        wait(1_500).await;
        core.player.toggle_play_pause();
        wait(700).await;
        expect(!previews.is_on(), "the preview goes on under the queue")?;
        self.deeds.hear(&album);
        wait(1_500).await;
        expect(previews.is_playing(), "the preview does not come back on")
    }

    /// Scrolls an artist's page to the shelf of what the library lacks.
    fn show_lacking(&self) {
        self.each(&self.sight(), &|widget| {
            if !widget.has_css_class("discover-shelf") {
                return;
            }
            let Some(scroll) = widget.ancestor(gtk::ScrolledWindow::static_type()).and_downcast::<gtk::ScrolledWindow>() else { return };
            if let Some(bounds) = widget.compute_bounds(&scroll) {
                let adjustment = scroll.vadjustment();
                adjustment.set_value(adjustment.value() + f64::from(bounds.y()) - (adjustment.page_size() - f64::from(bounds.height())) / 2.0);
            }
        });
    }

    /// Presses one of the lines in front that lead somewhere.
    fn open_line(&self, number: usize) {
        let lines = RefCell::new(Vec::new());
        self.each(&self.sight(), &|widget| {
            if let Some(row) = widget.downcast_ref::<gtk::ListBoxRow>().filter(|row| row.is_activatable()) {
                lines.borrow_mut().push(row.clone());
            }
        });
        if let Some(row) = lines.take().get(number) {
            row.activate();
        }
    }

    /// Types words into the search box.
    fn search_for(&self, words: &str) {
        self.each(self.ui().window.upcast_ref(), &|widget| {
            if let Some(entry) = widget.downcast_ref::<gtk::SearchEntry>().filter(|entry| entry.has_css_class("flaccy-search")) {
                entry.set_text(words);
            }
        });
    }

    /// The page in front.
    fn sight(&self) -> gtk::Widget {
        self.ui().nav.visible_page().map_or_else(|| self.ui().nav.clone().upcast(), |page| page.upcast())
    }

    fn each(&self, widget: &gtk::Widget, act: &dyn Fn(&gtk::Widget)) {
        act(widget);
        let mut child = widget.first_child();
        while let Some(here) = child {
            if here.is_mapped() {
                self.each(&here, act);
            }
            child = here.next_sibling();
        }
    }

    /// The best known album of a title, or the day's album for an empty one.
    fn album(&self, title: &str) -> Option<Rc<Album>> {
        let store = &self.deeds.discover.store;
        let edition = store.edition()?;
        let world = &edition.world;
        if title.is_empty() {
            return store.pick().map(|pick| Rc::new(world.album(pick.album).clone()));
        }
        world.catalog.albums.iter().filter(|album| album.title.eq_ignore_ascii_case(title)).max_by_key(|album| album.popularity).map(|album| Rc::new(album.clone()))
    }

    fn wall(&self, value: &str) -> Option<Wall> {
        let store = &self.deeds.discover.store;
        let edition = store.edition()?;
        let world = &edition.world;
        let (what, which) = value.split_once(' ').unwrap_or((value, ""));
        match what {
            "" | "everything" => Some(Wall::Everything),
            "decade" => which.parse().ok().map(Wall::Decade),
            "prize" => which.parse().ok().map(Wall::Prize),
            "artist" => world.catalog.artists.iter().position(|artist| artist.name == which).map(Wall::Artist),
            key => Page::new(world, &store.person(), &store.today().day(), None, None).shelves.iter().find(|shelf| shelf.kind.key() == key).map(|shelf| Wall::Shelf(shelf.kind)),
        }
    }

    /// Writes the window into a picture, anything over it included.
    async fn shoot(&self, name: &str) {
        let Some(folder) = &self.folder else { return };
        for _ in 0..PATIENCE {
            if let Some(picture) = self.picture() {
                let written = picture.save_to_png(folder.join(format!("{name}.png")));
                return logger::info("discover", &format!("picture {name}: {written:?}"));
            }
            wait(50).await;
        }
        logger::error("discover", &format!("no picture of {name}"));
    }

    /// What the window shows and the popovers open over it, `None` between two frames, when it is waiting to be laid out
    /// again.
    fn picture(&self) -> Option<gtk::gdk::Texture> {
        let window = &self.ui().window;
        let snapshot = gtk::Snapshot::new();
        lay(window, &snapshot);
        self.each(window.upcast_ref(), &|widget| {
            let Some(popover) = widget.downcast_ref::<gtk::Popover>() else { return };
            let Some(place) = popover.surface().and_downcast::<gtk::gdk::Popup>() else { return };
            let (own, over) = (popover.surface_transform(), window.surface_transform());
            snapshot.save();
            snapshot.translate(&graphene::Point::new((f64::from(place.position_x()) + own.0 - over.0) as f32, (f64::from(place.position_y()) + own.1 - over.1) as f32));
            lay(popover, &snapshot);
            snapshot.restore();
        });
        Some(window.native()?.renderer()?.render_texture(snapshot.to_node()?, None))
    }
}

/// Paints a window or a popover as it stands.
fn lay(surface: &impl IsA<gtk::Widget>, snapshot: &gtk::Snapshot) {
    gtk::WidgetPaintable::new(Some(surface)).snapshot(snapshot, f64::from(surface.width()), f64::from(surface.height()));
}
