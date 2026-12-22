//! What the player does when a song cannot play. Mirrors `PlaybackEngine+Recovery.swift`.
//!
//! A song that streams from a server fails when the network does, which says nothing about the song, so it is opened
//! again from where it stopped for about half a minute; a file gets one more try. A song that still cannot play is left
//! for the next one, and a run of them stops where it began (`PlaybackFailureRun`). While nobody is listening nothing
//! moves: the song waits where it is until play is pressed. A sound output that goes away says nothing about any song,
//! so the music waits for that too.

use super::{uri_for, Player, RepeatMode};
use crate::events::AppEvent;
use crate::library::Track;
use flaccy_shared::playback_failure::PlaybackFailureRun;
use flaccy_shared::remote::fetch_retry;
use gst::prelude::*;
use gtk::{gio, glib};
use std::path::PathBuf;
use std::time::Duration;

/// How many times a song in a file is opened again after failing.
const FILE_RETRIES: u32 = 1;
/// A song that fails again within this many seconds of where it failed before is not getting better.
const SAME_PLACE: f64 = 5.0;
/// One that streams is, once it gave this much more: its connection dropped again, and it goes on from there.
const SAME_PLACE_IN_A_STREAM: f64 = 1.0;
/// The try of a stream that is said aloud; the ones before it pass before anyone wonders.
const TOLD_RETRY: u32 = 3;
/// Songs of a run fail faster than anyone could read, so the word waits until none has failed for this long and then
/// speaks for all of them.
pub(super) const NOTICE_DELAY: Duration = Duration::from_millis(if cfg!(test) { 400 } else { 600 });

/// The songs that failed in a row, and what is still to be done about them.
#[derive(Default)]
pub(super) struct Failures {
    run: PlaybackFailureRun,
    /// The song the run began with, in case the queue was edited since.
    first: Option<String>,
    /// How often the song in hand failed in one place, and where that was.
    count: u32,
    failed_at: f64,
    retry: Option<glib::SourceId>,
    notice: Option<glib::SourceId>,
}

/// Why a song could not play, told apart by what the person can do about it.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Cause {
    /// Its file is no longer where it was: deleted, moved, or on a drive that is not connected.
    Missing,
    /// It is there but damaged, or of a kind GStreamer does not decode.
    Unreadable,
    NoCodec,
    /// It streams from this server, which did not send it.
    Unsent(String),
    /// This server answered that it has no such song.
    NotOnServer(String),
}

impl Cause {
    fn of(track: &Track, error: &glib::Error) -> Self {
        if error.matches(gst::CoreError::MissingPlugin) || error.matches(gst::StreamError::CodecNotFound) {
            return Self::NoCodec;
        }
        match server_of(track) {
            Some(server) if error.matches(gst::ResourceError::NotFound) => Self::NotOnServer(server),
            Some(server) if !error.is::<gst::StreamError>() => Self::Unsent(server),
            _ => Self::Unreadable,
        }
    }

    /// Whether the same song may well play in a moment.
    fn can_pass(&self) -> bool {
        matches!(self, Self::Unsent(_))
    }

    fn remedy(&self) -> String {
        match self {
            Self::Missing => "This music isn't where it was. Connect the drive it is on, or add it again.".to_string(),
            Self::Unreadable => {
                "This music is damaged or in a format this computer can't play. Try another copy of it.".to_string()
            }
            Self::NoCodec => {
                "A codec is missing. Install gst-libav (AAC, M4A, ALAC and more) and restart Flaccy.".to_string()
            }
            Self::Unsent(server) => format!(
                "{server} didn't answer. Check that it is running and that this computer is on the same network or Tailscale."
            ),
            Self::NotOnServer(server) => {
                format!("{server} no longer has this music. Refresh the server in Preferences.")
            }
        }
    }
}

/// `title` is the last of `count` songs in a row that could not play.
fn notice(title: &str, count: usize, cause: &Cause) -> String {
    let lead = match count {
        1 => format!("Couldn't play “{title}”."),
        _ => format!("Couldn't play {count} songs."),
    };
    format!("{lead}\n{}", cause.remedy())
}

/// What went wrong according to `message`, without the names of the functions it went wrong in.
fn reason_in(message: &str) -> &str {
    message.rsplit(": ").next().unwrap_or(message).trim_end_matches('.')
}

/// The song `source` reads, when it is one of the elements that open and read a file or a stream. What opens one still
/// knows it once it was taken out of the pipeline for failing.
fn uri_read_by(source: &gst::Object) -> Option<String> {
    if let Some(opener) = source.dynamic_cast_ref::<gst::URIHandler>() {
        return opener.uri().map(String::from);
    }
    std::iter::successors(Some(source.clone()), |object| object.parent())
        .find(|object| object.type_().name() == "GstURISourceBin")
        .and_then(|reader| reader.property("uri"))
}

fn server_of(track: &Track) -> Option<String> {
    crate::remote::server_of(&track.rel_path).map(|id| crate::remote::server_name(&id))
}

impl Player {
    /// Answers an error from the pipeline. Whatever is done about it empties the pipeline, which also drops the errors
    /// GStreamer posts after the first one for the same cause.
    pub(super) fn on_pipeline_error(&self, source: Option<&gst::Object>, error: &glib::Error) {
        let Some(track) = self.current_track() else {
            self.stop();
            return;
        };
        let position = self.seek_in_progress().unwrap_or(self.last_position.get());
        if self.is_from_the_output(source) {
            self.lose_the_output(position, error);
        } else if self.is_about_a_later_song(source, &track) {
            self.expect_a_quiet_end();
        } else {
            if self.shared.lock().is_ok_and(|guard| guard.handed_over.is_empty()) {
                self.pipeline.gave_up();
            }
            if self.playing.get() {
                self.retry_or_leave(&track, position, Cause::of(&track, error));
            } else {
                crate::logger::info("playback", "a song failed with nothing playing; it waits for play");
                self.park(position);
            }
        }
    }

    /// Whether an error came from where the sound goes out. The pipeline counts as a sink itself, so it says nothing.
    fn is_from_the_output(&self, source: Option<&gst::Object>) -> bool {
        source
            .and_then(|source| source.downcast_ref::<gst::Element>())
            .is_some_and(|element| *element != self.pipeline.playbin() && element.element_flags().contains(gst::ElementFlags::SINK))
    }

    fn lose_the_output(&self, position: f64, error: &glib::Error) {
        let was_playing = self.playing.get();
        self.park(position);
        if was_playing {
            self.hub.emit(&AppEvent::PlayingChanged(false));
            self.hub.emit(&AppEvent::Toast(format!(
                "The sound stopped: {}.\nCheck the output device, then press play.",
                reason_in(error.message())
            )));
        }
    }

    /// Whether an error is about a song the pipeline was given to go on with, not the one in hand. What reads a file
    /// says which one it reads. A decoder does not, but it comes to a later song only after the one in hand, which is
    /// heard by then.
    fn is_about_a_later_song(&self, source: Option<&gst::Object>, current: &Track) -> bool {
        let Ok(guard) = self.shared.lock() else {
            return false;
        };
        let was_given_more = self.ends_quietly.get() || !guard.handed_over.is_empty();
        let names_another = source
            .and_then(uri_read_by)
            .is_some_and(|uri| uri_for(&guard.root, current).as_ref() != Some(&uri));
        was_given_more && (names_another || self.sounds.get())
    }

    /// Trusts a pipeline that failed over a later song with no more than the song in hand. It plays that one to its end
    /// and then either stops without a word or goes on to something else, so what follows gets a pipeline of its own.
    fn expect_a_quiet_end(&self) {
        if let Ok(mut guard) = self.shared.lock() {
            guard.handed_over.clear();
        }
        if !self.ends_quietly.replace(true) {
            crate::logger::info("playback", "a song after this one cannot play; it is tried again in its turn");
        }
    }

    fn retry_or_leave(&self, track: &Track, position: f64, cause: Cause) {
        let (failures, delay) = if cause.can_pass() {
            let failures = self.count_failure(position, SAME_PLACE_IN_A_STREAM);
            (failures, fetch_retry::delay(failures))
        } else {
            let failures = self.count_failure(position, SAME_PLACE);
            (failures, (failures <= FILE_RETRIES).then_some(Duration::ZERO))
        };
        let Some(delay) = delay else {
            self.leave_song(track, position, cause);
            return;
        };
        if let (Cause::Unsent(server), TOLD_RETRY) = (&cause, failures) {
            self.hub.emit(&AppEvent::Toast(format!("{server} isn't answering. Trying again…")));
        }
        crate::logger::info("playback", &format!("trying {} again at {position:.1}s, attempt {failures}", track.title));
        self.retry(position, delay);
    }

    /// Counts a song that stands still at `position` as failing there, and says whether it had before.
    pub(super) fn failed_here_before(&self, position: f64) -> bool {
        self.count_failure(position, SAME_PLACE) > FILE_RETRIES
    }

    /// How many times in a row the song in hand has failed within `same_place` seconds of `position`.
    fn count_failure(&self, position: f64, same_place: f64) -> u32 {
        let mut failures = self.failures.borrow_mut();
        if (position - failures.failed_at).abs() > same_place {
            failures.count = 0;
        }
        failures.failed_at = position;
        failures.count += 1;
        failures.count
    }

    /// Opens the song in hand again from `position`. Until then it is silent but still playing as far as anyone can see.
    fn retry(&self, position: f64, delay: Duration) {
        if delay.is_zero() {
            self.reopen_at(position);
            return;
        }
        self.park(position);
        self.playing.set(true);
        let weak = self.weak_self.clone();
        let timer = glib::timeout_add_local_once(delay, move || {
            let Some(player) = weak.upgrade() else {
                return;
            };
            player.failures.borrow_mut().retry = None;
            if let Some(position) = player.parked.get() {
                player.reopen_at(position);
            }
        });
        self.failures.borrow_mut().retry = Some(timer);
    }

    pub(super) fn cancel_retry(&self) {
        let retry = self.failures.borrow_mut().retry.take();
        if let Some(retry) = retry {
            retry.remove();
        }
    }

    /// Leaves a song that again did not get going beside one that failed. Not a second of it was heard, so it did not end.
    pub(super) fn leave_unopened(&self, position: f64) {
        if let Some(track) = self.current_track() {
            self.leave_song(&track, position, Cause::Unreadable);
        }
    }

    /// Goes on from the song in hand, which cannot play, to the next one, or stops where the run of such songs began.
    fn leave_song(&self, track: &Track, position: f64, cause: Cause) {
        crate::logger::error("playback", &format!("{} cannot play: {cause:?}", track.rel_path));
        let (index, len) = self.current_index_and_len();
        let repeats_all = self.repeat_mode() == RepeatMode::All;
        let (next, count) = {
            let mut failures = self.failures.borrow_mut();
            let next = failures.run.song_failed(index, position, len, repeats_all);
            if failures.run.count() == 1 {
                failures.first = Some(track.rel_path.clone());
            }
            (next, failures.run.count())
        };
        self.explain_soon(track, count, cause);
        match next {
            Some(next) => self.go_on_to(next),
            None => self.stop_where_the_run_began(position),
        }
    }

    /// Moves on to the song at `index` by itself, as at the end of the one before it. A song whose server is known to be
    /// out of reach is left for the next at once.
    pub(super) fn go_on_to(&self, index: usize) {
        let Some(track) = self.make_current(index) else {
            return;
        };
        if crate::remote::unplayable_message(&track.rel_path, &track.title).is_none() && self.open(&track) {
            self.hub.emit(&AppEvent::TrackChanged(Some(track)));
            self.hub.emit(&AppEvent::QueueChanged);
            return;
        }
        let cause = server_of(&track).map(Cause::Unsent).unwrap_or(Cause::Missing);
        self.leave_song(&track, 0.0, cause);
    }

    /// Pauses on the song the run of failures began with, at the second it had reached, so that pressing play once the
    /// drive is back or the server is up carries on from there.
    fn stop_where_the_run_began(&self, position: f64) {
        let (run, first) = {
            let mut failures = self.failures.borrow_mut();
            (std::mem::take(&mut failures.run), failures.first.take())
        };
        let (left, _) = self.current_index_and_len();
        let place = run.start().filter(|place| first.is_some() && self.path_at(place.index) == first);
        if let Some(place) = place {
            self.make_current(place.index);
        }
        let (index, _) = self.current_index_and_len();
        let position = place.map(|place| place.position).unwrap_or(position);
        crate::logger::warn(
            "playback",
            &format!("stopped at song {index} of the queue after {} in a row could not play", run.count()),
        );
        self.park(position);
        self.hub.emit(&AppEvent::PlayingChanged(false));
        if run.count() > 1 || index != left {
            self.hub.emit(&AppEvent::TrackChanged(self.current_track()));
            self.hub.emit(&AppEvent::QueueChanged);
        }
        self.hub.emit(&AppEvent::Seeked(position));
    }

    /// Takes the song in hand out of the pipeline and keeps its place for the next press on play.
    pub(super) fn park(&self, position: f64) {
        self.empty_pipeline();
        self.playing.set(false);
        self.last_position.set(position);
        self.parked.set(Some(position));
    }

    /// Play or pause for a song no pipeline holds: it is opened where it waits, or no longer tried again.
    pub(super) fn set_parked_playing(&self, position: f64, playing: bool) {
        self.cancel_retry();
        if playing {
            let Some(track) = self.current_track() else {
                return;
            };
            self.forget_failures();
            if self.refuse_unplayable(&track, position) {
                return;
            }
        }
        self.playing.set(playing);
        if playing {
            self.reopen_at(position);
        }
        self.hub.emit(&AppEvent::PlayingChanged(playing));
        if playing && self.eos_reset.replace(false) {
            self.hub.emit(&AppEvent::TrackChanged(self.current_track()));
        }
    }

    /// What the person plays next starts with a clean slate.
    pub(super) fn forget_failures(&self) {
        self.cancel_retry();
        let mut failures = self.failures.borrow_mut();
        failures.run = PlaybackFailureRun::default();
        failures.first = None;
        failures.count = 0;
        failures.failed_at = 0.0;
    }

    /// Another song is in hand, so the failures of the one before it say nothing about this one.
    pub(super) fn forget_song_failures(&self) {
        let mut failures = self.failures.borrow_mut();
        failures.count = 0;
        failures.failed_at = 0.0;
    }

    /// Takes how far the music moved since the last tick; enough of it ends a run of failures.
    pub(super) fn heard(&self, seconds: f64) {
        self.failures.borrow_mut().run.played(seconds);
    }

    /// Says why the music moved on or stopped, once for a whole run.
    fn explain_soon(&self, track: &Track, count: usize, cause: Cause) {
        let title = track.title.clone();
        let file = self.file_of(track);
        let weak = self.weak_self.clone();
        let timer = glib::timeout_add_local_once(NOTICE_DELAY, move || {
            if let Some(player) = weak.upgrade() {
                player.failures.borrow_mut().notice = None;
            }
            glib::spawn_future_local(async move {
                let cause = tell_apart(cause, file).await;
                if let Some(player) = weak.upgrade() {
                    player.hub.emit(&AppEvent::Toast(notice(&title, count, &cause)));
                }
            });
        });
        let earlier = self.failures.borrow_mut().notice.replace(timer);
        if let Some(earlier) = earlier {
            earlier.remove();
        }
    }

    /// The file a song of the music folder plays from.
    fn file_of(&self, track: &Track) -> Option<PathBuf> {
        if crate::remote::is_remote(&track.rel_path) {
            return None;
        }
        self.shared.lock().ok().map(|guard| track.abs_path(&guard.root))
    }

    fn path_at(&self, index: usize) -> Option<String> {
        self.shared.lock().ok().and_then(|guard| guard.queue.get(index).map(|track| track.rel_path.clone()))
    }
}

/// Tells a file that is gone from one that cannot be decoded. It is looked for off the main thread, since a network
/// drive that went away can take its time to say so.
async fn tell_apart(cause: Cause, file: Option<PathBuf>) -> Cause {
    let Some(file) = file.filter(|_| cause != Cause::NoCodec) else {
        return cause;
    };
    match gio::spawn_blocking(move || file.exists()).await {
        Ok(false) => Cause::Missing,
        _ => cause,
    }
}

#[cfg(test)]
mod tests {
    use super::super::rig::{track, Rig};
    use super::*;
    use std::path::Path;

    fn remove(folder: &Path, title: &str) {
        std::fs::remove_file(folder.join(format!("{title}.wav"))).expect("the song's file");
    }

    #[test]
    fn a_song_whose_file_is_gone_is_left_for_the_next_one_and_named() {
        Rig::run("gone", |rig| {
            rig.player.play_queue(vec![track("Gone & Lost", 3.0), rig.song("Here", 3.0)], 0);
            rig.wait("the next song", |rig| rig.plays("Here"));
            rig.settle();
            assert_eq!(
                *rig.toasts.borrow(),
                ["Couldn't play “Gone & Lost”.\nThis music isn't where it was. Connect the drive it is on, or add it again."]
            );
        });
    }

    #[test]
    fn a_damaged_song_is_left_for_the_next_one_and_told_from_a_missing_one() {
        Rig::run("damaged", |rig| {
            rig.player.play_queue(vec![rig.damaged("Noise"), rig.song("Here", 3.0)], 0);
            rig.wait("the next song", |rig| rig.plays("Here"));
            rig.settle();
            assert_eq!(rig.toasts.borrow().len(), 1);
            assert!(rig.toasts.borrow()[0].contains("damaged or in a format"), "{:?}", rig.toasts.borrow());
        });
    }

    #[test]
    fn a_queue_whose_files_are_all_gone_stops_where_it_was_with_one_word() {
        Rig::run("all-gone", |rig| {
            let queue = vec![rig.song("First", 30.0), track("Second", 3.0), track("Third", 3.0)];
            rig.player.set_repeat(RepeatMode::All);
            rig.player.restore_queue(queue, 0, 12.0);
            rig.wait("the song", |rig| rig.plays("First") && rig.position() > 12.1);
            remove(&rig.folder, "First");
            rig.player.jump_to(1);
            rig.wait("the player to stop", |rig| !rig.player.is_playing());
            rig.settle();
            assert_eq!(rig.player.current_track().unwrap().title, "Second");
            assert_eq!(rig.position(), 0.0);
            assert_eq!(rig.toasts.borrow().len(), 1);
            assert!(rig.toasts.borrow()[0].starts_with("Couldn't play 3 songs."), "{:?}", rig.toasts.borrow());
            let loaded = rig.started.borrow().len();
            rig.settle();
            assert_eq!(rig.started.borrow().len(), loaded, "nothing goes on by itself");
        });
    }

    #[test]
    fn play_carries_on_from_the_place_a_song_failed_at_once_its_file_is_back() {
        Rig::run("back", |rig| {
            let song = rig.song("Only", 30.0);
            remove(&rig.folder, "Only");
            rig.player.restore_queue(vec![song], 0, 12.0);
            rig.wait("the player to stop", |rig| !rig.player.is_playing());
            assert_eq!(rig.position(), 12.0);
            rig.song("Only", 30.0);
            rig.player.toggle_play_pause();
            rig.wait("the song", |rig| rig.plays("Only") && rig.position() > 12.1);
            assert!(rig.position() < 14.0);
        });
    }

    #[test]
    fn a_song_that_cannot_open_while_paused_waits_for_play_without_a_word() {
        Rig::run("paused", |rig| {
            let queue = vec![track("Gone", 30.0), rig.song("Here", 3.0)];
            rig.player.adopt_queue(queue, 0, 12.0, false, false, RepeatMode::Off);
            rig.settle();
            assert!(!rig.player.is_playing());
            assert_eq!(rig.player.current_track().unwrap().title, "Gone");
            assert_eq!(rig.position(), 12.0);
            assert!(rig.toasts.borrow().is_empty());
            rig.player.toggle_play_pause();
            rig.wait("the next song", |rig| rig.plays("Here"));
        });
    }

    #[test]
    fn a_seek_moves_the_place_of_a_song_that_waits() {
        Rig::run("seek", |rig| {
            rig.player.adopt_queue(vec![track("Gone", 30.0)], 0, 12.0, false, false, RepeatMode::Off);
            rig.settle();
            rig.player.seek(20.0);
            assert_eq!(rig.position(), 20.0);
            rig.song("Gone", 30.0);
            rig.player.toggle_play_pause();
            rig.wait("the song", |rig| rig.plays("Gone") && rig.position() > 20.1);
        });
    }

    #[test]
    fn the_song_before_a_bad_one_plays_to_its_end() {
        Rig::run("next-bad", |rig| {
            let queue = vec![rig.song("First", 2.5), rig.damaged("Noise"), track("Gone", 3.0), rig.song("Last", 3.0)];
            rig.player.play_queue(queue, 0);
            rig.wait("the pipeline to be told", |rig| rig.player.ends_quietly.get());
            assert_eq!(rig.playing().as_deref(), Some("First"));
            let furthest = std::cell::Cell::new(0.0_f64);
            rig.wait("the last song", |rig| {
                if rig.playing().as_deref() == Some("First") {
                    furthest.set(furthest.get().max(rig.position()));
                }
                rig.plays("Last")
            });
            assert!(furthest.get() > 2.4, "the first song was cut at {}", furthest.get());
            assert_eq!(*rig.ended.borrow(), ["First"]);
            rig.settle();
            assert_eq!(rig.toasts.borrow().len(), 1);
            assert!(rig.toasts.borrow()[0].starts_with("Couldn't play 2 songs."), "{:?}", rig.toasts.borrow());
        });
    }

    #[test]
    fn a_song_with_a_good_header_and_no_music_is_told_from_the_missing_one_after_it() {
        Rig::run("hollow", |rig| {
            let queue = vec![rig.song("First", 1.5), rig.hollow("Hollow"), track("Gone", 3.0), rig.song("Last", 3.0)];
            rig.player.play_queue(queue, 0);
            rig.wait("the last song", |rig| rig.plays("Last"));
            assert_eq!(*rig.ended.borrow(), ["First"]);
            rig.settle();
            assert_eq!(rig.toasts.borrow().len(), 1);
            assert!(rig.toasts.borrow()[0].starts_with("Couldn't play 2 songs."), "{:?}", rig.toasts.borrow());
        });
    }

    #[test]
    fn a_song_with_no_music_in_it_gives_way_to_the_good_one_already_handed_over() {
        Rig::run("hollow-first", |rig| {
            rig.player.play_queue(vec![rig.hollow("Hollow"), rig.song("Last", 3.0)], 0);
            rig.wait("the last song", |rig| rig.plays("Last"));
            assert!(rig.ended.borrow().is_empty(), "{:?}", rig.ended.borrow());
            rig.settle();
            assert_eq!(rig.toasts.borrow().len(), 1);
            assert!(rig.toasts.borrow()[0].starts_with("Couldn't play “Hollow”."), "{:?}", rig.toasts.borrow());
        });
    }

    #[test]
    fn a_song_with_no_music_in_it_is_the_one_named_between_two_good_ones() {
        Rig::run("hollow-between", |rig| {
            rig.player.play_queue(vec![rig.song("First", 1.5), rig.hollow("Hollow"), rig.song("Last", 3.0)], 0);
            rig.wait("the last song", |rig| rig.plays("Last"));
            assert_eq!(*rig.ended.borrow(), ["First"]);
            rig.settle();
            assert_eq!(rig.toasts.borrow().len(), 1);
            assert!(rig.toasts.borrow()[0].starts_with("Couldn't play “Hollow”."), "{:?}", rig.toasts.borrow());
        });
    }

    #[test]
    fn a_song_damaged_on_the_way_never_holds_up_the_queue() {
        for (name, whole) in [("spoilt-half", 0.5), ("spoilt-tail", 0.9)] {
            Rig::run(name, move |rig| {
                rig.player.play_queue(vec![rig.spoilt("Spoilt", 172, whole), rig.song("Last", 3.0)], 0);
                rig.wait("the last song", |rig| rig.plays("Last"));
            });
        }
    }

    #[test]
    fn songs_shorter_than_the_pipeline_reads_ahead_each_play_once_under_their_own_name() {
        Rig::run("short", |rig| {
            let queue = vec![rig.song("One", 0.8), rig.song("Two", 0.5), rig.song("Three", 0.5), rig.song("Four", 1.0)];
            rig.player.play_queue(queue, 0);
            rig.wait("the queue to end", |rig| !rig.player.is_playing());
            assert_eq!(rig.started.borrow().iter().filter(|title| *title != "Four").count(), 3, "{:?}", rig.started.borrow());
            assert_eq!(*rig.ended.borrow(), ["One", "Two", "Three", "Four"]);
        });
    }

    #[test]
    fn a_deleted_song_the_pipeline_was_already_given_is_not_heard() {
        Rig::run("taken-back", |rig| {
            rig.player.play_queue(vec![rig.song("First", 1.5), rig.song("Second", 1.0), rig.song("Third", 3.0)], 0);
            rig.wait("the next song to be given", |rig| rig.player.shared.lock().unwrap().handed_over.len() == 1);
            rig.player.handle_deleted(&["Second.wav".to_string()].into());
            rig.wait("the third song", |rig| rig.plays("Third"));
            assert_eq!(*rig.ended.borrow(), ["First"]);
            assert_eq!(*rig.started.borrow(), ["First", "Third"]);
        });
    }

    #[test]
    fn a_seek_in_a_song_whose_next_one_failed_still_works() {
        Rig::run("seek-before-bad", |rig| {
            rig.player.play_queue(vec![rig.song("First", 2.5), rig.damaged("Noise"), rig.song("Last", 3.0)], 0);
            rig.wait("the pipeline to be told", |rig| rig.player.ends_quietly.get() && rig.position() > 0.8);
            rig.player.seek(0.2);
            rig.wait("the seek to land", |rig| rig.position() > 0.3 && rig.position() < 0.7);
            assert_eq!(rig.playing().as_deref(), Some("First"));
            rig.wait("the last song", |rig| rig.plays("Last"));
            assert_eq!(*rig.ended.borrow(), ["First"]);
        });
    }

    #[test]
    fn a_deleted_song_gives_its_place_to_the_next_which_plays_only_if_it_did() {
        Rig::run("deleted", |rig| {
            let queue = vec![rig.song("First", 30.0), rig.song("Second", 30.0), rig.song("Third", 30.0)];
            rig.player.play_queue(queue, 0);
            rig.wait("the first song", |rig| rig.plays("First"));
            rig.player.handle_deleted(&["First.wav".to_string()].into());
            rig.wait("the second song", |rig| rig.plays("Second"));
            rig.player.toggle_play_pause();
            rig.player.handle_deleted(&["Second.wav".to_string()].into());
            rig.settle();
            assert!(!rig.player.is_playing());
            assert_eq!(rig.player.current_track().unwrap().title, "Third");
            assert_eq!(rig.position(), 0.0);
            rig.player.toggle_play_pause();
            rig.wait("the third song", |rig| rig.plays("Third"));
        });
    }

    #[test]
    fn a_stream_that_moves_on_between_two_drops_is_never_given_up() {
        Rig::run("drops", |rig| {
            let count = |same_place: f64, places: &[f64]| -> Vec<u32> {
                rig.player.forget_failures();
                places.iter().map(|place| rig.player.count_failure(*place, same_place)).collect()
            };
            assert_eq!(count(SAME_PLACE_IN_A_STREAM, &[3.0, 3.0, 3.4, 6.0, 9.0, 12.0]), [1, 2, 3, 1, 1, 1]);
            assert_eq!(count(SAME_PLACE, &[3.0, 6.0, 9.0, 20.0]), [1, 2, 3, 1]);
        });
    }

    #[test]
    fn a_lost_output_keeps_the_place_and_the_song() {
        Rig::run("output", |rig| {
            rig.player.restore_queue(vec![rig.song("Only", 30.0), rig.song("Next", 3.0)], 0, 12.0);
            rig.wait("the song", |rig| rig.plays("Only") && rig.position() > 12.2);
            let sink: gst::Element = rig.player.pipeline.playbin().property("audio-sink");
            let error = glib::Error::new(gst::ResourceError::Write, "pa_stream_write() failed: Connection terminated");
            rig.player.on_pipeline_error(Some(sink.upcast_ref()), &error);
            assert!(!rig.player.is_playing());
            assert_eq!(rig.player.current_track().unwrap().title, "Only");
            assert!((12.0..13.0).contains(&rig.position()), "{}", rig.position());
            assert_eq!(
                *rig.toasts.borrow(),
                ["The sound stopped: Connection terminated.\nCheck the output device, then press play."]
            );
            rig.player.toggle_play_pause();
            rig.wait("the song", |rig| rig.plays("Only") && rig.position() > 12.3);
        });
    }

    #[test]
    fn a_lost_output_is_explained_without_the_names_of_functions() {
        assert_eq!(reason_in("pa_stream_writable_size() failed: Connection terminated"), "Connection terminated");
        assert_eq!(reason_in("Could not open audio device for playback."), "Could not open audio device for playback");
    }

    #[test]
    fn a_run_of_songs_is_counted_and_each_cause_says_what_to_do() {
        assert_eq!(
            notice("Song", 1, &Cause::Unsent("Homelab".into())),
            "Couldn't play “Song”.\nHomelab didn't answer. Check that it is running and that this computer is on the same network or Tailscale."
        );
        assert_eq!(
            notice("Song", 4, &Cause::NoCodec),
            "Couldn't play 4 songs.\nA codec is missing. Install gst-libav (AAC, M4A, ALAC and more) and restart Flaccy."
        );
    }
}
