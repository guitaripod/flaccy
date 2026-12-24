//! What Discover remembers of the person between launches: the album it picked
//! each day of the last ninety, so a pick stays for its day and does not come
//! back soon, and the albums they said no to. It stays on this computer.
//!
//! Mirrors `DiscoverMemory` of the Apple clients.

use std::collections::{BTreeSet, HashSet};
use std::path::{Path, PathBuf};

use flaccy_shared::discover::taste::RETURNS_AFTER;
use serde::{Deserialize, Serialize};

use crate::logger;

/// An album that was a day's pick, and the artist of theirs that led to it, by
/// their ids in the catalogue.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Shown {
    pub day: i64,
    pub album: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub because: Option<String>,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct Written {
    shown: Vec<Shown>,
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

    /// The pick of `day`, when one was made.
    pub fn pick(&self, day: i64) -> Option<&Shown> {
        self.written.shown.iter().find(|shown| shown.day == day)
    }

    /// The albums picked in the ninety days before `day`.
    pub fn past(&self, day: i64) -> HashSet<String> {
        self.written.shown.iter().filter(|shown| (day - RETURNS_AFTER..day).contains(&shown.day)).map(|shown| shown.album.clone()).collect()
    }

    /// Remembers `pick` as the one of its day, in place of any other, and
    /// forgets those old enough to come back.
    pub fn remember(&mut self, pick: Shown) {
        self.written.shown.retain(|shown| shown.day != pick.day && shown.day >= pick.day - RETURNS_AFTER);
        self.written.shown.push(pick);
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

    fn shown(day: i64, album: &str) -> Shown {
        Shown { day, album: album.into(), because: None }
    }

    #[test]
    fn a_pick_stays_for_its_day_and_may_return_after_ninety() {
        let folder = TempFolder::new();
        let path = folder.0.join("discover.json");
        let mut memory = Memory::open(&path);
        for (day, album) in [(100, "a"), (150, "b"), (189, "c")] {
            memory.remember(shown(day, album));
        }
        assert_eq!(memory.past(190), ["a", "b", "c"].map(String::from).into());
        assert_eq!(memory.past(191), ["b", "c"].map(String::from).into());
        memory.remember(Shown { because: Some("artist".into()), ..shown(191, "d") });
        memory.remember(shown(191, "e"));
        let memory = Memory::open(&path);
        assert_eq!(memory.pick(191), Some(&shown(191, "e")));
        assert_eq!((memory.pick(100), memory.pick(192)), (None, None));
    }

    #[test]
    fn a_no_is_kept_until_it_is_taken_back() {
        let folder = TempFolder::new();
        let path = folder.0.join("discover.json");
        Memory::open(&path).dismiss("a", true);
        let mut memory = Memory::open(&path);
        memory.dismiss("b", true);
        memory.dismiss("a", false);
        assert_eq!(Memory::open(&path).dismissed(), ["b"].map(String::from).into());
    }
}
