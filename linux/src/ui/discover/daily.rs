//! Today's album where it stands on Home: Discover's own card lying low, and
//! until one is picked the way to Discover. It was picked on this computer days
//! ahead, so Home shows it at once and without the catalogue.

use super::art;
use super::deeds::Deeds;
use super::ink::px;
use super::states::paragraph;
use super::today::{Pose, TodayCard};
use crate::discover::{Ask, Look};
use crate::events::AppEvent;
use crate::ui::Ui;
use flaccy_shared::discover::board::WIDEST_COVER;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::details::AlbumDetails;
use flaccy_shared::discover::leaf::Leaf;
use flaccy_shared::discover::person::Place;
use flaccy_shared::discover::words::TodayWords;
use gtk::prelude::*;
use gtk::{gio, glib};
use std::cell::RefCell;
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

/// How long the card may be off the screen before what it plays stops. Home
/// takes it off and puts it back whenever something else on the page changes.
const LEAVING: Duration = Duration::from_millis(400);

pub struct Daily {
    deeds: Rc<Deeds>,
    root: gtk::Box,
    card: TodayCard,
    invitation: gtk::Button,
    shown: RefCell<Option<(Leaf, Place)>>,
    /// What is known of the album beyond its leaf.
    details: RefCell<Option<AlbumDetails>>,
    /// What is asked for its colours.
    washed: RefCell<Option<Ask>>,
}

impl Daily {
    pub fn new(ui: &Rc<Ui>) -> Rc<Self> {
        let deeds = Deeds::new(ui);
        let (card, invitation) = (TodayCard::new(&deeds), invitation(ui));
        card.set_pose(Pose::Low);
        card.set_hexpand(true);
        let root = gtk::Box::builder().build();
        root.append(&card);
        root.append(&invitation);
        let daily = Rc::new(Self { deeds, root, card, invitation, shown: RefCell::default(), details: RefCell::default(), washed: RefCell::default() });
        daily.listen();
        daily
    }

    pub fn widget(&self) -> &gtk::Box {
        &self.root
    }

    fn listen(self: &Rc<Self>) {
        let daily = Rc::downgrade(self);
        self.deeds.ui.core.hub.subscribe_widget(&self.root, move |_, event| {
            if let (AppEvent::PreviewChanged, Some(daily)) = (event, daily.upgrade()) {
                if let Some((_, place)) = &*daily.shown.borrow() {
                    daily.card.follow_preview(*place);
                }
            }
        });
        let daily = Rc::downgrade(self);
        self.root.connect_unmap(move |_| {
            let daily = daily.clone();
            glib::timeout_add_local_once(LEAVING, move || {
                if let Some(daily) = daily.upgrade().filter(|daily| !daily.root.is_mapped()) {
                    daily.hush();
                }
            });
        });
    }

    /// Stops what the card plays, once Home is left.
    fn hush(&self) {
        let shown = self.shown.borrow();
        let previews = &self.deeds.discover.previews;
        if shown.as_ref().is_some_and(|(leaf, _)| previews.is_of(&leaf.album)) {
            previews.stop();
        }
    }

    /// Shows the album of the day and where it stands with the person, or the
    /// way to Discover while there is none.
    pub fn show(self: &Rc<Self>, today: Option<&(Leaf, Place)>) {
        self.card.set_visible(today.is_some());
        self.invitation.set_visible(today.is_none());
        let was = self.shown.replace(today.cloned()).map(|(leaf, _)| leaf.album);
        if let Some((leaf, _)) = today.filter(|(leaf, _)| was.as_ref() != Some(&leaf.album)) {
            self.details.take();
            self.read(leaf);
        }
        self.render();
    }

    fn render(&self) {
        if let Some((leaf, place)) = &*self.shown.borrow() {
            self.card.show(&Rc::new(leaf.as_album()), TodayWords::of(leaf, self.details.borrow().as_ref(), *place), *place);
        }
    }

    /// Reads how the album's story begins and takes its cover's colours for
    /// the card's ground.
    fn read(self: &Rc<Self>, leaf: &Leaf) {
        let card = self.card.downgrade();
        self.card.set_wash(None);
        *self.washed.borrow_mut() = Some(self.deeds.discover.covers.ask(&leaf.art, Look::Wash, move |wash| {
            if let Some(card) = card.upgrade() {
                card.set_wash(Some(wash.clone()));
            }
        }));
        let (daily, files, id) = (Rc::downgrade(self), Arc::clone(&self.deeds.discover.files), leaf.album.clone());
        glib::spawn_future_local(async move {
            let of = id.clone();
            let found = gio::spawn_blocking(move || super::album::details(&files, &of)).await;
            let (Some(daily), Ok(Some(found))) = (daily.upgrade(), found) else { return };
            if daily.shown.borrow().as_ref().is_some_and(|(leaf, _)| leaf.album == id) {
                *daily.details.borrow_mut() = Some(found);
                daily.render();
            }
        });
    }
}

/// What stands on Home until the first album is picked: what Discover is for,
/// and the way there.
fn invitation(ui: &Rc<Ui>) -> gtk::Button {
    let symbol = gtk::Image::builder().icon_name("flaccy-discover-symbolic").pixel_size(px(24.0)).css_classes(["discover-symbol"]).valign(gtk::Align::Center).build();
    symbol.set_size_request(px(52.0), px(52.0));
    let (title, detail) = (paragraph("discover-chapter"), paragraph("discover-detail"));
    title.set_label(copy::CLAIM);
    detail.set_label(copy::INVITATION);
    let words = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(2.0)).hexpand(true).valign(gtk::Align::Center).build();
    words.append(&title);
    words.append(&detail);
    let content = gtk::Box::builder().spacing(px(16.0)).build();
    content.append(&symbol);
    content.append(&words);
    content.append(&gtk::Image::builder().icon_name("flaccy-chevron-right-symbolic").css_classes(["discover-mark"]).build());
    let invitation = gtk::Button::builder().child(&content).hexpand(true).css_classes(["card", "discover-invitation"]).build();
    let ui = Rc::clone(ui);
    invitation.connect_clicked(move |_| show(&ui));
    invitation
}

/// Has the albums of the days to come picked, and their covers brought in as
/// wide as the card shows them.
pub fn stock(ui: &Ui) {
    ui.core.discover().store.stock_home(art::pixels(px(WIDEST_COVER)));
}

/// Opens Discover from anywhere in the window.
pub fn show(ui: &Rc<Ui>) {
    let _ = WidgetExt::activate_action(&ui.window, "win.show-page", Some(&"discover".to_variant()));
}
