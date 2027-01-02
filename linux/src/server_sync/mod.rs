//! Flaccy Server sync on the GTK client: a worker thread that owns the engine's driver and its own database handle, and the main-thread [`Service`] the interface talks to. The wire contract is `docs/server/PROTOCOL.md` and the words are `docs/server/UX.md`; the engine lives in `flaccy_library::server_sync`.

pub mod address;
pub mod copy;
mod demo;
pub mod failure;
mod incoming;
pub mod joins;
pub mod link;
mod local;
mod manage;
mod schedule;
pub mod status_line;
mod worker;

use crate::app::AppCore;
use crate::events::AppEvent;
use failure::{failure_for, Failure, Stage};
use flaccy_library::server_sync::{
    DeviceInfo, Dirty, Engine, MergeReport, ServerIdentity, ServerLink, SyncStatus, TokenStore,
};
use flaccy_shared::{playlist_cover, synced_settings};
use gtk::glib;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};
use std::sync::mpsc;
use std::time::Duration;
use worker::{Command, LibraryChange, Report};

pub use demo::open_ui as open_demo_ui;
pub use incoming::{deliver, open_incoming, register_ui};
pub use worker::Connected;

const LOG: &str = "server-sync";
const REFRESH_COALESCE: Duration = Duration::from_millis(250);
const SONG_GAIN_PREFIX: &str = "gain/";

/// What pulled pages changed, waiting for one refresh of the views.
#[derive(Default)]
struct Pending {
    library: bool,
    /// Get Info edits or album details from another device, which the queue adopts in place.
    edits: bool,
    playlists: bool,
    song_gains: bool,
    song_times: bool,
    playheads: bool,
    plays: usize,
    /// The names of albums and playlists whose chosen cover another device changed.
    covers: Vec<(String, String)>,
}

/// The main-thread side of sync: what the interface asks and what it shows.
pub struct Service {
    core: Weak<AppCore>,
    commands: mpsc::Sender<Command>,
    status: RefCell<Option<SyncStatus>>,
    connected: Cell<bool>,
    pending: RefCell<Pending>,
    refresh_queued: Cell<bool>,
    merge: RefCell<Option<MergeReport>>,
    joins: RefCell<joins::JoinQuestions>,
    library_songs: Cell<Option<usize>>,
    counting: Cell<bool>,
}

impl Service {
    fn send(&self, command: Command) -> bool {
        self.commands.send(command).is_ok()
    }

    /// True while a Flaccy Server is connected.
    pub fn connected(&self) -> bool {
        self.connected.get()
    }

    /// What the connected server calls itself, or a neutral phrase when it never said.
    pub fn name(&self) -> String {
        self.core
            .upgrade()
            .map(|core| core.config.borrow().flaccy_server_name.clone())
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| copy::SERVER_NAME_FALLBACK.to_owned())
    }

    /// The status line under the server's name.
    pub fn status_line(&self) -> String {
        status_line::status_line(
            &self.name(),
            self.status.borrow().as_ref(),
            chrono::Utc::now().timestamp_millis(),
        )
    }

    /// Whether the server is up to date, when the status line already says when the last sync was.
    pub fn up_to_date(&self) -> bool {
        self.status
            .borrow()
            .as_ref()
            .is_some_and(|status| matches!(status.state, flaccy_library::server_sync::SyncState::UpToDate))
    }

    /// When the last complete pull finished, in Unix milliseconds.
    pub fn last_synced_at(&self) -> Option<i64> {
        self.status
            .borrow()
            .as_ref()
            .and_then(|status| status.last_synced_at)
    }

    /// Asks for a sync soon, after a local write.
    pub fn poke(&self) {
        self.send(Command::Poke);
    }

    /// Looks at an address: who answers there and whether it can sync with this Flaccy.
    pub async fn probe(&self, url: &str) -> Result<ServerIdentity, Failure> {
        let name = address::short_name(url);
        let (reply, answer) = async_channel::bounded(1);
        let url = url.to_owned();
        if !self.send(Command::Probe { url, reply }) {
            return Err(unavailable(&name));
        }
        match answer.recv().await {
            Ok(Ok(identity)) => Ok(identity),
            Ok(Err(error)) => Err(failure_for(&error, Stage::Probe, &name)),
            Err(_) => Err(unavailable(&name)),
        }
    }

    /// Redeems the link's code, remembers the server and starts syncing. The result is applied here even when the dialog that asked has gone.
    pub async fn connect(self: &Rc<Self>, link: ServerLink) -> Result<Connected, Failure> {
        let hint = link
            .name
            .clone()
            .unwrap_or_else(|| address::short_name(&link.url));
        let (reply, answer) = async_channel::bounded(1);
        let command = Command::Connect {
            link,
            device_name: address::device_name(),
            reply,
        };
        if !self.send(command) {
            return Err(unavailable(&hint));
        }
        match answer.recv().await {
            Ok(Ok(connected)) => {
                self.remember(&connected.server);
                Ok(connected)
            }
            Ok(Err(failed)) => Err(failure_for(&failed.error, failed.stage, &hint)),
            Err(_) => Err(unavailable(&hint)),
        }
    }

    /// Forgets the server on this computer; the server keeps its copy.
    pub async fn disconnect(self: &Rc<Self>) -> Result<(), String> {
        let (reply, answer) = async_channel::bounded(1);
        if !self.send(Command::Disconnect { reply }) {
            return Err(copy::SERVICE_UNAVAILABLE.to_owned());
        }
        match answer.recv().await {
            Ok(Ok(())) => {
                self.forget();
                if let Some(core) = self.core.upgrade() {
                    core.config.borrow_mut().flaccy_server_auto = false;
                    core.save_config();
                }
                Ok(())
            }
            Ok(Err(error)) => {
                crate::logger::error(LOG, &format!("disconnect failed: {error}"));
                Err(copy::DISCONNECT_FAILED.to_owned())
            }
            Err(_) => Err(copy::SERVICE_UNAVAILABLE.to_owned()),
        }
    }

    /// The devices on the account.
    pub async fn devices(&self) -> Result<Vec<DeviceInfo>, Failure> {
        let name = self.name();
        let (reply, answer) = async_channel::bounded(1);
        if !self.send(Command::Devices { reply }) {
            return Err(unavailable(&name));
        }
        match answer.recv().await {
            Ok(Ok(devices)) => Ok(devices),
            Ok(Err(error)) => Err(failure_for(&error, Stage::Connected, &name)),
            Err(_) => Err(unavailable(&name)),
        }
    }

    fn remember(&self, server: &ServerIdentity) {
        let Some(core) = self.core.upgrade() else {
            return;
        };
        core.config.borrow_mut().flaccy_server_name = server.name.clone();
        core.save_config();
        self.connected.set(true);
        core.hub.emit(&AppEvent::ServerSyncChanged);
        self.offer_settings();
    }

    fn forget(&self) {
        let Some(core) = self.core.upgrade() else {
            return;
        };
        core.config.borrow_mut().flaccy_server_name.clear();
        core.save_config();
        self.connected.set(false);
        *self.status.borrow_mut() = None;
        core.hub.emit(&AppEvent::ServerSyncChanged);
    }

    /// Adopts a synced setting another device changed, without sending it back.
    fn apply_setting(&self, key: &str, value: Option<serde_json::Value>) {
        let Some(core) = self.core.upgrade() else {
            return;
        };
        if key == synced_settings::SOUND_CHECK {
            if let Some(serde_json::Value::Bool(on)) = value {
                crate::sound_check::adopt_synced(&core, on);
            }
        }
    }

    /// Offers this computer's synced settings to the server once per link, at the
    /// import floor, so a value another device already chose wins over them. Only an
    /// enabled Sound Check is offered: a computer that never touched it must not turn
    /// it off on the devices where the person turned it on.
    fn offer_settings(&self) {
        let Some(core) = self.core.upgrade() else {
            return;
        };
        let settings: Vec<(String, serde_json::Value)> = if crate::sound_check::is_enabled(&core) {
            vec![(synced_settings::SOUND_CHECK.to_owned(), serde_json::Value::Bool(true))]
        } else {
            Vec::new()
        };
        match flaccy_library::server_sync::offer_settings(&core.db, &settings) {
            Ok(true) if !settings.is_empty() => self.poke(),
            Ok(_) => {}
            Err(error) => crate::logger::error(LOG, &format!("offering settings failed: {error}")),
        }
    }

    fn set_status(&self, status: SyncStatus) {
        *self.status.borrow_mut() = Some(status);
        if let Some(core) = self.core.upgrade() {
            core.hub.emit(&AppEvent::ServerSyncChanged);
        }
    }

    fn note_dirty(self: &Rc<Self>, dirty: Dirty) {
        {
            let mut pending = self.pending.borrow_mut();
            pending.library |= !dirty.loves.is_empty();
            pending.playlists |= !dirty.playlists.is_empty();
            pending.song_gains |= dirty.scalars.iter().any(|key| {
                key.starts_with(SONG_GAIN_PREFIX) || key.starts_with(flaccy_shared::library_edit_sync::ALBUM_GAIN_PREFIX)
            });
            pending.song_times |= dirty
                .scalars
                .iter()
                .any(|key| key.starts_with(flaccy_shared::song_times::SCALAR_PREFIX));
            pending.playheads |= dirty
                .scalars
                .iter()
                .any(|key| key.starts_with(flaccy_shared::playlist_playhead::SCALAR_PREFIX));
            pending.plays += dirty.listens;
            pending.covers.extend(dirty.album_covers.iter().cloned());
            pending.covers.extend(self.playlist_cover_names(&dirty));
            pending.edits |= dirty.scalars.iter().any(|key| {
                key.starts_with(flaccy_shared::library_edit_sync::SONG_EDIT_PREFIX)
                    || key.starts_with(flaccy_shared::library_edit_sync::ALBUM_DETAILS_PREFIX)
            });
            pending.library |= dirty
                .scalars
                .iter()
                .any(|key| {
                    key.starts_with(flaccy_shared::library_edit_sync::SMART_PLAYLIST_PREFIX)
                        || key.starts_with(flaccy_shared::library_edit_sync::HIDDEN_SONG_PREFIX)
                });
        }
        if self.refresh_queued.replace(true) {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::timeout_add_local_once(REFRESH_COALESCE, move || {
            if let Some(service) = weak.upgrade() {
                service.refresh_views();
            }
        });
    }

    /// The names the covers of `dirty`'s playlists are cached under.
    fn playlist_cover_names(&self, dirty: &Dirty) -> Vec<(String, String)> {
        let Some(core) = self.core.upgrade().filter(|_| !dirty.playlist_covers.is_empty()) else {
            return Vec::new();
        };
        core.db
            .playlist_ids_synced_as(&dirty.playlist_covers)
            .into_iter()
            .map(|id| (playlist_cover::title_for(id), playlist_cover::ARTIST.to_owned()))
            .collect()
    }

    fn repaint_hearts(&self, files: &[(String, bool)]) {
        let Some(core) = self.core.upgrade() else {
            return;
        };
        let Some(playing) = core.player.current_track() else {
            return;
        };
        if let Some((rel_path, loved)) = files.iter().find(|(path, _)| *path == playing.rel_path) {
            crate::logger::info(LOG, &format!("heart repainted: loved={loved}"));
            core.hub.emit(&AppEvent::LovedChanged {
                rel_path: rel_path.clone(),
                loved: *loved,
            });
        }
    }

    fn refresh_views(&self) {
        self.refresh_queued.set(false);
        let pending = std::mem::take(&mut *self.pending.borrow_mut());
        let Some(core) = self.core.upgrade() else {
            return;
        };
        crate::logger::info(
            LOG,
            &format!(
                "views refresh: library={} edits={} playlists={} song volumes={} playheads={} plays={}",
                pending.library, pending.edits, pending.playlists, pending.song_gains, pending.playheads, pending.plays
            ),
        );
        if pending.edits {
            let queued = core
                .player
                .queue_snapshot()
                .queue
                .iter()
                .map(|track| track.rel_path.clone())
                .collect();
            core.apply_track_info(queued, |_| {});
        } else if pending.library {
            core.reload_library();
        } else if pending.playlists {
            core.hub.emit(&AppEvent::LibraryReloaded);
        }
        if !pending.covers.is_empty() {
            crate::logger::info(LOG, &format!("covers from another device: {} names", pending.covers.len()));
            core.album_artwork_changed(&pending.covers);
        }
        if pending.playheads {
            core.hub.emit(&AppEvent::PlaylistPlayheadChanged);
        }
        if pending.song_gains {
            core.reload_song_gains();
        }
        if pending.song_times || pending.edits {
            core.reload_song_times();
        }
        if pending.plays > 0 {
            core.hub.emit(&AppEvent::HistorySynced {
                stored: pending.plays,
            });
        }
    }
}

fn unavailable(name: &str) -> Failure {
    Failure {
        title: copy::generic_title(name),
        body: copy::SERVICE_UNAVAILABLE.to_owned(),
        remedy: failure::Remedy::Ok,
    }
}

/// Starts sync: the worker thread, the hooks that wake it, and the demo connect when the environment asks for one. Does nothing when the worker cannot start.
pub fn start(core: &Rc<AppCore>, window: &adw::ApplicationWindow) {
    let (reports, inbox) = async_channel::unbounded::<Report>();
    let tokens = TokenStore::new(crate::config::server_token_path());
    let play_on = crate::play_on::start(core);
    if play_on.is_none() {
        crate::logger::error(LOG, "the Play On thread could not start");
    }
    let Some(commands) = worker::spawn(core.db_path.clone(), tokens, reports, play_on) else {
        crate::logger::error(LOG, "the sync thread could not start");
        return;
    };
    let service = Rc::new(Service {
        core: Rc::downgrade(core),
        commands,
        status: RefCell::new(None),
        connected: Cell::new(Engine::new().is_attached(&core.db)),
        pending: RefCell::new(Pending::default()),
        refresh_queued: Cell::new(false),
        merge: RefCell::new(None),
        joins: RefCell::default(),
        library_songs: Cell::new(None),
        counting: Cell::new(false),
    });
    drain_reports(&service, inbox);
    if service.connected() {
        service.offer_settings();
    }
    service.ensure_library();
    local::auto_connect(&service);
    wake_on_local_writes(core, &service);
    wake_on_focus(window, &service);
    wake_on_network(&service);
    let _ = core.server_sync.set(Rc::clone(&service));
    demo::start(&service);
}

fn drain_reports(service: &Rc<Service>, inbox: async_channel::Receiver<Report>) {
    let weak = Rc::downgrade(service);
    glib::spawn_future_local(async move {
        while let Ok(report) = inbox.recv().await {
            let Some(service) = weak.upgrade() else { return };
            match report {
                Report::Status(status) => service.set_status(status),
                Report::Dirty(dirty) => service.note_dirty(dirty),
                Report::Loved(files) => service.repaint_hearts(&files),
                Report::Merged(merge) => service.set_merge(merge),
                Report::Waiting(devices) => service.set_waiting(devices),
                Report::Library(change) => service.library_changed(change),
                Report::Setting { key, value } => service.apply_setting(&key, value),
            }
        }
    });
}

fn wake_on_local_writes(core: &Rc<AppCore>, service: &Rc<Service>) {
    let weak = Rc::downgrade(service);
    core.hub.subscribe(move |event| {
        let Some(service) = weak.upgrade() else {
            return false;
        };
        match event {
            AppEvent::LovedChanged { .. }
            | AppEvent::LibraryReloaded
            | AppEvent::ScrobbleRecorded => {
                service.poke();
            }
            AppEvent::RemoteChanged => service.refresh_library_count(),
            AppEvent::ScanFinished { added, .. } if *added > 0 => {
                service.send(Command::ResolveGhosts);
            }
            _ => {}
        }
        true
    });
}

fn wake_on_focus(window: &adw::ApplicationWindow, service: &Rc<Service>) {
    service.send(Command::Focus(window.is_active()));
    let weak = Rc::downgrade(service);
    window.connect_is_active_notify(move |window| {
        if let Some(service) = weak.upgrade() {
            service.send(Command::Focus(window.is_active()));
        }
    });
}

fn wake_on_network(service: &Rc<Service>) {
    let weak = Rc::downgrade(service);
    gtk::gio::NetworkMonitor::default().connect_network_changed(move |_, available| {
        if let (true, Some(service)) = (available, weak.upgrade()) {
            service.send(Command::NetworkRecovered);
        }
    });
}
