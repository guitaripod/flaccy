//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Remote/RemoteCachePolicy.swift`.
//!
//! Which cached remote files to delete: those nobody has played for a long time,
//! and more of them while the cache is over its cap. Pinned entries (downloads
//! the person asked to keep) sit outside both entirely. Among the rest the least
//! recently used go first, ties broken by key, and the items that are playing or
//! preloaded are never picked.

use std::collections::HashSet;

pub const DEFAULT_CAP_BYTES: u64 = 2 * 1024 * 1024 * 1024;

/// How long a song stays after it was last played, however much room is left:
/// ninety days.
pub const MAX_UNUSED_MS: i64 = 90 * 24 * 60 * 60 * 1000;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    pub key: String,
    pub bytes: u64,
    /// Milliseconds since the Unix epoch.
    pub last_used_ms: i64,
    pub pinned: bool,
}

/// The keys to delete, in the order they should go, so that no unpinned entry
/// is left that went unused for longer than `MAX_UNUSED_MS` and those that are
/// left total no more than `cap_bytes`. Protected entries are skipped even when
/// that leaves the cache over its cap.
pub fn victims(entries: &[Entry], cap_bytes: u64, now_ms: i64, protected: &HashSet<String>) -> Vec<String> {
    let mut candidates: Vec<&Entry> = entries.iter().filter(|entry| !entry.pinned).collect();
    let mut total: u64 = candidates.iter().map(|entry| entry.bytes).sum();
    candidates.sort_by(|a, b| {
        a.last_used_ms
            .cmp(&b.last_used_ms)
            .then_with(|| a.key.cmp(&b.key))
    });
    let mut victims = Vec::new();
    for entry in candidates {
        let is_forgotten = now_ms.saturating_sub(entry.last_used_ms) > MAX_UNUSED_MS;
        if !is_forgotten && total <= cap_bytes {
            break;
        }
        if protected.contains(&entry.key) {
            continue;
        }
        total -= entry.bytes;
        victims.push(entry.key.clone());
    }
    victims
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(key: &str, bytes: u64, last_used_ms: i64, pinned: bool) -> Entry {
        Entry {
            key: key.to_string(),
            bytes,
            last_used_ms,
            pinned,
        }
    }

    fn none() -> HashSet<String> {
        HashSet::new()
    }

    fn protecting(keys: &[&str]) -> HashSet<String> {
        keys.iter().map(|key| key.to_string()).collect()
    }

    #[test]
    fn the_default_cap_is_two_gibibytes() {
        assert_eq!(DEFAULT_CAP_BYTES, 2_147_483_648);
    }

    #[test]
    fn nothing_is_evicted_under_the_cap() {
        let entries = [entry("a", 40, 1, false), entry("b", 60, 2, false)];
        assert!(victims(&entries, 100, 10, &none()).is_empty());
    }

    #[test]
    fn a_song_nobody_played_for_ninety_days_goes_though_there_is_room() {
        let now = 200 * 24 * 60 * 60 * 1000;
        let entries = [
            entry("just inside", 10, now - MAX_UNUSED_MS, false),
            entry("forgotten", 10, now - MAX_UNUSED_MS - 1, false),
            entry("long forgotten", 10, 1, false),
            entry("today", 10, now, false),
        ];
        assert_eq!(
            victims(&entries, 100, now, &none()),
            vec!["long forgotten".to_string(), "forgotten".to_string()]
        );
    }

    #[test]
    fn a_forgotten_song_stays_when_it_is_playing_or_was_kept() {
        let now = 200 * 24 * 60 * 60 * 1000;
        let entries = [entry("playing", 10, 1, false), entry("kept", 10, 1, true)];
        assert!(victims(&entries, 100, now, &protecting(&["playing"])).is_empty());
    }

    #[test]
    fn a_clock_that_was_set_back_makes_no_song_forgotten() {
        let entries = [entry("from tomorrow", 10, i64::MAX, false)];
        assert!(victims(&entries, 100, 5, &none()).is_empty());
    }

    #[test]
    fn over_the_cap_by_one_entry_evicts_the_oldest() {
        let entries = [entry("new", 60, 20, false), entry("old", 50, 10, false)];
        assert_eq!(victims(&entries, 100, 30, &none()), vec!["old".to_string()]);
    }

    #[test]
    fn a_pinned_entry_never_triggers_eviction() {
        let entries = [entry("kept", 500, 1, true), entry("a", 60, 2, false)];
        assert!(victims(&entries, 100, 10, &none()).is_empty());
    }

    #[test]
    fn a_protected_oldest_entry_is_skipped_and_the_next_goes() {
        let entries = [
            entry("playing", 50, 1, false),
            entry("second", 50, 2, false),
            entry("third", 50, 3, false),
        ];
        assert_eq!(
            victims(&entries, 100, 10, &protecting(&["playing"])),
            vec!["second".to_string()]
        );
    }

    #[test]
    fn ties_in_last_use_go_by_key() {
        let entries = [entry("b", 60, 5, false), entry("a", 60, 5, false)];
        assert_eq!(victims(&entries, 100, 10, &none()), vec!["a".to_string()]);
    }

    #[test]
    fn evicts_as_many_as_needed_in_order() {
        let entries = [
            entry("c", 40, 3, false),
            entry("a", 40, 1, false),
            entry("b", 40, 2, false),
        ];
        assert_eq!(
            victims(&entries, 50, 10, &none()),
            vec!["a".to_string(), "b".to_string()]
        );
    }
}
