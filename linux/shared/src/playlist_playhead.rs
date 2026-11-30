//! Where a playlist was left, the same on every client that plays it.
//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Playlists/PlaylistPlayhead.swift`.
//!
//! Stored in Flaccy Server as the scalar `pref/playlist/<playlist id>` and in
//! each library beside the playlist itself, so a playlist resumes where it was
//! left even with no server.

use serde::{Deserialize, Serialize};

pub const SCALAR_PREFIX: &str = "pref/playlist/";

/// A playhead this fresh that says it is playing is what another client shows
/// as playing now, rather than as somewhere to continue.
pub const PLAYING_NOW_WINDOW_MS: i64 = 120_000;

/// A resumed song starts no later than this before its end, so a playhead
/// written at the last second does not skip to the next song.
pub const END_GUARD_MS: i64 = 3_000;

pub const MAX_OFFSET_MS: i64 = 24 * 60 * 60 * 1_000;
pub const MAX_INDEX: i64 = 1_000_000;
pub const MAX_DEVICE_BYTES: usize = 80;
pub const MAX_ENTRY_BYTES: usize = 64;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PlayheadState {
    Playing,
    Paused,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistPlayhead {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub entry: Option<String>,
    pub song_key: String,
    pub index: i64,
    pub offset_ms: i64,
    pub state: PlayheadState,
    pub device: String,
    pub updated_at: i64,
}

impl PlaylistPlayhead {
    pub fn new(
        entry: Option<String>,
        song_key: String,
        index: i64,
        offset_ms: i64,
        state: PlayheadState,
        device: String,
        updated_at: i64,
    ) -> Self {
        Self {
            entry,
            song_key,
            index,
            offset_ms,
            state,
            device,
            updated_at,
        }
    }

    pub fn is_valid(&self) -> bool {
        let named = self.device.trim();
        is_song_key(&self.song_key)
            && self.index >= 0
            && self.index < MAX_INDEX
            && self.offset_ms >= 0
            && self.offset_ms <= MAX_OFFSET_MS
            && self.updated_at > 0
            && !named.is_empty()
            && named.len() <= MAX_DEVICE_BYTES
            && self.entry.as_ref().is_none_or(|entry| entry.len() <= MAX_ENTRY_BYTES)
    }

    pub fn is_playing_now(&self, now_ms: i64) -> bool {
        self.state == PlayheadState::Playing
            && self.updated_at <= now_ms + 60_000
            && now_ms - self.updated_at <= PLAYING_NOW_WINDOW_MS
    }

    /// The index to resume at: the entry the writer named, then the song it
    /// named, then the place it held while the playlist was shorter.
    pub fn resume_index(&self, song_keys: &[String], entry_ids: &[Option<String>]) -> Option<usize> {
        if let Some(entry) = &self.entry {
            if entry_ids.len() == song_keys.len() {
                if let Some(found) = entry_ids.iter().position(|candidate| candidate.as_deref() == Some(entry.as_str())) {
                    return Some(found);
                }
            }
        }
        if let Some(found) = song_keys.iter().position(|candidate| candidate == &self.song_key) {
            return Some(found);
        }
        self.clamped_index(song_keys.len())
    }

    pub fn clamped_index(&self, count: usize) -> Option<usize> {
        if count == 0 {
            return None;
        }
        Some((self.index.max(0) as usize).min(count - 1))
    }

    /// How far into the song to start. Only the song the playhead names keeps
    /// its offset, and never close enough to the end to skip it.
    pub fn resume_offset_ms(&self, is_same_song: bool, duration_ms: i64) -> i64 {
        if !is_same_song {
            return 0;
        }
        let resting_place = (duration_ms - END_GUARD_MS).max(0);
        self.offset_ms.min(resting_place)
    }

    pub fn scalar_key(playlist_sync_id: &str) -> String {
        format!("{SCALAR_PREFIX}{playlist_sync_id}")
    }

    pub fn to_value(&self) -> Option<serde_json::Value> {
        serde_json::to_value(self).ok()
    }

    pub fn from_value(value: &serde_json::Value) -> Option<Self> {
        serde_json::from_value(value.clone()).ok()
    }
}

fn is_song_key(text: &str) -> bool {
    text.len() == 32 && text.bytes().all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn song() -> String {
        "a".repeat(32)
    }

    fn other() -> String {
        "b".repeat(32)
    }

    fn playhead() -> PlaylistPlayhead {
        PlaylistPlayhead::new(Some("entry-1".into()), song(), 2, 61_000, PlayheadState::Playing, "iPhone Air".into(), 1_000_000)
    }

    #[test]
    fn a_well_formed_playhead_is_valid() {
        assert!(playhead().is_valid());
        assert!(PlaylistPlayhead { entry: None, ..playhead() }.is_valid());
        assert!(PlaylistPlayhead {
            song_key: other(),
            index: 0,
            offset_ms: 0,
            state: PlayheadState::Paused,
            ..playhead()
        }
        .is_valid());
    }

    #[test]
    fn impossible_playheads_are_refused() {
        let refused = [
            PlaylistPlayhead { song_key: "not-a-key".into(), ..playhead() },
            PlaylistPlayhead { song_key: "A".repeat(32), ..playhead() },
            PlaylistPlayhead { index: -1, ..playhead() },
            PlaylistPlayhead { index: MAX_INDEX, ..playhead() },
            PlaylistPlayhead { offset_ms: -1, ..playhead() },
            PlaylistPlayhead { offset_ms: MAX_OFFSET_MS + 1, ..playhead() },
            PlaylistPlayhead { device: "   ".into(), ..playhead() },
            PlaylistPlayhead { device: "d".repeat(81), ..playhead() },
            PlaylistPlayhead { entry: Some("e".repeat(65)), ..playhead() },
            PlaylistPlayhead { updated_at: 0, ..playhead() },
        ];
        for head in refused {
            assert!(!head.is_valid(), "{head:?}");
        }
    }

    #[test]
    fn the_named_entry_wins_over_the_song_and_the_place() {
        let head = PlaylistPlayhead {
            entry: Some("entry-3".into()),
            song_key: other(),
            index: 1,
            ..playhead()
        };
        let index = head.resume_index(
            &[song(), song(), other()],
            &[Some("entry-1".into()), Some("entry-2".into()), Some("entry-3".into())],
        );
        assert_eq!(index, Some(2));
    }

    #[test]
    fn the_song_finds_its_new_place_when_the_entry_ids_were_replaced() {
        let head = PlaylistPlayhead {
            entry: Some("old-entry".into()),
            song_key: other(),
            index: 0,
            ..playhead()
        };
        let index = head.resume_index(&[song(), other()], &[Some("new-1".into()), Some("new-2".into())]);
        assert_eq!(index, Some(1));
    }

    #[test]
    fn the_place_is_clamped_when_the_playlist_got_shorter() {
        let head = PlaylistPlayhead {
            entry: Some("gone".into()),
            song_key: other(),
            index: 9,
            ..playhead()
        };
        assert_eq!(head.resume_index(&[song(), song()], &[]), Some(1));
        assert_eq!(head.resume_index(&[], &[]), None);
    }

    #[test]
    fn the_offset_applies_only_to_the_song_named() {
        let head = PlaylistPlayhead { offset_ms: 61_000, ..playhead() };
        assert_eq!(head.resume_offset_ms(true, 240_000), 61_000);
        assert_eq!(head.resume_offset_ms(false, 240_000), 0);
    }

    #[test]
    fn a_head_near_the_end_leaves_three_seconds_to_hear() {
        let head = PlaylistPlayhead { offset_ms: 239_000, ..playhead() };
        assert_eq!(head.resume_offset_ms(true, 240_000), 237_000);
        let short = PlaylistPlayhead { offset_ms: 1_000, ..playhead() };
        assert_eq!(short.resume_offset_ms(true, 1_000), 0);
    }

    #[test]
    fn playing_now_is_recent_and_says_so() {
        let now = 5_000_000;
        let at = |state, updated_at| PlaylistPlayhead { state, updated_at, ..playhead() };
        assert!(at(PlayheadState::Playing, now - 119_000).is_playing_now(now));
        assert!(!at(PlayheadState::Playing, now - 121_000).is_playing_now(now));
        assert!(!at(PlayheadState::Paused, now - 1_000).is_playing_now(now));
        assert!(at(PlayheadState::Playing, now + 30_000).is_playing_now(now));
        assert!(!at(PlayheadState::Playing, now + 61_000).is_playing_now(now));
    }

    #[test]
    fn the_scalar_key_names_the_playlist() {
        assert_eq!(PlaylistPlayhead::scalar_key("pl-1"), "pref/playlist/pl-1");
    }

    #[test]
    fn a_playhead_survives_the_server_document() {
        let original = playhead();
        let document = original.to_value().expect("a document");
        assert_eq!(PlaylistPlayhead::from_value(&document), Some(original));
        assert_eq!(
            document,
            serde_json::json!({
                "entry": "entry-1",
                "songKey": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "index": 2,
                "offsetMs": 61_000,
                "state": "playing",
                "device": "iPhone Air",
                "updatedAt": 1_000_000
            })
        );
    }

    #[test]
    fn a_document_that_is_not_a_playhead_is_refused() {
        assert_eq!(PlaylistPlayhead::from_value(&serde_json::json!({"song": "x"})), None);
        assert_eq!(PlaylistPlayhead::from_value(&serde_json::json!("nope")), None);
        assert_eq!(PlaylistPlayhead::from_value(&serde_json::json!([])), None);
    }
}
