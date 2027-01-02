use crate::library::Track;
use crate::load_progress::LoadProgress;
use crate::player::RepeatMode;
use flaccy_shared::enrichment_job::JobProgress;
use std::cell::RefCell;
use std::panic::Location;
use std::rc::Rc;

/// Why a scan stopped short, so the toast and the empty library name the right thing to fix.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ScanFailure {
    /// The music folder is there but cannot be read; the cause from the system.
    Folder(String),
    /// Some folders in it could not be read, though the rest was; what to say about them.
    Folders(String),
    /// The music folder is not there, or is without the songs the library knows.
    FolderAway,
    /// The library's own database could not be opened or written; the cause from SQLite.
    Library(String),
}

#[allow(dead_code)]
pub enum AppEvent {
    LibraryReloaded,
    ScanStarted {
        /// Whether the person asked for it, and not the music folder by changing.
        is_asked: bool,
    },
    ScanProgress(LoadProgress),
    ScanFinished {
        added: usize,
        removed: usize,
        /// Why the scan stopped short, when it did.
        failure: Option<ScanFailure>,
        is_asked: bool,
    },
    TrackChanged(Option<Track>),
    /// The song playing now has new details from Get Info: the same song and
    /// the same playback, so title surfaces redraw and nothing restarts.
    PlayingDetailsChanged(Option<Track>),
    NaturalEnd(Track),
    PlayingChanged(bool),
    Tick {
        position: f64,
        duration: f64,
    },
    Seeked(f64),
    ShuffleChanged(bool),
    RepeatChanged(RepeatMode),
    VolumeChanged(f64),
    LovedChanged {
        rel_path: String,
        loved: bool,
    },
    /// A song's own volume changed, here or through Flaccy Server.
    SongGainChanged,
    /// Sound Check was turned on or off, or measured more songs.
    SoundCheckChanged,
    /// A playlist's stored playhead changed, here or on another device.
    PlaylistPlayheadChanged,
    LastFmChanged,
    /// The first connect to a Flaccy Server combined playlists or loves, and the summary sheet has something to say.
    ServerMergeReady,
    /// The scan recognised a new version of the song that is playing: the file
    /// the player has open is the old one, so the person is offered the new mix
    /// from the start.
    NewMixPlaying {
        rel_path: String,
        title: String,
    },
    SearchChanged(String),
    /// Enter was pressed in the search box: the results page opens its first
    /// result.
    SearchSubmitted,
    /// Ctrl+J: bring the playing song into view in the Songs table.
    LocateCurrent,
    /// The Songs table changed what its columns count (the Plays column moved
    /// to or from a time range); every visible cell re-reads its text.
    SongCellsChanged,
    /// Clean Library was switched: the Songs list, album pages and the mixes
    /// built from the library are drawn again.
    CleanLibraryChanged,
    /// The compositor suspended the window (minimized, on another workspace) or
    /// brought it back. Anything that wakes on a timer to keep a picture moving
    /// stops while it is suspended and picks up again on resume.
    WindowSuspended(bool),
    /// The theme, its variant or one of the person's own choices over it
    /// changed, so pages that are laid out by the look rebuild.
    LookChanged,
    /// Behind the Song was shown or hidden in the side panel.
    BehindTheSongToggled(bool),
    LyricsToggled(bool),
    /// The person moved the playing song's words by this much, in milliseconds.
    LyricOffsetChanged(i64),
    /// How the floating lyrics behave was changed in Preferences.
    FloatingLyricsChanged,
    QueueChanged,
    Toast(String),
    /// Songs were taken out of a playlist; the toast offers Undo, which puts
    /// each back where it stood.
    PlaylistSongsRemoved {
        playlist_id: i64,
        removed: Vec<crate::db::RemovedPlaylistEntry>,
    },
    /// Songs were hidden; the toast offers Undo, which shows them again.
    SongsHidden {
        message: String,
        keys: Vec<String>,
    },
    /// The Suggested Songs shelf was shown or hidden on every playlist.
    PlaylistSuggestionsToggled,
    QueueToggled(bool),
    SleepTimerChanged {
        remaining_seconds: Option<i64>,
        end_of_track: bool,
    },
    AlbumEnriched {
        title: String,
        artist: String,
    },
    /// The enrichment job stored a photo or a biography for this artist.
    ArtistEnriched {
        name: String,
    },
    /// The cover shown for this (title, artist) was found, chosen or replaced.
    /// Sent once per name its album can be asked for under, after the artwork
    /// cache has dropped everything it held for that name, so every surface
    /// that asks again gets the new picture.
    AlbumArtworkChanged {
        title: String,
        artist: String,
    },
    /// Albums whose embedded cover the tag pass just committed, batched per
    /// insert chunk. This is what fuels the Debut's mosaic while the scan is
    /// still reading, rather than all at once when the first build lands.
    AlbumCoversHoisted(Vec<(String, String)>),
    /// The durable enrichment job, reported as a countdown read from the
    /// database — never as a fraction, because the work is unbounded.
    EnrichmentProgress(JobProgress),
    /// The Last.fm history sync stored new plays.
    HistorySynced {
        stored: usize,
    },
    /// The history sync's status changed (`AppCore::history_status`).
    HistorySyncStatus,
    SampleDownload {
        text: String,
        done: bool,
        failed: bool,
    },
    WantlistChanged,
    WantlistSeen,
    DownloadsChanged,
    /// A play was written to the scrobble table, so everything built from the
    /// history (Home's This Week and Jump Back In) can be read again.
    ScrobbleRecorded,
    /// Home's inputs changed: the last session or the recent contexts.
    HomeChanged,
    DownloadProgress {
        id: i64,
        fraction: f64,
    },
    MusicVideoChanged,
    MusicVideoCandidates,
    /// Something about the remote library changed: the server list, which
    /// songs are downloaded, whether a server can be reached or a refresh began
    /// or ended. Views that mark remote songs repaint.
    RemoteChanged,
    /// Flaccy Server sync changed: connected or disconnected, or its status line has a new state.
    ServerSyncChanged,
    /// Another device asks to join the Flaccy Server, or its question is settled.
    ServerJoinQuestion,
    /// Play On changed what it shows: the person's other devices, the device this computer controls or a move under way.
    PlayOnChanged,
    /// Discover has something else to show: a newer catalogue, another day's
    /// album, or the person's music says something else of it.
    DiscoverChanged,
    /// The person said no to an album of Discover's, which a toast lets them
    /// take back.
    DiscoverDismissed {
        id: String,
        title: String,
    },
    /// The person marked an album of Discover's as one they own, or took that
    /// back, which a toast lets them undo.
    DiscoverMarked(Box<crate::discover::Marked>),
    /// Half a minute of a song started, gave way to the next one or stopped.
    PreviewChanged,
    /// The equalizer's saved state, the profile in force or whether it is
    /// running changed.
    EqualizerChanged,
    /// The default audio output changed. `profile_name` is set only when the
    /// new output keeps a profile of its own.
    EqualizerOutputChanged {
        output_name: String,
        profile_name: Option<String>,
    },
}

type Subscriber = Rc<dyn Fn(&AppEvent) -> bool>;

#[derive(Clone)]
struct Subscription {
    callback: Subscriber,
    origin: &'static Location<'static>,
}

#[derive(Default)]
pub struct EventHub {
    subscribers: RefCell<Vec<Subscription>>,
}

impl EventHub {
    pub fn new() -> Self {
        Self::default()
    }

    #[track_caller]
    pub fn subscribe(&self, callback: impl Fn(&AppEvent) -> bool + 'static) {
        self.subscribers.borrow_mut().push(Subscription {
            callback: Rc::new(callback),
            origin: Location::caller(),
        });
    }

    /// Subscribes a widget-bound handler; the subscription self-prunes once the
    /// widget is dropped, so pushed pages never leak through the hub.
    #[track_caller]
    pub fn subscribe_widget<W: gtk::glib::object::ObjectType>(
        &self,
        widget: &W,
        callback: impl Fn(&W, &AppEvent) + 'static,
    ) {
        let weak = gtk::glib::object::ObjectExt::downgrade(widget);
        self.subscribe(move |event| match weak.upgrade() {
            Some(widget) => {
                callback(&widget, event);
                true
            }
            None => false,
        });
    }

    pub fn emit(&self, event: &AppEvent) {
        let snapshot: Vec<Subscription> = self.subscribers.borrow().clone();
        let timed = crate::frame_stats::enabled();
        let mut dead: Vec<*const ()> = Vec::new();
        for subscription in &snapshot {
            let started = timed.then(std::time::Instant::now);
            if !(subscription.callback)(event) {
                dead.push(Rc::as_ptr(&subscription.callback) as *const ());
            }
            if let Some(started) = started {
                crate::frame_stats::note_handler(subscription.origin, started.elapsed());
            }
        }
        if !dead.is_empty() {
            self.subscribers
                .borrow_mut()
                .retain(|s| !dead.contains(&(Rc::as_ptr(&s.callback) as *const ())));
        }
    }
}
