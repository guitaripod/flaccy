//! The artist's records: the two featured beside the songs (the latest release
//! and the one the person plays most), the discography newest first with a
//! chip per kind of release, and the records they appear on.

use crate::home_data::hi_res_badge;
use crate::library::{Album, Library};
use crate::ui::home_parts::{self, TileWords};
use crate::ui::{albums, context, Ui};
use adw::prelude::*;
use flaccy_shared::load_progress::group_digits;
use gtk::pango;
use std::rc::Rc;

pub const TILE_SIDE: i32 = 168;
const FEATURE_COVER: i32 = 112;

pub use flaccy_shared::artist::discography::ReleaseKind;
use flaccy_shared::artist::discography::{self as rules, Release, Shelf};

pub fn kind_label(kind: ReleaseKind) -> &'static str {
    match kind {
        ReleaseKind::Album => "Album",
        ReleaseKind::Ep => "EP",
        ReleaseKind::Single => "Single",
        ReleaseKind::Live => "Live",
        ReleaseKind::Compilation => "Compilation",
    }
}

fn shelf_label(shelf: Shelf) -> &'static str {
    match shelf {
        Shelf::All => "All",
        Shelf::Albums => "Albums",
        Shelf::SinglesAndEps => "Singles & EPs",
        Shelf::Live => "Live",
        Shelf::Compilations => "Compilations",
    }
}

pub fn album_kind(album: &Album) -> ReleaseKind {
    let lengths: Vec<f64> = album.tracks.iter().map(|track| track.duration).collect();
    rules::release_kind(&album.title, &lengths)
}

pub fn year_of(album: &Album) -> Option<i32> {
    rules::year_of(album.year.as_deref())
}

/// How often the person has played a record, from its songs' play counts.
pub fn album_plays(album: &Album) -> i64 {
    album.tracks.iter().map(|track| track.play_count.max(0)).sum()
}

/// The library's records at `positions` as the shared rules weigh them.
fn releases(library: &Library, positions: &[usize]) -> Vec<Release> {
    positions
        .iter()
        .map(|&index| {
            let album = &library.albums[index];
            Release {
                title: album.title.clone(),
                year_tag: album.year.clone(),
                latest_added: album.tracks.iter().map(|track| track.date_added).max().unwrap_or(0),
                plays: album_plays(album),
            }
        })
        .collect()
}

/// Newest first; undated records last, by title.
pub fn newest_first(library: &Library, positions: &[usize]) -> Vec<usize> {
    rules::newest_first(&releases(library, positions))
        .into_iter()
        .map(|order| positions[order])
        .collect()
}

/// The newest dated release, then the one the person plays most when that is
/// another record and has been played at all.
pub fn featured(library: &Library, credited: &[usize]) -> (Option<usize>, Option<usize>) {
    let (latest, favourite) = rules::featured(&releases(library, credited));
    (latest.map(|i| credited[i]), favourite.map(|i| credited[i]))
}

/// What the hero says the library holds: albums, releases, or the records the
/// artist only appears on.
pub fn release_count(library: &Library, credited: &[usize], appears_on: usize) -> rules::ReleaseCount {
    let kinds: Vec<ReleaseKind> = credited.iter().map(|&index| album_kind(&library.albums[index])).collect();
    rules::release_count(&kinds, appears_on)
}

fn subtitle(album: &Album, kind: ReleaseKind) -> String {
    match year_of(album) {
        Some(year) => format!("{year}  ·  {}", kind_label(kind)),
        None => kind_label(kind).to_string(),
    }
}

pub(crate) fn release_tile(ui: &Rc<Ui>, album: &Album, subtitle: &str) -> gtk::FlowBoxChild {
    let badge = hi_res_badge(album);
    let key = album.key();
    let tile = home_parts::tile(
        ui,
        &crate::home_data::Cover::Album((album.title.clone(), album.artist.clone())),
        TILE_SIDE,
        TileWords {
            title: &album.title,
            subtitle,
            subtitle_lines: 1,
            badge: badge.as_deref(),
        },
        {
            let (ui, album) = (Rc::clone(ui), album.clone());
            move || albums::push_album_detail(&ui, &album)
        },
        {
            let (ui, key) = (Rc::clone(ui), key.clone());
            move || ui.core.play_album_key(&key, false)
        },
    );
    context::attach_album_context_menu(&tile, &ui.core, key);
    let child = gtk::FlowBoxChild::builder().child(&tile).focusable(false).build();
    child.add_css_class("artist-release");
    child
}

pub(crate) fn release_grid() -> gtk::FlowBox {
    gtk::FlowBox::builder()
        .selection_mode(gtk::SelectionMode::None)
        .homogeneous(true)
        .column_spacing(4)
        .row_spacing(10)
        .min_children_per_line(1)
        .max_children_per_line(12)
        .valign(gtk::Align::Start)
        .activate_on_single_click(false)
        .build()
}

pub fn section_heading(title: &str) -> gtk::Label {
    let heading = gtk::Label::builder()
        .label(title)
        .xalign(0.0)
        .hexpand(true)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    heading.add_css_class("title-2");
    heading.add_css_class("artist-section-title");
    heading.set_accessible_role(gtk::AccessibleRole::Heading);
    heading
}

/// The discography: a chip per kind present (plus All when there is more
/// than one), then the grid, filtered in place.
pub fn discography(ui: &Rc<Ui>, library: &Library, credited: &[usize]) -> Option<gtk::Widget> {
    if credited.is_empty() {
        return None;
    }
    let ordered = newest_first(library, credited);
    let kinds: Vec<ReleaseKind> = ordered.iter().map(|&i| album_kind(&library.albums[i])).collect();
    let section = gtk::Box::new(gtk::Orientation::Vertical, 14);
    let header = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    header.append(&section_heading("Discography"));
    section.append(&header);

    let grid = release_grid();
    for (&index, &kind) in ordered.iter().zip(&kinds) {
        let album = &library.albums[index];
        grid.append(&release_tile(ui, album, &subtitle(album, kind)));
    }

    let shelves = Shelf::chips(&kinds);
    if !shelves.is_empty() {
        let chips = adw::WrapBox::builder().child_spacing(8).line_spacing(8).build();
        chips.add_css_class("artist-chips");
        let mut leader: Option<gtk::ToggleButton> = None;
        for shelf in shelves {
            let count = kinds.iter().filter(|kind| shelf.holds(**kind)).count();
            let chip = gtk::ToggleButton::builder()
                .label(format!("{}  {}", shelf_label(shelf), group_digits(count)))
                .active(shelf == Shelf::All)
                .build();
            chip.add_css_class("pill");
            chip.add_css_class("chip");
            chip.set_group(leader.as_ref());
            leader.get_or_insert_with(|| chip.clone());
            let grid = grid.downgrade();
            let kinds = kinds.clone();
            chip.connect_toggled(move |chip| {
                if !chip.is_active() {
                    return;
                }
                let Some(grid) = grid.upgrade() else { return };
                let kinds = kinds.clone();
                grid.set_filter_func(move |child| {
                    kinds
                        .get(child.index().max(0) as usize)
                        .is_some_and(|kind| shelf.holds(*kind))
                });
            });
            chips.append(&chip);
        }
        section.append(&chips);
    }
    section.append(&grid);
    Some(section.upcast())
}

/// The records the artist plays on without being their credit, under the
/// credit they are filed by.
pub fn appears_on(ui: &Rc<Ui>, library: &Library, positions: &[usize]) -> Option<gtk::Widget> {
    if positions.is_empty() {
        return None;
    }
    let section = gtk::Box::new(gtk::Orientation::Vertical, 14);
    section.append(&section_heading("Appears On"));
    let grid = release_grid();
    for index in newest_first(library, positions) {
        let album = &library.albums[index];
        let line = match year_of(album) {
            Some(year) => format!("{year}  ·  {}", album.artist),
            None => album.artist.clone(),
        };
        grid.append(&release_tile(ui, album, &line));
    }
    section.append(&grid);
    Some(section.upcast())
}

/// A large card for one record: its cover, what it is to the artist or to the
/// person, its title and facts, and a play button.
pub fn feature_card(ui: &Rc<Ui>, album: &Album, eyebrow: &str, detail: &str) -> gtk::Widget {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 18);
    let art = home_parts::cover(
        ui,
        &crate::home_data::Cover::Album((album.title.clone(), album.artist.clone())),
        FEATURE_COVER,
        None,
    );
    art.set_valign(gtk::Align::Center);
    row.append(&art);
    let words = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(4)
        .valign(gtk::Align::Center)
        .hexpand(true)
        .build();
    let eyebrow_label = gtk::Label::builder().label(eyebrow).xalign(0.0).wrap(true).build();
    eyebrow_label.add_css_class("stat-caption");
    eyebrow_label.add_css_class("artist-feature-eyebrow");
    words.append(&eyebrow_label);
    let title = gtk::Label::builder()
        .label(&album.title)
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(pango::WrapMode::WordChar)
        .lines(2)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    title.add_css_class("artist-feature-title");
    words.append(&title);
    let detail_label = gtk::Label::builder()
        .label(detail)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    detail_label.add_css_class("dim");
    detail_label.add_css_class("caption");
    words.append(&detail_label);
    row.append(&words);

    let open = gtk::Button::builder().child(&row).build();
    open.add_css_class("flat");
    open.add_css_class("artist-feature");
    open.update_property(&[gtk::accessible::Property::Label(&format!("{eyebrow}: {}", album.title))]);
    {
        let (ui, album) = (Rc::clone(ui), album.clone());
        open.connect_clicked(move |_| albums::push_album_detail(&ui, &album));
    }
    context::attach_album_context_menu(&open, &ui.core, album.key());

    let play = gtk::Button::from_icon_name("flaccy-play-symbolic");
    play.add_css_class("circular");
    play.add_css_class("suggested-action");
    play.add_css_class("artist-feature-play");
    play.set_halign(gtk::Align::End);
    play.set_valign(gtk::Align::Center);
    play.set_margin_end(16);
    play.set_tooltip_text(Some(&format!("Play {}", album.title)));
    play.update_property(&[gtk::accessible::Property::Label(&format!("Play {}", album.title))]);
    {
        let (ui, key) = (Rc::clone(ui), album.key());
        play.connect_clicked(move |_| ui.core.play_album_key(&key, false));
    }

    let overlay = gtk::Overlay::new();
    overlay.set_child(Some(&open));
    overlay.add_overlay(&play);
    overlay.add_css_class("artist-feature-host");
    overlay.upcast()
}

/// "2023 · Album · 12 songs".
pub fn latest_detail(album: &Album) -> String {
    let mut parts = Vec::new();
    if let Some(year) = year_of(album) {
        parts.push(year.to_string());
    }
    parts.push(kind_label(album_kind(album)).to_string());
    parts.push(songs_text(album.tracks.len()));
    parts.join("  ·  ")
}

/// "1,204 plays · 1991".
pub fn favourite_detail(album: &Album) -> String {
    let mut parts = vec![crate::ui::artist_page::listening::plays_text(album_plays(album))];
    if let Some(year) = year_of(album) {
        parts.push(year.to_string());
    }
    parts.join("  ·  ")
}

pub fn songs_text(count: usize) -> String {
    match count {
        1 => "1 song".to_string(),
        count => format!("{} songs", group_digits(count)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::Track;

    fn album(title: &str, year: Option<&str>, plays: &[i64]) -> Album {
        Album {
            title: title.to_string(),
            artist: "A".to_string(),
            year: year.map(String::from),
            genre: None,
            tracks: plays
                .iter()
                .map(|&play_count| Track {
                    id: 0,
                    rel_path: format!("A/{title}.flac"),
                    title: title.to_string(),
                    artist: "A".to_string(),
                    album: title.to_string(),
                    album_artist: None,
                    track_number: 1,
                    duration: 240.0,
                    codec: None,
                    bit_depth: None,
                    sample_rate: None,
                    channels: None,
                    loved: false,
                    play_count,
                    date_added: 0,
                    last_played: None,
                    revision: 1,
                    revised_at: None,
                    file_modified_ms: None,
                    disc_number: None,
                    tagged: Default::default(),
                })
                .collect(),
        }
    }

    #[test]
    fn the_shared_rules_answer_in_library_positions() {
        let mut library = Library::empty();
        library.albums = vec![
            album("Elsewhere", None, &[0]),
            album("First", Some("2001"), &[9, 9]),
            album("Second", Some("2004-05-01"), &[1]),
            album("Third", Some("2010"), &[0]),
        ];
        assert_eq!(newest_first(&library, &[1, 2, 3]), vec![3, 2, 1]);
        assert_eq!(featured(&library, &[1, 2, 3]), (Some(3), Some(1)));
        assert_eq!(year_of(&library.albums[2]), Some(2004));
        assert_eq!(
            release_count(&library, &[1, 2, 3], 1),
            rules::ReleaseCount::Releases(3)
        );
    }
}
