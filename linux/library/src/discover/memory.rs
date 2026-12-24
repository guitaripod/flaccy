//! What Discover remembers of the person between launches: the album it picked
//! each day of the last ninety, so a pick stays for its day and does not come
//! back soon, the ones it picked ahead for the days to come, and the albums
//! they said no to. It stays on this computer.
//!
//! Mirrors `DiscoverMemory` of the Apple clients.

use std::collections::{BTreeSet, HashSet};
use std::path::{Path, PathBuf};

use flaccy_shared::discover::leaf::Leaf;
use flaccy_shared::discover::taste::RETURNS_AFTER;
use serde::{Deserialize, Serialize};

use crate::logger;

/// An album that was a day's, by its id in the catalogue.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct Shown {
    day: i64,
    album: String,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct Written {
    /// The days gone by.
    shown: Vec<Shown>,
    /// The day it was last picked for and the ones after it.
    week: Vec<Leaf>,
    dismissed: BTreeSet<String>,
}

pub struct Memory {
    path: PathBuf,
    written: Written,
}

impl Memory {
    pub fn open(path: &Path) -> Self {
        let written = std::fs::read(path).ok().and_then(|text| serde_json::from_slice(&text).ok()).unwrap_or_default();
        Self { path: path.to_path_buf(), written }
    }

    /// The day it was last picked for and the ones after it.
    pub fn week(&self) -> &[Leaf] {
        &self.written.week
    }

    /// The album of `day`, when one was picked for it, on the day or ahead.
    pub fn leaf(&self, day: i64) -> Option<&Leaf> {
        self.written.week.iter().find(|leaf| leaf.day == day)
    }

    /// The albums of the ninety days before `day`.
    pub fn past(&self, day: i64) -> HashSet<String> {
        let gone = self.written.shown.iter().map(|shown| (shown.day, &shown.album));
        let picked = self.written.week.iter().map(|leaf| (leaf.day, &leaf.album));
        gone.chain(picked).filter(|(shown, _)| (day - RETURNS_AFTER..day).contains(shown)).map(|(_, album)| album.clone()).collect()
    }

    /// Takes in the albums of a week from the day it begins with, in place of
    /// what was picked ahead before. The days gone by stay known until their
    /// albums may come back.
    pub fn lay(&mut self, week: Vec<Leaf>) {
        let Some(first) = week.first().map(|leaf| leaf.day) else { return };
        if self.written.week == week {
            return;
        }
        let gone = std::mem::replace(&mut self.written.week, week).into_iter().filter(|leaf| leaf.day < first);
        self.written.shown.extend(gone.map(|leaf| Shown { day: leaf.day, album: leaf.album }));
        self.written.shown.retain(|shown| shown.day >= first - RETURNS_AFTER);
        self.write();
    }

    pub fn dismissed(&self) -> HashSet<String> {
        self.written.dismissed.iter().cloned().collect()
    }

    /// Says no to an album, or takes that back.
    pub fn dismiss(&mut self, album: &str, is_dismissed: bool) {
        if is_dismissed {
            self.written.dismissed.insert(album.to_string());
        } else {
            self.written.dismissed.remove(album);
        }
        self.write();
    }

    fn write(&self) {
        let staging = self.path.with_extension("part");
        let written = self
            .path
            .parent()
            .map_or(Ok(()), std::fs::create_dir_all)
            .and_then(|()| std::fs::write(&staging, serde_json::to_vec(&self.written)?))
            .and_then(|()| std::fs::rename(&staging, &self.path));
        if let Err(error) = written {
            logger::error("discover", &format!("could not remember what was picked: {error}"));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::files::tests::TempFolder;
    use super::*;

    fn leaf(day: i64, album: &str) -> Leaf {
        Leaf { day, album: album.into(), ..Leaf::default() }
    }

    fn ids(albums: &[&str]) -> HashSet<String> {
        albums.iter().map(|album| album.to_string()).collect()
    }

    #[test]
    fn a_pick_stays_for_its_day_and_may_return_after_ninety() {
        let folder = TempFolder::new();
        let path = folder.0.join("discover.json");
        let mut memory = Memory::open(&path);
        for (day, album) in [(100, "a"), (150, "b"), (189, "c")] {
            memory.lay(vec![leaf(day, album)]);
        }
        assert_eq!(memory.past(190), ids(&["a", "b", "c"]));
        assert_eq!(memory.past(191), ids(&["b", "c"]));
        memory.lay(vec![leaf(191, "d")]);
        memory.lay(vec![leaf(191, "e")]);
        let memory = Memory::open(&path);
        assert_eq!(memory.leaf(191), Some(&leaf(191, "e")));
        assert_eq!((memory.leaf(100), memory.leaf(192)), (None, None));
        assert_eq!(memory.past(192), ids(&["b", "c", "e"]));
    }

    #[test]
    fn the_days_ahead_are_picked_again_and_the_ones_gone_by_stay_known() {
        let folder = TempFolder::new();
        let mut memory = Memory::open(&folder.0.join("discover.json"));
        memory.lay(vec![leaf(10, "a"), leaf(11, "b"), leaf(12, "c"), leaf(13, "d")]);
        assert_eq!(memory.leaf(12).map(|leaf| leaf.album.as_str()), Some("c"));
        assert_eq!(memory.past(12), ids(&["a", "b"]));
        memory.lay(vec![leaf(12, "c"), leaf(13, "x"), leaf(14, "y")]);
        assert_eq!(memory.leaf(13).map(|leaf| leaf.album.as_str()), Some("x"));
        assert_eq!(memory.leaf(11), None);
        assert_eq!(memory.past(14), ids(&["a", "b", "c", "x"]));
        memory.lay(vec![]);
        assert_eq!(memory.leaf(14).map(|leaf| leaf.album.as_str()), Some("y"));
    }

    #[test]
    fn a_no_is_kept_until_it_is_taken_back() {
        let folder = TempFolder::new();
        let path = folder.0.join("discover.json");
        Memory::open(&path).dismiss("a", true);
        let mut memory = Memory::open(&path);
        memory.dismiss("b", true);
        memory.dismiss("a", false);
        assert_eq!(Memory::open(&path).dismissed(), ids(&["b"]));
    }
}
