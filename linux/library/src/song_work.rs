//! One song across every release that carries it: the work key that folds
//! live, snippet, remix and remaster copies together, the automatic pick of
//! the copy that represents the song, and the person's own pick when the
//! automatic one is not the version they mean.
//!
//! This is deliberately separate from `hygiene`: a duplicate file is the same
//! recording twice and can be removed, while two versions of a work are both
//! kept and only one of them represents the song on artist pages, the Songs
//! list, search and stations.

use crate::hygiene::{artist_key, is_lossless};
use crate::keys::{base_title_with, normalize};
use crate::library::{Album, Track};
use crate::listen_history::title_key;
use std::cmp::Ordering;
use std::collections::{HashMap, HashSet};

/// The decorations that do not make a different work: a live take, a snippet,
/// a remix, a demo, a remaster. They do make a different copy, which is what
/// the ranking below decides.
pub const WORK_KEYWORDS: [&str; 30] = [
    "remaster",
    "remastered",
    "remasters",
    "mono",
    "stereo",
    "explicit",
    "clean",
    "deluxe",
    "edition",
    "bonus",
    "reissue",
    "reissued",
    "expanded",
    "anniversary",
    "feat",
    "featuring",
    "ft.",
    "snippet",
    "live",
    "demo",
    "acoustic",
    "instrumental",
    "remix",
    "remixes",
    "remixed",
    "mix",
    "edit",
    "radio",
    "extended",
    "version",
];

const TITLE_FEATURE_CLAUSES: [&str; 4] = [" feat. ", " feat ", " ft. ", " featuring "];

/// A title too generic to mean the same work across two releases. An "Intro"
/// on a mixtape and an "Intro" on the debut are different tracks.
const GENERIC_TITLES: [&str; 10] = [
    "intro",
    "outro",
    "interlude",
    "skit",
    "untitled",
    "prelude",
    "postlude",
    "silence",
    "bonus",
    "hidden",
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReleaseKind {
    Studio,
    Live,
    Mixtape,
    Compilation,
    Soundtrack,
    Single,
    Ep,
    Bonus,
}

impl ReleaseKind {
    pub fn label(self) -> &'static str {
        match self {
            ReleaseKind::Studio => "studio album",
            ReleaseKind::Live => "live album",
            ReleaseKind::Mixtape => "mixtape",
            ReleaseKind::Compilation => "compilation",
            ReleaseKind::Soundtrack => "soundtrack",
            ReleaseKind::Single => "single",
            ReleaseKind::Ep => "EP",
            ReleaseKind::Bonus => "bonus release",
        }
    }

    fn score(self) -> i64 {
        match self {
            ReleaseKind::Studio => 45,
            ReleaseKind::Single => 25,
            ReleaseKind::Ep => 20,
            ReleaseKind::Soundtrack => 5,
            ReleaseKind::Compilation => -25,
            ReleaseKind::Mixtape => -30,
            ReleaseKind::Bonus => -35,
            ReleaseKind::Live => -50,
        }
    }
}

#[derive(Clone, Debug)]
pub struct SongVersion {
    pub track: Track,
    pub album: String,
    pub year: Option<String>,
    pub kind: ReleaseKind,
    pub score: i64,
    pub reasons: Vec<&'static str>,
}

#[derive(Clone, Debug)]
pub struct SongWork {
    pub key: String,
    pub title: String,
    pub artist: String,
    pub versions: Vec<SongVersion>,
    pub preferred: String,
    pub automatic: String,
    pub user_chosen: bool,
    pub play_count: i64,
    pub album_count: usize,
    pub haystack: String,
}

impl SongWork {
    pub fn preferred_version(&self) -> &SongVersion {
        self.versions
            .iter()
            .find(|version| version.track.rel_path == self.preferred)
            .unwrap_or(&self.versions[0])
    }

    pub fn automatic_version(&self) -> &SongVersion {
        self.versions
            .iter()
            .find(|version| version.track.rel_path == self.automatic)
            .unwrap_or(&self.versions[0])
    }

    pub fn version_for(&self, rel_path: &str) -> Option<&SongVersion> {
        self.versions
            .iter()
            .find(|version| version.track.rel_path == rel_path)
    }
}

/// Every work in the library, with the copies that stand behind its preferred
/// version. `overrides` is the person's choice: work key to relative path.
#[derive(Clone, Default)]
pub struct SongVersions {
    works: Vec<SongWork>,
    by_key: HashMap<String, usize>,
    by_path: HashMap<String, usize>,
}

impl SongVersions {
    pub fn build(tracks: &[Track], albums: &[Album], overrides: &HashMap<String, String>) -> Self {
        let mut album_by_path: HashMap<&str, &Album> = HashMap::new();
        for album in albums {
            for track in &album.tracks {
                album_by_path.entry(track.rel_path.as_str()).or_insert(album);
            }
        }

        let mut grouped: HashMap<String, Vec<&Track>> = HashMap::new();
        for track in tracks {
            grouped
                .entry(work_key_of(track))
                .or_default()
                .push(track);
        }

        let mut works = Vec::with_capacity(grouped.len());
        for (key, members) in grouped {
            let mut versions: Vec<SongVersion> = members
                .iter()
                .map(|track| {
                    let album = album_by_path.get(track.rel_path.as_str()).copied();
                    version_of(track, album)
                })
                .collect();
            let highest = versions
                .iter()
                .map(|version| version.track.duration)
                .fold(0.0_f64, f64::max);
            let earliest_studio_year = versions
                .iter()
                .filter(|version| version.kind == ReleaseKind::Studio)
                .filter_map(|version| year_of(version.year.as_deref()))
                .min();
            for version in &mut versions {
                let (score, reasons) = score_version(version, highest, earliest_studio_year);
                version.score = score;
                version.reasons = reasons;
            }
            versions.sort_by(compare_versions);

            let automatic = versions[0].track.rel_path.clone();
            let chosen = overrides
                .get(&key)
                .filter(|rel_path| versions.iter().any(|version| version.track.rel_path == **rel_path))
                .cloned();
            let preferred = chosen.clone().unwrap_or_else(|| automatic.clone());
            let preferred_version = versions
                .iter()
                .find(|version| version.track.rel_path == preferred)
                .unwrap_or(&versions[0]);
            let play_count = versions.iter().map(|version| version.track.play_count).sum();
            let album_count = versions
                .iter()
                .map(|version| version.album.as_str())
                .collect::<HashSet<_>>()
                .len();
            let mut haystack = format!(
                "{} {}",
                preferred_version.track.title, preferred_version.track.artist
            );
            for version in &versions {
                haystack.push(' ');
                haystack.push_str(&version.track.album);
                haystack.push(' ');
                haystack.push_str(&version.album);
            }
            let title = preferred_version.track.title.clone();
            let artist = preferred_version.track.artist.clone();
            works.push(SongWork {
                key,
                title,
                artist,
                versions,
                preferred,
                automatic,
                user_chosen: chosen.is_some(),
                play_count,
                album_count,
                haystack: haystack.to_lowercase(),
            });
        }

        works.sort_by(|a, b| {
            crate::keys::sort_key(&a.title)
                .cmp(&crate::keys::sort_key(&b.title))
                .then_with(|| crate::keys::sort_key(&a.artist).cmp(&crate::keys::sort_key(&b.artist)))
        });

        let mut by_key = HashMap::with_capacity(works.len());
        let mut by_path = HashMap::with_capacity(tracks.len());
        for (index, work) in works.iter().enumerate() {
            by_key.insert(work.key.clone(), index);
            for version in &work.versions {
                by_path.insert(version.track.rel_path.clone(), index);
            }
        }
        SongVersions {
            works,
            by_key,
            by_path,
        }
    }

    pub fn works(&self) -> &[SongWork] {
        &self.works
    }

    /// The works worth showing a person: two or more copies.
    pub fn works_with_copies(&self) -> impl Iterator<Item = &SongWork> {
        self.works.iter().filter(|work| work.versions.len() > 1)
    }

    pub fn work_for_path(&self, rel_path: &str) -> Option<&SongWork> {
        self.by_path
            .get(rel_path)
            .and_then(|index| self.works.get(*index))
    }

    pub fn work_for_track(&self, track: &Track) -> Option<&SongWork> {
        self.work_for_path(&track.rel_path)
    }

    pub fn work_for_key(&self, key: &str) -> Option<&SongWork> {
        self.by_key.get(key).and_then(|index| self.works.get(*index))
    }

    pub fn is_preferred(&self, track: &Track) -> bool {
        self.work_for_track(track)
            .is_some_and(|work| work.preferred == track.rel_path)
    }

    /// The copy that represents `track`'s work, whether the person chose it or
    /// the automatic pick did.
    pub fn preferred_copy(&self, track: &Track) -> Option<&Track> {
        self.work_for_track(track)
            .map(|work| &work.preferred_version().track)
    }

    /// Resolves chart or history names to the preferred copy of each work, in
    /// the names' order and once per work. `owned` is the pool the caller is
    /// willing to play (an artist's tracks, a station pool, and so on).
    pub fn resolve_names(&self, names: &[String], owned: &[Track]) -> Vec<Track> {
        let owned_paths: HashSet<&str> = owned.iter().map(|track| track.rel_path.as_str()).collect();
        let mut by_title: HashMap<String, Vec<usize>> = HashMap::new();
        let mut by_exact: HashMap<String, usize> = HashMap::new();
        let mut seen_works = HashSet::new();
        for track in owned {
            let Some(work) = self.work_for_path(&track.rel_path) else {
                continue;
            };
            let index = self.by_path[&track.rel_path];
            by_title
                .entry(title_key(&work.title))
                .or_default()
                .push(index);
            by_exact
                .entry(normalize(&work.title))
                .or_insert(index);
        }
        let mut result = Vec::new();
        for name in names {
            let exact = normalize(&crate::keys::display_title(name, 0));
            let work = by_exact.get(&exact).and_then(|index| self.works.get(*index));
            let work = work.or_else(|| {
                by_title
                    .get(&title_key(name))
                    .and_then(|indices| {
                        indices
                            .iter()
                            .map(|index| &self.works[*index])
                            .max_by_key(|work| work.play_count)
                    })
            });
            let Some(work) = work else {
                continue;
            };
            if !seen_works.insert(work.key.clone()) {
                continue;
            }
            let track = work
                .preferred_version()
                .track
                .clone();
            if !owned_paths.contains(track.rel_path.as_str()) {
                let fallback = work
                    .versions
                    .iter()
                    .find(|version| owned_paths.contains(version.track.rel_path.as_str()));
                let Some(fallback) = fallback else {
                    continue;
                };
                let mut clone = fallback.track.clone();
                clone.play_count = work.play_count;
                result.push(clone);
                continue;
            }
            let mut clone = track;
            clone.play_count = work.play_count;
            result.push(clone);
        }
        result
    }

    /// `owned` with one copy per work, in its original order, using only the
    /// copies that are actually in `owned`.
    pub fn one_per_work(&self, owned: &[Track]) -> Vec<Track> {
        let hidden = self.hidden_paths(owned.iter());
        owned
            .iter()
            .filter(|track| !hidden.contains(&track.rel_path))
            .cloned()
            .collect()
    }

    /// The paths a Clean Library list should hide: every copy of a work but
    /// the preferred one. The preferred copy is used when it is in `tracks`;
    /// when it is not (a filtered list, a server-only pool), the best copy
    /// that is present survives.
    pub fn hidden_paths<'a>(&self, tracks: impl IntoIterator<Item = &'a Track>) -> HashSet<String> {
        let mut groups: HashMap<usize, Vec<&Track>> = HashMap::new();
        for track in tracks {
            if let Some(index) = self.by_path.get(&track.rel_path) {
                groups.entry(*index).or_default().push(track);
            }
        }
        let mut hidden = HashSet::new();
        for (index, members) in groups {
            if members.len() < 2 {
                continue;
            }
            let work = &self.works[index];
            let keeper = members
                .iter()
                .find(|track| track.rel_path == work.preferred)
                .or_else(|| {
                    members.iter().min_by_key(|track| rank_of(work, &track.rel_path))
                });
            let Some(keeper) = keeper else {
                continue;
            };
            for member in &members {
                if member.rel_path != keeper.rel_path {
                    hidden.insert(member.rel_path.clone());
                }
            }
        }
        hidden
    }

    /// A station pool with one copy per work. A track in `preferring` stays as
    /// its work's copy; otherwise the stored preferred copy wins.
    pub fn unique_pool(&self, pool: &[Track], preferring: &[Track]) -> Vec<Track> {
        let preferred: HashSet<&str> = preferring.iter().map(|track| track.rel_path.as_str()).collect();
        let mut groups: HashMap<usize, Vec<&Track>> = HashMap::new();
        for track in pool {
            if let Some(index) = self.by_path.get(&track.rel_path) {
                groups.entry(*index).or_default().push(track);
            }
        }
        let mut keepers: HashMap<usize, &str> = HashMap::new();
        for (index, members) in &groups {
            if members.len() < 2 {
                continue;
            }
            let work = &self.works[*index];
            let keeper = members
                .iter()
                .find(|track| preferred.contains(track.rel_path.as_str()))
                .or_else(|| members.iter().find(|track| track.rel_path == work.preferred))
                .or_else(|| {
                    members.iter().min_by_key(|track| rank_of(work, &track.rel_path))
                });
            if let Some(keeper) = keeper {
                keepers.insert(*index, keeper.rel_path.as_str());
            }
        }
        pool.iter()
            .filter(|track| match self.by_path.get(&track.rel_path) {
                Some(index) => groups.get(index).is_none_or(|members| members.len() < 2)
                    || keepers.get(index).is_some_and(|keeper| *keeper == track.rel_path),
                None => true,
            })
            .cloned()
            .collect()
    }
}

fn rank_of(work: &SongWork, rel_path: &str) -> usize {
    work.versions
        .iter()
        .position(|version| version.track.rel_path == rel_path)
        .unwrap_or(usize::MAX)
}

fn compare_versions(a: &SongVersion, b: &SongVersion) -> Ordering {
    b.score
        .cmp(&a.score)
        .then_with(|| b.track.duration.total_cmp(&a.track.duration))
        .then_with(|| quality_scalar(&b.track).cmp(&quality_scalar(&a.track)))
        .then_with(|| a.track.rel_path.cmp(&b.track.rel_path))
}

fn quality_scalar(track: &Track) -> i64 {
    (is_lossless(track.codec.as_deref()) as i64) * 1_000_000
        + (track.bit_depth.unwrap_or(0) as i64) * 1_000
        + track.sample_rate.unwrap_or(0) as i64
}

fn version_of(track: &Track, album: Option<&Album>) -> SongVersion {
    let album_title = album.map(|album| album.title.clone()).unwrap_or_else(|| track.album.clone());
    let kind = album
        .map(|album| release_kind(album, &track.rel_path))
        .unwrap_or(ReleaseKind::Studio);
    SongVersion {
        track: track.clone(),
        album: album_title,
        year: album.and_then(|album| album.year.clone()),
        kind,
        score: 0,
        reasons: Vec::new(),
    }
}

fn score_version(version: &SongVersion, highest: f64, earliest_studio_year: Option<i32>) -> (i64, Vec<&'static str>) {
    let track = &version.track;
    let title = track.title.to_lowercase();
    let album = version.album.to_lowercase();
    let mut score = version.kind.score();
    let mut reasons = Vec::new();
    if version.kind == ReleaseKind::Studio
        && year_of(version.year.as_deref()) == earliest_studio_year
    {
        score += 18;
        reasons.push("original release");
    }

    if highest >= 120.0 {
        if track.duration < 60.0 {
            score -= 160;
            reasons.push("short excerpt");
        } else if track.duration < 90.0 {
            score -= 120;
            reasons.push("short version");
        } else if track.duration >= highest * 0.9 {
            score += 12;
            reasons.push("full length");
        }
    }
    if track.duration < 30.0 {
        score -= 200;
    }
    for (needle, penalty, reason) in [
        ("snippet", 180, "snippet"),
        ("freestyle", 90, "freestyle"),
        ("demo", 60, "demo"),
        ("acoustic", 45, "acoustic"),
        ("instrumental", 45, "instrumental"),
        ("live", 45, "live"),
        ("rehearsal", 60, "rehearsal"),
        ("interlude", 80, "interlude"),
        ("skit", 80, "skit"),
        ("remix", 25, "remix"),
        ("remixed", 25, "remix"),
        ("edit", 15, "edit"),
        ("extended", 10, "extended"),
    ] {
        if title.contains(needle) || (needle == "live" && album.contains("live")) {
            score -= penalty;
            if reason == "live" && version.kind == ReleaseKind::Live {
                continue;
            }
            if !reasons.contains(&reason) {
                reasons.push(reason);
            }
        }
    }
    if is_lossless(track.codec.as_deref()) {
        score += 25;
        reasons.push("lossless");
    }
    if let Some(depth) = track.bit_depth {
        if depth > 16 {
            score += (depth - 16).min(8) as i64 * 2;
        }
    }
    if let Some(rate) = track.sample_rate {
        if rate >= 96_000 {
            score += 8;
        } else if rate >= 48_000 {
            score += 3;
        }
    }
    if track.loved {
        score += 40;
        reasons.push("loved");
    }
    if track.play_count > 0 {
        score += track.play_count.min(10);
        reasons.push("played");
    }
    (score, reasons)
}

fn year_of(value: Option<&str>) -> Option<i32> {
    let text = value?.trim();
    let year = text.get(0..4)?;
    year.parse().ok()
}

fn release_kind(album: &Album, rel_path: &str) -> ReleaseKind {
    let title = album.title.to_lowercase();
    let path = rel_path.to_lowercase();
    let haystack = format!("{title} {path}");
    let has = |needle: &str| haystack.contains(needle);
    let live_folder = path
        .split('/')
        .any(|part| part == "live" || part == "live albums" || part.starts_with("live "));
    if has("live album") || live_folder || title.contains("live at") || title.contains("live from")
        || has("unplugged") || has("storytellers") || has(" in concert")
    {
        return ReleaseKind::Live;
    }
    if path.contains("mixtape") || has("mixtape") || has("mixtapes") {
        return ReleaseKind::Mixtape;
    }
    if has("soundtrack") || has("original score") || has("music from") || has(" ost") || has("(ost") {
        return ReleaseKind::Soundtrack;
    }
    if has("greatest hits") || has("best of") || has("anthology") || has("compilation")
        || has("collection") || has("essential")
    {
        return ReleaseKind::Compilation;
    }
    if has("bonus") {
        return ReleaseKind::Bonus;
    }
    if title.ends_with(" - single") || title.ends_with(" (single)") {
        return ReleaseKind::Single;
    }
    if title.ends_with(" - ep") || title.ends_with(" (ep)") || title == "ep" {
        return ReleaseKind::Ep;
    }
    ReleaseKind::Studio
}

/// The stable identity of a song across its releases: lead artist and the
/// title with its version decoration removed. A generic title is scoped to
/// its own file so two intros are never one work.
pub fn work_key_of(track: &Track) -> String {
    let title = work_title(&track.title);
    let artist = artist_key(&track.artist);
    if GENERIC_TITLES.contains(&title.as_str()) {
        format!("{artist}\u{0}{title}\u{0}{}", track.rel_path)
    } else {
        format!("{artist}\u{0}{title}")
    }
}

pub fn work_title(title: &str) -> String {
    let lowered = title.to_lowercase();
    let cut = TITLE_FEATURE_CLAUSES
        .iter()
        .filter_map(|clause| lowered.find(clause))
        .min()
        .unwrap_or(lowered.len());
    let base = base_title_with(&lowered[..cut], &WORK_KEYWORDS);
    if base.is_empty() {
        normalize(title)
    } else {
        base
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track(title: &str, album: &str, number: i32, duration: f64, plays: i64) -> Track {
        Track {
            id: 0,
            rel_path: format!("Artist/{album}/{number:02} - {title}.flac"),
            title: title.to_string(),
            artist: "Kanye West".to_string(),
            album: album.to_string(),
            album_artist: None,
            track_number: number,
            duration,
            codec: Some("FLAC".to_string()),
            bit_depth: Some(24),
            sample_rate: Some(48_000),
            channels: Some(2),
            loved: false,
            play_count: plays,
            date_added: 0,
            last_played: None,
            revision: 1,
            revised_at: None,
            file_modified_ms: None,
            disc_number: None,
            tagged: Default::default(),
        }
    }

    fn album(title: &str, year: &str, tracks: Vec<Track>) -> Album {
        Album {
            title: title.to_string(),
            artist: "Kanye West".to_string(),
            year: Some(year.to_string()),
            genre: None,
            tracks,
        }
    }

    fn jesus_walks() -> (Vec<Track>, Vec<Album>) {
        let studio = track("Jesus Walks", "The College Dropout", 7, 193.7, 2);
        let live = track("Jesus Walks", "Late Orchestration", 12, 193.6, 1);
        let snippet = track("Jesus Walks", "I'm Good", 4, 49.4, 7);
        let short = track("Jesus Walks", "Get Well Soon", 4, 35.4, 0);
        let bonus = track("Jesus Walks", "The College Dropout Bonus CD", 2, 298.2, 0);
        let albums = vec![
            album("The College Dropout", "2004", vec![studio.clone()]),
            album("Late Orchestration", "2006", vec![live.clone()]),
            album("I'm Good", "2003", vec![snippet.clone()]),
            album("Get Well Soon", "2003", vec![short.clone()]),
            album("The College Dropout Bonus CD", "2005", vec![bonus.clone()]),
        ];
        (vec![studio, live, snippet, short, bonus], albums)
    }

    #[test]
    fn a_snippet_and_a_studio_take_are_one_work() {
        assert_eq!(work_title("Jesus Walks"), "jesuswalks");
        assert_eq!(work_title("Jesus Walks (snippet)"), "jesuswalks");
        assert_eq!(work_title("Jesus Walks (Live)"), "jesuswalks");
        assert_eq!(work_title("Jesus Walks (Remix)"), "jesuswalks");
        assert_eq!(work_title("Jesus Walks (2011 Remaster)"), "jesuswalks");
        assert_ne!(work_title("Jesus Walks"), work_title("Jesus Walks (Interlude)"));
    }

    #[test]
    fn a_generic_intro_is_not_one_work_across_albums() {
        let a = track("Intro", "I'm Good", 1, 51.0, 3);
        let b = track("Intro", "The College Dropout", 1, 19.1, 3);
        assert_ne!(work_key_of(&a), work_key_of(&b));
        assert_eq!(work_key_of(&a), work_key_of(&a));
    }

    #[test]
    fn the_full_studio_take_is_the_automatic_pick() {
        let (tracks, albums) = jesus_walks();
        let versions = SongVersions::build(&tracks, &albums, &HashMap::new());
        let work = versions
            .works_with_copies()
            .find(|work| work.title == "Jesus Walks")
            .expect("one Jesus Walks work");
        assert_eq!(work.versions.len(), 5);
        assert_eq!(work.automatic, work.preferred);
        assert_eq!(work.preferred_version().album, "The College Dropout");
        assert_eq!(work.preferred_version().kind, ReleaseKind::Studio);
        assert_eq!(work.preferred_version().track.duration, 193.7);
        assert_eq!(work.play_count, 10);
        assert!(work.preferred_version().reasons.contains(&"short excerpt") == false);
    }

    #[test]
    fn a_person_can_pick_another_copy() {
        let (tracks, albums) = jesus_walks();
        let work_key = work_key_of(&tracks[2]);
        let override_path = tracks[2].rel_path.clone();
        let overrides = HashMap::from([(work_key, override_path.clone())]);
        let versions = SongVersions::build(&tracks, &albums, &overrides);
        let work = versions.work_for_path(&override_path).expect("work");
        assert!(work.user_chosen);
        assert_eq!(work.preferred, override_path);
        assert_eq!(work.preferred_version().track.duration, 49.4);
        let resolved = versions.resolve_names(&["04 - Jesus Walks".to_string()], &tracks);
        assert_eq!(resolved.len(), 1);
        assert_eq!(resolved[0].album, "I'm Good");
    }

    #[test]
    fn names_resolve_to_the_preferred_copy_not_the_most_played_one() {
        let (tracks, albums) = jesus_walks();
        let versions = SongVersions::build(&tracks, &albums, &HashMap::new());
        let resolved = versions.resolve_names(&["04 - Jesus Walks".to_string()], &tracks);
        assert_eq!(resolved.len(), 1);
        assert_eq!(resolved[0].album, "The College Dropout");
        assert_eq!(resolved[0].play_count, 10);
    }

    #[test]
    #[ignore]
    fn real_library_report() {
        let path = std::env::var("FLACCY_VERIFY_DB").expect("FLACCY_VERIFY_DB");
        let db = crate::db::Db::open(std::path::Path::new(&path)).expect("verify db opens");
        db.resolve_album_credits();
        let library = crate::library::load(&db, true);
        let versions = library.song_versions();
        println!(
            "works={} with copies={}",
            versions.works().len(),
            versions.works_with_copies().count()
        );
        for work in versions
            .works_with_copies()
            .filter(|work| work.artist.to_lowercase().contains("kanye"))
            .take(40)
        {
            println!(
                "\n{} — {} ({} copies, {} plays, preferred {})",
                work.title,
                work.artist,
                work.versions.len(),
                work.play_count,
                work.preferred_version().album
            );
            for version in &work.versions {
                println!(
                    "  {:>4} {:>6.1}s {} {} [{}]",
                    version.score,
                    version.track.duration,
                    version.album,
                    version.year.as_deref().unwrap_or(""),
                    version.reasons.join(", ")
                );
            }
        }
        let owned = library.artist_tracks("Kanye West");
        let names = [
            "04 - Jesus Walks",
            "04 - Famous",
            "01 - Intro feat. John Legend",
            "03 - Chase than Devil",
            "03 - Follow God",
        ]
        .map(str::to_string);
        println!("\nresolved top songs:");
        let resolved = versions.resolve_names(&names, &owned);
        for track in &resolved {
            println!(
                "  {} — {} · {} · {} plays",
                track.title,
                track.artist,
                track.album,
                track.play_count
            );
        }
        let jesus_walks = versions
            .works_with_copies()
            .find(|work| work.title == "Jesus Walks" && work.artist == "Kanye West");
        if let Some(jesus_walks) = jesus_walks {
            assert_eq!(jesus_walks.preferred_version().album, "The College Dropout");
            assert!(
                jesus_walks.preferred_version().track.duration > 190.0,
                "the preferred Jesus Walks is the full studio copy"
            );
            assert_eq!(jesus_walks.play_count, 10);
            let first = resolved.first().expect("Jesus Walks resolves");
            assert_eq!(first.title, "Jesus Walks");
            assert_eq!(first.album, "The College Dropout");
        }
    }

    #[test]
    fn intros_resolve_by_their_full_title_not_just_the_word_intro() {
        let a = track("Intro", "I'm Good", 1, 51.0, 3);
        let b = track("Intro feat. John Legend", "Freshmen Adjustment 2", 1, 52.4, 3);
        let albums = vec![
            album("I'm Good", "2003", vec![a.clone()]),
            album("Freshmen Adjustment 2", "2004", vec![b.clone()]),
        ];
        let tracks = vec![a, b];
        let versions = SongVersions::build(&tracks, &albums, &HashMap::new());
        let resolved = versions.resolve_names(
            &["01 - Intro feat. John Legend".to_string()],
            &tracks,
        );
        assert_eq!(resolved.len(), 1);
        assert_eq!(resolved[0].album, "Freshmen Adjustment 2");
    }

    #[test]
    fn clean_library_hides_every_other_copy_of_the_work() {
        let (tracks, albums) = jesus_walks();
        let versions = SongVersions::build(&tracks, &albums, &HashMap::new());
        let hidden = versions.hidden_paths(tracks.iter());
        assert_eq!(hidden.len(), 4);
        assert!(!hidden.contains(&tracks[0].rel_path));
        let pool = versions.unique_pool(&tracks, &[]);
        assert_eq!(pool.len(), 1);
        assert_eq!(pool[0].album, "The College Dropout");
    }
}
