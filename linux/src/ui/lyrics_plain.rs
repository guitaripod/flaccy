//! The page of words that nobody timed. They are text to read at one's own pace, so no line is lit, and they can be marked
//! and copied.

use crate::ui::lyrics_fade;
use gtk::prelude::*;
use std::cell::Cell;
use std::rc::Rc;

/// What lies between two lines of a song, and between the rows one of them wraps into.
const BETWEEN_LINES: i32 = 12;
const BETWEEN_ROWS: i32 = 3;

pub struct PlainPage {
    pub scroll: gtk::ScrolledWindow,
    view: gtk::TextView,
    buttons: gtk::Box,
    /// How far a dock reaches over the page's foot.
    dock: Cell<i32>,
    size: gtk::TextTag,
    scale: Cell<f64>,
}

impl PlainPage {
    /// The page below `buttons`, which lie over its corner.
    pub fn new(buttons: &gtk::Box) -> Rc<Self> {
        let view = gtk::TextView::builder()
            .editable(false)
            .cursor_visible(false)
            .accepts_tab(false)
            .wrap_mode(gtk::WrapMode::WordChar)
            .pixels_below_lines(BETWEEN_LINES)
            .pixels_inside_wrap(BETWEEN_ROWS)
            .left_margin(16)
            .right_margin(16)
            .build();
        view.add_css_class("lyric-plain");
        view.update_property(&[gtk::accessible::Property::Label("Lyrics")]);
        let scroll = gtk::ScrolledWindow::builder()
            .hscrollbar_policy(gtk::PolicyType::Never)
            .child(&view)
            .vexpand(true)
            .build();
        let size = gtk::TextTag::new(None);
        view.buffer().tag_table().add(&size);
        let page = Rc::new(Self { scroll, view, buttons: buttons.clone(), dock: Cell::new(0), size, scale: Cell::new(1.0) });
        page.keep_clear();
        let weak = Rc::downgrade(&page);
        crate::ui::resize::watch_height(buttons, move |_, _| {
            if let Some(page) = weak.upgrade() {
                page.keep_clear();
            }
        });
        page
    }

    /// Shows a song's words from their beginning, however far down the last song's were read.
    pub fn show(&self, words: &str) {
        let buffer = self.view.buffer();
        buffer.set_text(words);
        crate::korean_lines::keep_words_whole_in(&buffer);
        self.scale_words();
        buffer.place_cursor(&buffer.start_iter());
        self.scroll.vadjustment().set_value(0.0);
    }

    /// Sets the words `scale` times as large as the stylesheet has them, with room between the lines to match.
    pub fn set_scale(&self, scale: f64) {
        self.scale.set(scale);
        self.view.set_pixels_below_lines((f64::from(BETWEEN_LINES) * scale).round() as i32);
        self.scale_words();
    }

    fn scale_words(&self) {
        let buffer = self.view.buffer();
        self.size.set_scale(self.scale.get());
        buffer.apply_tag(&self.size, &buffer.start_iter(), &buffer.end_iter());
    }

    /// Keeps clear of the buttons where they lie now and of a dock that reaches `dock` over the page's foot.
    pub fn keep_clear_of_dock(&self, dock: i32) {
        self.dock.set(dock);
        self.keep_clear();
    }

    /// Begins the words where the buttons no longer dim them, and ends them where the page's foot does not.
    fn keep_clear(&self) {
        let foot_of_the_buttons = self.buttons.margin_top() + self.buttons.height();
        self.view.set_top_margin(foot_of_the_buttons + lyrics_fade::BELOW as i32);
        self.view.set_bottom_margin(self.dock.get() + lyrics_fade::EDGE as i32);
    }
}
