mod cards;
mod copy;
pub(crate) mod read;

use crate::events::AppEvent;
use crate::library::Track;
use crate::lyrics::{LyricsResult, Pace};
use crate::ui::Ui;
use cards::{ArtistCard, CreditsCard, LyricsCard, SoundCard, UpNextCard, YouCard};
use flaccy_shared::behind_the_song::{self, Card, Inputs};
use gtk::glib;
use gtk::prelude::*;
use read::{ArtistNotes, Read, Request};
use std::cell::RefCell;
use std::rc::Rc;

/// How many songs the Up Next card lists before "N more in the queue".
const UP_NEXT_SHOWN: usize = 4;

/// Where the panel sits and what its links open there: the window's side
/// panel swaps itself for the lyrics or the queue, the Now Playing view opens
/// its own columns.
pub struct BehindTheSongOptions {
    pub show_title: bool,
    pub open_lyrics: Rc<dyn Fn()>,
    pub open_queue: Rc<dyn Fn()>,
}

pub struct BehindTheSongPanel {
    pub widget: gtk::Widget,
    /// Starts or stops following the song: a hidden panel reads nothing and
    /// asks nobody, and showing it reads afresh. It owns the panel, so whoever
    /// keeps it keeps the panel alive; every other callback holds it weakly.
    pub set_active: Rc<dyn Fn(bool)>,
}

#[derive(Default)]
struct State {
    active: bool,
    key: Option<String>,
    generation: u64,
    track: Option<Track>,
    has_lyrics: bool,
    artist: Option<ArtistNotes>,
    records: Vec<String>,
    up_next_count: usize,
    profile_asked: Option<String>,
    lyrics_asked: Option<String>,
}

struct Panel {
    ui: Rc<Ui>,
    stack: gtk::Stack,
    lyrics: LyricsCard,
    you: YouCard,
    sound: SoundCard,
    artist: ArtistCard,
    credits: CreditsCard,
    up_next: UpNextCard,
    state: RefCell<State>,
}

pub fn build(ui: &Rc<Ui>, options: BehindTheSongOptions) -> BehindTheSongPanel {
    let lyrics = {
        let open = Rc::clone(&options.open_lyrics);
        LyricsCard::new(move || open())
    };
    let sound = {
        let ui = Rc::clone(ui);
        SoundCard::new(move || crate::ui::equalizer::present(&ui))
    };
    let artist = {
        let ui = Rc::downgrade(ui);
        ArtistCard::new(move || {
            let Some(ui) = ui.upgrade() else {
                return;
            };
            if let Some(track) = ui.core.player.current_track() {
                crate::ui::goto_artist(&ui, &track.artist);
            }
        })
    };
    let credits = {
        let ui = Rc::downgrade(ui);
        CreditsCard::new(move || {
            if let Some(ui) = ui.upgrade() {
                crate::ui::track_info::present_for_playing(&ui);
            }
        })
    };
    let up_next = {
        let open = Rc::clone(&options.open_queue);
        UpNextCard::new(move || open())
    };

    let column = gtk::Box::new(gtk::Orientation::Vertical, 12);
    column.add_css_class("behind-the-song");
    column.set_margin_top(if options.show_title { 4 } else { 12 });
    column.set_margin_bottom(16);
    column.set_margin_start(12);
    column.set_margin_end(12);
    let you = YouCard::new();
    for card in [
        &lyrics.frame.root,
        &you.frame.root,
        &sound.frame.root,
        &artist.frame.root,
        &credits.frame.root,
        &up_next.frame.root,
    ] {
        column.append(card);
    }
    let scroller = gtk::ScrolledWindow::builder()
        .hscrollbar_policy(gtk::PolicyType::Never)
        .vexpand(true)
        .child(&column)
        .build();
    let empty = adw::StatusPage::builder()
        .icon_name("flaccy-song-symbolic")
        .title("Nothing Playing")
        .description("Play a song to see the story behind it.")
        .vexpand(true)
        .build();
    empty.add_css_class("compact");
    let stack = gtk::Stack::builder()
        .transition_type(gtk::StackTransitionType::Crossfade)
        .build();
    stack.add_named(&scroller, Some("notes"));
    stack.add_named(&empty, Some("empty"));

    let root = gtk::Box::new(gtk::Orientation::Vertical, 0);
    if options.show_title {
        let title = gtk::Label::builder()
            .label(copy::SECTION_TITLE)
            .xalign(0.0)
            .margin_top(14)
            .margin_bottom(8)
            .margin_start(16)
            .margin_end(16)
            .build();
        title.add_css_class("title-4");
        root.append(&title);
    }
    root.append(&stack);

    let panel = Rc::new(Panel {
        ui: Rc::clone(ui),
        stack,
        lyrics,
        you,
        sound,
        artist,
        credits,
        up_next,
        state: RefCell::new(State::default()),
    });
    subscribe(&panel, &root);

    let set_active: Rc<dyn Fn(bool)> = {
        let panel = Rc::clone(&panel);
        Rc::new(move |active| {
            let was = std::mem::replace(&mut panel.state.borrow_mut().active, active);
            if active && !was {
                panel.reload(true);
            } else if !active {
                panel.state.borrow_mut().generation += 1;
            }
        })
    };
    BehindTheSongPanel {
        widget: root.upcast(),
        set_active,
    }
}

fn subscribe(panel: &Rc<Panel>, root: &gtk::Box) {
    let weak = Rc::downgrade(panel);
    panel.ui.core.hub.subscribe_widget(root, move |_, event| {
        let Some(panel) = weak.upgrade() else {
            return;
        };
        if !panel.state.borrow().active {
            return;
        }
        match event {
            AppEvent::TrackChanged(_) | AppEvent::PlayingDetailsChanged(_) => panel.reload(false),
            AppEvent::LibraryReloaded => panel.reload(true),
            AppEvent::QueueChanged => {
                panel.show_up_next();
                panel.show_cards();
            }
            AppEvent::Tick { position, .. } | AppEvent::Seeked(position) => {
                panel.lyrics.tick(*position)
            }
            AppEvent::EqualizerChanged
            | AppEvent::EqualizerOutputChanged { .. }
            | AppEvent::SongGainChanged
            | AppEvent::SoundCheckChanged => panel.show_sound(),
            _ => {}
        }
    });
}

impl Panel {
    /// Reads the song playing: what is known at once shows at once, and the
    /// history, lyrics and artist follow from a worker thread. `force` reads
    /// the same song again, after the library changed under it.
    fn reload(self: &Rc<Self>, force: bool) {
        let Some(track) = self.ui.core.player.current_track() else {
            *self.state.borrow_mut() = State {
                active: true,
                ..State::default()
            };
            self.stack.set_visible_child_name("empty");
            return;
        };
        let key = read::key(&track);
        if !force && self.state.borrow().key.as_deref() == Some(key.as_str()) {
            return;
        }
        self.stack.set_visible_child_name("notes");
        let (request, generation) = self.begin(&track, key);
        let (tx, rx) = async_channel::bounded::<Read>(1);
        let spawned = std::thread::Builder::new()
            .name("flaccy-behind-the-song".into())
            .spawn(move || {
                let _ = tx.send_blocking(read::read(request));
            });
        if spawned.is_err() {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Ok(read) = rx.recv().await else {
                return;
            };
            if let Some(panel) = weak.upgrade() {
                if panel.state.borrow().generation == generation {
                    panel.apply(read);
                }
            }
        });
    }

    /// Shows what the library already says about `track` and returns the
    /// worker's request with the generation it answers to.
    fn begin(self: &Rc<Self>, track: &Track, key: String) -> (Request, u64) {
        let core = &self.ui.core;
        let library = core.library.borrow();
        let album = read::album_of(&library, track);
        let artist = read::artist_shelf(&library, &track.artist);
        let records = read::records(&library, &track.artist);
        let server = crate::remote::server_of(&track.rel_path)
            .map(|server| crate::remote::server_name(&server));
        let file = server
            .is_none()
            .then(|| core.music_root().join(&track.rel_path));
        let credits = behind_the_song::credits(&read::credit_facts(track, album, None, server));
        drop(library);
        let generation = {
            let mut state = self.state.borrow_mut();
            let same_song = state.key.as_deref() == Some(key.as_str());
            state.generation += 1;
            state.key = Some(key.clone());
            state.track = Some(track.clone());
            state.records = records;
            if !same_song {
                state.has_lyrics = false;
                state.artist = None;
                state.profile_asked = None;
                state.lyrics_asked = None;
            }
            state.generation
        };
        self.credits.show(&credits);
        self.you.frame.root.set_visible(false);
        self.show_sound();
        self.show_up_next();
        self.show_cards();
        let request = Request {
            key,
            track: track.clone(),
            artist,
            db_path: core.db_path.clone(),
            file,
        };
        (request, generation)
    }

    fn apply(self: &Rc<Self>, read: Read) {
        let Some(track) = self.state.borrow().track.clone() else {
            return;
        };
        self.you.show(
            &read.listening,
            read.listening.seconds(track.duration.round() as i64),
            &track.artist,
        );
        self.you.frame.root.set_visible(true);
        if let Some(bytes) = read.bytes {
            let library = self.ui.core.library.borrow();
            let album = read::album_of(&library, &track);
            let server = crate::remote::server_of(&track.rel_path)
                .map(|server| crate::remote::server_name(&server));
            self.credits
                .show(&behind_the_song::credits(&read::credit_facts(
                    &track,
                    album,
                    Some(bytes),
                    server,
                )));
        }
        if let Some(notes) = &read.artist {
            self.artist.show(notes);
        }
        self.artist
            .set_portrait(read.portrait.as_ref().map(|photo| photo.texture()).as_ref());
        let position = self.ui.core.player.position().unwrap_or(0.0);
        self.lyrics.show(read.lyrics.as_ref(), position);
        {
            let mut state = self.state.borrow_mut();
            state.has_lyrics = read.lyrics.is_some();
            state.artist = read.artist;
        }
        self.show_cards();
        if read.lyrics.is_none() {
            self.fetch_lyrics(&track, read.key.clone());
        }
        self.ask_profile(read.key);
    }

    /// Looks the lyrics up the way the lyrics panel does, and shows the card
    /// once they arrive for the song still playing.
    fn fetch_lyrics(self: &Rc<Self>, track: &Track, key: String) {
        {
            let mut state = self.state.borrow_mut();
            if state.lyrics_asked.as_deref() == Some(key.as_str()) {
                return;
            }
            state.lyrics_asked = Some(key.clone());
        }
        let (tx, rx) = async_channel::bounded::<Option<LyricsResult>>(1);
        let db_path = self.ui.core.db_path.clone();
        let music_root = self.ui.core.music_root();
        let wanted = track.clone();
        let spawned = std::thread::Builder::new()
            .name("flaccy-behind-lyrics".into())
            .spawn(move || {
                let _ = tx.send_blocking(crate::lyrics::fetch_shared(
                    &db_path,
                    &music_root,
                    &wanted,
                    Pace::Settled,
                ));
            });
        if spawned.is_err() {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Ok(Some(LyricsResult::Found(lyrics))) = rx.recv().await else {
                return;
            };
            if lyrics.document.is_empty() || lyrics.document.instrumental {
                return;
            }
            let Some(panel) = weak.upgrade() else {
                return;
            };
            if !panel.state.borrow().active
                || panel.state.borrow().key.as_deref() != Some(key.as_str())
            {
                return;
            }
            panel.state.borrow_mut().has_lyrics = true;
            panel.lyrics.show(
                Some(&lyrics),
                panel.ui.core.player.position().unwrap_or(0.0),
            );
            panel.show_cards();
        });
    }

    /// Asks MusicBrainz and Wikipedia who the artist is, once per song while
    /// the notes are shown, when nothing is kept on disk yet.
    fn ask_profile(self: &Rc<Self>, key: String) {
        let (artist, records) = {
            let mut state = self.state.borrow_mut();
            let unknown = state
                .artist
                .as_ref()
                .filter(|notes| !notes.has_profile())
                .map(|notes| notes.name.clone());
            let Some(artist) = unknown else {
                return;
            };
            if state.profile_asked.as_deref() == Some(key.as_str()) {
                return;
            }
            state.profile_asked = Some(key.clone());
            (artist, state.records.clone())
        };
        let (tx, rx) = async_channel::bounded(1);
        let spawned = std::thread::Builder::new()
            .name("flaccy-behind-profile".into())
            .spawn(move || {
                let _ = tx.send_blocking(read::ask_profile(&artist, &records));
            });
        if spawned.is_err() {
            return;
        }
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            let Ok(record) = rx.recv().await else {
                return;
            };
            let Some(panel) = weak.upgrade() else {
                return;
            };
            let notes = {
                let mut state = panel.state.borrow_mut();
                if state.key.as_deref() != Some(key.as_str()) {
                    return;
                }
                let Some(notes) = state.artist.take() else {
                    return;
                };
                let notes = notes.with_profile(&record);
                state.artist = Some(notes.clone());
                notes
            };
            panel.artist.show(&notes);
        });
    }

    fn show_sound(&self) {
        self.sound
            .show(&crate::ui::prefs_sound::path_now(&self.ui.core));
    }

    fn show_up_next(self: &Rc<Self>) {
        let window = self.ui.core.player.queue_window(0, UP_NEXT_SHOWN);
        let count = window.summary.up_next();
        let after = window.summary.current + 1;
        let tracks: Vec<Track> = window.tracks.into_iter().skip(1).collect();
        self.state.borrow_mut().up_next_count = count;
        let jump: Rc<dyn Fn(usize)> = {
            let weak = Rc::downgrade(self);
            Rc::new(move |offset| {
                if let Some(panel) = weak.upgrade() {
                    panel.ui.core.player.jump_to(after + offset);
                }
            })
        };
        self.up_next.show(&self.ui, &tracks, count, jump);
    }

    /// Shows the cards that have something to say for the song, in order. The
    /// You card waits for the history and the Artist card for its read, so
    /// neither shows a first listen that is not one.
    fn show_cards(&self) {
        let state = self.state.borrow();
        let Some(track) = state.track.as_ref() else {
            return;
        };
        let shown = behind_the_song::cards(&Inputs {
            has_lyrics: state.has_lyrics,
            has_sound_path: true,
            artist: &track.artist,
            up_next_count: state.up_next_count,
        });
        for (card, root) in [
            (Card::Lyrics, &self.lyrics.frame.root),
            (Card::Sound, &self.sound.frame.root),
            (Card::Artist, &self.artist.frame.root),
            (Card::Credits, &self.credits.frame.root),
            (Card::UpNext, &self.up_next.frame.root),
        ] {
            let wanted = shown.contains(&card) && (card != Card::Artist || state.artist.is_some());
            root.set_visible(wanted);
        }
    }
}
