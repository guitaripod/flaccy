//! The two places the words in the search box are looked for: the library, and
//! Discover, which has the music that is not in it. A switch offers both for
//! as long as there are words in the box: beside it, or on a line of its own
//! under a header with no room for it.

use crate::events::AppEvent;
use crate::ui::{no_matches, resize, ui_scale, Ui};
use adw::prelude::*;
use std::cell::Cell;
use std::rc::Rc;

/// Goes to the page of the name it is given with the words in the search box,
/// which are then looked for there.
pub const SEARCH_PAGE: &str = "win.search-page";

const LIBRARY: &str = "library";
const DISCOVER: &str = "discover";
/// The narrowest window whose header has room for the switch.
const ROOM: f64 = 940.0;

/// Puts the switch into `header`, or under it into `bars`. `pages` is what
/// stands behind the sidebar.
pub fn install(ui: &Rc<Ui>, header: &adw::HeaderBar, bars: &adw::ToolbarView, pages: &gtk::Stack) {
    let switch = adw::ToggleGroup::builder().valign(gtk::Align::Center).halign(gtk::Align::Center).homogeneous(true).build();
    for (name, label) in [(LIBRARY, "Library"), (DISCOVER, "Discover")] {
        switch.add(adw::Toggle::builder().name(name).label(label).build());
    }
    let beside = adw::Bin::new();
    let under = adw::Bin::builder().margin_bottom(8).build();
    header.pack_end(&beside);
    bars.add_top_bar(&under);

    let is_following = Rc::new(Cell::new(false));
    let show: Rc<dyn Fn()> = {
        let (ui, pages, switch, is_following) = (Rc::clone(ui), pages.clone(), switch.clone(), Rc::clone(&is_following));
        let (beside, under) = (beside.clone(), under.clone());
        Rc::new(move || {
            let is_searching = !ui.query.borrow().trim().is_empty();
            let home = if f64::from(ui.window.width()) >= ROOM * ui_scale::current() { &beside } else { &under };
            if switch.parent().as_ref() != Some(home.upcast_ref()) {
                beside.set_child(gtk::Widget::NONE);
                under.set_child(gtk::Widget::NONE);
                home.set_child(Some(&switch));
            }
            beside.set_visible(is_searching && home == &beside);
            under.set_visible(is_searching && home == &under);
            is_following.set(true);
            switch.set_active_name(Some(if pages.visible_child_name().as_deref() == Some(DISCOVER) { DISCOVER } else { LIBRARY }));
            is_following.set(false);
        })
    };
    show();
    {
        let show = Rc::clone(&show);
        ui.core.hub.subscribe_widget(bars, move |_, event| {
            if matches!(event, AppEvent::SearchChanged(_)) {
                show();
            }
        });
    }
    {
        let show = Rc::clone(&show);
        pages.connect_visible_child_name_notify(move |_| show());
    }
    resize::watch_width(&ui.window, move |_, _| show());
    let window = ui.window.downgrade();
    switch.connect_active_name_notify(move |switch| {
        let (Some(window), false) = (window.upgrade(), is_following.get()) else { return };
        let _ = if switch.active_name().as_deref() == Some(DISCOVER) {
            WidgetExt::activate_action(&window, SEARCH_PAGE, Some(&DISCOVER.to_variant()))
        } else {
            WidgetExt::activate_action(&window, no_matches::SEARCH_EVERYTHING, None)
        };
    });
}

/// The button under a search the library has nothing for.
pub fn search_discover_button() -> gtk::Button {
    let button = gtk::Button::builder().label("Search Discover").halign(gtk::Align::Center).css_classes(["pill", "suggested-action"]).build();
    button.set_action_name(Some(SEARCH_PAGE));
    button.set_action_target_value(Some(&DISCOVER.to_variant()));
    button
}
