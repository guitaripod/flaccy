//! What Apple's public store lookups give Discover: half a minute of every song
//! of an album, and albums the catalogue does not hold. A question names the
//! album or the words typed, and nothing of the person. Mirrors
//! `DiscoverSamples` of the Apple clients.
//!
//! Every call blocks, so it runs off the main thread.

use std::collections::{HashMap, VecDeque};
use std::sync::Mutex;
use std::time::Duration;

use flaccy_shared::discover::album::Album;
use flaccy_shared::discover::apple::{self, Sample};

use super::edition::OTHER_COUNTRY;

const STORE: &str = "https://itunes.apple.com";
const PATIENCE: Duration = Duration::from_secs(15);
/// How many albums' songs are remembered while the app runs.
const REMEMBERED: usize = 200;

pub struct Samples {
    agent: ureq::Agent,
    store: String,
    country: String,
    kept: Mutex<Kept>,
}

#[derive(Default)]
struct Kept {
    songs: HashMap<u64, Vec<Sample>>,
    order: VecDeque<u64>,
}

impl Kept {
    fn keep(&mut self, album: u64, songs: Vec<Sample>) {
        if self.songs.insert(album, songs).is_none() {
            self.order.push_back(album);
        }
        if self.order.len() > REMEMBERED {
            self.order.pop_front().and_then(|oldest| self.songs.remove(&oldest));
        }
    }
}

impl Samples {
    /// Asks the store of `country`, by its two letters in lower case, or what
    /// stands in for it in a demo.
    pub fn new(country: &str, user_agent: &str, stand_in: Option<String>) -> Self {
        Self {
            agent: ureq::AgentBuilder::new().timeout(PATIENCE).user_agent(user_agent).build(),
            store: stand_in.unwrap_or_else(|| STORE.into()),
            country: country.into(),
            kept: Mutex::default(),
        }
    }

    /// The songs of the album `album` in the person's own store, or in the
    /// American one when theirs does not have it.
    pub fn of(&self, album: u64) -> Vec<Sample> {
        if album == 0 {
            return Vec::new();
        }
        if let Some(kept) = self.kept.lock().ok().and_then(|kept| kept.songs.get(&album).cloned()) {
            return kept;
        }
        let mut countries = vec![self.country.as_str(), OTHER_COUNTRY];
        countries.dedup();
        for country in countries {
            let Some(answer) = self.answer(&apple::samples_address(album, country)) else { return Vec::new() };
            let found = apple::samples(&answer);
            if !found.is_empty() {
                if let Ok(mut kept) = self.kept.lock() {
                    kept.keep(album, found.clone());
                }
                return found;
            }
        }
        Vec::new()
    }

    /// Albums that answer `words` in the person's own store, nothing when it
    /// did not answer.
    pub fn albums(&self, words: &str) -> Option<Vec<Album>> {
        self.answer(&apple::search_address(words, &self.country)).map(|answer| apple::albums(&answer))
    }

    fn answer(&self, address: &str) -> Option<String> {
        self.agent.get(&address.replacen(STORE, &self.store, 1)).call().ok()?.into_string().ok()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_was_heard_long_ago_makes_room() {
        let mut kept = Kept::default();
        for album in 1..=(REMEMBERED as u64 + 2) {
            kept.keep(album, Vec::new());
            kept.keep(album, Vec::new());
        }
        assert_eq!((kept.songs.len(), kept.order.len()), (REMEMBERED, REMEMBERED));
        assert!(!kept.songs.contains_key(&2) && kept.songs.contains_key(&3));
    }
}
