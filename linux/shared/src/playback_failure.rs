//! What a player does about songs that cannot play. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Playback/PlaybackFailure.swift`.

/// A song of the queue and how far into it the music was.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Place {
    pub index: usize,
    pub position: f64,
}

/// The songs in a row that may fail before the player stops trying.
pub const LIMIT: usize = 20;
/// How much of a song has to be heard before the failures ahead of it are forgotten.
pub const HEARD_SECONDS: f64 = 1.0;

/// The songs that failed to play one after another, with nothing heard in between.
///
/// A song that cannot play is left for the next one. A queue whose files are all gone (a drive pulled out, a folder
/// deleted) would be walked to its end that way, and round and round on repeat, so after [`LIMIT`] songs the player
/// stops and goes back to where the run began, the place a later press on play should carry on from.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PlaybackFailureRun {
    start: Option<Place>,
    count: usize,
    heard: f64,
}

impl PlaybackFailureRun {
    /// Where the music was when the run began; `None` while nothing has failed.
    pub fn start(&self) -> Option<Place> {
        self.start
    }

    pub fn count(&self) -> usize {
        self.count
    }

    /// Counts the song at `index` as one that cannot play, `position` seconds in, and answers the index to try next, or
    /// `None` when the player should stop.
    pub fn song_failed(&mut self, index: usize, position: f64, queue_len: usize, repeats_all: bool) -> Option<usize> {
        self.start.get_or_insert(Place { index, position });
        self.count += 1;
        self.heard = 0.0;
        if self.count >= LIMIT.min(queue_len) {
            return None;
        }
        if index + 1 < queue_len {
            return Some(index + 1);
        }
        repeats_all.then_some(0)
    }

    /// Takes how far the playing song moved since the last look, and ends the run once enough of the song was heard. A
    /// longer jump is a seek, not music.
    pub fn played(&mut self, seconds: f64) {
        if self.count == 0 || seconds <= 0.0 || seconds >= HEARD_SECONDS {
            return;
        }
        self.heard += seconds;
        if self.heard >= HEARD_SECONDS {
            *self = Self::default();
        }
    }
}

/// Mirrored in `Core/FlaccyCore/Tests/FlaccyCoreTests/PlaybackFailureRunTests.swift`.
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_song_that_cannot_play_is_left_for_the_next_one() {
        let mut run = PlaybackFailureRun::default();
        assert_eq!(run.song_failed(3, 42.0, 10, false), Some(4));
        assert_eq!(run.count(), 1);
        assert_eq!(run.start(), Some(Place { index: 3, position: 42.0 }));
    }

    #[test]
    fn a_run_remembers_where_it_began() {
        let mut run = PlaybackFailureRun::default();
        run.song_failed(3, 42.0, 10, false);
        assert_eq!(run.song_failed(4, 0.0, 10, false), Some(5));
        assert_eq!(run.count(), 2);
        assert_eq!(run.start(), Some(Place { index: 3, position: 42.0 }));
    }

    #[test]
    fn the_last_song_of_a_queue_is_the_end_unless_it_repeats() {
        assert_eq!(PlaybackFailureRun::default().song_failed(9, 0.0, 10, false), None);
        assert_eq!(PlaybackFailureRun::default().song_failed(9, 0.0, 10, true), Some(0));
    }

    #[test]
    fn a_queue_that_repeats_is_tried_once_and_no_more() {
        let mut run = PlaybackFailureRun::default();
        assert_eq!(run.song_failed(1, 0.0, 3, true), Some(2));
        assert_eq!(run.song_failed(2, 0.0, 3, true), Some(0));
        assert_eq!(run.song_failed(0, 0.0, 3, true), None);
    }

    #[test]
    fn a_queue_of_one_stops_at_once() {
        let mut run = PlaybackFailureRun::default();
        assert_eq!(run.song_failed(0, 0.0, 1, true), None);
        assert_eq!(run.count(), 1);
    }

    #[test]
    fn a_long_queue_is_given_up_after_the_limit() {
        let mut run = PlaybackFailureRun::default();
        for index in 0..LIMIT - 1 {
            assert_eq!(run.song_failed(index, 0.0, 5_000, false), Some(index + 1));
        }
        assert_eq!(run.song_failed(LIMIT - 1, 0.0, 5_000, false), None);
        assert_eq!(run.count(), LIMIT);
    }

    #[test]
    fn a_second_of_music_ends_the_run() {
        let mut run = PlaybackFailureRun::default();
        run.song_failed(3, 42.0, 10, false);
        for _ in 0..3 {
            run.played(0.25);
        }
        assert_eq!(run.count(), 1);
        run.played(0.25);
        assert_eq!(run, PlaybackFailureRun::default());
    }

    #[test]
    fn a_seek_and_a_standstill_are_not_music() {
        let mut run = PlaybackFailureRun::default();
        run.song_failed(3, 42.0, 10, false);
        for seconds in [90.0, 0.0, -12.0] {
            run.played(seconds);
        }
        assert_eq!(run.count(), 1);
    }

    #[test]
    fn music_heard_before_the_next_failure_does_not_carry_over() {
        let mut run = PlaybackFailureRun::default();
        run.song_failed(3, 42.0, 10, false);
        run.played(0.75);
        run.song_failed(4, 0.75, 10, false);
        run.played(0.5);
        assert_eq!(run.count(), 2);
    }
}
