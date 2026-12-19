use crate::events::AppEvent;
use crate::ui::Ui;
use adw::prelude::*;
use gtk::gio;
use std::rc::Rc;

/// The window action that puts the search results for everything in front of
/// the page the search box is filtering.
pub const SEARCH_EVERYTHING: &str = "win.search-everything";

/// Lays `content`, a page's filtered list, under a notice that shows while the
/// search box holds a query and `shown` has nothing left, so a page the
/// search empties says so and offers the results for everything instead of
/// standing blank.
pub fn overlay(
    ui: &Rc<Ui>,
    content: &impl IsA<gtk::Widget>,
    shown: &impl IsA<gio::ListModel>,
    plural: &'static str,
) -> gtk::Widget {
    let notice = adw::StatusPage::builder()
        .icon_name("flaccy-search-symbolic")
        .title(title(plural))
        .child(&search_everything_button())
        .valign(gtk::Align::Center)
        .vexpand(true)
        .visible(false)
        .build();
    notice.add_css_class("compact");

    let overlay = gtk::Overlay::builder().child(content).build();
    overlay.add_overlay(&notice);

    let refresh: Rc<dyn Fn()> = {
        let ui = Rc::clone(ui);
        let shown = shown.as_ref().clone();
        let notice = notice.clone();
        Rc::new(move || {
            let query = ui.query.borrow().trim().to_string();
            let empty = !query.is_empty() && shown.n_items() == 0;
            if empty {
                notice.set_description(Some(&description(&query)));
            }
            notice.set_visible(empty);
        })
    };
    {
        let refresh = Rc::clone(&refresh);
        shown.connect_items_changed(move |_, _, _, _| refresh());
    }
    ui.core.hub.subscribe_widget(&overlay, move |_, event| {
        if matches!(event, AppEvent::SearchChanged(_)) {
            refresh();
        }
    });
    overlay.upcast()
}

/// The button under a search that emptied a page, which opens the results
/// for everything instead.
pub fn search_everything_button() -> gtk::Button {
    let button = gtk::Button::builder()
        .label("Search Everything")
        .action_name(SEARCH_EVERYTHING)
        .halign(gtk::Align::Center)
        .build();
    button.add_css_class("pill");
    button.add_css_class("suggested-action");
    button
}

/// The notice's title for a page of `plural`.
fn title(plural: &str) -> String {
    format!("No {plural} Match")
}

/// The notice's line under the title, quoting the query.
fn description(query: &str) -> String {
    format!("Nothing here matches \u{201c}{query}\u{201d}.")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_notice_names_the_page_and_quotes_the_query() {
        assert_eq!(title("Genres"), "No Genres Match");
        assert_eq!(description("stoney"), "Nothing here matches \u{201c}stoney\u{201d}.");
    }
}
