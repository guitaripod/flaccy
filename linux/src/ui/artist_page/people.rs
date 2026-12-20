//! The people around the artist: similar artists the library holds, as round
//! portraits that open their pages, and the About card with the story, the
//! facts (born or formed, where, genres, reach on Last.fm) and the links.

use crate::ui::{context, home_parts};
use adw::prelude::*;
use gtk::{gdk, pango};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

const PORTRAIT: i32 = 136;
const ABOUT_PHOTO: i32 = 220;
/// The biography folds to this many lines, behind Read More when it runs
/// longer.
const FOLDED_BIO_LINES: i32 = 5;

pub struct SimilarRow {
    pub widget: gtk::Box,
    avatars: RefCell<HashMap<String, adw::Avatar>>,
}

impl SimilarRow {
    pub fn new(
        artist: &str,
        names: &[(String, usize)],
        page: &gtk::ScrolledWindow,
        open: Rc<dyn Fn(&str)>,
    ) -> Option<Self> {
        if names.is_empty() {
            return None;
        }
        let widget = gtk::Box::new(gtk::Orientation::Vertical, 12);
        widget.append(&super::discography::section_heading("Fans Also Like"));
        let caption = gtk::Label::builder()
            .label(format!("Artists in your library that listeners of {artist} play"))
            .xalign(0.0)
            .wrap(true)
            .build();
        caption.add_css_class("dim");
        caption.add_css_class("caption");
        widget.append(&caption);
        let mut avatars = HashMap::new();
        let tiles: Vec<gtk::Widget> = names
            .iter()
            .map(|(name, albums)| {
                let avatar = adw::Avatar::new(PORTRAIT, Some(name), true);
                avatar.add_css_class("artist-portrait");
                avatars.insert(name.clone(), avatar.clone());
                portrait_tile(name, *albums, &avatar, Rc::clone(&open))
            })
            .collect();
        widget.append(&home_parts::shelf(tiles, page));
        Some(Self {
            widget,
            avatars: RefCell::new(avatars),
        })
    }

    pub fn set_photo(&self, name: &str, texture: &gdk::Texture) {
        if let Some(avatar) = self.avatars.borrow().get(name) {
            avatar.set_custom_image(Some(texture));
        }
    }
}

fn portrait_tile(
    name: &str,
    albums: usize,
    avatar: &adw::Avatar,
    open: Rc<dyn Fn(&str)>,
) -> gtk::Widget {
    let column = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(4)
        .width_request(PORTRAIT + 16)
        .build();
    column.append(avatar);
    let title = gtk::Label::builder()
        .label(name)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(14)
        .margin_top(8)
        .build();
    title.add_css_class("home-tile-title");
    column.append(&title);
    let subtitle = gtk::Label::new(Some(&match albums {
        0 => "Artist".to_string(),
        1 => "1 album".to_string(),
        count => format!("{count} albums"),
    }));
    subtitle.add_css_class("dim");
    subtitle.add_css_class("caption");
    column.append(&subtitle);
    let button = gtk::Button::builder().child(&column).build();
    button.add_css_class("flat");
    button.add_css_class("artist-portrait-tile");
    button.set_tooltip_text(Some(name));
    button.update_property(&[gtk::accessible::Property::Label(name)]);
    {
        let name = name.to_string();
        button.connect_clicked(move |_| open(&name));
    }
    context::attach_artist_context_menu(&button, name.to_string());
    button.upcast()
}

/// Holds `picture` at `side` square: a picture asks for its texture's own
/// size, which for a photo is a thousand points.
fn pinned(picture: &gtk::Picture, side: i32) -> adw::Clamp {
    let tall = adw::Clamp::builder()
        .orientation(gtk::Orientation::Vertical)
        .maximum_size(side)
        .tightening_threshold(side)
        .child(picture)
        .build();
    adw::Clamp::builder()
        .maximum_size(side)
        .tightening_threshold(side)
        .child(&tall)
        .hexpand(false)
        .valign(gtk::Align::Start)
        .visible(false)
        .build()
}

/// "4.1M", "312K", "980".
pub fn compact(value: u64) -> String {
    let scaled = |divisor: f64, unit: &str| {
        let value = value as f64 / divisor;
        if value >= 100.0 {
            format!("{}{unit}", value.floor() as u64)
        } else {
            let text = format!("{:.1}", (value * 10.0).floor() / 10.0);
            format!("{}{unit}", text.trim_end_matches(".0"))
        }
    };
    match value {
        0..=999 => value.to_string(),
        1_000..=999_999 => scaled(1_000.0, "K"),
        1_000_000..=999_999_999 => scaled(1_000_000.0, "M"),
        _ => scaled(1_000_000_000.0, "B"),
    }
}

/// The story up to its first blank line: a Wikipedia lead runs to several
/// paragraphs, and only the first shows until Read More.
fn first_paragraph(text: &str) -> &str {
    text.split("\n\n").next().unwrap_or(text).trim_end()
}

pub struct About {
    pub widget: gtk::Box,
    photo: gtk::Picture,
    photo_host: adw::Clamp,
    bio_box: gtk::Box,
    facts_slot: gtk::Box,
    links_slot: gtk::Box,
    open: Rc<dyn Fn(&str)>,
}

impl About {
    pub fn new(bio: Option<&str>, open: Rc<dyn Fn(&str)>) -> Rc<Self> {
        let widget = gtk::Box::new(gtk::Orientation::Horizontal, 28);
        widget.add_css_class("artist-card");
        widget.add_css_class("artist-about");
        let photo = gtk::Picture::builder()
            .width_request(ABOUT_PHOTO)
            .height_request(ABOUT_PHOTO)
            .content_fit(gtk::ContentFit::Cover)
            .build();
        photo.set_overflow(gtk::Overflow::Hidden);
        photo.add_css_class("artist-about-photo");
        let photo_host = pinned(&photo, ABOUT_PHOTO);
        widget.append(&photo_host);

        let column = gtk::Box::builder()
            .orientation(gtk::Orientation::Vertical)
            .spacing(10)
            .hexpand(true)
            .valign(gtk::Align::Center)
            .build();
        column.append(&super::discography::section_heading("About"));
        let bio_box = gtk::Box::new(gtk::Orientation::Vertical, 4);
        column.append(&bio_box);
        let facts_slot = gtk::Box::new(gtk::Orientation::Vertical, 0);
        facts_slot.set_margin_top(8);
        column.append(&facts_slot);
        let links_slot = gtk::Box::new(gtk::Orientation::Vertical, 0);
        links_slot.set_margin_top(6);
        column.append(&links_slot);
        widget.append(&column);
        {
            let (photo, host) = (photo.downgrade(), photo_host.downgrade());
            crate::ui::resize::watch_width(&widget, move |width, _| {
                if let (Some(photo), Some(host)) = (photo.upgrade(), host.upgrade()) {
                    host.set_visible(width >= 640 && photo.paintable().is_some());
                }
            });
        }
        let about = Rc::new(Self {
            widget,
            photo,
            photo_host,
            bio_box,
            facts_slot,
            links_slot,
            open,
        });
        about.set_bio(bio, &[]);
        about
    }

    /// The story, folded behind Read More when it runs long, and the page it
    /// came from as `(name, address)`.
    pub fn set_bio(&self, bio: Option<&str>, links: &[(&str, &str, &str)]) {
        while let Some(child) = self.bio_box.first_child() {
            self.bio_box.remove(&child);
        }
        let Some(bio) = bio.map(str::trim).filter(|bio| !bio.is_empty()) else {
            self.refresh_visibility();
            return;
        };
        let opening = first_paragraph(bio).to_string();
        let more_paragraphs = opening.len() < bio.len();
        let label = gtk::Label::builder()
            .label(&opening)
            .xalign(0.0)
            .wrap(true)
            .wrap_mode(pango::WrapMode::WordChar)
            .selectable(false)
            .build();
        label.add_css_class("artist-about-bio");
        self.bio_box.append(&label);
        label.set_lines(FOLDED_BIO_LINES);
        label.set_ellipsize(pango::EllipsizeMode::End);
        let toggle = gtk::Button::with_label("Read More");
        toggle.add_css_class("flat");
        toggle.add_css_class("artist-link");
        toggle.set_halign(gtk::Align::Start);
        toggle.set_visible(false);
        {
            let label = label.downgrade();
            let (full, opening) = (bio.to_string(), opening.clone());
            toggle.connect_clicked(move |toggle| {
                let Some(label) = label.upgrade() else { return };
                let folded = label.lines() > 0;
                label.set_label(if folded { &full } else { &opening });
                label.set_lines(if folded { -1 } else { FOLDED_BIO_LINES });
                label.set_ellipsize(if folded {
                    pango::EllipsizeMode::None
                } else {
                    pango::EllipsizeMode::End
                });
                toggle.set_label(if folded { "Read Less" } else { "Read More" });
            });
        }
        {
            let (label_weak, toggle) = (label.downgrade(), toggle.downgrade());
            crate::ui::resize::watch_width(&label, move |_, _| {
                let (Some(label), Some(toggle)) = (label_weak.upgrade(), toggle.upgrade()) else {
                    return;
                };
                let folded = label.lines() > 0;
                toggle.set_visible(!folded || more_paragraphs || label.layout().is_ellipsized());
            });
        }
        let footer = gtk::Box::new(gtk::Orientation::Horizontal, 12);
        footer.append(&toggle);
        let pages = gtk::Box::builder()
            .spacing(4)
            .hexpand(true)
            .halign(gtk::Align::End)
            .build();
        for (name, url, icon) in links {
            let content = adw::ButtonContent::builder().label(*name).icon_name(*icon).build();
            let button = gtk::Button::builder().child(&content).build();
            button.add_css_class("flat");
            button.add_css_class("artist-link");
            button.set_tooltip_text(Some(url));
            let (open, url) = (Rc::clone(&self.open), url.to_string());
            button.connect_clicked(move |_| open(&url));
            pages.append(&button);
        }
        footer.append(&pages);
        self.bio_box.append(&footer);
        self.refresh_visibility();
    }

    /// The facts grid and the links row, either left out when there is nothing.
    pub fn set_details(&self, facts: Option<gtk::Widget>, links: Option<gtk::Widget>) {
        for (slot, child) in [(&self.facts_slot, facts), (&self.links_slot, links)] {
            while let Some(old) = slot.first_child() {
                slot.remove(&old);
            }
            if let Some(child) = child {
                slot.append(&child);
            }
            slot.set_visible(slot.first_child().is_some());
        }
        self.refresh_visibility();
    }

    pub fn set_photo(&self, texture: &gdk::Texture) {
        self.photo.set_paintable(Some(texture));
        self.photo_host
            .set_visible(self.widget.width() == 0 || self.widget.width() >= 640);
    }

    fn refresh_visibility(&self) {
        let has_words = self.bio_box.first_child().is_some()
            || self.facts_slot.first_child().is_some()
            || self.links_slot.first_child().is_some();
        self.widget.set_visible(has_words);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folded_story_shows_its_first_paragraph() {
        assert_eq!(first_paragraph("One.\n\nTwo.\n\nThree."), "One.");
        assert_eq!(first_paragraph("Only one."), "Only one.");
    }

    #[test]
    fn counts_read_compactly_without_rounding_up() {
        assert_eq!(compact(980), "980");
        assert_eq!(compact(1_000), "1K");
        assert_eq!(compact(1_250), "1.2K");
        assert_eq!(compact(312_499), "312K");
        assert_eq!(compact(4_199_999), "4.1M");
        assert_eq!(compact(182_345_678), "182M");
        assert_eq!(compact(2_000_000_000), "2B");
    }
}
