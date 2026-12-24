use super::copy;
use super::read::ArtistNotes;
use crate::library::Track;
use crate::lyrics::Lyrics;
use crate::ui::prefs_sound::{PathNow, SignalPathCard};
use crate::ui::press::pressable;
use crate::ui::Ui;
use flaccy_shared::behind_the_song::{
    lyrics_window, year_chart_slots, Card, CreditLine, LYRICS_WINDOW_SIZE,
};
use flaccy_shared::song_listening::SongListening;
use gtk::gdk;
use gtk::pango;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

const YEARS_SHOWN: usize = 12;
/// The lines one lyric may take in the card; the full lyrics are a press away.
const LONGEST_LYRIC: i32 = 3;
const BAR_AREA: f64 = 56.0;
const ROW_ART: i32 = 40;
const PORTRAIT: i32 = 64;

/// The shell every card shares: an icon and a title over the content, and an
/// optional link at the foot.
pub struct Frame {
    pub root: gtk::Box,
    pub content: gtk::Box,
    footer: gtk::Button,
    footer_label: gtk::Label,
}

impl Frame {
    fn new(card: Card) -> Frame {
        let root = gtk::Box::new(gtk::Orientation::Vertical, 10);
        root.add_css_class("behind-card");
        root.add_css_class(&format!("behind-card-{}", card.id()));
        let header = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let icon = gtk::Image::from_icon_name(copy::icon(card));
        icon.set_pixel_size(14);
        icon.add_css_class("behind-card-icon");
        let title = gtk::Label::builder()
            .label(copy::title(card))
            .xalign(0.0)
            .hexpand(true)
            .build();
        title.add_css_class("behind-card-title");
        header.append(&icon);
        header.append(&title);
        let content = gtk::Box::new(gtk::Orientation::Vertical, 6);
        let footer_label = gtk::Label::new(None);
        let chevron = gtk::Image::from_icon_name("flaccy-chevron-right-symbolic");
        chevron.set_pixel_size(12);
        let footer_box = gtk::Box::new(gtk::Orientation::Horizontal, 4);
        footer_box.append(&footer_label);
        footer_box.append(&chevron);
        let footer = gtk::Button::builder()
            .child(&footer_box)
            .halign(gtk::Align::Start)
            .visible(false)
            .build();
        footer.add_css_class("flat");
        footer.add_css_class("behind-link");
        root.append(&header);
        root.append(&content);
        root.append(&footer);
        root.update_property(&[gtk::accessible::Property::Label(copy::title(card))]);
        Frame {
            root,
            content,
            footer,
            footer_label,
        }
    }

    fn set_footer(&self, label: &str, action: impl Fn() + 'static) {
        self.footer_label.set_label(label);
        self.footer.set_visible(true);
        self.footer.connect_clicked(move |_| action());
    }

    fn footer_text(&self, label: &str) {
        self.footer_label.set_label(label);
    }
}

fn text(classes: &[&str]) -> gtk::Label {
    let label = gtk::Label::builder()
        .xalign(0.0)
        .wrap(true)
        .wrap_mode(pango::WrapMode::WordChar)
        .build();
    for class in classes {
        label.add_css_class(class);
    }
    label
}

fn show_text(label: &gtk::Label, value: Option<&str>) {
    let value = value.filter(|value| !value.trim().is_empty());
    label.set_label(value.unwrap_or_default());
    label.set_visible(value.is_some());
}

/// A press anywhere on `widget` runs `action`, with the pointer a hand.
fn on_press(widget: &impl IsA<gtk::Widget>, action: impl Fn() + 'static) {
    let click = gtk::GestureClick::new();
    click.connect_released(move |gesture, _, _, _| {
        gesture.set_state(gtk::EventSequenceState::Claimed);
        action();
    });
    widget.add_controller(click);
    widget.set_cursor_from_name(Some("pointer"));
}

/// A few lines of the lyrics around the one being sung, moving on with the
/// song; a press opens the full lyrics.
pub struct LyricsCard {
    pub frame: Frame,
    lines: Vec<gtk::Label>,
    lyrics: RefCell<Option<Lyrics>>,
    shown: Cell<Option<isize>>,
}

impl LyricsCard {
    pub fn new(open: impl Fn() + Clone + 'static) -> LyricsCard {
        let frame = Frame::new(Card::Lyrics);
        frame.content.set_spacing(4);
        let lines: Vec<gtk::Label> = (0..LYRICS_WINDOW_SIZE)
            .map(|_| {
                let line = text(&["behind-lyric"]);
                line.set_lines(LONGEST_LYRIC);
                line.set_ellipsize(pango::EllipsizeMode::End);
                frame.content.append(&line);
                line
            })
            .collect();
        on_press(&frame.content, open.clone());
        frame.set_footer("Open Lyrics", open);
        LyricsCard {
            frame,
            lines,
            lyrics: RefCell::new(None),
            shown: Cell::new(None),
        }
    }

    pub fn show(&self, lyrics: Option<&Lyrics>, position: f64) {
        *self.lyrics.borrow_mut() = lyrics.cloned();
        self.shown.set(None);
        self.tick(position);
    }

    /// Moves the window to the line sung at `position`, redrawing only when
    /// the line changes.
    pub fn tick(&self, position: f64) {
        let lyrics = self.lyrics.borrow();
        let Some(lyrics) = lyrics.as_ref() else {
            return;
        };
        let window = lyrics_window(&lyrics.document, lyrics.song_time(position));
        if self.shown.replace(Some(window.position)) == Some(window.position) {
            return;
        }
        for (index, label) in self.lines.iter().enumerate() {
            let line = window.lines.get(index);
            label.set_label(line.map(String::as_str).unwrap_or_default());
            label.set_visible(line.is_some());
            if window.is_lit(index) {
                label.remove_css_class("behind-lyric-dim");
            } else {
                label.add_css_class("behind-lyric-dim");
            }
        }
        let spoken = format!("{}, {}", copy::title(Card::Lyrics), window.lines.join(" "));
        self.frame
            .content
            .update_property(&[gtk::accessible::Property::Label(&spoken)]);
    }
}

/// The person's own history with the song: where it stands, how often and
/// how long, a bar per year, and when they first and last heard it.
pub struct YouCard {
    pub frame: Frame,
    headline: gtk::Label,
    tally: gtk::Label,
    bars: YearBars,
    dates: gtk::Label,
}

impl YouCard {
    pub fn new() -> YouCard {
        let frame = Frame::new(Card::You);
        let headline = text(&["behind-headline"]);
        let tally = text(&["behind-tally"]);
        let bars = YearBars::new();
        let dates = text(&["caption", "dim"]);
        frame.content.append(&headline);
        frame.content.append(&tally);
        frame.content.append(&bars.root);
        frame.content.append(&dates);
        YouCard {
            frame,
            headline,
            tally,
            bars,
            dates,
        }
    }

    pub fn show(&self, listening: &SongListening, seconds: i64, artist: &str) {
        self.headline
            .set_label(&copy::headline(listening.standing(), artist));
        let line = copy::tally(listening.standing(), listening.plays, seconds);
        self.tally.set_label(line.as_deref().unwrap_or_default());
        self.tally.set_visible(line.is_some());
        let years = listening.timeline(YEARS_SHOWN).to_vec();
        let charted = years.len() >= 2;
        self.bars.show(&years);
        self.bars.root.set_visible(charted);
        let now = chrono::Utc::now().timestamp();
        let mut parts = Vec::new();
        if let Some(first) = listening.first_unix {
            parts.push(copy::first_played(first));
        }
        if let Some(last) = listening.last_unix.filter(|_| listening.plays > 1) {
            parts.push(copy::last_played(last, now));
        }
        if let Some((year, _)) = listening.peak_year().filter(|_| charted) {
            parts.push(copy::peak_year(year));
        }
        show_text(&self.dates, Some(&parts.join("\n")));
    }
}

/// One bar per year of plays, the tallest the peak in the album's accent,
/// with the first and last year under the ends. The accent comes from the
/// area's own style, so a new album's colours repaint it without a call.
struct YearBars {
    root: gtk::Box,
    area: gtk::DrawingArea,
    years: Rc<RefCell<Vec<(i32, i64)>>>,
    labels: gtk::Grid,
    first: gtk::Label,
    last: gtk::Label,
}

impl YearBars {
    fn new() -> YearBars {
        let years: Rc<RefCell<Vec<(i32, i64)>>> = Rc::default();
        let area = gtk::DrawingArea::builder()
            .content_height(BAR_AREA as i32)
            .hexpand(true)
            .build();
        area.add_css_class("accent");
        {
            let years = Rc::clone(&years);
            area.set_draw_func(move |area, context, width, height| {
                draw_bars(area, context, width as f64, height as f64, &years.borrow());
            });
        }
        let first = text(&["caption", "dim", "numeric"]);
        let last = text(&["caption", "dim", "numeric"]);
        last.set_xalign(1.0);
        let labels = gtk::Grid::builder()
            .column_homogeneous(true)
            .hexpand(true)
            .build();
        let root = gtk::Box::new(gtk::Orientation::Vertical, 4);
        root.set_margin_top(6);
        root.set_margin_bottom(4);
        root.append(&area);
        root.append(&labels);
        YearBars {
            root,
            area,
            years,
            labels,
            first,
            last,
        }
    }

    fn show(&self, years: &[(i32, i64)]) {
        *self.years.borrow_mut() = years.to_vec();
        self.place_labels(years.len());
        self.first.set_label(
            &years
                .first()
                .map(|(year, _)| year.to_string())
                .unwrap_or_default(),
        );
        self.last.set_label(
            &years
                .last()
                .filter(|_| years.len() > 1)
                .map(|(year, _)| year.to_string())
                .unwrap_or_default(),
        );
        self.area.queue_draw();
    }

    /// Puts the first year under the first bar and the last at the trailing
    /// edge: the grid has one homogeneous column per slot of the chart.
    fn place_labels(&self, count: usize) {
        let slots = year_chart_slots(count) as i32;
        let start = slots - count as i32;
        for label in [&self.first, &self.last] {
            if label.parent().is_some() {
                self.labels.remove(label);
            }
        }
        if count > 0 {
            self.labels.attach(&self.first, start, 0, slots - start, 1);
            self.labels.attach(&self.last, 0, 0, slots, 1);
        }
    }
}

/// The bars of a timeline in the chart's slots, the years in the last ones and
/// empty ticks before them, mirrored right to left with the layout.
fn draw_bars(
    area: &gtk::DrawingArea,
    context: &gtk::cairo::Context,
    width: f64,
    height: f64,
    years: &[(i32, i64)],
) {
    if years.is_empty() {
        return;
    }
    let accent = area.color();
    let ink = area.parent().map_or(accent, |parent| parent.color());
    let peak = years
        .iter()
        .map(|(_, plays)| *plays)
        .max()
        .unwrap_or(1)
        .max(1) as f64;
    let gap = 4.0;
    let slots = year_chart_slots(years.len());
    let ticks = slots - years.len();
    let bar = ((width - gap * (slots as f64 - 1.0)) / slots as f64).max(1.0);
    let rtl = area.direction() == gtk::TextDirection::Rtl;
    let origin = |slot: usize| {
        let from_start = slot as f64 * (bar + gap);
        if rtl {
            width - from_start - bar
        } else {
            from_start
        }
    };
    context.set_source_rgba(
        ink.red() as f64,
        ink.green() as f64,
        ink.blue() as f64,
        0.12,
    );
    for slot in 0..ticks {
        crate::ui::prefs_sound::rounded_rectangle(
            context,
            origin(slot),
            height - 2.0,
            bar,
            2.0,
            1.0,
        );
        context.fill().ok();
    }
    for (index, (_, plays)) in years.iter().enumerate() {
        let plays = *plays as f64;
        let tall = if plays > 0.0 {
            (height * plays / peak).max(4.0)
        } else {
            2.0
        };
        if plays == peak {
            context.set_source_rgba(
                accent.red() as f64,
                accent.green() as f64,
                accent.blue() as f64,
                1.0,
            );
        } else {
            let alpha = if plays > 0.0 { 0.35 } else { 0.12 };
            context.set_source_rgba(
                ink.red() as f64,
                ink.green() as f64,
                ink.blue() as f64,
                alpha,
            );
        }
        let radius = 3.0_f64.min(bar / 2.0).min(tall / 2.0);
        crate::ui::prefs_sound::rounded_rectangle(
            context,
            origin(ticks + index),
            height - tall,
            bar,
            tall,
            radius,
        );
        context.fill().ok();
    }
}

/// How the song reaches the person: the same three stages and verdict as
/// Settings → Sound, with a link to the equalizer.
pub struct SoundCard {
    pub frame: Frame,
    path: SignalPathCard,
}

impl SoundCard {
    pub fn new(open: impl Fn() + 'static) -> SoundCard {
        let frame = Frame::new(Card::Sound);
        let path = SignalPathCard::new();
        path.root.remove_css_class("card");
        path.root.add_css_class("behind-path");
        frame.content.append(&path.root);
        frame.set_footer("Equalizer", open);
        SoundCard { frame, path }
    }

    pub fn show(&self, now: &PathNow) {
        self.path.show_now(now, now.output_kind_label());
    }
}

/// Who made the song: a portrait, what MusicBrainz and Wikipedia say, and the
/// person's own history with them.
pub struct ArtistCard {
    pub frame: Frame,
    portrait: adw::Avatar,
    name: gtk::Label,
    eyebrow: gtk::Label,
    life: gtk::Label,
    story: gtk::Label,
    standing: gtk::Label,
    library: gtk::Label,
}

impl ArtistCard {
    pub fn new(open: impl Fn() + Clone + 'static) -> ArtistCard {
        let frame = Frame::new(Card::Artist);
        let portrait = adw::Avatar::new(PORTRAIT, None, true);
        portrait.set_valign(gtk::Align::Center);
        let eyebrow = text(&["behind-eyebrow"]);
        let name = text(&["behind-artist-name"]);
        let life = text(&["caption", "dim"]);
        let heading = gtk::Box::new(gtk::Orientation::Vertical, 2);
        heading.set_valign(gtk::Align::Center);
        heading.set_hexpand(true);
        heading.append(&eyebrow);
        heading.append(&name);
        heading.append(&life);
        let top = gtk::Box::new(gtk::Orientation::Horizontal, 14);
        top.append(&portrait);
        top.append(&heading);
        on_press(&top, open.clone());
        let story = text(&["behind-story"]);
        story.set_lines(6);
        story.set_ellipsize(pango::EllipsizeMode::End);
        let standing = text(&["behind-tally"]);
        let library = text(&["caption", "dim"]);
        frame.content.set_spacing(8);
        frame.content.append(&top);
        frame.content.append(&story);
        frame.content.append(&standing);
        frame.content.append(&library);
        frame.set_footer("Open Artist", open);
        ArtistCard {
            frame,
            portrait,
            name,
            eyebrow,
            life,
            story,
            standing,
            library,
        }
    }

    pub fn show(&self, notes: &ArtistNotes) {
        self.name.set_label(&notes.name);
        self.portrait.set_text(Some(&notes.name));
        show_text(
            &self.eyebrow,
            notes.eyebrow.as_deref().map(str::to_uppercase).as_deref(),
        );
        show_text(&self.life, notes.life_line.as_deref());
        show_text(&self.story, notes.story.as_deref());
        show_text(
            &self.standing,
            copy::artist_standing(notes.plays, notes.rank).as_deref(),
        );
        show_text(
            &self.library,
            copy::artist_library(notes.songs, notes.albums, notes.first_year).as_deref(),
        );
    }

    pub fn set_portrait(&self, texture: Option<&gdk::Texture>) {
        self.portrait.set_custom_image(texture);
    }
}

/// The song's credits, role over value, one fact a row.
pub struct CreditsCard {
    pub frame: Frame,
    grid: gtk::Grid,
}

impl CreditsCard {
    pub fn new(open: impl Fn() + 'static) -> CreditsCard {
        let frame = Frame::new(Card::Credits);
        let grid = gtk::Grid::builder()
            .row_spacing(8)
            .column_spacing(16)
            .build();
        frame.content.append(&grid);
        frame.set_footer("Get Info", open);
        CreditsCard { frame, grid }
    }

    pub fn show(&self, lines: &[CreditLine]) {
        while let Some(child) = self.grid.first_child() {
            self.grid.remove(&child);
        }
        for (row, line) in lines.iter().enumerate() {
            let role = gtk::Label::builder()
                .label(copy::role(line.role))
                .xalign(0.0)
                .yalign(0.0)
                .build();
            role.add_css_class("dim");
            role.add_css_class("caption-heading");
            let value = text(&["behind-credit"]);
            value.set_label(&copy::value(&line.value));
            value.set_hexpand(true);
            value.set_selectable(false);
            self.grid.attach(&role, 0, row as i32, 1, 1);
            self.grid.attach(&value, 1, row as i32, 1, 1);
        }
    }
}

/// What plays next: a few songs to jump to and how many more wait.
pub struct UpNextCard {
    pub frame: Frame,
    rows: gtk::Box,
}

impl UpNextCard {
    pub fn new(open: impl Fn() + 'static) -> UpNextCard {
        let frame = Frame::new(Card::UpNext);
        let rows = gtk::Box::new(gtk::Orientation::Vertical, 2);
        frame.content.append(&rows);
        frame.set_footer("Open Queue", open);
        UpNextCard { frame, rows }
    }

    /// `tracks` start right after the song playing; `jump` takes the offset
    /// of the row pressed.
    pub fn show(&self, ui: &Rc<Ui>, tracks: &[Track], count: usize, jump: Rc<dyn Fn(usize)>) {
        while let Some(child) = self.rows.first_child() {
            self.rows.remove(&child);
        }
        for (offset, track) in tracks.iter().enumerate() {
            let row = pressable(&up_next_row(ui, track));
            row.add_css_class("behind-row");
            row.set_tooltip_text(Some(&format!("{} — {}", track.title, track.artist)));
            let jump = Rc::clone(&jump);
            row.connect_clicked(move |_| jump(offset));
            self.rows.append(&row);
        }
        let more = count.saturating_sub(tracks.len());
        self.frame.footer_text(&if more > 0 {
            copy::more_in_queue(more)
        } else {
            "Open Queue".to_string()
        });
    }
}

fn up_next_row(ui: &Rc<Ui>, track: &Track) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    let art = gtk::Picture::builder()
        .width_request(ROW_ART)
        .height_request(ROW_ART)
        .content_fit(gtk::ContentFit::Cover)
        .build();
    art.set_overflow(gtk::Overflow::Hidden);
    art.add_css_class("cover");
    art.set_paintable(Some(
        &ui.core
            .artwork
            .placeholder(&format!("{}|{}", track.album, track.artist)),
    ));
    crate::ui::artwork::follow_picture(&ui.core, &art, &track.album, &track.artist, ROW_ART as u32);
    let words = gtk::Box::new(gtk::Orientation::Vertical, 1);
    words.set_valign(gtk::Align::Center);
    words.set_hexpand(true);
    let title = gtk::Label::builder()
        .label(&track.title)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    title.add_css_class("heading");
    let artist = gtk::Label::builder()
        .label(&track.artist)
        .xalign(0.0)
        .ellipsize(pango::EllipsizeMode::End)
        .build();
    artist.add_css_class("caption");
    artist.add_css_class("dim");
    words.append(&title);
    words.append(&artist);
    row.append(&art);
    row.append(&words);
    row
}
