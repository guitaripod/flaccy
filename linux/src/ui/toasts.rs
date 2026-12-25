//! What a toast shows, for how long, and that a screen reader says it.

use adw::prelude::*;
use flaccy_shared::dotted_line::dots_kept;
use flaccy_shared::reading_pace;

/// Lines longer than this are hard to read, however wide the window.
const LETTERS_ACROSS: i32 = 60;
/// The fewest it is given, however narrow the window.
const FEWEST_LETTERS: i32 = 12;
/// What stands beside the message in a toast and around it, in pixels: its margins, its padding and the button that closes it.
const BESIDE_THE_WORDS: i32 = 160;
/// How wide the button of one that has something to press is.
const BUTTON: i32 = 80;

/// A toast with all of `message`, over as many lines as it takes, for as long as it takes to read. libadwaita's own
/// title is a single line that ends in "…" at the window's edge, and it takes the & of a song's title for markup.
pub fn toast(message: &str) -> adw::Toast {
    let toast = adw::Toast::builder().build();
    set_words(&toast, message);
    toast
}

/// Puts `toast` on screen and says it aloud, which libadwaita does for its own titles only.
pub fn show(overlay: &adw::ToastOverlay, toast: adw::Toast) {
    let words = toast.custom_title().and_downcast::<gtk::Label>();
    if let Some(words) = &words {
        words.set_max_width_chars(letters_across(overlay, words, toast.button_label().is_some()));
    }
    overlay.add_toast(toast);
    if let Some(words) = words {
        say(overlay, &words.text());
    }
}

/// Gives a toast that is already on screen another message, and the time to read that one.
pub fn say_instead(overlay: &adw::ToastOverlay, toast: &adw::Toast, message: &str) {
    set_words(toast, message);
    say(overlay, message);
}

fn set_words(toast: &adw::Toast, message: &str) {
    let words = gtk::Label::builder()
        .label(dots_kept(message))
        .wrap(true)
        .xalign(0.0)
        .max_width_chars(LETTERS_ACROSS)
        .css_classes(["heading"])
        .build();
    words.connect_root_notify(|words| {
        if let Some(toast) = std::iter::successors(words.parent(), |widget| widget.parent()).find(|widget| widget.css_name() == "toast") {
            keep_button_whole(&toast);
        }
    });
    toast.set_custom_title(Some(&words));
    toast.set_timeout(reading_pace::seconds(message).ceil() as u32);
}

/// How many letters a line of the message has room for. libadwaita makes a toast as high as its message is at the width it
/// would like, so one that wants more than a narrow window has is lower than its lines.
fn letters_across(overlay: &adw::ToastOverlay, words: &gtk::Label, has_button: bool) -> i32 {
    let taken = if has_button { BESIDE_THE_WORDS + BUTTON } else { BESIDE_THE_WORDS };
    let letter = words.pango_context().metrics(None, None).approximate_char_width() / gtk::pango::SCALE;
    ((overlay.width() - taken) / letter.max(1)).clamp(FEWEST_LETTERS, LETTERS_ACROSS)
}

/// Has the message give way to the button beside it in a narrow window. libadwaita shortens the button to dots first, and
/// makes both only once the toast has its turn on screen.
fn keep_button_whole(widget: &gtk::Widget) {
    if let Some(label) = widget.downcast_ref::<gtk::Label>().filter(|label| label.parent().is_some_and(|parent| parent.is::<gtk::Button>())) {
        label.set_ellipsize(gtk::pango::EllipsizeMode::None);
    }
    std::iter::successors(widget.first_child(), |child| child.next_sibling()).for_each(|child| keep_button_whole(&child));
}

fn say(overlay: &adw::ToastOverlay, message: &str) {
    overlay.upcast_ref::<gtk::Widget>().announce(message, gtk::AccessibleAnnouncementPriority::Medium);
}
