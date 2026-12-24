//! How far the lookups have got, for `GET /flaccy/v1/library/lookups`, the
//! apps' server page and `flaccy-server status`. Counted afresh at the start of
//! every pass and moved as each album, artist or song is settled, so it never
//! claims a percentage the work cannot back.

use std::sync::{Mutex, MutexGuard};

use flaccy_shared::load_progress::group_digits;
use serde::Serialize;

/// One kind of thing being looked up: how many there are, how many have what
/// was looked for, and how many are still to be asked about.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Tally {
    pub total: usize,
    pub found: usize,
    pub waiting: usize,
}

/// The lyrics tally also counts the songs that were asked about and have none.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsTally {
    pub total: usize,
    pub found: usize,
    pub none: usize,
    pub waiting: usize,
}

/// Everything a client shows about the lookups.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub enabled: bool,
    pub working: bool,
    pub albums: Tally,
    pub artists: Tally,
    pub lyrics: LyricsTally,
    /// When a source asked the server to slow down, the Unix milliseconds the
    /// lane rests until.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub resting_until_ms: Option<i64>,
}

/// The shared, always-current snapshot.
#[derive(Default)]
pub struct Progress {
    snapshot: Mutex<Snapshot>,
    album_lane: Mutex<bool>,
    lyrics_lane: Mutex<bool>,
}

impl Progress {
    fn lock(&self) -> MutexGuard<'_, Snapshot> {
        self.snapshot.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    pub fn snapshot(&self) -> Snapshot {
        self.lock().clone()
    }

    pub fn set_enabled(&self, enabled: bool) {
        self.lock().enabled = enabled;
    }

    /// The counts a new album and artist pass starts from.
    pub fn begin_albums(&self, albums: Tally, artists: Tally) {
        let mut snapshot = self.lock();
        snapshot.albums = albums;
        snapshot.artists = artists;
    }

    /// The counts a new lyrics pass starts from.
    pub fn begin_lyrics(&self, lyrics: LyricsTally) {
        self.lock().lyrics = lyrics;
    }

    /// An album was asked about; `found` when it has a cover now and had none
    /// when the pass began.
    pub fn album_settled(&self, found: bool) {
        let mut snapshot = self.lock();
        snapshot.albums.waiting = snapshot.albums.waiting.saturating_sub(1);
        if found {
            snapshot.albums.found = (snapshot.albums.found + 1).min(snapshot.albums.total);
        }
    }

    /// An artist was asked about; `found` when they now have a photo.
    pub fn artist_settled(&self, found: bool) {
        let mut snapshot = self.lock();
        snapshot.artists.waiting = snapshot.artists.waiting.saturating_sub(1);
        if found {
            snapshot.artists.found = (snapshot.artists.found + 1).min(snapshot.artists.total);
        }
    }

    /// A song's lyrics were looked up: found, or known to be missing.
    pub fn lyrics_settled(&self, found: bool) {
        let mut snapshot = self.lock();
        let tally = &mut snapshot.lyrics;
        tally.waiting = tally.waiting.saturating_sub(1);
        if found {
            tally.found = (tally.found + 1).min(tally.total);
        } else {
            tally.none = (tally.none + 1).min(tally.total);
        }
    }

    /// A lane started or finished a pass; the server is working while either is.
    pub fn set_album_lane_working(&self, working: bool) {
        *self.album_lane.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = working;
        self.refresh_working();
    }

    pub fn set_lyrics_lane_working(&self, working: bool) {
        *self.lyrics_lane.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = working;
        self.refresh_working();
    }

    fn refresh_working(&self) {
        let albums = *self.album_lane.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let lyrics = *self.lyrics_lane.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        self.lock().working = albums || lyrics;
    }

    /// A lane rests until `until_ms`, or no longer rests for `None`.
    pub fn set_resting(&self, until_ms: Option<i64>) {
        self.lock().resting_until_ms = until_ms;
    }
}

impl Snapshot {
    /// One line for `flaccy-server status` and the log.
    pub fn describe(&self) -> String {
        if !self.enabled {
            return "off (online_lookups = false)".to_owned();
        }
        let mut line = format!(
            "covers for {} of {} albums, photos of {} of {} artists, lyrics for {} of {} songs",
            group_digits(self.albums.found),
            group_digits(self.albums.total),
            group_digits(self.artists.found),
            group_digits(self.artists.total),
            group_digits(self.lyrics.found),
            group_digits(self.lyrics.total),
        );
        let waiting = self.albums.waiting + self.artists.waiting + self.lyrics.waiting;
        if waiting > 0 {
            line.push_str(&format!("; {} still to look up", group_digits(waiting)));
        }
        line
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settling_moves_the_counts_and_never_past_the_total() {
        let progress = Progress::default();
        progress.begin_lyrics(LyricsTally { total: 2, found: 1, none: 0, waiting: 1 });
        progress.lyrics_settled(true);
        progress.lyrics_settled(true);
        let lyrics = progress.snapshot().lyrics;
        assert_eq!((lyrics.found, lyrics.waiting), (2, 0));
    }

    #[test]
    fn the_server_is_working_while_either_lane_is() {
        let progress = Progress::default();
        progress.set_album_lane_working(true);
        progress.set_lyrics_lane_working(true);
        progress.set_album_lane_working(false);
        assert!(progress.snapshot().working);
        progress.set_lyrics_lane_working(false);
        assert!(!progress.snapshot().working);
    }

    #[test]
    fn the_status_line_names_what_is_found_and_what_is_left() {
        let snapshot = Snapshot {
            enabled: true,
            working: true,
            albums: Tally { total: 612, found: 598, waiting: 14 },
            artists: Tally { total: 300, found: 250, waiting: 0 },
            lyrics: LyricsTally { total: 7412, found: 6100, none: 900, waiting: 412 },
            resting_until_ms: None,
        };
        assert_eq!(
            snapshot.describe(),
            "covers for 598 of 612 albums, photos of 250 of 300 artists, lyrics for 6,100 of 7,412 songs; 426 still to look up"
        );
        let settled = Snapshot { albums: Tally { waiting: 0, ..snapshot.albums }, lyrics: LyricsTally { waiting: 0, ..snapshot.lyrics }, ..snapshot };
        assert!(!settled.describe().contains("still"), "{}", settled.describe());
        assert_eq!(Snapshot::default().describe(), "off (online_lookups = false)");
    }
}
