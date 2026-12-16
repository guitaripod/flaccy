use crate::library::Track;
use crate::lyrics::LyricsResult;
use crate::meaning::{copy, focus_for, Reading, StoryOutcome};
use crate::ui::Ui;
use adw::prelude::*;
use flaccy_shared::lyrics::Document;
use flaccy_shared::meaning::{sung_lines, Focus, SongStory};
use gtk::glib;
use std::cell::Cell;
use std::rc::Rc;
use std::time::Duration;

const STATUS_FADE_MS: u64 = 110;
const CONTENT_FADE_MS: u64 = 170;
const READING_DELAY_MS: u64 = 25;
const STORY_DELAY_MS: u64 = 95;

/// What the worker reports back, in the order it learns it.
enum Update {
    Story(StoryOutcome),
    Asking(String),
    Reading(Reading),
}

/// The parts of the dialog an answer fills in.
struct View {
    generation: Cell<u64>,
    status: gtk::Revealer,
    status_label: gtk::Label,
    reading: gtk::Revealer,
    body: gtk::Label,
    note: gtk::Label,
    failure: gtk::Label,
    retry: gtk::Button,
    story: gtk::Revealer,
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
/// It opens at once on a loading state and fades the content in as it lands.
pub fn present(ui: &Rc<Ui>, track: Track, document: Document, line: Option<usize>) {
    let Some(focus) = focus_for(&document, line) else {
        return;
    };
    if sung_lines(&document).is_empty() {
        ui.core.toast(copy::NO_LYRICS);
        return;
    }
    let (view, content) = build(focus.as_ref());
    let view = Rc::new(view);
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
        let retry_track = track.clone();
        let retry_document = document.clone();
        let retry_focus = focus.clone();
        let retry = view.retry.clone();
        retry.connect_clicked(move |_| {
            ask(&ui, &retry_view, retry_track.clone(), retry_document.clone(), retry_focus.clone());
        });
    }
    dialog.set_focus(Some(&scroll));
    let scroll_top = scroll.clone();
    glib::idle_add_local_once(move || scroll_top.vadjustment().set_value(0.0));
    dialog.present(Some(&ui.window));
    ask(ui, &view, track, document, focus);
}

/// Asks for the story, then the reading, off the main thread. The dialog's
/// loading state stays up until the reading lands, then the reading and the
/// Grokipedia section fade in one after the other.
fn ask(ui: &Rc<Ui>, view: &Rc<View>, track: Track, document: Document, focus: Option<Focus>) {
    let generation = view.generation.get() + 1;
    view.generation.set(generation);
    reset(view);
    let db_path = ui.core.db_path.clone();
    let (server, model) = {
        let config = ui.core.config.borrow();
        (config.meaning_server.clone(), config.meaning_model.clone())
    };
    let (tx, rx) = async_channel::unbounded::<Update>();
    std::thread::Builder::new()
        .name("flaccy-meaning".into())
        .spawn(move || {
            let story = crate::meaning::story(&db_path, &track);
            let found = match &story {
                StoryOutcome::Found(story) => Some(story.clone()),
                _ => None,
            };
            if tx.send_blocking(Update::Story(story)).is_err() {
                return;
            }
            let reading = crate::meaning::reading(
                &db_path,
                &track,
                &document,
                focus.as_ref(),
                found.as_ref(),
                &server,
                &model,
                &|model| {
                    let _ = tx.send_blocking(Update::Asking(model.to_string()));
                },
            );
            let _ = tx.send_blocking(Update::Reading(reading));
        })
        .ok();
    let view = Rc::downgrade(view);
    glib::spawn_future_local(async move {
        let mut story = StoryOutcome::Missing;
        while let Ok(update) = rx.recv().await {
            let Some(view) = view.upgrade() else { return };
            if view.generation.get() != generation {
                return;
            }
            match update {
                Update::Story(outcome) => {
                    story = outcome;
                    view.status_label.set_label(copy::READING);
                }
                Update::Asking(model) => view.status_label.set_label(&copy::asking(&model)),
                Update::Reading(reading) => {
                    reveal(&view, &story, &reading, generation);
                    return;
                }
            }
        }
    });
}

fn reset(view: &View) {
    view.status_label.set_label(copy::LOOKING_UP);
    view.status.set_reveal_child(true);
    view.reading.set_reveal_child(false);
    view.story.set_reveal_child(false);
    view.body.set_visible(false);
    view.note.set_visible(false);
    view.failure.set_visible(false);
    view.retry.set_visible(false);
    view.grokipedia.set_visible(false);
    view.grokipedia_failure.set_visible(false);
}

fn reveal(view: &Rc<View>, story: &StoryOutcome, reading: &Reading, generation: u64) {
    configure_reading(view, reading);
    let has_story = configure_story(view, story);
    view.status.set_reveal_child(false);
    let reading_view = Rc::clone(view);
    glib::timeout_add_local_once(Duration::from_millis(READING_DELAY_MS), move || {
        if reading_view.generation.get() == generation {
            reading_view.reading.set_reveal_child(true);
        }
    });
    if has_story {
        let story_view = Rc::clone(view);
        glib::timeout_add_local_once(Duration::from_millis(STORY_DELAY_MS), move || {
            if story_view.generation.get() == generation {
                story_view.story.set_reveal_child(true);
            }
        });
    }
}

fn configure_reading(view: &View, reading: &Reading) {
    match reading {
        Reading::Answered { text, model } => {
            view.body.set_label(text);
            view.body.set_visible(true);
            let model = if model.is_empty() { "a local model" } else { model.as_str() };
            view.note.set_label(&copy::written_by(model));
            view.note.set_visible(true);
            view.failure.set_visible(false);
            view.retry.set_visible(false);
        }
        Reading::Failed { failure, reader } => {
            let model = if reader.model.is_empty() { "the model" } else { reader.model.as_str() };
            view.failure
                .set_label(&copy::model_failure(failure, &reader.server, model));
            view.failure.set_visible(true);
            view.retry.set_visible(true);
            view.body.set_visible(false);
            view.note.set_visible(false);
        }
    }
}

fn configure_story(view: &View, outcome: &StoryOutcome) -> bool {
    match outcome {
        StoryOutcome::Found(story) => {
            fill_story(view, story);
            view.grokipedia_failure.set_visible(false);
            true
        }
        StoryOutcome::Missing => {
            view.grokipedia.set_visible(false);
            view.grokipedia_failure.set_visible(false);
            false
        }
        StoryOutcome::Failed(failure) => {
            view.grokipedia.set_visible(false);
            view.grokipedia_failure
                .set_label(&copy::grokipedia_failure(*failure));
            view.grokipedia_failure.set_visible(true);
            true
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

fn revealer(child: &impl IsA<gtk::Widget>, duration: u64, revealed: bool) -> gtk::Revealer {
    gtk::Revealer::builder()
        .transition_type(gtk::RevealerTransitionType::Crossfade)
        .transition_duration(duration as u32)
        .reveal_child(revealed)
        .child(child)
        .build()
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

    let status_label = gtk::Label::builder().label(copy::LOOKING_UP).xalign(0.0).build();
    status_label.add_css_class("dim");
    let status_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    status_row.append(&adw::Spinner::new());
    status_row.append(&status_label);
    let status = revealer(&status_row, STATUS_FADE_MS, true);
    content.append(&status);

    let body = paragraphs("");
    body.set_visible(false);
    let note = gtk::Label::builder().xalign(0.0).wrap(true).visible(false).build();
    note.add_css_class("dim");
    note.add_css_class("caption");
    let failure = gtk::Label::builder().xalign(0.0).wrap(true).visible(false).build();
    failure.add_css_class("meaning-failure");
    let retry = gtk::Button::with_label(copy::TRY_AGAIN);
    retry.add_css_class("pill");
    retry.set_halign(gtk::Align::Start);
    retry.set_visible(false);
    let reading_box = gtk::Box::new(gtk::Orientation::Vertical, 12);
    reading_box.append(&body);
    reading_box.append(&note);
    reading_box.append(&failure);
    reading_box.append(&retry);
    let reading = revealer(&reading_box, CONTENT_FADE_MS, false);
    content.append(&reading);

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
    let grokipedia_failure = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .visible(false)
        .build();
    grokipedia_failure.add_css_class("dim");
    grokipedia_failure.add_css_class("caption");
    let story_box = gtk::Box::new(gtk::Orientation::Vertical, 8);
    story_box.append(&grokipedia);
    story_box.append(&grokipedia_failure);
    let story = revealer(&story_box, CONTENT_FADE_MS, false);
    content.append(&story);

    let view = View {
        generation: Cell::new(0),
        status,
        status_label,
        reading,
        body,
        note,
        failure,
        retry,
        story,
        grokipedia,
        grokipedia_body,
        grokipedia_credit,
        grokipedia_link,
        grokipedia_failure,
    };
    (view, content)
}
