//! Discover on Linux: the music a person does not have yet, picked on this
//! computer from what they play. The catalogue and the picking are in
//! `crate::discover` and `flaccy_shared::discover`; these are its pages, laid
//! out by the same rules as the Mac's (`flaccy_shared::discover::board`) so a
//! big window shows more at once. The design is `docs/DISCOVER.md`.

mod album;
mod art;
mod buttons;
mod canvas;
mod chips;
mod daily;
mod deeds;
mod demo;
mod faces;
mod filters;
mod front;
mod header;
mod hung;
mod ink;
mod lacking;
mod list;
mod marks;
mod offers;
mod parts;
mod scene;
mod search;
mod shelf;
mod states;
mod strip;
mod tile;
mod tiled;
mod titled;
mod today;
mod touch;
mod tracks;
mod wall;
mod wash;

pub use daily::{show, stock, Daily};
pub use deeds::{Deeds, Leads};
pub use front::build;
pub use lacking::Lacking;
pub use states::cite;

use crate::app::AppCore;
use crate::discover::Marked;
use crate::ui::{leave_now_playing, toasts, Ui};
use adw::prelude::*;
use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::copy;
use std::rc::Rc;

/// Opens the page of an album of Discover's from anywhere in the window, unless it is the one that is seen.
pub fn open(ui: &Rc<Ui>, album: &Rc<Album>) {
    let is_seen = ui.nav.visible_page().is_some_and(|page| page.widget_name() == album::page_name(album));
    if is_seen {
        return leave_now_playing(ui);
    }
    album::push(ui, album);
}

/// The toast after an album is said no to, with the way back.
pub fn dismissed_toast(core: &Rc<AppCore>, id: &str, title: &str) -> adw::Toast {
    let (core, id) = (Rc::clone(core), id.to_string());
    undoable(&copy::dismissed(title), move || core.discover().store.dismiss(&id, false))
}

/// The toast after an album is marked as owned or no longer is, with the way
/// back.
pub fn marked_toast(core: &Rc<AppCore>, marked: &Marked) -> adw::Toast {
    let (core, own) = (Rc::clone(core), marked.clone());
    undoable(&copy::marked(&marked.album.title, marked.is_held), move || {
        if !core.discover().store.undo(&own) {
            core.toast(copy::WANTLIST_NOT_SAVED);
        }
    })
}

fn undoable(words: &str, undo: impl Fn() + 'static) -> adw::Toast {
    let toast = toasts::toast(words);
    toast.set_button_label(Some("Undo"));
    toast.set_timeout(10);
    toast.connect_button_clicked(move |_| undo());
    toast
}
