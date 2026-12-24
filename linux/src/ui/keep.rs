//! Keeping songs from a server on this computer: the Download button beside a
//! list or an album, and what the Download entries of the menus do.

use crate::events::AppEvent;
use crate::ui::servers::{download_quality_name, format_bytes};
use crate::ui::{context, Ui};
use adw::prelude::*;
use flaccy_library::remote::downloads::Standing;
use flaccy_library::remote::service::Remote;
use flaccy_shared::load_progress::group_digits;
use flaccy_shared::remote::download_ledger::DownloadProgress;
use gtk::{gio, glib};
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};
use std::sync::Arc;
use std::time::Duration;

/// More songs than this, or more room, is asked about before it starts.
const MANY_SONGS: usize = 100;
const MANY_BYTES: u64 = 1024 * 1024 * 1024;

const SHORTEST_WAIT: Duration = Duration::from_millis(250);
const RING_SIDE: i32 = 16;

/// Downloads what is missing of these songs, after a yes when that is a lot.
/// Songs in the music folder are left as they are.
pub(crate) fn download(ui: &Rc<Ui>, paths: Vec<String>) {
    let Some(remote) = crate::remote::handle() else {
        return;
    };
    let ui = Rc::clone(ui);
    glib::spawn_future_local(async move {
        let counted = gio::spawn_blocking(move || {
            let missing = remote.missing(&paths);
            let bytes = remote.expected_bytes(&missing);
            (missing, bytes)
        });
        let Ok((missing, bytes)) = counted.await else { return };
        if missing.len() > MANY_SONGS || bytes > MANY_BYTES {
            ask(&ui, remote, missing, bytes);
        } else {
            remote.pin(&missing);
        }
    });
}

fn ask(ui: &Rc<Ui>, remote: &'static Arc<Remote>, missing: Vec<String>, bytes: u64) {
    let quality = download_quality_name(ui.core.config.borrow().remote_download_quality());
    let body = if bytes > 0 {
        format!("About {} · {quality}", format_bytes(bytes))
    } else {
        quality.to_string()
    };
    let dialog = adw::AlertDialog::builder()
        .heading(format!("Download {}?", songs(missing.len())))
        .body(body)
        .close_response("cancel")
        .default_response("download")
        .build();
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("download", "Download");
    dialog.set_response_appearance("download", adw::ResponseAppearance::Suggested);
    dialog.connect_response(Some("download"), move |_, _| remote.pin(&missing));
    dialog.present(Some(&ui.window));
}

/// Takes the songs that are not here yet out of the queue; the ones that
/// arrived stay.
pub(crate) fn stop(ui: &Rc<Ui>, paths: &[String]) {
    let Some(remote) = crate::remote::handle() else {
        return;
    };
    let coming: Vec<String> = paths.iter().filter(|path| crate::remote::is_on_its_way(path)).cloned().collect();
    if coming.is_empty() {
        return;
    }
    remote.unpin(&coming);
    ui.core.toast(&format!("Stopped downloading {}. They stream from the server.", songs(coming.len())));
}

/// Deletes the copies kept on this computer.
pub(crate) fn remove(ui: &Rc<Ui>, paths: &[String]) {
    let Some(remote) = crate::remote::handle() else {
        return;
    };
    let kept: Vec<String> = paths.iter().filter(|path| crate::remote::is_pinned(path)).cloned().collect();
    if kept.is_empty() {
        return;
    }
    remote.unpin(&kept);
    ui.core.toast(&format!(
        "Removed the download of {}. They stream from the server again.",
        songs(kept.len())
    ));
}

fn songs(count: usize) -> String {
    let noun = if count == 1 { "song" } else { "songs" };
    format!("{} {noun}", group_digits(count))
}

/// What the Download button offers, or says about songs already on their way.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Offer {
    Nothing,
    Download { missing: usize },
    OnTheWay { done: usize, total: usize, standing: Standing },
    Downloaded { total: usize },
}

impl Offer {
    fn of(progress: DownloadProgress, standing: Standing) -> Offer {
        match progress {
            DownloadProgress::NothingToDownload => Offer::Nothing,
            DownloadProgress::Available { missing } => Offer::Download { missing },
            DownloadProgress::Running { done, total } => Offer::OnTheWay { done, total, standing },
            DownloadProgress::Complete { total } => Offer::Downloaded { total },
        }
    }

    fn title(&self) -> String {
        match self {
            Offer::Nothing => String::new(),
            Offer::Download { missing } => format!("Download {}", group_digits(*missing)),
            Offer::OnTheWay { done, total, .. } => format!("{} of {}", group_digits(*done), group_digits(*total)),
            Offer::Downloaded { .. } => "Downloaded".to_string(),
        }
    }

    /// What the tooltip and a screen reader say, the reason of a stop included.
    fn description(&self) -> String {
        match self {
            Offer::Nothing => String::new(),
            Offer::Download { missing } => format!("Download {} to this computer", songs(*missing)),
            Offer::OnTheWay { done, total, standing } => {
                let progress = format!("{} of {} are here", group_digits(*done), songs(*total));
                match standing {
                    Standing::Idle | Standing::Downloading => format!("Downloading: {progress}"),
                    Standing::Paused => format!("Downloads paused: {progress}"),
                    Standing::WaitingForConnection => format!("Waiting for the server: {progress}"),
                    Standing::Stuck(reason) => format!("Downloads stopped: {progress}. {reason}"),
                }
            }
            Offer::Downloaded { total } => format!("{} on this computer", songs(*total)),
        }
    }

    /// The icon before the words, `None` where a ring shows how far the songs
    /// have got.
    fn icon(&self) -> Option<&'static str> {
        match self {
            Offer::Nothing | Offer::Download { .. } => Some("flaccy-download-symbolic"),
            Offer::Downloaded { .. } => Some("flaccy-check-circle-symbolic"),
            Offer::OnTheWay { standing, .. } => match standing {
                Standing::Idle | Standing::Downloading => None,
                Standing::Paused => Some("flaccy-pause-symbolic"),
                Standing::WaitingForConnection => Some("flaccy-offline-symbolic"),
                Standing::Stuck(_) => Some("flaccy-error-symbolic"),
            },
        }
    }

    fn fraction(&self) -> f64 {
        match self {
            Offer::OnTheWay { done, total, .. } if *total > 0 => *done as f64 / *total as f64,
            _ => 0.0,
        }
    }

    /// What can be done about songs that are here or on their way.
    fn menu(&self) -> gio::Menu {
        let menu = gio::Menu::new();
        match self {
            Offer::Nothing | Offer::Download { .. } => {}
            Offer::Downloaded { .. } => menu.append(Some("Remove Download"), Some("keep.remove")),
            Offer::OnTheWay { standing, .. } => {
                match standing {
                    Standing::Paused => menu.append(Some("Resume Downloads"), Some("keep.resume")),
                    Standing::Stuck(_) => menu.append(Some("Try Again"), Some("keep.resume")),
                    Standing::Idle | Standing::Downloading | Standing::WaitingForConnection => {
                        menu.append(Some("Pause Downloads"), Some("keep.pause"));
                    }
                }
                menu.append(Some("Stop Downloading"), Some("keep.stop"));
            }
        }
        menu
    }
}

/// Downloads the songs of the list or album it stands beside, and shows how far
/// they have got. A click downloads what is missing; while songs are on their
/// way, or once all are here, it opens a menu to pause, stop or remove them. It
/// is hidden while the list holds no song from a server.
pub(crate) struct KeepButton {
    pub(crate) widget: gtk::Button,
    inner: Rc<Inner>,
}

/// The button's widget owns this through its handlers, so it holds the widget
/// weakly.
struct Inner {
    ui: Rc<Ui>,
    button: glib::WeakRef<gtk::Button>,
    icon: gtk::Image,
    ring: gtk::DrawingArea,
    fraction: Rc<Cell<f64>>,
    label: gtk::Label,
    read: Box<dyn Fn() -> Vec<String>>,
    paths: RefCell<Arc<Vec<String>>>,
    offer: RefCell<Offer>,
    list_changed: Cell<bool>,
    counts_again: Cell<bool>,
    counting: Cell<bool>,
    is_short: Cell<bool>,
}

impl KeepButton {
    /// `read` gives the paths of the songs the button is about, in the music
    /// folder or on a server. It is asked again after `list_changed`.
    pub(crate) fn new(ui: &Rc<Ui>, read: impl Fn() -> Vec<String> + 'static) -> KeepButton {
        let icon = gtk::Image::from_icon_name("flaccy-download-symbolic");
        let fraction = Rc::new(Cell::new(0.0));
        let ring = progress_ring(&fraction);
        let label = gtk::Label::new(None);
        label.add_css_class("numeric");
        let content = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        content.set_halign(gtk::Align::Center);
        content.append(&icon);
        content.append(&ring);
        content.append(&label);
        let widget = gtk::Button::builder().child(&content).visible(false).build();

        let inner = Rc::new(Inner {
            ui: Rc::clone(ui),
            button: widget.downgrade(),
            icon,
            ring,
            fraction,
            label,
            read: Box::new(read),
            paths: RefCell::default(),
            offer: RefCell::new(Offer::Nothing),
            list_changed: Cell::new(false),
            counts_again: Cell::new(false),
            counting: Cell::new(false),
            is_short: Cell::new(false),
        });
        widget.insert_action_group("keep", Some(&actions(&inner)));
        widget.connect_clicked({
            let inner = Rc::clone(&inner);
            move |button| inner.clicked(button)
        });
        ui.core.hub.subscribe_widget(&widget, {
            let inner = Rc::downgrade(&inner);
            move |_, event| {
                if let (AppEvent::RemoteChanged, Some(inner)) = (event, inner.upgrade()) {
                    inner.count_soon();
                }
            }
        });
        let button = KeepButton { widget, inner };
        button.list_changed();
        button
    }

    /// Says how many songs are missing without the word while `row` is narrow: the icon before the number says the rest.
    pub(crate) fn shorten_in(&self, row: &gtk::Box) {
        let inner = Rc::downgrade(&self.inner);
        crate::ui::resize::watch_width(row, move |width, _| {
            if let Some(inner) = inner.upgrade() {
                inner.is_short.set(crate::ui::filter_chips::is_narrow(width));
                inner.write_title();
            }
        });
    }

    /// The list holds other songs than before.
    pub(crate) fn list_changed(&self) {
        self.inner.list_changed.set(true);
        self.inner.count_soon();
    }
}

fn actions(inner: &Rc<Inner>) -> gio::SimpleActionGroup {
    let group = gio::SimpleActionGroup::new();
    let add = |name: &str, act: fn(&Inner)| {
        let action = gio::SimpleAction::new(name, None);
        let inner: Weak<Inner> = Rc::downgrade(inner);
        action.connect_activate(move |_, _| {
            if let Some(inner) = inner.upgrade() {
                act(&inner);
            }
        });
        group.add_action(&action);
    };
    add("pause", |_| {
        if let Some(remote) = crate::remote::handle() {
            remote.manager().pause_downloads();
        }
    });
    add("resume", |_| {
        if let Some(remote) = crate::remote::handle() {
            remote.manager().resume_downloads();
        }
    });
    add("stop", |inner| stop(&inner.ui, &inner.paths.borrow()));
    add("remove", |inner| remove(&inner.ui, &inner.paths.borrow()));
    group
}

impl Inner {
    fn clicked(&self, button: &gtk::Button) {
        let offer = self.offer.borrow().clone();
        if matches!(offer, Offer::Download { .. }) {
            download(&self.ui, self.paths.borrow().to_vec());
        } else {
            context::popup_menu_at(button, &offer.menu(), 0.0, f64::from(button.height()));
        }
    }

    /// Counts on a worker thread, since the list may be the whole library, and
    /// at most four times a second however fast songs arrive.
    fn count_soon(self: &Rc<Self>) {
        if self.counting.replace(true) {
            self.counts_again.set(true);
            return;
        }
        let weak = Rc::downgrade(self);
        glib::idle_add_local_once(move || {
            glib::spawn_future_local(async move {
                while let Some(inner) = weak.upgrade() {
                    inner.counts_again.set(false);
                    if inner.list_changed.replace(false) {
                        let read = (inner.read)().into_iter().filter(|path| crate::remote::is_remote(path)).collect();
                        *inner.paths.borrow_mut() = Arc::new(read);
                    }
                    let paths = Arc::clone(&inner.paths.borrow());
                    drop(inner);
                    let offer = gio::spawn_blocking(move || offer_for(&paths)).await.unwrap_or(Offer::Nothing);
                    let Some(inner) = weak.upgrade() else { return };
                    inner.show(offer);
                    drop(inner);
                    glib::timeout_future(SHORTEST_WAIT).await;
                    let Some(inner) = weak.upgrade() else { return };
                    if !inner.counts_again.get() {
                        inner.counting.set(false);
                        return;
                    }
                }
            });
        });
    }

    fn show(&self, offer: Offer) {
        if *self.offer.borrow() == offer {
            return;
        }
        let Some(button) = self.button.upgrade() else { return };
        self.icon.set_visible(offer.icon().is_some());
        self.icon.set_icon_name(offer.icon());
        self.ring.set_visible(offer.icon().is_none());
        self.fraction.set(offer.fraction());
        self.ring.queue_draw();
        let description = offer.description();
        button.set_tooltip_text(Some(&description));
        crate::ui::press::named(&button, &description);
        button.set_visible(offer != Offer::Nothing);
        *self.offer.borrow_mut() = offer;
        self.write_title();
    }

    fn write_title(&self) {
        self.label.set_label(&match &*self.offer.borrow() {
            Offer::Download { missing } if self.is_short.get() => group_digits(*missing),
            offer => offer.title(),
        });
    }
}

fn offer_for(paths: &[String]) -> Offer {
    match crate::remote::handle() {
        Some(remote) if !paths.is_empty() => {
            Offer::of(remote.manager().download_progress(paths), remote.manager().downloads_standing())
        }
        _ => Offer::Nothing,
    }
}

/// A ring that closes as the songs arrive, in the colour of the words beside it.
fn progress_ring(fraction: &Rc<Cell<f64>>) -> gtk::DrawingArea {
    const LINE: f64 = 2.0;
    const TROUGH_ALPHA: f64 = 0.25;
    let ring = gtk::DrawingArea::builder()
        .content_width(RING_SIDE)
        .content_height(RING_SIDE)
        .valign(gtk::Align::Center)
        .visible(false)
        .build();
    let fraction = Rc::clone(fraction);
    ring.set_draw_func(move |ring, cr, width, height| {
        let color = ring.color();
        let (red, green, blue) = (f64::from(color.red()), f64::from(color.green()), f64::from(color.blue()));
        let center = (f64::from(width) / 2.0, f64::from(height) / 2.0);
        let radius = center.0.min(center.1) - LINE;
        let top = -std::f64::consts::FRAC_PI_2;
        cr.set_line_width(LINE);
        cr.set_source_rgba(red, green, blue, TROUGH_ALPHA);
        cr.arc(center.0, center.1, radius, 0.0, std::f64::consts::TAU);
        let _ = cr.stroke();
        cr.set_source_rgba(red, green, blue, 1.0);
        cr.arc(center.0, center.1, radius, top, top + std::f64::consts::TAU * fraction.get());
        let _ = cr.stroke();
    });
    ring
}

#[cfg(test)]
mod tests {
    use super::*;

    fn labels(offer: &Offer) -> Vec<String> {
        let menu = offer.menu();
        (0..menu.n_items())
            .filter_map(|index| menu.item_attribute_value(index, "label", None))
            .filter_map(|label| label.get::<String>())
            .collect()
    }

    fn running(standing: Standing) -> Offer {
        Offer::of(DownloadProgress::of(77, 12, 65), standing)
    }

    #[test]
    fn the_button_counts_what_is_missing_then_what_is_here() {
        let missing = Offer::of(DownloadProgress::of(1200, 1, 0), Standing::Idle);
        assert_eq!(missing.title(), "Download 1,199");
        assert_eq!(running(Standing::Downloading).title(), "12 of 77");
        assert_eq!(Offer::of(DownloadProgress::of(77, 77, 0), Standing::Idle).title(), "Downloaded");
        assert_eq!(Offer::of(DownloadProgress::of(0, 0, 0), Standing::Downloading), Offer::Nothing);
    }

    #[test]
    fn a_ring_stands_for_the_icon_only_while_songs_arrive() {
        assert_eq!(running(Standing::Downloading).icon(), None);
        assert!(running(Standing::Paused).icon().is_some());
        assert!(running(Standing::WaitingForConnection).icon().is_some());
    }

    #[test]
    fn the_menu_fits_what_the_queue_does() {
        assert_eq!(labels(&running(Standing::Downloading)), ["Pause Downloads", "Stop Downloading"]);
        assert_eq!(labels(&running(Standing::Paused)), ["Resume Downloads", "Stop Downloading"]);
        let stuck = running(Standing::Stuck("The disk is full.".into()));
        assert_eq!(labels(&stuck), ["Try Again", "Stop Downloading"]);
        assert!(stuck.description().ends_with("The disk is full."));
        assert_eq!(labels(&Offer::Downloaded { total: 2 }), ["Remove Download"]);
    }
}
