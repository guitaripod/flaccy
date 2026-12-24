//! The Song Versions review. One row per song that exists on more than one
//! release, with the copies the library holds and the one that stands for the
//! song everywhere it is shown as a single song. The person can take the
//! automatic pick or choose another copy; album pages keep their own copy.

use crate::events::AppEvent;
use crate::library::format_time;
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::keys::sort_key;
use flaccy_library::song_work::{SongVersion, SongWork};
use flaccy_shared::library_search::Query;
use flaccy_shared::load_progress::group_digits;
use gtk::pango;
use std::cell::RefCell;
use std::rc::Rc;

const DIALOG_WIDTH: i32 = 640;
const DIALOG_HEIGHT: i32 = 720;

#[derive(Clone)]
enum Mode {
    All,
    One(String),
}

pub fn present(ui: &Rc<Ui>) {
    present_mode(ui, Mode::All);
}

pub fn present_for_track(ui: &Rc<Ui>, rel_path: &str) {
    let work = ui
        .core
        .library
        .borrow()
        .song_versions()
        .work_for_path(rel_path)
        .cloned();
    let Some(work) = work else {
        ui.core.toast("This song is not in the library.");
        return;
    };
    if work.versions.len() < 2 {
        ui.core
            .toast(&format!("Only one copy of “{}” is in the library.", work.title));
        return;
    }
    present_mode(ui, Mode::One(work.key));
}

fn present_mode(ui: &Rc<Ui>, mode: Mode) {
    let works = works_for(ui, &mode);
    if works.is_empty() {
        ui.core.toast("Every song in the library has one copy.");
        return;
    }

    let title = match &mode {
        Mode::All => "Song Versions".to_string(),
        Mode::One(_) => "Preferred Version".to_string(),
    };
    let explanation = match &mode {
        Mode::All => {
            let count = works.len();
            format!(
                "{} song{} {} more than one copy. Choose the one that plays from artist pages, the Songs list and stations.",
                group_digits(count),
                if count == 1 { "" } else { "s" },
                if count == 1 { "has" } else { "have" },
            )
        }
        Mode::One(_) => {
            "Choose the copy that plays wherever this song is shown as one song.".to_string()
        }
    };

    let dialog = adw::Dialog::builder()
        .title(title.clone())
        .content_width(DIALOG_WIDTH)
        .content_height(DIALOG_HEIGHT)
        .build();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(
        &adw::HeaderBar::builder()
            .title_widget(&adw::WindowTitle::new(&title, ""))
            .build(),
    );

    let content = gtk::Box::new(gtk::Orientation::Vertical, 10);
    content.set_margin_start(18);
    content.set_margin_end(18);
    content.set_margin_top(6);
    content.set_margin_bottom(18);
    let explanation = gtk::Label::builder()
        .label(&explanation)
        .wrap(true)
        .justify(gtk::Justification::Center)
        .build();
    explanation.add_css_class("dim");
    content.append(&explanation);

    let haystacks: Rc<RefCell<Vec<String>>> = Rc::new(RefCell::new(Vec::new()));
    let list = gtk::ListBox::builder()
        .selection_mode(gtk::SelectionMode::None)
        .build();
    list.add_css_class("boxed-list");

    let query = Rc::new(RefCell::new(Query::new("")));
    if matches!(&mode, Mode::All) {
        let search = gtk::SearchEntry::builder()
            .placeholder_text("Search songs, albums or artists")
            .build();
        crate::ui::press::named(&search, "Search songs, albums or artists");
        content.append(&search);
        {
            let list = list.clone();
            let query = Rc::clone(&query);
            search.connect_search_changed(move |entry| {
                *query.borrow_mut() = Query::new(&entry.text());
                list.invalidate_filter();
            });
        }
        dialog.set_focus(Some(&search));
    }
    {
        let haystacks = Rc::clone(&haystacks);
        let query = Rc::clone(&query);
        list.set_filter_func(move |row| {
            let index = row.index();
            if index < 0 {
                return true;
            }
            haystacks
                .borrow()
                .get(index as usize)
                .is_none_or(|text| query.borrow().matches_haystack(text))
        });
    }

    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&list)
        .build();
    content.append(&scroll);

    let works = Rc::new(RefCell::new(works));
    fill_list(ui, &list, &works.borrow(), &haystacks);

    {
        let subscription_ui = Rc::clone(ui);
        let mode = mode.clone();
        let list = list.clone();
        let works = Rc::clone(&works);
        let haystacks = Rc::clone(&haystacks);
        let dialog = dialog.clone();
        ui.core.hub.subscribe_widget(&content, move |_, event| {
            if !matches!(event, AppEvent::LibraryReloaded) {
                return;
            }
            let fresh = works_for(&subscription_ui, &mode);
            if fresh.is_empty() {
                dialog.close();
                return;
            }
            *works.borrow_mut() = fresh;
            fill_list(&subscription_ui, &list, &works.borrow(), &haystacks);
        });
    }

    toolbar.set_content(Some(&content));
    dialog.set_child(Some(&toolbar));
    dialog.present(Some(&ui.window));
}

fn works_for(ui: &Rc<Ui>, mode: &Mode) -> Vec<SongWork> {
    let library = ui.core.library.borrow();
    let versions = library.song_versions();
    let mut works: Vec<SongWork> = match mode {
        Mode::All => versions.works_with_copies().cloned().collect(),
        Mode::One(key) => versions
            .work_for_key(key)
            .filter(|work| work.versions.len() > 1)
            .cloned()
            .into_iter()
            .collect(),
    };
    works.sort_by(|a, b| {
        sort_key(&a.artist)
            .cmp(&sort_key(&b.artist))
            .then_with(|| sort_key(&a.title).cmp(&sort_key(&b.title)))
    });
    works
}

fn fill_list(
    ui: &Rc<Ui>,
    list: &gtk::ListBox,
    works: &[SongWork],
    haystacks: &Rc<RefCell<Vec<String>>>,
) {
    while let Some(row) = list.first_child() {
        list.remove(&row);
    }
    let mut texts = Vec::with_capacity(works.len());
    for work in works {
        list.append(&work_row(ui, work));
        texts.push(work.haystack.clone());
    }
    *haystacks.borrow_mut() = texts;
    list.invalidate_filter();
}

fn work_row(ui: &Rc<Ui>, work: &SongWork) -> gtk::ListBoxRow {
    let card = gtk::Box::new(gtk::Orientation::Vertical, 8);
    card.set_margin_top(12);
    card.set_margin_bottom(12);
    card.set_margin_start(14);
    card.set_margin_end(14);

    let header = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    let words = gtk::Box::new(gtk::Orientation::Vertical, 1);
    words.set_hexpand(true);
    let title = gtk::Label::builder()
        .label(&work.title)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    title.add_css_class("title-4");
    words.append(&title);
    let detail = format!(
        "{} · {}",
        work.artist,
        if work.user_chosen {
            "your pick"
        } else {
            "picked automatically"
        }
    );
    let subtitle = gtk::Label::builder()
        .label(&detail)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    subtitle.add_css_class("caption");
    subtitle.add_css_class("dim");
    words.append(&subtitle);
    header.append(&words);

    if work.user_chosen {
        let automatic = gtk::Button::with_label("Use Automatic");
        automatic.add_css_class("flat");
        automatic.set_valign(gtk::Align::Center);
        let ui = Rc::clone(ui);
        let key = work.key.clone();
        automatic.connect_clicked(move |_| {
            ui.core
                .set_preferred_song_version(key.clone(), None);
        });
        header.append(&automatic);
    }
    card.append(&header);

    let mut leader: Option<gtk::CheckButton> = None;
    for version in &work.versions {
        let row = version_row(ui, work, version, &mut leader);
        card.append(&row);
    }

    let row = crate::ui::press::row(&card);
    row.set_activatable(false);
    row.set_selectable(false);
    row
}

fn version_row(
    ui: &Rc<Ui>,
    work: &SongWork,
    version: &SongVersion,
    leader: &mut Option<gtk::CheckButton>,
) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    row.set_margin_start(2);
    row.set_margin_end(2);

    let check = gtk::CheckButton::new();
    check.set_valign(gtk::Align::Start);
    match leader {
        Some(first) => check.set_group(Some(first)),
        None => *leader = Some(check.clone()),
    }
    check.set_active(version.track.rel_path == work.preferred);
    {
        let ui = Rc::clone(ui);
        let key = work.key.clone();
        let rel_path = version.track.rel_path.clone();
        check.connect_toggled(move |check| {
            if check.is_active() {
                ui.core
                    .set_preferred_song_version(key.clone(), Some(rel_path.clone()));
            }
        });
    }
    row.append(&check);

    let words = gtk::Box::new(gtk::Orientation::Vertical, 1);
    words.set_hexpand(true);
    let mut album = version.album.clone();
    if let Some(year) = version.year.as_deref().filter(|year| !year.is_empty()) {
        album.push_str(" · ");
        album.push_str(year);
    }
    let album_label = two_lines(&album);
    words.append(&album_label);
    let detail = two_lines(&version_details(version));
    detail.add_css_class("caption");
    detail.add_css_class("dim");
    words.append(&detail);
    row.append(&words);

    let badges = gtk::Box::new(gtk::Orientation::Horizontal, 6);
    badges.set_valign(gtk::Align::Center);
    if work.user_chosen
        && version.track.rel_path == work.automatic
        && version.track.rel_path != work.preferred
    {
        badges.append(&badge("Automatic pick"));
    }
    if version.track.rel_path == work.preferred {
        badges.append(&badge("Preferred"));
    }
    if badges.first_child().is_some() {
        row.append(&badges);
    }

    let gesture = gtk::GestureClick::new();
    let check = check.clone();
    gesture.connect_released(move |_, _, _, _| check.set_active(true));
    row.add_controller(gesture);
    row
}

fn two_lines(text: &str) -> gtk::Label {
    gtk::Label::builder()
        .label(text)
        .xalign(0.0)
        .wrap(true)
        .lines(2)
        .ellipsize(pango::EllipsizeMode::End)
        .build()
}

fn version_details(version: &SongVersion) -> String {
    let mut parts = vec![format_time(version.track.duration)];
    if let Some(quality) = version.track.quality_badge() {
        parts.push(quality);
    }
    parts.push(version.kind.label().to_string());
    if version.track.play_count > 0 {
        parts.push(format!(
            "{} play{}",
            group_digits(version.track.play_count as usize),
            if version.track.play_count == 1 { "" } else { "s" }
        ));
    }
    if version.track.loved {
        parts.push("loved".to_string());
    }
    if !version.reasons.is_empty() {
        let reasons = version
            .reasons
            .iter()
            .filter(|reason| **reason != "played")
            .copied()
            .collect::<Vec<_>>()
            .join(", ");
        if !reasons.is_empty() {
            parts.push(reasons);
        }
    }
    parts.join(" · ")
}

fn badge(text: &str) -> gtk::Label {
    let label = gtk::Label::new(Some(text));
    label.add_css_class("caption");
    label.add_css_class("pill");
    label
}
