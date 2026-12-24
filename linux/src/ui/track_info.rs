//! Get Info: the dialog that edits a song's or an album's details. One song
//! shows every field and its file facts; an album or several songs show what
//! they share, leave a field they differ in blank as «Mixed», and change only
//! the fields the person typed in. Mirrors `TrackInfoViewController` (iPhone,
//! iPad) and `MacTrackInfoViewController`; the rules live in
//! `flaccy_shared::track_info`, the storage in `Db::edit_track_info`.

use crate::library::{Album, Track};
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_library::tag_write::{self, TagWriteFailure, TagWriteOutcome, Writing};
use flaccy_shared::song_times::SongTimes;
use flaccy_shared::track_info::{Field, Form, Problem, Values};
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;

const SONG_TITLE: &str = "Song Info";
const ALBUM_TITLE: &str = "Album Info";
const ALBUM_FOOTER: &str = "Year and genre belong to the whole album.";
const ALBUM_ARTIST_FOOTER: &str = "Leave Album Artist empty to file each song under its own artist.";
const MIXED_FOOTER: &str = "A field left empty where the songs differ keeps each song's own value.";
const EDITED_FOOTER: &str =
    "The details you set here stay when the file changes or the library is scanned again.";
const PLAYBACK_FOOTER: &str =
    "The song starts and stops here every time it plays, on every device. Leave both empty to play it whole.";
const SIZE: &str = "Size";
const REVERT: &str = "Revert to Original Details";
const REVERT_FILE_QUESTION: &str = "Go Back to the File's Details?";
const REVERT_SERVER_QUESTION: &str = "Go Back to the Server's Details?";
const REVERT_MESSAGE: &str = "Every detail you set by hand on these songs is undone.";
const SAVED: &str = "Saved";
const REVERTED: &str = "Original details restored";

/// How many of the files that took no tags a message names.
const FILES_NAMED: usize = 2;

/// Opens Get Info for one song, from the library or the queue.
pub fn present_for_track(ui: &Rc<Ui>, rel_path: &str) {
    let library = ui.core.library.borrow().clone();
    let track = library
        .track_by_rel_path(rel_path)
        .cloned()
        .or_else(|| ui.core.player.current_track().filter(|track| track.rel_path == rel_path));
    let Some(track) = track else {
        return;
    };
    let album = library
        .albums
        .iter()
        .find(|album| album.tracks.iter().any(|song| song.rel_path == rel_path))
        .cloned();
    present(ui, vec![track], album, false);
}

/// Opens Get Info for every song of an album.
pub fn present_for_album(ui: &Rc<Ui>, key: &str) {
    let library = ui.core.library.borrow().clone();
    if let Some(album) = library.album_by_key(key).cloned() {
        present(ui, album.tracks.clone(), Some(album), true);
    }
}

/// Opens Get Info for the song playing now.
pub fn present_for_playing(ui: &Rc<Ui>) {
    if let Some(track) = ui.core.player.current_track() {
        present_for_track(ui, &track.rel_path);
    }
}

/// What stands behind the dialog. Its fields and buttons hold the sheet for as long as the dialog is open, so the sheet
/// holds none of them: together they would never be let go.
struct Sheet {
    ui: Rc<Ui>,
    dialog: glib::WeakRef<adw::Dialog>,
    tracks: Vec<Track>,
    album: Option<Album>,
    form: RefCell<Form>,
    save: glib::WeakRef<gtk::Button>,
    problem: glib::WeakRef<gtk::Label>,
    mixed_marks: RefCell<Vec<(Field, glib::WeakRef<gtk::Label>)>>,
    /// Whether a change is on its way into the songs' files.
    is_saving: Cell<bool>,
}

fn present(ui: &Rc<Ui>, tracks: Vec<Track>, album: Option<Album>, is_album: bool) {
    if tracks.is_empty() {
        return;
    }
    let ids: Vec<i64> = tracks.iter().map(|track| track.id).collect();
    let snapshots = match ui.core.db.track_info(&ids) {
        Ok(snapshots) if !snapshots.is_empty() => snapshots,
        Ok(_) => {
            ui.core.toast(&open_failed("the songs are no longer in the library"));
            return;
        }
        Err(err) => {
            ui.core.toast(&open_failed(&err.to_string()));
            return;
        }
    };
    let edited = snapshots.iter().any(|snapshot| !snapshot.edited.is_empty());
    let values: Vec<Values> = snapshots.into_iter().map(|snapshot| snapshot.values).collect();
    let mut form = Form::new(
        values,
        album.as_ref().and_then(|album| album.year.as_deref()),
        album.as_ref().and_then(|album| album.genre.as_deref()),
    );
    if let [track] = tracks.as_slice() {
        form = form.with_times(ui.core.song_times(track), (track.duration * 1000.0).round() as i64);
    }
    let title = match (form.is_single_song(), is_album) {
        (true, _) => SONG_TITLE.to_string(),
        (false, true) => ALBUM_TITLE.to_string(),
        (false, false) => format!("Info for {} Songs", form.songs().len()),
    };

    let dialog = adw::Dialog::builder()
        .title(&title)
        .content_width(480)
        .content_height(680)
        .build();
    let cancel = gtk::Button::with_label("Cancel");
    let save = gtk::Button::with_label("Save");
    save.add_css_class("suggested-action");
    save.set_sensitive(false);
    let header = adw::HeaderBar::builder()
        .show_start_title_buttons(false)
        .show_end_title_buttons(false)
        .build();
    header.pack_start(&cancel);
    header.pack_end(&save);
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&header);

    let problem = gtk::Label::builder()
        .wrap(true)
        .xalign(0.0)
        .visible(false)
        .margin_start(12)
        .margin_end(12)
        .build();
    problem.add_css_class("error");

    let sheet = Rc::new(Sheet {
        ui: Rc::clone(ui),
        dialog: dialog.downgrade(),
        tracks,
        album,
        form: RefCell::new(form),
        save: save.downgrade(),
        problem: problem.downgrade(),
        mixed_marks: RefCell::new(Vec::new()),
        is_saving: Cell::new(false),
    });

    let page = adw::PreferencesPage::new();
    page.add(&sheet.heading());
    sheet.add_detail_groups(&page);
    let problem_group = adw::PreferencesGroup::new();
    problem_group.add(&problem);
    page.add(&problem_group);
    if sheet.form.borrow().is_single_song() {
        page.add(&sheet.facts_group());
    }
    if edited {
        page.add(&sheet.revert_group());
    }
    toolbar.set_content(Some(&page));
    dialog.set_child(Some(&toolbar));

    {
        let dialog = dialog.downgrade();
        cancel.connect_clicked(move |_| {
            if let Some(dialog) = dialog.upgrade() {
                dialog.close();
            }
        });
    }
    {
        let sheet = Rc::clone(&sheet);
        save.connect_clicked(move |_| sheet.save());
    }
    {
        let sheet = Rc::clone(&sheet);
        dialog.connect_close_attempt(move |_| sheet.close_attempted());
    }
    sheet.refresh();
    dialog.present(Some(&ui.window));
}

impl Sheet {
    /// The cover, the song or album name and its artist above the form.
    fn heading(&self) -> adw::PreferencesGroup {
        let form = self.form.borrow();
        let first = &self.tracks[0];
        let (album_title, album_artist) = match &self.album {
            Some(album) => (album.title.clone(), album.artist.clone()),
            None => (first.album.clone(), first.artist.clone()),
        };
        let picture = gtk::Picture::builder()
            .width_request(64)
            .height_request(64)
            .content_fit(gtk::ContentFit::Cover)
            .build();
        picture.add_css_class("card");
        picture.set_overflow(gtk::Overflow::Hidden);
        picture.set_paintable(Some(
            &self
                .ui
                .core
                .artwork
                .placeholder(&format!("{album_title}|{album_artist}")),
        ));
        let weak = picture.downgrade();
        self.ui
            .core
            .artwork
            .request(&album_title, &album_artist, 128, move |texture, _| {
                if let (Some(picture), Some(texture)) = (weak.upgrade(), texture) {
                    picture.set_paintable(Some(texture));
                }
            });
        let (name, byline) = if form.is_single_song() {
            (first.title.clone(), first.artist.clone())
        } else {
            (album_title, format!("{album_artist} · {} songs", form.songs().len()))
        };
        let name = gtk::Label::builder().label(&name).xalign(0.0).wrap(true).build();
        name.add_css_class("title-3");
        let byline = gtk::Label::builder().label(&byline).xalign(0.0).wrap(true).build();
        byline.add_css_class("dim-label");
        let words = gtk::Box::new(gtk::Orientation::Vertical, 2);
        words.set_valign(gtk::Align::Center);
        words.append(&name);
        words.append(&byline);
        let row = gtk::Box::new(gtk::Orientation::Horizontal, 14);
        row.set_margin_start(8);
        row.append(&picture);
        row.append(&words);
        let group = adw::PreferencesGroup::new();
        group.add(&row);
        group
    }

    fn add_detail_groups(self: &Rc<Self>, page: &adw::PreferencesPage) {
        let (single, shown) = {
            let form = self.form.borrow();
            (form.is_single_song(), form.shown_fields())
        };
        let details = adw::PreferencesGroup::builder()
            .title(if single { "Song" } else { "Details" })
            .build();
        for (field, label) in [
            (Field::TITLE, "Title"),
            (Field::ARTIST, "Artist"),
            (Field::ALBUM_TITLE, "Album"),
            (Field::ALBUM_ARTIST, "Album Artist"),
        ] {
            if shown.contains(field) {
                details.add(&self.entry(field, label, gtk::InputPurpose::FreeForm));
            }
        }
        let has_mixed = self.form.borrow().has_mixed_field();
        details.set_description(Some(if has_mixed {
            MIXED_FOOTER
        } else {
            ALBUM_ARTIST_FOOTER
        }));
        page.add(&details);

        let numbers = adw::PreferencesGroup::builder().title("Numbers").build();
        for (field, label) in [(Field::TRACK_NUMBER, "Track"), (Field::DISC_NUMBER, "Disc")] {
            if shown.contains(field) {
                numbers.add(&self.entry(field, label, gtk::InputPurpose::Digits));
            }
        }
        page.add(&numbers);

        let album = adw::PreferencesGroup::builder()
            .title("Album")
            .description(ALBUM_FOOTER)
            .build();
        let year = adw::EntryRow::builder().title("Year").build();
        year.set_input_purpose(gtk::InputPurpose::Digits);
        year.set_text(self.form.borrow().year());
        let genre = adw::EntryRow::builder().title("Genre").build();
        genre.set_text(self.form.borrow().genre());
        {
            let sheet = Rc::clone(self);
            year.connect_changed(move |row| {
                sheet.form.borrow_mut().set_year(&row.text());
                sheet.refresh();
            });
        }
        {
            let sheet = Rc::clone(self);
            genre.connect_changed(move |row| {
                sheet.form.borrow_mut().set_genre(&row.text());
                sheet.refresh();
            });
        }
        album.add(&year);
        album.add(&genre);
        page.add(&album);
        if single {
            page.add(&self.playback_group());
        }
    }

    /// Where one song starts and stops, with its length as the stop's hint.
    fn playback_group(self: &Rc<Self>) -> adw::PreferencesGroup {
        let group = adw::PreferencesGroup::builder()
            .title("Playback")
            .description(PLAYBACK_FOOTER)
            .build();
        let (start_text, stop_text, duration_ms) = {
            let form = self.form.borrow();
            (form.start_time().to_owned(), form.stop_time().to_owned(), form.duration_ms())
        };
        let start = adw::EntryRow::builder().title("Start").build();
        start.set_text(&start_text);
        start.add_suffix(&hint(&SongTimes::label(0)));
        let stop = adw::EntryRow::builder().title("Stop").build();
        stop.set_text(&stop_text);
        stop.add_suffix(&hint(&if duration_ms > 0 {
            SongTimes::label(duration_ms)
        } else {
            "End".to_string()
        }));
        {
            let sheet = Rc::clone(self);
            start.connect_changed(move |row| {
                sheet.form.borrow_mut().set_start_time(&row.text());
                sheet.refresh();
            });
        }
        {
            let sheet = Rc::clone(self);
            stop.connect_changed(move |row| {
                sheet.form.borrow_mut().set_stop_time(&row.text());
                sheet.refresh();
            });
        }
        group.add(&start);
        group.add(&stop);
        group
    }

    /// One field of the form; a field the songs differ in says «Mixed» while it stays empty.
    fn entry(self: &Rc<Self>, field: Field, label: &str, purpose: gtk::InputPurpose) -> adw::EntryRow {
        let row = adw::EntryRow::builder().title(label).build();
        row.set_input_purpose(purpose);
        row.set_text(self.form.borrow().text(field));
        if self.form.borrow().is_mixed(field) {
            let mark = gtk::Label::new(Some("Mixed"));
            mark.add_css_class("dim-label");
            row.add_suffix(&mark);
            self.mixed_marks.borrow_mut().push((field, mark.downgrade()));
        }
        let sheet = Rc::clone(self);
        row.connect_changed(move |row| {
            sheet.form.borrow_mut().set(field, &row.text());
            sheet.refresh();
        });
        row
    }

    /// Format, length, size, plays and where the song lives, for one song.
    fn facts_group(&self) -> adw::PreferencesGroup {
        let track = &self.tracks[0];
        let group = adw::PreferencesGroup::builder()
            .title("File")
            .description(EDITED_FOOTER)
            .build();
        let mut facts: Vec<(&str, String)> = Vec::new();
        if let Some(format) = track.quality_badge() {
            facts.push(("Format", format));
        }
        facts.push(("Length", crate::library::format_time(track.duration)));
        let remote = crate::remote::server_of(&track.rel_path);
        if remote.is_none() {
            facts.push((SIZE, String::new()));
        }
        facts.push(("Plays", track.play_count.to_string()));
        let now = chrono::Utc::now().timestamp();
        facts.push((
            "Last Played",
            track
                .last_played
                .map(|played| crate::library::format_last_played(played, now))
                .unwrap_or_else(|| "Never".to_string()),
        ));
        if track.date_added > 0 {
            facts.push(("Added", crate::library::format_last_played(track.date_added, now)));
        }
        if let Some(server) = &remote {
            facts.push(("Location", format!("On {}", crate::remote::server_name(server))));
        }
        for (title, value) in facts {
            let row = adw::ActionRow::builder().title(title).build();
            let label = gtk::Label::builder()
                .label(&value)
                .selectable(true)
                .ellipsize(gtk::pango::EllipsizeMode::Middle)
                .xalign(1.0)
                .build();
            label.add_css_class("dim-label");
            label.set_tooltip_text(Some(&value));
            row.add_suffix(&label);
            group.add(&row);
            if title == SIZE {
                weigh(track.abs_path(&self.ui.core.music_root()), &row, &label);
            }
        }
        if remote.is_none() {
            group.add(&location_row(&track.rel_path));
        }
        group
    }

    fn revert_group(self: &Rc<Self>) -> adw::PreferencesGroup {
        let group = adw::PreferencesGroup::new();
        let button = gtk::Button::with_label(REVERT);
        button.add_css_class("destructive-action");
        button.add_css_class("pill");
        button.set_halign(gtk::Align::Center);
        let sheet = Rc::clone(self);
        button.connect_clicked(move |_| sheet.confirm_revert());
        group.add(&button);
        group
    }

    /// Keeps Save, the problem line, the «Mixed» marks and closing in step with the form.
    fn refresh(&self) {
        let (Some(dialog), Some(save), Some(line)) =
            (self.dialog.upgrade(), self.save.upgrade(), self.problem.upgrade())
        else {
            return;
        };
        let form = self.form.borrow();
        save.set_sensitive(form.can_save() && !self.is_saving.get());
        match form.problem() {
            Some(problem) => {
                line.set_label(problem_text(problem));
                line.set_visible(true);
            }
            None => line.set_visible(false),
        }
        for (field, mark) in self.mixed_marks.borrow().iter() {
            if let Some(mark) = mark.upgrade() {
                mark.set_visible(form.text(*field).is_empty());
            }
        }
        dialog.set_can_close(!form.has_changes());
    }

    fn close(&self) {
        if let Some(dialog) = self.dialog.upgrade() {
            dialog.force_close();
        }
    }

    /// Asks before typed changes go. Once they are on their way into the files there is nothing left to ask, and a drive
    /// that takes its time holds nobody in the dialog.
    fn close_attempted(self: &Rc<Self>) {
        if self.is_saving.get() {
            self.close();
        } else {
            self.confirm_discard();
        }
    }

    fn confirm_discard(self: &Rc<Self>) {
        let alert = adw::AlertDialog::builder()
            .heading("Discard Your Changes?")
            .build();
        alert.add_responses(&[("keep", "Keep Editing"), ("discard", "Discard Changes")]);
        alert.set_response_appearance("discard", adw::ResponseAppearance::Destructive);
        alert.set_default_response(Some("keep"));
        alert.set_close_response("keep");
        let sheet = Rc::clone(self);
        alert.connect_response(None, move |_, response| {
            if response == "discard" {
                sheet.close();
            }
        });
        alert.present(self.dialog.upgrade().as_ref());
    }

    fn confirm_revert(self: &Rc<Self>) {
        if self.is_saving.get() {
            return;
        }
        let remote = self
            .tracks
            .iter()
            .all(|track| crate::remote::is_remote(&track.rel_path));
        let alert = adw::AlertDialog::builder()
            .heading(if remote {
                REVERT_SERVER_QUESTION
            } else {
                REVERT_FILE_QUESTION
            })
            .body(REVERT_MESSAGE)
            .build();
        alert.add_responses(&[("cancel", "Cancel"), ("revert", "Revert")]);
        alert.set_response_appearance("revert", adw::ResponseAppearance::Destructive);
        alert.set_default_response(Some("cancel"));
        alert.set_close_response("cancel");
        let sheet = Rc::clone(self);
        alert.connect_response(None, move |_, response| {
            if response == "revert" {
                sheet.revert();
            }
        });
        alert.present(self.dialog.upgrade().as_ref());
    }

    fn ids(&self) -> Vec<i64> {
        self.tracks.iter().map(|track| track.id).collect()
    }

    fn save(self: &Rc<Self>) {
        let (edit, year, genre, times, song) = {
            let form = self.form.borrow();
            if !form.can_save() || self.is_saving.get() {
                return;
            }
            let edit = form.edit();
            let song = form.songs().first().map(|values| {
                let title = if edit.fields.contains(Field::TITLE) { &edit.values.title } else { &values.title };
                let artist = if edit.fields.contains(Field::ARTIST) { &edit.values.artist } else { &values.artist };
                (title.clone(), artist.clone())
            });
            (edit, form.year_change(), form.genre_change(), form.times_change(), song)
        };
        let ids = self.ids();
        let db = &self.ui.core.db;
        let snapshots = match db.track_info(&ids) {
            Ok(snapshots) => snapshots,
            Err(err) => return self.fail(&err.to_string()),
        };
        let paths = if edit.is_empty() {
            Vec::new()
        } else {
            match db.edit_track_info(&ids, &edit) {
                Ok(paths) => paths,
                Err(err) => return self.fail(&err.to_string()),
            }
        };
        if let (Some(times), Some((title, artist))) = (times, &song) {
            if let Err(err) = self.ui.core.set_song_times(title, artist, times) {
                return self.fail(&err);
            }
        }
        if year.is_some() || genre.is_some() {
            let first = &self.tracks[0];
            let (title, artist) = match &self.album {
                Some(album) => (album.title.clone(), album.artist.clone()),
                None => (first.album.clone(), first.credit().to_string()),
            };
            let result = db.set_album_details(
                &ids,
                &title,
                &artist,
                year.as_ref().map(|year| year.as_deref()),
                genre.as_ref().map(|genre| genre.as_deref()),
            );
            if let Err(err) = result {
                return self.fail(&err.to_string());
            }
        }
        let done = format!("saved fields {} on {} songs, times {}", edit.fields.0, paths.len(), times.is_some());
        let root = self.ui.core.music_root();
        self.write_files(paths, SAVED, done, move || {
            tag_write::apply_save(
                &snapshots,
                &edit,
                year.as_ref().map(|year| year.as_deref()),
                genre.as_ref().map(|genre| genre.as_deref()),
                &root,
            )
        });
    }

    fn revert(self: &Rc<Self>) {
        let ids = self.ids();
        let db = &self.ui.core.db;
        let restores = match db.track_info_restores(&ids) {
            Ok(restores) => restores,
            Err(err) => return self.fail(&err.to_string()),
        };
        match db.revert_track_info(&ids) {
            Ok(paths) => {
                let done = format!("reverted {} songs", paths.len());
                let root = self.ui.core.music_root();
                self.write_files(paths, REVERTED, done, move || tag_write::apply_revert(&restores, &root));
            }
            Err(err) => self.fail(&err.to_string()),
        }
    }

    /// Writes a change the library already holds into the songs' files, off the main thread and after the changes made
    /// before it: a song without room for its tags is written anew, and that can be a gigabyte on a slow drive. Then the
    /// library shows the change, a message says how it went and the dialog closes.
    fn write_files(
        self: &Rc<Self>,
        paths: Vec<String>,
        said: &'static str,
        done: String,
        write: impl FnOnce() -> TagWriteOutcome + Send + 'static,
    ) {
        self.is_saving.set(true);
        self.refresh();
        let sheet = Rc::clone(self);
        let writing = Writing::begin();
        glib::spawn_future_local(async move {
            let written = gio::spawn_blocking(move || {
                writing.wait_for_turn();
                write()
            });
            let failures = match written.await {
                Ok(outcome) => outcome.failures,
                Err(_) => paths.iter().map(|path| unwritten(path)).collect(),
            };
            for failure in &failures {
                crate::logger::error(
                    "library",
                    &format!("get info: couldn't update tags in {} \u{2014} {}", failure.rel_path, failure.reason),
                );
            }
            crate::logger::info("library", &format!("get info: {done}, tag failures {}", failures.len()));
            sheet.apply(paths);
            sheet.ui.core.toast(&outcome_message(said, &failures));
            if sheet.dialog.upgrade().is_some_and(|dialog| dialog.root().is_some()) {
                sheet.close();
            }
        });
    }

    /// Reloads the library with the change and redraws the album page showing these songs.
    fn apply(&self, mut paths: Vec<String>) {
        self.ui.core.reload_song_times();
        paths.extend(self.tracks.iter().map(|track| track.rel_path.clone()));
        paths.sort();
        paths.dedup();
        let ui = Rc::clone(&self.ui);
        self.ui
            .core
            .apply_track_info(paths, move |paths| crate::ui::albums::refresh_album_detail(&ui, paths));
    }

    fn fail(&self, reason: &str) {
        crate::logger::error("library", &format!("get info save failed: {reason}"));
        self.ui.core.toast(&format!(
            "Couldn't save the details \u{2014} {reason}. Nothing was changed; try again."
        ));
    }
}

fn open_failed(reason: &str) -> String {
    format!("Couldn't open Get Info \u{2014} {reason}. Rescan the library in Settings, then try again.")
}

/// The song's size on the drive, once the drive has answered; a drive that is asleep or gone takes its time. The row of a
/// file that can't be asked goes.
fn weigh(path: PathBuf, row: &adw::ActionRow, label: &gtk::Label) {
    let (row, label) = (row.downgrade(), label.downgrade());
    glib::spawn_future_local(async move {
        let metadata = gio::spawn_blocking(move || std::fs::metadata(path)).await;
        let (Some(row), Some(label)) = (row.upgrade(), label.upgrade()) else {
            return;
        };
        match metadata {
            Ok(Ok(metadata)) => {
                let size = crate::ui::servers::format_bytes(metadata.len());
                label.set_label(&size);
                label.set_tooltip_text(Some(&size));
            }
            _ => row.set_visible(false),
        }
    });
}

/// A file whose writer ended before it could say why.
fn unwritten(rel_path: &str) -> TagWriteFailure {
    TagWriteFailure {
        rel_path: rel_path.to_owned(),
        reason: "the file couldn't be written".to_owned(),
    }
}

/// What a save or a revert says once it is done. An album on a drive that takes no writing fails as a whole, so only the
/// first files are named, and each reason once.
fn outcome_message(said: &str, failures: &[TagWriteFailure]) -> String {
    if failures.is_empty() {
        return said.to_owned();
    }
    let mut names: Vec<String> = failures
        .iter()
        .take(FILES_NAMED)
        .map(|failure| file_name(&failure.rel_path))
        .collect();
    if failures.len() > names.len() {
        names.push("\u{2026}".to_owned());
    }
    let mut reasons: Vec<&str> = Vec::new();
    for failure in failures {
        if !reasons.contains(&failure.reason.as_str()) {
            reasons.push(&failure.reason);
        }
    }
    format!(
        "{said}, but couldn't update tags in {} \u{2014} {}. The change is in Flaccy only.",
        names.join(", "),
        reasons.join("; ")
    )
}

fn file_name(rel_path: &str) -> String {
    std::path::Path::new(rel_path)
        .file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_else(|| rel_path.to_string())
}

fn problem_text(problem: Problem) -> &'static str {
    match problem {
        Problem::MissingTitle => "A song needs a title.",
        Problem::MissingArtist => "A song needs an artist.",
        Problem::MissingAlbum => "An album needs a title.",
        Problem::BadTrackNumber => "Track must be a number from 1 to 999.",
        Problem::BadDiscNumber => "Disc must be a number from 1 to 999.",
        Problem::BadYear => "Year must be four digits, like 1977.",
        Problem::BadStart => "Start must be a time like 0:30 or 1:05.5.",
        Problem::BadStop => "Stop must be a time like 3:20 or 3:20.5.",
        Problem::StartPastEnd => "Start must come before the song ends.",
        Problem::StopPastEnd => "Stop can't be after the song ends.",
        Problem::TooShort => "Leave at least a second between Start and Stop.",
    }
}

/// Where the song's file lies: under its title and not beside it, since a path is longer than any row is wide.
fn location_row(path: &str) -> adw::ActionRow {
    adw::ActionRow::builder()
        .title("Location")
        .subtitle(gtk::glib::markup_escape_text(path))
        .subtitle_selectable(true)
        .build()
}

/// A dimmed hint at the end of a row: the time an empty field stands for.
fn hint(text: &str) -> gtk::Label {
    let label = gtk::Label::new(Some(text));
    label.add_css_class("dim-label");
    label
}

/// `FLACCY_DEMO_TRACK_INFO`: `song` or `album` opens the dialog on the first
/// album of two or more songs; `drill` proves the whole path without the
/// dialog and logs `TRACK INFO DRILL PASSED` or `FAILED`.
pub fn demo(ui: &Rc<Ui>, mode: &str) {
    let library = ui.core.library.borrow().clone();
    let Some(album) = library
        .albums
        .iter()
        .find(|album| album.tracks.len() >= 2 && !album.tracks.iter().any(|track| crate::remote::is_remote(&track.rel_path)))
        .cloned()
    else {
        crate::logger::error("library", "TRACK INFO DRILL FAILED: no album of two or more songs on this computer");
        return;
    };
    match mode {
        "album" => present_for_album(ui, &album.key()),
        "drill" => drill::run(ui, album),
        _ => present_for_track(ui, &album.tracks[0].rel_path),
    }
}

mod drill {
    use super::*;
    use crate::events::AppEvent;
    use flaccy_shared::track_info::Edit;

    /// Plays the album, renames its first song and moves it to number 99 the
    /// way the dialog saves, then checks the library, the queue's playing song
    /// and that the playback carried on; reverts and checks again; then sets
    /// the song to start at 0:10 and stop at 0:13, plays it and checks that it
    /// starts there and hands over to the next song at the stop.
    pub fn run(ui: &Rc<Ui>, album: Album) {
        let failures = Rc::new(Cell::new(0));
        let song = album.tracks[0].clone();
        open_and_close(ui, &failures, &song.rel_path);
        ui.core.player.play_queue(album.tracks.clone(), 0);
        let renamed = format!("{} (Get Info)", song.title);
        let edit = Edit {
            fields: Field::TITLE.union(Field::TRACK_NUMBER),
            values: Values {
                title: renamed.clone(),
                track_number: 99,
                ..Values::default()
            },
        };
        let snapshots = match ui.core.db.track_info(&[song.id]) {
            Ok(snapshots) => snapshots,
            Err(err) => {
                report(&failures, &format!("read before save: {err}"), false);
                return finish(&failures);
            }
        };
        let paths = match ui.core.db.edit_track_info(&[song.id], &edit) {
            Ok(paths) => paths,
            Err(err) => {
                report(&failures, &format!("save: {err}"), false);
                return finish(&failures);
            }
        };
        report(&failures, "the save rewrote the song", paths == vec![song.rel_path.clone()]);
        let tag_outcome = tag_write::apply_save(&snapshots, &edit, None, None, &ui.core.music_root());
        for failure in &tag_outcome.failures {
            crate::logger::error(
                "library",
                &format!(
                    "get info drill: couldn't update tags in {} \u{2014} {}",
                    failure.rel_path, failure.reason
                ),
            );
        }
        report(&failures, "the save updated the file's tags", tag_outcome.is_ok());
        if let Some(comments) = flac_comments(ui, &song.rel_path) {
            report(
                &failures,
                "the file's tags carry the new title and number",
                comments.get("TITLE").and_then(|values| values.first()).map(String::as_str) == Some(renamed.as_str())
                    && comments.get("TRACKNUMBER").and_then(|values| values.first()).map(String::as_str) == Some("99"),
            );
        }
        let next = {
            let ui = Rc::clone(ui);
            let failures = Rc::clone(&failures);
            let tracks = album.tracks.clone();
            move || revert_and_check(&ui, &failures, &tracks)
        };
        let check = {
            let ui = Rc::clone(ui);
            let failures = Rc::clone(&failures);
            let song = song.clone();
            move |_: &std::collections::HashSet<String>| {
                let stored = ui.core.library.borrow().track_by_rel_path(&song.rel_path).cloned();
                report(
                    &failures,
                    "the library shows the new title and number",
                    stored.as_ref().is_some_and(|track| track.title == renamed && track.track_number == 99),
                );
                let playing = ui.core.player.current_track();
                report(
                    &failures,
                    "the queue's playing song took the new title",
                    playing.as_ref().is_some_and(|track| track.title == renamed),
                );
                report(&failures, "the song kept playing", ui.core.player.is_playing());
                let next = next.clone();
                glib::timeout_add_local_once(std::time::Duration::from_millis(300), next);
            }
        };
        watch_details(ui, &failures);
        ui.core.apply_track_info(paths, check);
    }

    /// Opens Get Info and closes it again, and checks that nothing of the dialog is still there afterwards.
    fn open_and_close(ui: &Rc<Ui>, failures: &Rc<Cell<i32>>, rel_path: &str) {
        present_for_track(ui, rel_path);
        let dialog = ui.window.visible_dialog();
        report(failures, "Get Info opens", dialog.is_some());
        let Some(dialog) = dialog else {
            return;
        };
        dialog.force_close();
        let dialog = dialog.downgrade();
        let failures = Rc::clone(failures);
        glib::timeout_add_local_once(std::time::Duration::from_secs(2), move || {
            report(&failures, "a closed Get Info leaves nothing behind", dialog.upgrade().is_none());
        });
    }

    /// Counts `PlayingDetailsChanged` so the drill knows the title surfaces were told.
    fn watch_details(ui: &Rc<Ui>, failures: &Rc<Cell<i32>>) {
        let seen = Rc::new(Cell::new(0));
        let failures = Rc::clone(failures);
        let seen_in = Rc::clone(&seen);
        ui.core.hub.subscribe(move |event| {
            if matches!(event, AppEvent::PlayingDetailsChanged(Some(_))) {
                seen_in.set(seen_in.get() + 1);
            }
            seen_in.get() < 2
        });
        glib::timeout_add_local_once(std::time::Duration::from_secs(20), move || {
            report(&failures, "the title surfaces were told twice", seen.get() == 2);
        });
    }

    fn revert_and_check(ui: &Rc<Ui>, failures: &Rc<Cell<i32>>, tracks: &[Track]) {
        let song = &tracks[0];
        let restores = match ui.core.db.track_info_restores(&[song.id]) {
            Ok(restores) => restores,
            Err(err) => {
                report(failures, &format!("read before revert: {err}"), false);
                return finish(failures);
            }
        };
        let paths = match ui.core.db.revert_track_info(&[song.id]) {
            Ok(paths) => paths,
            Err(err) => {
                report(failures, &format!("revert: {err}"), false);
                return finish(failures);
            }
        };
        let tag_outcome = tag_write::apply_revert(&restores, &ui.core.music_root());
        for failure in &tag_outcome.failures {
            crate::logger::error(
                "library",
                &format!(
                    "get info drill: couldn't update tags in {} \u{2014} {}",
                    failure.rel_path, failure.reason
                ),
            );
        }
        report(failures, "the revert restored the file's tags", tag_outcome.is_ok());
        if let Some(comments) = flac_comments(ui, &song.rel_path) {
            let expected_number = (song.track_number > 0).then(|| song.track_number.to_string());
            report(
                failures,
                "the file's tags show the original title and number again",
                comments.get("TITLE").and_then(|values| values.first()).map(String::as_str)
                    == Some(song.title.as_str())
                    && comments
                        .get("TRACKNUMBER")
                        .and_then(|values| values.first())
                        .cloned()
                        == expected_number,
            );
        }
        let failures = Rc::clone(failures);
        let song = song.clone();
        let tracks = tracks.to_vec();
        let ui_in = Rc::clone(ui);
        ui.core.apply_track_info(paths, move |_| {
            let stored = ui_in.core.library.borrow().track_by_rel_path(&song.rel_path).cloned();
            report(
                &failures,
                &format!("Revert brings back \u{201C}{}\u{201D} {}", song.title, song.track_number),
                stored
                    .as_ref()
                    .is_some_and(|track| track.title == song.title && track.track_number == song.track_number),
            );
            report(
                &failures,
                "the playing song went back too",
                ui_in.core.player.current_track().is_some_and(|track| track.title == song.title),
            );
            let failures = Rc::clone(&failures);
            let ui = Rc::clone(&ui_in);
            let tracks = tracks.clone();
            glib::timeout_add_local_once(std::time::Duration::from_secs(21), move || {
                times_check(&ui, &failures, tracks);
            });
        });
    }

    /// Start at 0:10, stop at 0:13: the song opens at its start and hands over
    /// to the next song at its stop; clearing the times puts it back whole.
    fn times_check(ui: &Rc<Ui>, failures: &Rc<Cell<i32>>, tracks: Vec<Track>) {
        let song = tracks[0].clone();
        if song.duration < 20.0 {
            report(failures, "a first song of 20 seconds or more for start and stop", false);
            ui.core.player.stop();
            return finish(failures);
        }
        let times = SongTimes::new(10_000, Some(13_000));
        let saved = ui.core.set_song_times(&song.title, &song.artist, times);
        report(failures, "the song keeps its times", saved.is_ok() && ui.core.song_times(&song) == times);
        ui.core.player.play_queue(tracks.clone(), 0);
        let ui_in = Rc::clone(ui);
        let failures_in = Rc::clone(failures);
        glib::timeout_add_local_once(std::time::Duration::from_millis(1500), move || {
            let position = ui_in.core.player.position().unwrap_or(0.0);
            report(
                &failures_in,
                &format!("the song opens at its start ({position:.2} s)"),
                (10.0..12.0).contains(&position),
            );
            let ui = Rc::clone(&ui_in);
            let failures = Rc::clone(&failures_in);
            glib::timeout_add_local_once(std::time::Duration::from_millis(3500), move || {
                let playing = ui.core.player.current_track();
                report(
                    &failures,
                    "the stop handed over to the next song",
                    playing.as_ref().is_some_and(|track| track.rel_path == tracks[1].rel_path),
                );
                let cleared = ui.core.set_song_times(&song.title, &song.artist, SongTimes::default());
                report(
                    &failures,
                    "clearing the times plays the song whole",
                    cleared.is_ok() && ui.core.player.times_of(&song).is_empty(),
                );
                ui.core.player.stop();
                finish(&failures);
            });
        });
    }

    fn flac_comments(ui: &Rc<Ui>, rel_path: &str) -> Option<std::collections::BTreeMap<String, Vec<String>>> {
        let data = std::fs::read(ui.core.music_root().join(rel_path)).ok()?;
        if !data.starts_with(b"fLaC") {
            return None;
        }
        Some(flaccy_shared::flac_tag::comments(&data))
    }

    fn report(failures: &Cell<i32>, expectation: &str, passed: bool) {
        if !passed {
            failures.set(failures.get() + 1);
        }
        crate::logger::info(
            "library",
            &format!("TrackInfoDrill {}: {expectation}", if passed { "PASS" } else { "FAIL" }),
        );
    }

    fn finish(failures: &Cell<i32>) {
        let verdict = if failures.get() == 0 {
            "TRACK INFO DRILL PASSED".to_string()
        } else {
            format!("TRACK INFO DRILL FAILED ({})", failures.get())
        };
        crate::logger::info("library", &verdict);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn failure(rel_path: &str, reason: &str) -> TagWriteFailure {
        TagWriteFailure { rel_path: rel_path.to_owned(), reason: reason.to_owned() }
    }

    #[test]
    fn a_change_every_file_took_says_only_that_it_is_saved() {
        assert_eq!(outcome_message(SAVED, &[]), "Saved");
        assert_eq!(outcome_message(REVERTED, &[]), "Original details restored");
    }

    #[test]
    fn a_file_that_took_no_tags_is_named_with_the_reason() {
        assert_eq!(
            outcome_message(SAVED, &[failure("Album/01 One.flac", "the file's tags are damaged")]),
            "Saved, but couldn't update tags in 01 One.flac \u{2014} the file's tags are damaged. The change is in Flaccy only."
        );
        assert_eq!(
            outcome_message(REVERTED, &[failure("01.flac", "one"), failure("02.flac", "two")]),
            "Original details restored, but couldn't update tags in 01.flac, 02.flac \u{2014} one; two. The change is in Flaccy only."
        );
    }

    #[test]
    fn an_album_on_a_drive_that_takes_no_writing_names_its_first_files_and_the_reason_once() {
        let failures: Vec<TagWriteFailure> =
            (1..=20).map(|number| unwritten(&format!("Album/{number:02}.flac"))).collect();
        assert_eq!(
            outcome_message(SAVED, &failures),
            "Saved, but couldn't update tags in 01.flac, 02.flac, \u{2026} \u{2014} the file couldn't be written. The change is in Flaccy only."
        );
    }
}
