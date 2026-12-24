//! The songs a person asked to keep on this device that are not all here yet,
//! in the order they asked for them.
//!
//! The ledger decides which song is fetched next and nothing else: who fetches,
//! where the list is written down and how it is drawn belong to each client.
//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Remote/RemoteDownloadLedger.swift`.

use std::collections::HashSet;

/// A song is waiting or being fetched; one that has arrived, or that can never
/// arrive, leaves the ledger.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DownloadLedger {
    waiting: Vec<String>,
    fetching: Vec<String>,
    known: HashSet<String>,
}

impl DownloadLedger {
    pub fn is_empty(&self) -> bool {
        self.known.is_empty()
    }

    pub fn count(&self) -> usize {
        self.known.len()
    }

    pub fn waiting(&self) -> &[String] {
        &self.waiting
    }

    pub fn fetching(&self) -> &[String] {
        &self.fetching
    }

    /// Every song in the ledger, the ones being fetched first.
    pub fn paths(&self) -> Vec<String> {
        self.fetching.iter().chain(&self.waiting).cloned().collect()
    }

    pub fn contains(&self, path: &str) -> bool {
        self.known.contains(path)
    }

    pub fn is_fetching(&self, path: &str) -> bool {
        self.fetching.iter().any(|known| known == path)
    }

    /// Adds songs behind the ones already waiting and returns those that were
    /// not in the ledger yet.
    pub fn add<I: IntoIterator<Item = String>>(&mut self, paths: I) -> Vec<String> {
        let added: Vec<String> = paths.into_iter().filter(|path| self.known.insert(path.clone())).collect();
        self.waiting.extend(added.iter().cloned());
        added
    }

    /// Moves the next songs from waiting to being fetched, so that at most
    /// `limit` are fetched at once. A song that is `held` back, because its
    /// server does not answer, is passed over and keeps its place.
    pub fn start(&mut self, limit: usize, held: impl Fn(&str) -> bool) -> Vec<String> {
        let free = limit.saturating_sub(self.fetching.len());
        let started: Vec<String> = self.waiting.iter().filter(|path| !held(path)).take(free).cloned().collect();
        if started.is_empty() {
            return started;
        }
        let taken: HashSet<&String> = started.iter().collect();
        self.waiting.retain(|path| !taken.contains(path));
        self.fetching.extend(started.iter().cloned());
        started
    }

    /// Puts a song whose fetch was interrupted back at the front, so the next
    /// start carries on with it.
    pub fn resume(&mut self, path: &str) {
        if let Some(path) = self.take(path) {
            self.waiting.insert(0, path);
        }
    }

    /// Puts a song whose fetch failed behind the others, so one song a server
    /// cannot send never keeps the rest waiting.
    pub fn retry_later(&mut self, path: &str) {
        if let Some(path) = self.take(path) {
            self.waiting.push(path);
        }
    }

    /// Takes songs out: they arrived, can never arrive, or are no longer wanted.
    pub fn remove<S: AsRef<str>>(&mut self, paths: &[S]) {
        let gone: HashSet<&str> = paths.iter().map(AsRef::as_ref).filter(|path| self.known.contains(*path)).collect();
        if gone.is_empty() {
            return;
        }
        self.known.retain(|path| !gone.contains(path.as_str()));
        self.waiting.retain(|path| !gone.contains(path.as_str()));
        self.fetching.retain(|path| !gone.contains(path.as_str()));
    }

    fn take(&mut self, path: &str) -> Option<String> {
        let index = self.fetching.iter().position(|known| known == path)?;
        Some(self.fetching.remove(index))
    }
}

/// How far a list of songs has got on its way to this device: what a Download
/// button beside the list says.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DownloadProgress {
    /// None of the songs is on a server, so there is nothing to offer.
    NothingToDownload,
    /// `missing` of the songs are not on this device and nobody asked for them yet.
    Available { missing: usize },
    /// Some of the songs were asked for: `done` of `total` are here.
    Running { done: usize, total: usize },
    /// Every song that lives on a server is on this device.
    Complete { total: usize },
}

impl DownloadProgress {
    /// `total` of a list's songs live on a server, `downloaded` of those are
    /// here and `queued` are waiting or being fetched.
    pub fn of(total: usize, downloaded: usize, queued: usize) -> DownloadProgress {
        if total == 0 {
            DownloadProgress::NothingToDownload
        } else if queued > 0 {
            DownloadProgress::Running { done: downloaded, total: downloaded + queued }
        } else if downloaded >= total {
            DownloadProgress::Complete { total }
        } else {
            DownloadProgress::Available { missing: total - downloaded }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ledger(paths: &[&str]) -> DownloadLedger {
        let mut ledger = DownloadLedger::default();
        ledger.add(owned(paths));
        ledger
    }

    fn owned(paths: &[&str]) -> Vec<String> {
        paths.iter().map(|path| path.to_string()).collect()
    }

    fn any_server(_: &str) -> bool {
        false
    }

    #[test]
    fn songs_are_fetched_in_the_order_they_were_asked_for() {
        let mut ledger = ledger(&["a", "b", "c", "d"]);
        assert_eq!(ledger.start(3, any_server), ["a", "b", "c"]);
        assert!(ledger.start(3, any_server).is_empty());
        ledger.remove(&["b"]);
        assert_eq!(ledger.start(3, any_server), ["d"]);
        assert_eq!(ledger.paths(), ["a", "c", "d"]);
    }

    #[test]
    fn a_song_asked_for_twice_is_fetched_once() {
        let mut ledger = ledger(&["a", "b", "a"]);
        ledger.start(1, any_server);
        assert_eq!(ledger.add(owned(&["a", "c", "b"])), ["c"]);
        assert_eq!(ledger.paths(), ["a", "b", "c"]);
        assert_eq!(ledger.count(), 3);
    }

    #[test]
    fn a_held_server_lets_the_others_pass_and_keeps_its_place() {
        let mut ledger = ledger(&["x/1", "x/2", "y/1"]);
        assert_eq!(ledger.start(2, |path| path.starts_with("x/")), ["y/1"]);
        assert_eq!(ledger.start(2, any_server), ["x/1"]);
        assert_eq!(ledger.waiting(), ["x/2"]);
    }

    #[test]
    fn an_interrupted_song_comes_next_and_a_failed_one_last() {
        let mut ledger = ledger(&["a", "b", "c"]);
        ledger.start(2, any_server);
        ledger.resume("b");
        ledger.retry_later("a");
        assert_eq!(ledger.waiting(), ["b", "c", "a"]);
        assert!(ledger.fetching().is_empty());
    }

    #[test]
    fn a_song_taken_out_while_it_is_fetched_does_not_come_back() {
        let mut ledger = ledger(&["a"]);
        ledger.start(1, any_server);
        ledger.remove(&["a", "unknown"]);
        ledger.resume("a");
        ledger.retry_later("a");
        assert!(ledger.is_empty());
        assert!(ledger.waiting().is_empty());
    }

    #[test]
    fn no_order_of_events_loses_or_doubles_a_song() {
        let mut random = SplitMix(20_261_224);
        for _ in 0..200 {
            let mut ledger = DownloadLedger::default();
            let mut wanted: HashSet<String> = HashSet::new();
            for _ in 0..60 {
                let path = format!("s{}/{}", random.next() % 3, random.next() % 12);
                match random.next() % 6 {
                    0 | 1 => {
                        ledger.add([path.clone()]);
                        wanted.insert(path);
                    }
                    2 => {
                        let held = format!("s{}/", random.next() % 3);
                        ledger.start(3, |path| path.starts_with(&held));
                    }
                    3 => ledger.resume(&path),
                    4 => ledger.retry_later(&path),
                    _ => {
                        ledger.remove(&[&path]);
                        wanted.remove(&path);
                    }
                }
                let paths = ledger.paths();
                assert_eq!(paths.len(), wanted.len());
                assert_eq!(paths.into_iter().collect::<HashSet<_>>(), wanted);
                assert_eq!(ledger.count(), wanted.len());
                assert!(ledger.fetching().len() <= 3);
            }
        }
    }

    #[test]
    fn a_list_says_what_its_download_button_offers() {
        assert_eq!(DownloadProgress::of(0, 0, 0), DownloadProgress::NothingToDownload);
        assert_eq!(DownloadProgress::of(5, 2, 0), DownloadProgress::Available { missing: 3 });
        assert_eq!(DownloadProgress::of(5, 2, 3), DownloadProgress::Running { done: 2, total: 5 });
        assert_eq!(DownloadProgress::of(5, 2, 1), DownloadProgress::Running { done: 2, total: 3 });
        assert_eq!(DownloadProgress::of(5, 5, 0), DownloadProgress::Complete { total: 5 });
    }

    /// A small seeded generator, so a failing order of events can be run again.
    struct SplitMix(u64);

    impl SplitMix {
        fn next(&mut self) -> u64 {
            self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
            let mut value = self.0;
            value = (value ^ (value >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
            value = (value ^ (value >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
            value ^ (value >> 31)
        }
    }
}
