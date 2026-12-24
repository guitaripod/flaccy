use adw::prelude::*;
use flaccy_shared::load_progress::group_digits;
use gtk::pango;

/// One entry of a chart: its place, what it is called with the artist under
/// it, and how often it was played. A song and its artist on one line lost the
/// artist in a column a third of the page wide.
pub fn ranked_row(place: usize, title: &str, artist: &str, plays: i64) -> gtk::Box {
    let row = gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(10)
        .build();
    let rank = gtk::Label::builder()
        .label(place.to_string())
        .width_chars(2)
        .xalign(1.0)
        .build();
    rank.add_css_class("top-list-rank");
    row.append(&rank);
    let words = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .hexpand(true)
        .valign(gtk::Align::Center)
        .build();
    words.append(&name(title));
    if !artist.is_empty() {
        let artist = name(artist);
        artist.add_css_class("dim");
        artist.add_css_class("caption");
        words.append(&artist);
    }
    row.append(&words);
    let count = gtk::Label::new(Some(&group_digits(usize::try_from(plays).unwrap_or(0))));
    count.add_css_class("duration-label");
    row.append(&count);
    row
}

/// A name on one line, whole in its tooltip where the line is too short for it.
fn name(text: &str) -> gtk::Label {
    gtk::Label::builder()
        .label(text)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .tooltip_text(text)
        .build()
}
