//! Get It: the places that sell or give an album, those that have a page for it
//! before those that are searched, and files before discs. Each opens in the
//! browser; Flaccy names no price and sells nothing.

use super::art::Art;
use super::canvas::Canvas;
use super::deeds::Deeds;
use super::ink::px;
use super::states::paragraph;
use crate::ui::artist_page::profile::open_url;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::discover::files::{self, File, Files};
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::copy;
use flaccy_shared::discover::details::StorePage;
use flaccy_shared::discover::person::Place;
use flaccy_shared::discover::stores::{offers, Gives, Offer};
use gtk::{gio, glib};
use std::cell::RefCell;
use std::rc::Rc;
use std::sync::Arc;

pub fn present(ui: &Rc<Ui>, album: &Rc<Album>) {
    let deeds = Deeds::new(ui);
    let body = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(18.0)).margin_top(px(4.0)).margin_bottom(px(20.0)).margin_start(px(18.0)).margin_end(px(18.0)).build();
    body.append(&head(&deeds, album));
    let places = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(px(18.0)).build();
    let elsewhere = adw::PreferencesGroup::new();
    body.append(&elsewhere);
    body.append(&places);
    let note = paragraph("discover-note");
    note.set_label(copy::OFFERS_NOTE);
    body.append(&note);
    let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).propagate_natural_height(true).child(&body).build();
    let toolbar = adw::ToolbarView::builder().content(&scroll).build();
    toolbar.add_top_bar(&adw::HeaderBar::new());
    elsewhere.set_visible(deeds.discover.store.standing(album) != Place::Owned);
    let dialog = adw::Dialog::builder().title(copy::GET_IT).content_width(px(420.0)).child(&toolbar).build();
    elsewhere.add(&own_row(&deeds, album, &dialog));
    let country = deeds.discover.store.country().to_string();
    let (own, of, shown) = (Rc::clone(ui), Rc::clone(album), RefCell::new(None));
    let show = move |pages: &[StorePage]| {
        let found = offers(&of.title, &of.credit, of.apple, &country, pages);
        if shown.borrow().as_ref() != Some(&found) {
            stand(&own, &places, &found);
            *shown.borrow_mut() = Some(found);
        }
    };
    show(&[]);
    dialog.present(Some(&ui.window));
    if album.is_only_apples() {
        return;
    }
    let (files, id, still_open) = (Arc::clone(&deeds.discover.files), album.id.clone(), dialog.downgrade());
    glib::spawn_future_local(async move {
        let (own, of) = (Arc::clone(&files), id.clone());
        if let Ok(Some(pages)) = gio::spawn_blocking(move || kept(&own, &of)).await {
            show(&pages);
        }
        if still_open.upgrade().is_none() {
            return;
        }
        if let Ok(Some(pages)) = gio::spawn_blocking(move || renewed(&files, &id)).await {
            show(&pages);
        }
    });
}

/// The album's own pages at the stores as they are kept, and as the server
/// knows them now. Both block.
fn kept(files: &Files, id: &str) -> Option<Vec<StorePage>> {
    Some(files::details(id, &files.kept(&File::of_album(id))?)?.stores)
}

fn renewed(files: &Files, id: &str) -> Option<Vec<StorePage>> {
    Some(files::details(id, &files.renewed(&File::of_album(id)).ok()??)?.stores)
}

fn head(deeds: &Rc<Deeds>, album: &Rc<Album>) -> gtk::Box {
    let cover = Canvas::default();
    cover.show_cover(&Art::new(Rc::clone(album)), &deeds.discover.covers, px(52.0), 8.0, None);
    cover.set_valign(gtk::Align::Center);
    let names = gtk::Box::builder().orientation(gtk::Orientation::Vertical).valign(gtk::Align::Center).hexpand(true).spacing(px(2.0)).build();
    for (words, class) in [(&album.title, "heading"), (&album.credit, "dim-label")] {
        let label = paragraph(class);
        label.set_label(words);
        label.set_lines(2);
        label.set_ellipsize(gtk::pango::EllipsizeMode::End);
        names.append(&label);
    }
    let head = gtk::Box::builder().spacing(px(12.0)).build();
    head.append(&cover);
    head.append(&names);
    head
}

fn stand(ui: &Rc<Ui>, places: &gtk::Box, found: &[Offer]) {
    while let Some(old) = places.first_child() {
        places.remove(&old);
    }
    for (name, are_discs) in [("Files to Keep", false), ("CDs and Vinyl", true)] {
        let group = adw::PreferencesGroup::builder().title(name).build();
        let mut offers = found.iter().filter(|offer| (offer.store.gives == Gives::Discs) == are_discs).peekable();
        if offers.peek().is_none() {
            continue;
        }
        offers.for_each(|offer| group.add(&row(ui, offer)));
        places.append(&group);
    }
}

/// The way to say that nothing has to be got, for an album that is on a disc or
/// somewhere else the library does not see.
fn own_row(deeds: &Rc<Deeds>, album: &Rc<Album>, dialog: &adw::Dialog) -> adw::ActionRow {
    let is_held = deeds.discover.store.standing(album) == Place::Held;
    let row = adw::ActionRow::builder().title(copy::own(is_held)).subtitle(if is_held { copy::YOU_OWN_THIS } else { copy::OWN_LINE }).activatable(true).build();
    row.add_prefix(&gtk::Image::from_icon_name(if is_held { "flaccy-close-symbolic" } else { "flaccy-check-symbolic" }));
    let (deeds, album, dialog) = (Rc::clone(deeds), Rc::clone(album), dialog.downgrade());
    row.connect_activated(move |_| {
        deeds.own(&album, !is_held);
        if let Some(dialog) = dialog.upgrade() {
            dialog.close();
        }
    });
    row
}

/// A place that sells or gives the album, with what one gets there and whether
/// it is searched for.
fn row(ui: &Rc<Ui>, offer: &Offer) -> adw::ActionRow {
    let row = adw::ActionRow::builder().title(offer.store.name).subtitle(copy::line_of_offer(offer)).activatable(true).build();
    row.add_prefix(&gtk::Image::from_icon_name(match offer.store.gives {
        Gives::Lossless | Gives::Free => "flaccy-sound-symbolic",
        Gives::Compressed => "flaccy-song-symbolic",
        Gives::Discs => "flaccy-disc-symbolic",
    }));
    row.add_suffix(&gtk::Image::from_icon_name(if offer.is_exact { "adw-external-link-symbolic" } else { "flaccy-search-symbolic" }));
    let (ui, url) = (Rc::clone(ui), offer.url.clone());
    row.connect_activated(move |_| open_url(&ui, &url));
    row
}
