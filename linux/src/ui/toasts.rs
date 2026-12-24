//! What a toast shows, for how long, and that a screen reader says it.

use adw::prelude::*;
use flaccy_shared::dotted_line::dots_kept;
use flaccy_shared::reading_pace;

/// Lines longer than this are hard to read, however wide the window.
const LETTERS_ACROSS: i32 = 60;

/// A toast with all of `message`, over as many lines as it takes, for as long as it takes to read. libadwaita's own
/// title is a single line that ends in "…" at the window's edge, and it takes the & of a song's title for markup.
pub fn toast(message: &str) -> adw::Toast {
    let toast = adw::Toast::builder().build();
    set_words(&toast, message);
    toast
}

/// Puts `toast` on screen and says it aloud, which libadwaita does for its own titles only.
pub fn show(overlay: &adw::ToastOverlay, toast: adw::Toast) {
    let words = toast.custom_title().and_downcast::<gtk::Label>().map(|label| label.text());
    overlay.add_toast(toast);
    if let Some(words) = words {
        say(overlay, &words);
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
    toast.set_custom_title(Some(&words));
    toast.set_timeout(reading_pace::seconds(message).ceil() as u32);
}

fn say(overlay: &adw::ToastOverlay, message: &str) {
    overlay.upcast_ref::<gtk::Widget>().announce(message, gtk::AccessibleAnnouncementPriority::Medium);
}
