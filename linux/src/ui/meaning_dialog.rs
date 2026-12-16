use crate::library::Track;
use crate::lyrics::LyricsResult;
use crate::meaning::{copy, focus_for, Reading, StoryOutcome};
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_shared::lyrics::Document;
use flaccy_shared::meaning::{sung_lines, Focus, SongStory};
use gtk::glib;
use std::path::Path;
use std::rc::Rc;

/// What the worker found for one question.
struct Loaded {
    story: StoryOutcome,
    reading: Reading,
}

/// The parts of the dialog an answer fills in.
struct View {
    status: gtk::Box,
    status_label: gtk::Label,
    body: gtk::Label,
    note: gtk::Label,
    failure: gtk::Label,
    retry: gtk::Button,
    grokipedia: gtk::Box,
    grokipedia_body: gtk::Box,
    grokipedia_credit: gtk::Label,
    grokipedia_link: gtk::LinkButton,
    grokipedia_failure: gtk::Label,
}

/// Opens the dialog on the playing song once its lyrics are read, for the
/// `FLACCY_DEMO_MEANING` hook (`song`, or a line's index).
pub fn present_for_current(ui: &Rc<Ui>, line: Option<usize>) {
    let Some(track) = ui.core.player.current_track() else {
        ui.core.toast("Play a song with lyrics to see what they mean.");
        return;
    };
    let (tx, rx) = async_channel::bounded::<Option<LyricsResult>>(1);
    let db_path = ui.core.db_path.clone();
    let music_root = ui.core.music_root();
    let for_thread = track.clone();
    std::thread::spawn(move || {
        let outcome = crate::lyrics::fetch_shared(&db_path, &music_root, &for_thread, crate::lyrics::Pace::Immediate);
        let _ = tx.send_blocking(outcome);
    });
    let ui = Rc::clone(ui);
    glib::spawn_future_local(async move {
        match rx.recv().await {
            Ok(Some(LyricsResult::Found(lyrics))) => present(&ui, track, lyrics.document, line),
            _ => ui.core.toast(copy::NO_LYRICS),
        }
    });
}

/// Opens the Meaning dialog: what line `line` of the document means, or with
/// `None` what the whole song is about, beside what Grokipedia says about it.
/// The dialog appears only once the reading has loaded.
pub fn present(ui: &Rc<Ui>, track: Track, document: Document, line: Option<usize>) {
    let Some(focus) = focus_for(&document, line) else {
        return;
    };
    if sung_lines(&document).is_empty() {
        ui.core.toast(copy::NO_LYRICS);
        return;
    }
    let ui_for_done = Rc::clone(ui);
    let for_done_track = track.clone();
    let for_done_document = document.clone();
    let for_done_focus = focus.clone();
    load_in_background(ui, track, document, focus, move |loaded| {
        present_loaded(&ui_for_done, for_done_track, for_done_document, for_done_focus, loaded);
    });
}

fn present_loaded(ui: &Rc<Ui>, track: Track, document: Document, focus: Option<Focus>, loaded: Loaded) {
    let (view, content) = build(focus.as_ref());
    let view = Rc::new(view);
    show_story(&view, &loaded.story);
    show_reading(&view, &loaded.reading);
    let title = adw::WindowTitle::new(copy::TITLE, &format!("{} — {}", track.title, track.artist));
    let header = adw::HeaderBar::builder().title_widget(&title).build();
    let scroll = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(
            &adw::Clamp::builder()
                .maximum_size(620)
                .child(&content)
                .build(),
        )
        .build();
    scroll.set_focusable(true);
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&header);
    toolbar.set_content(Some(&scroll));
    let dialog = adw::Dialog::builder()
        .title(copy::TITLE)
        .content_width(540)
        .content_height(640)
        .child(&toolbar)
        .build();
    {
        let ui = Rc::clone(ui);
        let retry_view = Rc::clone(&view);
        let retry = view.retry.clone();
        retry.connect_clicked(move |_| {
            reload(&ui, &retry_view, track.clone(), document.clone(), focus.clone());
        });
    }
    dialog.set_focus(Some(&scroll));
    let scroll_top = scroll.clone();
    glib::idle_add_local_once(move || scroll_top.vadjustment().set_value(0.0));
    dialog.present(Some(&ui.window));
}

/// Asks for the story and the reading off the main thread, then calls `done`
/// on the main thread once both have landed.
fn load_in_background(
    ui: &Rc<Ui>,
    track: Track,
    document: Document,
    focus: Option<Focus>,
    done: impl FnOnce(Loaded) + 'static,
) {
    let db_path = ui.core.db_path.clone();
    let (server, model) = {
        let config = ui.core.config.borrow();
        (config.meaning_server.clone(), config.meaning_model.clone())
    };
    let (tx, rx) = async_channel::bounded::<Loaded>(1);
    let for_thread = track.clone();
    let document_for_thread = document.clone();
    let focus_for_thread = focus.clone();
    std::thread::Builder::new()
        .name("flaccy-meaning".into())
        .spawn(move || {
            let loaded = read_meaning(
                &db_path,
                &for_thread,
                &document_for_thread,
                focus_for_thread.as_ref(),
                &server,
                &model,
            );
            let _ = tx.send_blocking(loaded);
        })
        .ok();
    glib::spawn_future_local(async move {
        if let Ok(loaded) = rx.recv().await {
            done(loaded);
        }
    });
}

fn read_meaning(
    db_path: &Path,
    track: &Track,
    document: &Document,
    focus: Option<&Focus>,
    server: &str,
    model: &str,
) -> Loaded {
    let story = crate::meaning::story(db_path, track);
    let found = match &story {
        StoryOutcome::Found(story) => Some(story.clone()),
        _ => None,
    };
    let reading = crate::meaning::reading(
        db_path,
        track,
        document,
        focus,
        found.as_ref(),
        server,
        model,
        &|_| {},
    );
    Loaded { story, reading }
}

fn reload(ui: &Rc<Ui>, view: &Rc<View>, track: Track, document: Document, focus: Option<Focus>) {
    view.status.set_visible(true);
    view.status_label.set_label(copy::READING);
    view.body.set_visible(false);
    view.note.set_visible(false);
    view.failure.set_visible(false);
    view.retry.set_visible(false);
    view.grokipedia.set_visible(false);
    view.grokipedia_failure.set_visible(false);
    let view_for_done = Rc::downgrade(view);
    load_in_background(ui, track, document, focus, move |loaded| {
        let Some(view) = view_for_done.upgrade() else { return };
        show_story(&view, &loaded.story);
        show_reading(&view, &loaded.reading);
    });
}

fn show_story(view: &View, outcome: &StoryOutcome) {
    match outcome {
        StoryOutcome::Found(story) => fill_story(view, story),
        StoryOutcome::Missing => view.grokipedia.set_visible(false),
        StoryOutcome::Failed(failure) => {
            view.grokipedia.set_visible(false);
            view.grokipedia_failure
                .set_label(&copy::grokipedia_failure(*failure));
            view.grokipedia_failure.set_visible(true);
        }
    }
}

fn fill_story(view: &View, story: &SongStory) {
    while let Some(child) = view.grokipedia_body.first_child() {
        view.grokipedia_body.remove(&child);
    }
    if !story.lead.is_empty() {
        view.grokipedia_body.append(&paragraphs(&story.lead));
    }
    for section in &story.sections {
        let heading = gtk::Label::builder()
            .label(&section.heading)
            .xalign(0.0)
            .wrap(true)
            .margin_top(6)
            .build();
        heading.add_css_class("heading");
        view.grokipedia_body.append(&heading);
        view.grokipedia_body.append(&paragraphs(&section.body));
    }
    view.grokipedia_credit
        .set_label(&copy::grokipedia_credit(&story.article));
    view.grokipedia_link.set_uri(&story.url);
    view.grokipedia.set_visible(true);
}

fn show_reading(view: &View, reading: &Reading) {
    view.status.set_visible(false);
    match reading {
        Reading::Answered { text, model } => {
            view.body.set_label(text);
            view.body.set_visible(true);
            let model = if model.is_empty() { "a local model" } else { model.as_str() };
            view.note.set_label(&copy::written_by(model));
            view.note.set_visible(true);
        }
        Reading::Failed { failure, reader } => {
            let model = if reader.model.is_empty() { "the model" } else { reader.model.as_str() };
            view.failure
                .set_label(&copy::model_failure(failure, &reader.server, model));
            view.failure.set_visible(true);
            view.retry.set_visible(true);
        }
    }
}

/// A wrapped body label for text whose paragraphs are separated by blank
/// lines.
fn paragraphs(text: &str) -> gtk::Label {
    let label = gtk::Label::builder()
        .label(text)
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(gtk::pango::WrapMode::WordChar)
        .build();
    label.add_css_class("meaning-text");
    label
}

fn build(focus: Option<&Focus>) -> (View, gtk::Box) {
    let content = gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(14)
        .margin_top(18)
        .margin_bottom(24)
        .margin_start(22)
        .margin_end(22)
        .build();
    if let Some(focus) = focus {
        let quote = gtk::Label::builder()
            .label(&focus.line)
            .xalign(0.0)
            .wrap(true)
            .wrap_mode(gtk::pango::WrapMode::WordChar)
            .build();
        quote.add_css_class("meaning-quote");
        content.append(&quote);
    }
    let heading = gtk::Label::builder()
        .label(if focus.is_some() { copy::LINE_HEADER } else { copy::SONG_HEADER })
        .xalign(0.0)
        .build();
    heading.add_css_class("title-4");
    content.append(&heading);

    let status_label = gtk::Label::builder().label(copy::READING).xalign(0.0).build();
    status_label.add_css_class("dim");
    let status = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    status.append(&adw::Spinner::new());
    status.append(&status_label);
    status.set_visible(false);
    content.append(&status);

    let body = paragraphs("");
    body.set_visible(false);
    content.append(&body);
    let note = gtk::Label::builder().xalign(0.0).wrap(true).visible(false).build();
    note.add_css_class("dim");
    note.add_css_class("caption");
    content.append(&note);
    let failure = gtk::Label::builder().xalign(0.0).wrap(true).visible(false).build();
    failure.add_css_class("meaning-failure");
    content.append(&failure);
    let retry = gtk::Button::with_label(copy::TRY_AGAIN);
    retry.add_css_class("pill");
    retry.set_halign(gtk::Align::Start);
    retry.set_visible(false);
    content.append(&retry);

    let grokipedia_heading = gtk::Label::builder()
        .label(copy::GROKIPEDIA_HEADER)
        .xalign(0.0)
        .margin_top(12)
        .build();
    grokipedia_heading.add_css_class("title-4");
    let grokipedia_body = gtk::Box::new(gtk::Orientation::Vertical, 8);
    let grokipedia_credit = gtk::Label::builder().xalign(0.0).wrap(true).build();
    grokipedia_credit.add_css_class("dim");
    grokipedia_credit.add_css_class("caption");
    let grokipedia_link = gtk::LinkButton::with_label("https://grokipedia.com", copy::READ_ON_GROKIPEDIA);
    grokipedia_link.set_halign(gtk::Align::Start);
    let grokipedia = gtk::Box::new(gtk::Orientation::Vertical, 8);
    grokipedia.append(&grokipedia_heading);
    grokipedia.append(&grokipedia_body);
    grokipedia.append(&grokipedia_credit);
    grokipedia.append(&grokipedia_link);
    grokipedia.set_visible(false);
    content.append(&grokipedia);
    let grokipedia_failure = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .margin_top(12)
        .visible(false)
        .build();
    grokipedia_failure.add_css_class("dim");
    grokipedia_failure.add_css_class("caption");
    content.append(&grokipedia_failure);

    let view = View {
        status,
        status_label,
        body,
        note,
        failure,
        retry,
        grokipedia,
        grokipedia_body,
        grokipedia_credit,
        grokipedia_link,
        grokipedia_failure,
    };
    (view, content)
}
