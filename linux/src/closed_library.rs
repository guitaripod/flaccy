//! What Flaccy shows when the library cannot be opened: why, what helps, and another try. It used to end at launch without a
//! word, every time, on a full disk or in a folder it may not write to.

use crate::db::{self, Db};
use adw::prelude::*;
use gtk::{gio, glib};
use std::fs::File;
use std::io::ErrorKind;
use std::path::Path;
use std::rc::Rc;
use std::time::Duration;

/// Where a person without the menus of the main window can say what happened.
pub const ISSUES_URL: &str = "https://github.com/guitaripod/flaccy/issues";

/// Under this much free space SQLite cannot be sure of a journal beside the library.
const LEAST_SPACE: u64 = 8 * 1024 * 1024;

/// How long a try is seen to take, so that one that changes nothing does not look like a button that does nothing.
const TRY_TIME: Duration = Duration::from_millis(600);

const TRY_AGAIN: &str = "Try Again";

/// What keeps the library from being opened. The library itself stays as it was.
#[derive(Debug, PartialEq, Eq)]
pub enum Obstacle {
    /// The disk has no room for the little that opening the library writes.
    NoSpace,
    /// Anything else, in a few words that stand inside a sentence.
    Other(String),
}

impl Obstacle {
    /// Tells a full disk from everything else, by what SQLite answered or by the space that is left, which says nothing
    /// about a file that Flaccy may not read (`held_back`).
    fn new(error: &rusqlite::Error, held_back: bool, free_space: Option<u64>) -> Self {
        let is_full = error.sqlite_error_code() == Some(rusqlite::ErrorCode::DiskFull);
        if is_full || !held_back && free_space.is_some_and(|left| left < LEAST_SPACE) {
            Self::NoSpace
        } else {
            Self::Other(error.to_string().trim_end_matches('.').to_string())
        }
    }

    fn explanation(&self) -> String {
        match self {
            Self::NoSpace => "This computer has no free space left, and Flaccy needs a little to open your library. Free some, \
                then try again. Your music, playlists and plays are still here."
                .to_string(),
            Self::Other(reason) => format!(
                "Something keeps Flaccy from opening your library ({reason}). Check that you may read and write that file and \
                its folder, then try again. Your music, playlists and plays are still here."
            ),
        }
    }
}

/// Opens the library, or says what keeps it closed.
pub fn open() -> Result<Db, Obstacle> {
    let path = db::default_db_path();
    Db::open_with_recovery(&path)
        .map_err(|error| Obstacle::new(&error, is_held_back(&path), path.parent().and_then(crate::free_space::at)))
}

/// Whether the file is there and Flaccy may not read it.
fn is_held_back(path: &Path) -> bool {
    File::open(path).is_err_and(|error| error.kind() != ErrorKind::NotFound)
}

/// Says in a window why the library cannot be opened, until a try succeeds. `start` then opens Flaccy with it, and this
/// window goes away.
pub fn explain(app: &adw::Application, obstacle: &Obstacle, start: impl Fn(&adw::Application, Db) + 'static) {
    let again = pill(TRY_AGAIN);
    again.add_css_class("suggested-action");
    let report = pill("Report a Bug");
    let buttons = adw::WrapBox::builder().child_spacing(12).line_spacing(12).align(0.5).build();
    buttons.append(&again);
    buttons.append(&report);
    let page = adw::StatusPage::builder().title("Can’t Open Your Library").child(&buttons).build();
    let content = adw::ToolbarView::new();
    content.add_top_bar(&adw::HeaderBar::builder().show_title(false).build());
    content.set_content(Some(&page));
    let window = adw::ApplicationWindow::builder()
        .application(app)
        .title("Flaccy")
        .default_width(640)
        .default_height(580)
        .content(&content)
        .build();
    say(&page, obstacle);
    report.connect_clicked(glib::clone!(
        #[weak]
        window,
        move |_| gtk::UriLauncher::new(ISSUES_URL).launch(Some(&window), None::<&gio::Cancellable>, |_| {})
    ));
    let try_again = Rc::new(glib::clone!(
        #[weak]
        app,
        #[weak]
        page,
        #[weak]
        window,
        #[weak]
        again,
        move || match open() {
            Ok(library) => {
                start(&app, library);
                window.close();
            }
            Err(obstacle) => {
                say(&page, &obstacle);
                page.upcast_ref::<gtk::Widget>().announce(&obstacle.explanation(), gtk::AccessibleAnnouncementPriority::Medium);
                again.set_label(TRY_AGAIN);
                again.set_sensitive(true);
                again.grab_focus();
            }
        }
    ));
    again.connect_clicked(move |again| {
        again.set_label("Trying…");
        again.set_sensitive(false);
        let try_again = Rc::clone(&try_again);
        glib::timeout_add_local_once(TRY_TIME, move || try_again());
    });
    window.present();
    again.grab_focus();
}

fn say(page: &adw::StatusPage, obstacle: &Obstacle) {
    page.set_icon_name(Some(match obstacle {
        Obstacle::NoSpace => "drive-harddisk-symbolic",
        Obstacle::Other(_) => "dialog-warning-symbolic",
    }));
    page.set_description(Some(&glib::markup_escape_text(&obstacle.explanation())));
}

fn pill(label: &str) -> gtk::Button {
    gtk::Button::builder().label(label).css_classes(["pill"]).build()
}

#[cfg(test)]
mod tests {
    use super::*;

    const PLENTY: Option<u64> = Some(1 << 34);

    fn failure(code: std::ffi::c_int, message: Option<&str>) -> rusqlite::Error {
        rusqlite::Error::SqliteFailure(rusqlite::ffi::Error::new(code), message.map(str::to_string))
    }

    #[test]
    fn a_full_disk_is_named_by_what_sqlite_says_or_by_the_space_left() {
        let full = failure(rusqlite::ffi::SQLITE_FULL, None);
        let closed = failure(rusqlite::ffi::SQLITE_CANTOPEN, None);
        assert_eq!(Obstacle::new(&full, false, PLENTY), Obstacle::NoSpace);
        assert_eq!(Obstacle::new(&full, false, None), Obstacle::NoSpace);
        assert_eq!(Obstacle::new(&closed, false, Some(4096)), Obstacle::NoSpace);
        assert_ne!(Obstacle::new(&closed, true, Some(4096)), Obstacle::NoSpace);
    }

    #[test]
    fn a_file_flaccy_may_not_read_is_held_back_and_one_that_is_not_there_is_not() {
        use std::os::unix::fs::PermissionsExt;
        let path = std::env::temp_dir().join(format!("flaccy-held-back-{}.sqlite", std::process::id()));
        assert!(!is_held_back(&path));
        std::fs::write(&path, b"library").unwrap();
        assert!(!is_held_back(&path));
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o000)).unwrap();
        let held_back = is_held_back(&path);
        std::fs::remove_file(&path).unwrap();
        assert!(held_back);
    }

    #[test]
    fn anything_else_is_named_in_words_that_stand_inside_a_sentence() {
        let denied = failure(rusqlite::ffi::SQLITE_CANTOPEN, Some("The file can't be opened."));
        let obstacle = Obstacle::new(&denied, true, PLENTY);
        assert_eq!(obstacle, Obstacle::Other("The file can't be opened".to_string()));
        assert!(obstacle.explanation().contains("(The file can't be opened)"));
    }
}
