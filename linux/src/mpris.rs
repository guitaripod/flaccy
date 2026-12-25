use crate::app::AppCore;
use crate::db::Db;
use crate::discover::Command;
use crate::events::AppEvent;
use crate::library::Track;
use flaccy_library::disk_cache::mark_used;
use gtk::glib;
use mpris_server::zbus::zvariant::ObjectPath;
use mpris_server::{LoopStatus, Metadata, PlaybackStatus, Player, Time};
use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;

pub fn start(core: &Rc<AppCore>) {
    let core = Rc::clone(core);
    glib::spawn_future_local(async move {
        let bus_suffix = if crate::config::demo_mode() {
            "cc.midgarcorp.Flaccy.Demo"
        } else {
            "cc.midgarcorp.Flaccy"
        };
        let player = match Player::builder(bus_suffix)
            .identity("Flaccy")
            .desktop_entry("cc.midgarcorp.Flaccy")
            .can_play(true)
            .can_pause(true)
            .can_go_next(true)
            .can_go_previous(true)
            .can_seek(true)
            .can_control(true)
            .build()
            .await
        {
            Ok(player) => Rc::new(player),
            Err(err) => {
                crate::logger::warn("mpris", &format!("mpris unavailable: {err}"));
                return;
            }
        };

        {
            let core = Rc::clone(&core);
            player.connect_play_pause(move |_| core.toggle_play_pause());
        }
        {
            let core = Rc::clone(&core);
            player.connect_play(move |_| {
                if !core.shown_playing() {
                    core.toggle_play_pause();
                }
            });
        }
        {
            let core = Rc::clone(&core);
            player.connect_pause(move |_| {
                if core.shown_playing() {
                    core.toggle_play_pause();
                }
            });
        }
        {
            let core = Rc::clone(&core);
            player.connect_next(move |_| core.next());
        }
        {
            let core = Rc::clone(&core);
            player.connect_previous(move |_| core.previous());
        }
        {
            let core = Rc::clone(&core);
            player.connect_seek(move |_, offset| {
                core.skip_by(offset.as_micros() as f64 / 1_000_000.0);
            });
        }
        {
            let core = Rc::clone(&core);
            player.connect_set_position(move |_, track_id, position| {
                let Some(track) = shown_track(&core) else {
                    return;
                };
                let seconds = position.as_micros() as f64 / 1_000_000.0;
                if track_id.as_str() == track_path(&track) && accepts_position(seconds, track.duration)
                    && !core.ask_preview(Command::Seek(seconds))
                    && !core.play_on.get().is_some_and(|play_on| play_on.seek(seconds))
                {
                    core.player.seek(seconds);
                }
            });
        }
        {
            let core = Rc::clone(&core);
            player.connect_set_volume(move |_, volume| {
                core.set_volume(volume.clamp(0.0, 1.0));
            });
        }
        {
            let core = Rc::clone(&core);
            player.connect_set_shuffle(move |_, wanted| {
                if core.play_on.get().is_some_and(|play_on| play_on.set_shuffle(wanted)) {
                    return;
                }
                if core.player.shuffle_enabled() != wanted {
                    core.player.toggle_shuffle();
                }
            });
        }
        {
            let core = Rc::clone(&core);
            player.connect_set_loop_status(move |_, wanted| {
                let target = match wanted {
                    LoopStatus::None => crate::player::RepeatMode::Off,
                    LoopStatus::Playlist => crate::player::RepeatMode::All,
                    LoopStatus::Track => crate::player::RepeatMode::One,
                };
                if core.play_on.get().is_some_and(|play_on| play_on.set_repeat(target)) {
                    return;
                }
                for _ in 0..3 {
                    if core.player.repeat_mode() == target {
                        break;
                    }
                    core.player.cycle_repeat();
                }
            });
        }

        glib::spawn_future_local(player.run());
        *core.mpris.borrow_mut() = Some(Rc::clone(&player));

        let desk = Rc::new(Desk {
            player,
            generation: Rc::new(Cell::new(0)),
            shown: RefCell::new(None),
            ticker: RefCell::new(None),
            clip: RefCell::new(None),
        });
        let weak_core = Rc::downgrade(&core);
        core.hub.subscribe(move |event| {
            let Some(core) = weak_core.upgrade() else {
                return false;
            };
            if matches!(event, AppEvent::PreviewChanged) {
                desk.follow_preview(&core);
            } else if desk.clip.borrow().is_some() {
                desk.follow_volume(event);
            } else if matches!(event, AppEvent::PlayOnChanged) {
                desk.follow_play_on(&core);
            } else if !core.play_on.get().is_some_and(|play_on| play_on.controls_another()) {
                desk.follow_player(&core, event);
            }
            true
        });
        crate::logger::info("mpris", "MPRIS2 interface registered");
    });
}

/// The song the desktop is shown: the preview that is on, else the one on the device Play On controls, or this computer's own.
fn shown_track(core: &Rc<AppCore>) -> Option<Track> {
    if let Some(previews) = core.preview() {
        return previews.clip().map(|clip| clip.stand_in(previews.duration()));
    }
    match core.play_on.get().filter(|play_on| play_on.controls_another()) {
        Some(play_on) => play_on.remote()?.song.as_ref().map(crate::play_on::stand_in),
        None => core.player.current_track(),
    }
}

/// How many pixels wide the cover of a preview is handed to the desktop.
const CLIP_COVER: u32 = 600;

/// How far the playhead may be from where the desktop thinks it is before the desktop is told it jumped.
const JUMP_MS: i64 = 1_500;

/// What the desktop was last told about the device Play On controls.
#[derive(Clone, Default, PartialEq)]
struct Mirrored {
    device: String,
    song: Option<String>,
    status: Option<PlaybackStatus>,
    shuffle: bool,
    repeat: Option<LoopStatus>,
    volume: Option<f64>,
}

/// What the desktop's media keys, lock screen and panels show: this computer's player, or the device Play On controls, so the
/// keys on this keyboard and the song beside them always mean the music the transport shows.
struct Desk {
    player: Rc<Player>,
    generation: Rc<Cell<u64>>,
    shown: RefCell<Option<Mirrored>>,
    ticker: RefCell<Option<glib::SourceId>>,
    /// The preview the desktop is shown, by its key and its length in milliseconds.
    clip: RefCell<Option<(String, i64)>>,
}

impl Desk {
    /// Shows the preview that is on, and once it has stopped what the transport drives otherwise.
    fn follow_preview(self: &Rc<Self>, core: &Rc<AppCore>) {
        let on = core.preview().and_then(|previews| Some((Rc::clone(&previews), previews.clip()?)));
        let Some((previews, clip)) = on else {
            if self.clip.take().is_some() {
                self.stop_ticker();
                self.show_player(core);
                self.shown.take();
                self.follow_play_on(core);
            }
            return;
        };
        let now = (clip.key.clone(), (previews.duration() * 1000.0) as i64);
        if self.clip.replace(Some(now.clone())).as_ref() != Some(&now) {
            self.stop_ticker();
            let track = clip.stand_in(previews.duration());
            let cover = core.discover().covers.finder(&clip.album.art, CLIP_COVER);
            self.tell(metadata_for(&track, None));
            publish_with_cover(&self.player, &self.generation, track, cover);
        }
        self.set_status(status_of(previews.is_playing()));
        self.jump((previews.position() * 1000.0) as i64);
        if previews.is_playing() { self.start_ticker(core) } else { self.stop_ticker() }
    }

    fn tell(&self, metadata: Metadata) {
        let player = Rc::clone(&self.player);
        glib::spawn_future_local(async move {
            let _ = player.set_metadata(metadata).await;
        });
    }

    fn follow_volume(&self, event: &AppEvent) {
        if let AppEvent::VolumeChanged(volume) = event {
            self.set_volume(*volume);
        }
    }

    fn follow_player(self: &Rc<Self>, core: &Rc<AppCore>, event: &AppEvent) {
        match event {
            AppEvent::TrackChanged(track) | AppEvent::PlayingDetailsChanged(track) => {
                publish_metadata(core, &self.player, &self.generation, track.clone());
            }
            AppEvent::AlbumArtworkChanged { title, artist } => {
                let playing_this = core
                    .player
                    .current_track()
                    .filter(|track| &track.album == title && &track.artist == artist);
                if let Some(track) = playing_this {
                    publish_metadata(core, &self.player, &self.generation, Some(track));
                }
            }
            AppEvent::PlayingChanged(playing) => self.set_status(status_of(*playing)),
            AppEvent::Tick { position, .. } => {
                self.player.set_position(Time::from_millis((*position * 1000.0) as i64));
            }
            AppEvent::Seeked(position) => self.jump((*position * 1000.0) as i64),
            AppEvent::ShuffleChanged(enabled) => self.set_shuffle(*enabled),
            AppEvent::RepeatChanged(mode) => self.set_repeat(loop_of(*mode)),
            AppEvent::VolumeChanged(volume) => self.set_volume(*volume),
            _ => {}
        }
    }

    /// Shows the device Play On controls as it is now, telling the desktop only what changed, and this computer's player again
    /// once control ends.
    fn follow_play_on(self: &Rc<Self>, core: &Rc<AppCore>) {
        let Some(play_on) = core.play_on.get() else { return };
        if !play_on.controls_another() {
            if self.shown.borrow_mut().take().is_some() {
                self.stop_ticker();
                self.show_player(core);
            }
            return;
        }
        let Some(remote) = play_on.remote() else { return };
        let before = self.shown.borrow().clone();
        let now = Mirrored {
            device: remote.device.clone(),
            song: remote.song.as_ref().map(|song| song.song_key.clone()),
            status: Some(if remote.song.is_none() { PlaybackStatus::Stopped } else { status_of(remote.playing()) }),
            shuffle: remote.shuffle,
            repeat: Some(loop_of(crate::play_on::mode_of(remote.repeat))),
            volume: remote.volume,
        };
        *self.shown.borrow_mut() = Some(now.clone());
        let old = before.unwrap_or_default();
        let position = remote.position_at(flaccy_library::db::now_ms());
        let switched = (&old.device, &old.song) != (&now.device, &now.song);
        if switched {
            publish_metadata(core, &self.player, &self.generation, remote.song.as_ref().map(crate::play_on::stand_in));
        }
        if let Some(status) = now.status.filter(|_| old.status != now.status) {
            self.set_status(status);
        }
        if old.shuffle != now.shuffle || old.device != now.device {
            self.set_shuffle(now.shuffle);
        }
        if let Some(repeat) = now.repeat.filter(|_| old.repeat != now.repeat) {
            self.set_repeat(repeat);
        }
        if let Some(volume) = now.volume.filter(|_| old.volume != now.volume) {
            self.set_volume(volume);
        }
        if switched || (position - self.player.position().as_millis()).abs() > JUMP_MS {
            self.jump(position);
        } else {
            self.player.set_position(Time::from_millis(position));
        }
        if remote.playing() {
            self.start_ticker(core);
        } else {
            self.stop_ticker();
        }
    }

    fn show_player(self: &Rc<Self>, core: &Rc<AppCore>) {
        let player = &core.player;
        publish_metadata(core, &self.player, &self.generation, player.current_track());
        self.set_status(status_of(player.is_playing()));
        self.set_shuffle(player.shuffle_enabled());
        self.set_repeat(loop_of(player.repeat_mode()));
        self.set_volume(core.config.borrow().volume);
        self.jump((player.position().unwrap_or(0.0) * 1000.0) as i64);
    }

    /// Counts the playhead of the preview or of the device controlled on once a second, as this computer's own player does.
    fn start_ticker(self: &Rc<Self>, core: &Rc<AppCore>) {
        if self.ticker.borrow().is_some() {
            return;
        }
        let (desk, core) = (Rc::downgrade(self), Rc::downgrade(core));
        let id = glib::timeout_add_seconds_local(1, move || {
            let (Some(desk), Some(core)) = (desk.upgrade(), core.upgrade()) else { return glib::ControlFlow::Break };
            if let Some(previews) = core.preview() {
                desk.player.set_position(Time::from_millis((previews.position() * 1000.0) as i64));
            } else if let Some(remote) = core.play_on.get().and_then(|play_on| play_on.remote()) {
                desk.player.set_position(Time::from_millis(remote.position_at(flaccy_library::db::now_ms())));
            }
            glib::ControlFlow::Continue
        });
        *self.ticker.borrow_mut() = Some(id);
    }

    fn stop_ticker(&self) {
        if let Some(id) = self.ticker.borrow_mut().take() {
            id.remove();
        }
    }

    fn set_status(&self, status: PlaybackStatus) {
        let player = Rc::clone(&self.player);
        glib::spawn_future_local(async move {
            let _ = player.set_playback_status(status).await;
        });
    }

    fn jump(&self, ms: i64) {
        let time = Time::from_millis(ms);
        self.player.set_position(time);
        let player = Rc::clone(&self.player);
        glib::spawn_future_local(async move {
            let _ = player.seeked(time).await;
        });
    }

    fn set_shuffle(&self, on: bool) {
        let player = Rc::clone(&self.player);
        glib::spawn_future_local(async move {
            let _ = player.set_shuffle(on).await;
        });
    }

    fn set_repeat(&self, status: LoopStatus) {
        let player = Rc::clone(&self.player);
        glib::spawn_future_local(async move {
            let _ = player.set_loop_status(status).await;
        });
    }

    fn set_volume(&self, volume: f64) {
        let player = Rc::clone(&self.player);
        glib::spawn_future_local(async move {
            let _ = player.set_volume(volume).await;
        });
    }
}

fn status_of(playing: bool) -> PlaybackStatus {
    if playing {
        PlaybackStatus::Playing
    } else {
        PlaybackStatus::Paused
    }
}

fn loop_of(mode: crate::player::RepeatMode) -> LoopStatus {
    match mode {
        crate::player::RepeatMode::Off => LoopStatus::None,
        crate::player::RepeatMode::All => LoopStatus::Playlist,
        crate::player::RepeatMode::One => LoopStatus::Track,
    }
}

/// Publishes the metadata for `track` once its cover is exported.
///
/// The cover read, hash and write happen on a worker thread, so a track change
/// never waits on the disk. Each call takes a new generation number and the
/// result is applied only if it is still the newest, which keeps a fast skip
/// (or a cover change landing mid-export) from putting a stale track's art on
/// the shell after the current track's metadata.
fn publish_metadata(
    core: &Rc<AppCore>,
    player: &Rc<Player>,
    generation: &Rc<Cell<u64>>,
    track: Option<Track>,
) {
    let Some(track) = track else {
        generation.set(generation.get() + 1);
        let player = Rc::clone(player);
        glib::spawn_future_local(async move {
            let _ = player.set_metadata(Metadata::new()).await;
        });
        return;
    };
    let db_path = core.db_path.clone();
    let (album, artist) = (track.album.clone(), track.artist.clone());
    publish_with_cover(player, generation, track, move || export_artwork(&db_path, &album, &artist));
}

/// Publishes `track` once `cover`, which may block, has found the file of its cover, unless something newer was published by
/// then.
fn publish_with_cover(
    player: &Rc<Player>,
    generation: &Rc<Cell<u64>>,
    track: Track,
    cover: impl FnOnce() -> Option<PathBuf> + Send + 'static,
) {
    let ticket = generation.get() + 1;
    generation.set(ticket);
    let (tx, rx) = async_channel::bounded::<Option<PathBuf>>(1);
    std::thread::spawn(move || {
        let _ = tx.send_blocking(cover());
    });
    let player = Rc::clone(player);
    let generation = Rc::clone(generation);
    glib::spawn_future_local(async move {
        let art = rx.recv().await.ok().flatten();
        if generation.get() != ticket {
            return;
        }
        let _ = player.set_metadata(metadata_for(&track, art)).await;
    });
}

fn metadata_for(track: &Track, art: Option<PathBuf>) -> Metadata {
    let mut builder = Metadata::builder()
        .title(track.title.clone())
        .artist([track.artist.clone()])
        .album(track.album.clone())
        .length(Time::from_millis((track.duration * 1000.0) as i64));
    if let Ok(path) = ObjectPath::try_from(track_path(track)) {
        builder = builder.trackid(path);
    }
    if let Some(art) = art {
        if let Ok(uri) = glib::filename_to_uri(&art, None::<&str>) {
            builder = builder.art_url(uri.to_string());
        }
    }
    builder.build()
}

/// Names a track on the bus. A song on another device has no row in this library, so it is named by what it is.
fn track_path(track: &Track) -> String {
    if let Some(song) = track.rel_path.strip_prefix(crate::play_on::STAND_IN) {
        return format!("/cc/midgarcorp/Flaccy/PlayOn/{:016x}", crate::palette::fnv1a_64(song));
    }
    format!("/cc/midgarcorp/Flaccy/Track/{}", track.id)
}

/// MPRIS says a `SetPosition` past the end of the track, or before its start,
/// is to be ignored. A request for a track that is no longer playing is dropped
/// by the caller: a desktop widget dragging its slider across a track change
/// would otherwise seek the next song.
fn accepts_position(seconds: f64, duration: f64) -> bool {
    seconds >= 0.0 && (duration <= 0.0 || seconds <= duration)
}

/// Writes the album's current cover where a desktop shell can read it. The
/// file name carries a hash of the picture itself, so a cover the person just
/// chose gets a new URL and the shell cannot keep showing the old one; files
/// left by earlier covers of the same album are removed.
fn export_artwork(db_path: &std::path::Path, album_title: &str, artist: &str) -> Option<PathBuf> {
    let covers = crate::caches::desktop_covers();
    let data = Db::open(db_path)
        .ok()?
        .fetch_album_artwork(album_title, artist)?;
    let album = crate::palette::fnv1a_64(&format!("{album_title}|{artist}"));
    let prefix = format!("{album:016x}-");
    let name = format!("{prefix}{:016x}.img", content_hash(&data));
    let path = covers.path().join(&name);
    if path.exists() {
        mark_used(&path);
        return Some(path);
    }
    remove_stale_exports(covers.path(), &prefix);
    covers.keep(&name, &data).ok()
}

fn content_hash(data: &[u8]) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    data.hash(&mut hasher);
    hasher.finish()
}

fn remove_stale_exports(directory: &std::path::Path, prefix: &str) {
    let Ok(entries) = std::fs::read_dir(directory) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_name().to_string_lossy().starts_with(prefix) {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{accepts_position, content_hash, remove_stale_exports, track_path};

    #[test]
    fn a_song_on_another_device_has_a_name_of_its_own_on_the_bus() {
        let song = |key: &str| {
            crate::play_on::stand_in(&flaccy_shared::play_on::Song { song_key: key.to_owned(), ..Default::default() })
        };
        let path = track_path(&song("meridian wolde|parallax hours"));
        assert!(path.starts_with("/cc/midgarcorp/Flaccy/PlayOn/"));
        assert!(mpris_server::zbus::zvariant::ObjectPath::try_from(path.as_str()).is_ok());
        assert_ne!(path, track_path(&song("another song")));
    }

    #[test]
    fn a_new_cover_gets_a_new_file_name_and_the_old_export_is_removed() {
        let dir = std::env::temp_dir().join(format!("flaccy-mpris-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        assert_ne!(content_hash(&[1, 2, 3]), content_hash(&[1, 2, 4]));
        assert_eq!(content_hash(&[1, 2, 3]), content_hash(&[1, 2, 3]));
        std::fs::write(dir.join("00aa-0001.img"), b"old").expect("old export");
        std::fs::write(dir.join("00bb-0001.img"), b"other album").expect("other export");
        remove_stale_exports(&dir, "00aa-");
        assert!(!dir.join("00aa-0001.img").exists());
        assert!(dir.join("00bb-0001.img").exists(), "other albums keep theirs");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn set_position_stays_inside_the_track() {
        assert!(accepts_position(0.0, 200.0));
        assert!(accepts_position(200.0, 200.0));
        assert!(!accepts_position(200.5, 200.0));
        assert!(!accepts_position(-1.0, 200.0));
        assert!(accepts_position(999.0, 0.0));
    }
}
