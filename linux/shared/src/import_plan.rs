//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/ImportPlan.swift`.
//!
//! What an import copies and where each file lands, decided before a byte
//! moves so every client files a picked folder the same way. A picked file
//! lands at the top of the import root under its own name; a picked folder
//! keeps its own name as the top folder with its whole tree beneath it,
//! because album credits are resolved per containing folder and flattening a
//! compilation's folder would split it back into one album per performer.
//! Lyrics sidecars travel with the music, and so does the one picture of a
//! folder that says it is the cover, where a song of the pick may use it
//! (`folder_covers`). Nothing else does. A file that already lives inside the
//! library is counted, never copied in again.
//!
//! The Apple half also recognises iCloud placeholders; no Linux file system
//! leaves them, so this half skips them like any other hidden file.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};

use crate::import_failure::ImportFailure;
use crate::system_folders::is_system_folder;
use crate::{artwork_local, folder_covers};

pub const LYRICS_EXTENSIONS: [&str; 2] = ["lrc", "elrc"];

/// Audio formats people keep music in, whether or not the importing client
/// plays them, so an import can name what it passed over instead of reporting
/// that it found nothing.
pub const RECOGNIZED_AUDIO_EXTENSIONS: [&str; 22] = [
    "flac", "m4a", "aac", "alac", "mp3", "wav", "aiff", "aif", "aifc", "caf", "ogg", "oga", "opus",
    "ape", "wv", "dsf", "dff", "wma", "mka", "mpc", "tta", "m4p",
];

/// iTunes Store purchases from before 2009, locked to Apple's Music app; an import names them so the person knows why.
pub const PROTECTED_EXTENSION: &str = "m4p";

/// Why the protected files were not added, after the sentence that counts them.
const PROTECTED_NOTE: &str =
    "M4P songs are iTunes Store purchases that only Apple's Music app can play.";

/// Archives an album download often arrives in; the music inside is not
/// reached until the person unpacks it.
pub const ARCHIVE_EXTENSIONS: [&str; 1] = ["zip"];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Audio,
    Lyrics,
    /// The front cover lying beside the music. It is never counted, and one
    /// that is already there stays.
    Cover,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    pub source: PathBuf,
    /// Slash-separated path under the import root.
    pub destination: String,
    pub kind: Kind,
    pub size: Option<u64>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Plan {
    pub items: Vec<Item>,
    /// Audio files among the picked sources that already live inside the library.
    pub already_in_library: usize,
    /// Audio files passed over because this client does not play their format, counted by lowercased extension.
    pub unplayable: BTreeMap<String, usize>,
    /// Archives passed over, whose music is not reached until they are unpacked.
    pub archives: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Placement {
    Copy(String),
    /// A newer version of a song already in the library, written over the file at this path.
    Replace(String),
    AlreadyPresent,
}

/// Reads what an audio file and its tags say about it, so a newer version of a
/// song already in the library is told apart from a copy of the same file.
pub trait Inspector {
    /// Identifies the audio bytes, `None` when they cannot be read.
    fn audio_fingerprint(&self, path: &Path) -> Option<String>;
    /// Identifies the song across re-tags, `None` when the file carries no tags to read.
    fn song_key(&self, path: &Path) -> Option<String>;
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Placed {
    pub item: Item,
    pub placement: Placement,
}

/// What one import did, counted in audio files only: a lyrics sidecar rides
/// along with its song and is never reported on its own. What the plan passed
/// over rides along so the report can name it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Outcome {
    pub imported: usize,
    pub skipped: usize,
    pub failed: usize,
    /// Why the songs in `failed` could not be copied: one cause, the one the
    /// person can do most about.
    pub failure: Option<ImportFailure>,
    pub shortfall: Option<Shortfall>,
    pub unplayable: BTreeMap<String, usize>,
    pub archives: usize,
    /// Lyrics sidecars written, which a pick of nothing but lyrics brings in on their own.
    pub lyrics: usize,
}

/// An import refused before a byte moved, because what it would copy does not
/// fit in the space that is free, both in bytes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shortfall {
    pub needed: u64,
    pub available: u64,
}

impl Shortfall {
    /// `None` when the songs fit or the disk does not say what is free. A song
    /// that replaces another counts in full, because its new bytes land before
    /// the old file moves out of the way.
    pub fn of(placed: &[Placed], available: Option<u64>) -> Option<Self> {
        let available = available?;
        let needed: u64 = placed
            .iter()
            .filter(|entry| entry.placement != Placement::AlreadyPresent)
            .filter_map(|entry| entry.item.size)
            .sum();
        (needed > available).then_some(Self { needed, available })
    }
}

/// Walks every picked source. Hidden files and folders are skipped, a folder
/// reached twice through a symlink is walked once, and the order is stable so
/// two runs over the same tree plan the same copies.
pub fn plan(picked: &[PathBuf], library_root: &Path, audio_extensions: &[&str]) -> Plan {
    let mut walk = Walk {
        library_root: canonical(library_root),
        audio_extensions: audio_extensions.iter().map(|e| e.to_lowercase()).collect(),
        items: Vec::new(),
        already_in_library: 0,
        unplayable: BTreeMap::new(),
        archives: 0,
        visited: HashSet::new(),
    };
    for source in picked {
        let name = source
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let top: Vec<String> = if name.is_empty() {
            Vec::new()
        } else {
            vec![name.clone()]
        };
        if source.is_dir() {
            walk.walk(source, &top);
        } else {
            let inside = is_inside(&canonical(source), &walk.library_root);
            walk.add(source, &name, &top, file_size(source), false, inside);
        }
    }
    Plan {
        items: walk.items,
        already_in_library: walk.already_in_library,
        unplayable: walk.unplayable,
        archives: walk.archives,
    }
}

/// Where each planned file goes under `import_root`, in plan order.
///
/// The same relative path at the same size is the same file and is left alone,
/// which is also what makes an interrupted import resumable. A different file
/// under a taken name gets the first free `name_n.ext` beside it, and a
/// `name_n` that already holds this very file counts as present, so importing
/// one folder twice never breeds a second copy. Destinations claimed earlier in
/// the same import are taken too.
///
/// With an inspector, an audio file whose own destination is taken on disk asks
/// what the two recordings are. The same audio at another size is a retag, not
/// a copy, and replaces the file. A different recording of the same song (equal
/// song keys) is a newer version and replaces it too. Anything else takes the
/// next free `name_n.ext`, and a `name_n` counts as present only when it holds
/// the same audio. A destination already claimed by a replacement is judged by
/// size like any other claim.
pub fn placements(
    plan: &Plan,
    import_root: &Path,
    inspector: Option<&dyn Inspector>,
) -> Vec<Placed> {
    let mut claimed: HashMap<String, Option<u64>> = HashMap::new();
    plan.items
        .iter()
        .map(|item| {
            let placement = place(item, import_root, &claimed, inspector);
            if let Placement::Copy(destination) | Placement::Replace(destination) = &placement {
                claimed.insert(destination.clone(), item.size);
            }
            Placed {
                item: item.clone(),
                placement,
            }
        })
        .collect()
}

/// The sentence the Apple clients' `ImportOutcomeCopy.report` shows, word for
/// word in its English form apart from the formats Linux plays, how it says to
/// unpack a zip and that no iCloud folder reaches it, and whether it reports a
/// failure. When the pick brought in nothing and found nothing already there,
/// it leads with why. An import refused for space has `shortfall_report`.
pub fn report(outcome: &Outcome) -> (String, bool) {
    if outcome.imported == 0 && outcome.skipped == 0 && outcome.failed == 0 {
        if outcome.lyrics > 0 {
            let mut parts = vec![lyrics_added(outcome.lyrics)];
            parts.extend(passed_over_notes(outcome));
            return (parts.join(" · "), false);
        }
        return (passed_over_lead(outcome), false);
    }
    let (counted, failure) = counted_report(outcome);
    let mut parts = vec![counted];
    parts.extend(failure_note(outcome));
    parts.extend(passed_over_notes(outcome));
    (parts.join(" · "), failure)
}

/// The report of an import that would not have fitted, with both sizes as the
/// client writes them.
pub fn shortfall_report(needed: &str, available: &str) -> String {
    format!(
        "Not enough space — this import needs {needed}, only {available} is free. · Free up some space or add fewer songs, then try again."
    )
}

/// What kept the songs that failed from being copied, and what to do about it.
pub fn failure_note(outcome: &Outcome) -> Option<String> {
    let failure = outcome.failure.as_ref().filter(|_| outcome.failed > 0)?;
    Some(match failure {
        ImportFailure::NoSpace => {
            "The space ran out. Free some up, then add the same songs again.".to_string()
        }
        ImportFailure::Unreachable => {
            "The network share or drive they are on didn't answer. Check the connection, then add the same songs again."
                .to_string()
        }
        ImportFailure::Missing => {
            "They aren't where they were. Connect the drive or share they are on, or find where they moved to, then add them again."
                .to_string()
        }
        ImportFailure::Other(reason) => format!(
            "{}. Add the same songs again to try once more.",
            reason.trim_end_matches('.')
        ),
    })
}

/// The sentence for what was imported, already there or failed, without the
/// notes on what the pick passed over.
pub fn counted_report(outcome: &Outcome) -> (String, bool) {
    match (outcome.imported, outcome.skipped, outcome.failed) {
        (0, 0, 0) => (NO_MUSIC_FOUND.to_string(), false),
        (0, 1, 0) => ("Already in your library.".to_string(), false),
        (0, skipped, 0) => (
            format!("All {skipped} items are already in your library."),
            false,
        ),
        (0, _, _) => (
            "Import failed — the files couldn't be copied.".to_string(),
            true,
        ),
        (1, 0, 0) => ("Imported 1 item".to_string(), false),
        (imported, 0, 0) => (format!("Imported {imported} items"), false),
        (imported, skipped, 0) => (
            format!("Imported {imported}, {skipped} already in your library"),
            false,
        ),
        (imported, _, failed) => (
            format!("Imported {imported}, {failed} failed to copy"),
            true,
        ),
    }
}

/// The counted sentence when songs were also replaced by newer versions: a
/// failure beside them is counted on its own rather than called a failed import.
pub fn counted_report_beside_replacements(outcome: &Outcome) -> (String, bool) {
    if outcome.imported == 0 && outcome.failed > 0 {
        return (format!("{} failed to copy", outcome.failed), true);
    }
    counted_report(outcome)
}

fn lyrics_added(count: usize) -> String {
    if count == 1 {
        "Added 1 lyrics file".to_string()
    } else {
        format!("Added {count} lyrics files")
    }
}

/// What the pick passed over, said after another sentence: the files in formats
/// this client does not play, and the zips it did not open.
pub fn passed_over_notes(outcome: &Outcome) -> Vec<String> {
    let mut notes = Vec::new();
    let unplayable: usize = outcome.unplayable.values().sum();
    if unplayable == 1 {
        let formats = listed(&format_names(&outcome.unplayable), "and");
        notes.push(format!("1 {formats} file wasn't added: Flaccy can't play it."));
    } else if unplayable > 1 {
        let formats = listed(&format_names(&outcome.unplayable), "and");
        notes.push(format!(
            "{unplayable} {formats} files weren't added: Flaccy can't play them."
        ));
    }
    if outcome.unplayable.contains_key(PROTECTED_EXTENSION) {
        notes.push(PROTECTED_NOTE.to_string());
    }
    if outcome.archives > 0 {
        notes.push(archive_note(outcome.archives));
    }
    notes
}

/// The way in for music in a format this client does not play.
const CONVERT_NOTE: &str = "Once converted to FLAC or MP3, this music plays in Flaccy.";

const NO_MUSIC_FOUND: &str =
    "No music found there. Flaccy adds FLAC, MP3, M4A, Ogg, Opus, WAV and AIFF files.";

fn passed_over_lead(outcome: &Outcome) -> String {
    let unplayable: usize = outcome.unplayable.values().sum();
    let mut parts = Vec::new();
    if unplayable > 0 {
        let formats = listed(&format_names(&outcome.unplayable), "or");
        parts.push(if unplayable == 1 {
            format!("Flaccy can't play {formats} files, so this one wasn't added.")
        } else {
            format!("Flaccy can't play {formats} files, so these {unplayable} weren't added.")
        });
    }
    let protected = outcome.unplayable.get(PROTECTED_EXTENSION).copied().unwrap_or(0);
    if protected > 0 {
        parts.push(PROTECTED_NOTE.to_string());
    }
    if unplayable > protected {
        parts.push(CONVERT_NOTE.to_string());
    }
    if outcome.archives > 0 {
        parts.push(if unplayable > 0 {
            archive_note(outcome.archives)
        } else if outcome.archives == 1 {
            "The music there is in a zip archive. Extract it, then add the folder it makes."
                .to_string()
        } else {
            format!(
                "The music there is in {} zip archives. Extract each, then add the folders they make.",
                outcome.archives
            )
        });
    }
    if parts.is_empty() {
        parts.push(NO_MUSIC_FOUND.to_string());
    }
    parts.join(" · ")
}

fn archive_note(count: usize) -> String {
    if count == 1 {
        "1 zip archive wasn't opened: unzip it first.".to_string()
    } else {
        format!("{count} zip archives weren't opened: unzip them first.")
    }
}

/// The extensions as people see them on their files, in a stable order.
fn format_names(unplayable: &BTreeMap<String, usize>) -> Vec<String> {
    unplayable.keys().map(|extension| extension.to_uppercase()).collect()
}

/// Joins names the way Foundation's English list format does: `A`, `A or B`,
/// `A, B, or C`.
/// Names in a sentence: "a", "a and b", "a, b, and c".
pub fn listed(names: &[String], conjunction: &str) -> String {
    match names {
        [] => String::new(),
        [only] => only.clone(),
        [first, second] => format!("{first} {conjunction} {second}"),
        [rest @ .., last] => format!("{}, {conjunction} {last}", rest.join(", ")),
    }
}

enum Slot {
    Free,
    Claimed(Option<u64>),
    OnDisk { path: PathBuf, size: Option<u64> },
}

enum Judgement {
    Present,
    Replace,
    Pass,
}

fn place(
    item: &Item,
    import_root: &Path,
    claimed: &HashMap<String, Option<u64>>,
    inspector: Option<&dyn Inspector>,
) -> Placement {
    let (parent, name) = match item.destination.rsplit_once('/') {
        Some((parent, name)) => (parent.to_string(), name.to_string()),
        None => (String::new(), item.destination.clone()),
    };
    let (stem, extension) = split_extension(&name);
    let mut candidate = item.destination.clone();
    let mut counter = 0;
    loop {
        match slot(&candidate, import_root, claimed) {
            Slot::Free => return Placement::Copy(candidate),
            _ if item.kind == Kind::Cover => return Placement::AlreadyPresent,
            Slot::Claimed(occupant) => {
                if sizes_match(item.size, occupant) {
                    return Placement::AlreadyPresent;
                }
            }
            Slot::OnDisk { path, size } => {
                match judge_on_disk(item, &path, size, counter == 0, inspector) {
                    Judgement::Present => return Placement::AlreadyPresent,
                    Judgement::Replace => return Placement::Replace(candidate),
                    Judgement::Pass => {}
                }
            }
        }
        counter += 1;
        let renamed = if extension.is_empty() {
            format!("{stem}_{counter}")
        } else {
            format!("{stem}_{counter}.{extension}")
        };
        candidate = if parent.is_empty() {
            renamed
        } else {
            format!("{parent}/{renamed}")
        };
    }
}

fn slot(destination: &str, import_root: &Path, claimed: &HashMap<String, Option<u64>>) -> Slot {
    if let Some(size) = claimed.get(destination) {
        return Slot::Claimed(*size);
    }
    let target = import_root.join(destination);
    if target.exists() {
        let size = file_size(&target);
        Slot::OnDisk { path: target, size }
    } else {
        Slot::Free
    }
}

/// The size rule every taken destination obeys: a different size is a different
/// file, while an unknown size on either side counts as the same.
fn sizes_match(incoming: Option<u64>, occupant: Option<u64>) -> bool {
    match (incoming, occupant) {
        (Some(incoming), Some(occupant)) => incoming == occupant,
        _ => true,
    }
}

/// Decides a destination taken by a file on disk. Only audio asks the inspector;
/// without fingerprints on both sides the size rule decides. The first candidate
/// may replace the occupant, a later `name_n` may only be the same audio.
fn judge_on_disk(
    item: &Item,
    target: &Path,
    occupant_size: Option<u64>,
    first: bool,
    inspector: Option<&dyn Inspector>,
) -> Judgement {
    let Some(inspector) = inspector.filter(|_| item.kind == Kind::Audio) else {
        return size_judgement(item.size, occupant_size);
    };
    let (Some(incoming), Some(occupant)) = (
        inspector.audio_fingerprint(&item.source),
        inspector.audio_fingerprint(target),
    ) else {
        return size_judgement(item.size, occupant_size);
    };
    if incoming == occupant {
        return match (sizes_match(item.size, occupant_size), first) {
            (true, _) => Judgement::Present,
            (false, true) => Judgement::Replace,
            (false, false) => Judgement::Pass,
        };
    }
    let same_song = matches!(
        (inspector.song_key(&item.source), inspector.song_key(target)),
        (Some(incoming), Some(occupant)) if incoming == occupant
    );
    if first && same_song {
        Judgement::Replace
    } else {
        Judgement::Pass
    }
}

fn size_judgement(incoming: Option<u64>, occupant: Option<u64>) -> Judgement {
    if sizes_match(incoming, occupant) {
        Judgement::Present
    } else {
        Judgement::Pass
    }
}

/// `NSString.pathExtension` semantics: a leading dot is part of the stem, so
/// `.hidden` has no extension and `song.flac` has `flac`.
fn split_extension(name: &str) -> (String, String) {
    match name.rfind('.') {
        Some(index) if index > 0 && index + 1 < name.len() => {
            (name[..index].to_string(), name[index + 1..].to_string())
        }
        _ => (name.to_string(), String::new()),
    }
}

fn extension_of(name: &str) -> String {
    split_extension(name).1.to_lowercase()
}

struct Walk {
    library_root: PathBuf,
    audio_extensions: HashSet<String>,
    items: Vec<Item>,
    already_in_library: usize,
    unplayable: BTreeMap<String, usize>,
    archives: usize,
    visited: HashSet<PathBuf>,
}

impl Walk {
    fn add(
        &mut self,
        file: &Path,
        name: &str,
        components: &[String],
        size: Option<u64>,
        allows_lyrics: bool,
        inside_library: bool,
    ) {
        let extension = extension_of(name);
        let kind = if self.audio_extensions.contains(&extension) {
            Kind::Audio
        } else if allows_lyrics && LYRICS_EXTENSIONS.contains(&extension.as_str()) {
            Kind::Lyrics
        } else {
            if !inside_library {
                self.note_passed_over(extension);
            }
            return;
        };
        if inside_library {
            if kind == Kind::Audio {
                self.already_in_library += 1;
            }
            return;
        }
        self.items.push(Item {
            source: file.to_path_buf(),
            destination: components.join("/"),
            kind,
            size,
        });
    }

    /// Counts a file the import leaves behind when the person would expect
    /// music from it; anything else (scans, logs, cue sheets) is not worth naming.
    fn note_passed_over(&mut self, extension: String) {
        if RECOGNIZED_AUDIO_EXTENSIONS.contains(&extension.as_str()) {
            *self.unplayable.entry(extension).or_insert(0) += 1;
        } else if ARCHIVE_EXTENSIONS.contains(&extension.as_str()) {
            self.archives += 1;
        }
    }

    /// Files the cover among `pictures`, the images of the folder that lands at
    /// `components`, ahead of everything planned from `start` on, so an import
    /// that is stopped has the picture of every album it began. It goes only
    /// where a song planned from that folder down may use it.
    fn add_cover(&mut self, mut pictures: HashMap<String, Item>, components: &[String], start: usize) {
        let names: Vec<String> = pictures.keys().cloned().collect();
        let Some(cover) = artwork_local::cover(&names).and_then(|name| pictures.remove(&name)) else {
            return;
        };
        let folder = components.join("/");
        let is_used = self.items[start..].iter().any(|item| {
            item.kind == Kind::Audio && folder_covers::places(&item.destination).contains(&folder.as_str())
        });
        if is_used {
            self.items.insert(start, cover);
        }
    }

    /// Whether a folder sits inside the library is decided once per folder
    /// rather than per file, because resolving a path costs a round trip per
    /// component on a network mount. A pipe or a device named like a song is
    /// passed over, since reading one may never end.
    fn walk(&mut self, folder: &Path, components: &[String]) {
        let canonical = canonical(folder);
        if !self.visited.insert(canonical.clone()) {
            return;
        }
        let inside_library = is_inside(&canonical, &self.library_root);
        let Ok(entries) = fs::read_dir(folder) else {
            return;
        };
        let mut children: Vec<(String, PathBuf)> = entries
            .flatten()
            .map(|entry| {
                (
                    entry.file_name().to_string_lossy().into_owned(),
                    entry.path(),
                )
            })
            .collect();
        children.sort();
        let start = self.items.len();
        let mut pictures = HashMap::new();
        for (name, child) in children {
            if name.starts_with('.') {
                continue;
            }
            let mut nested = components.to_vec();
            nested.push(name.clone());
            let facts = fs::metadata(&child).ok();
            if facts.as_ref().is_some_and(fs::Metadata::is_dir) {
                if !is_system_folder(&name) {
                    self.walk(&child, &nested);
                }
                continue;
            }
            if facts.as_ref().is_some_and(|facts| !facts.is_file()) {
                continue;
            }
            let size = facts.map(|facts| facts.len());
            if !inside_library
                && artwork_local::is_candidate(&name)
                && size.unwrap_or(0) <= artwork_local::MAXIMUM_FILE_BYTES
            {
                let picture = Item {
                    source: child.clone(),
                    destination: nested.join("/"),
                    kind: Kind::Cover,
                    size,
                };
                pictures.insert(name.clone(), picture);
            }
            self.add(&child, &name, &nested, size, true, inside_library);
        }
        self.add_cover(pictures, components, start);
    }
}

fn file_size(path: &Path) -> Option<u64> {
    fs::metadata(path).ok().map(|m| m.len())
}

fn canonical(path: &Path) -> PathBuf {
    fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf())
}

fn is_inside(path: &Path, root: &Path) -> bool {
    path.starts_with(root)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    const AUDIO: [&str; 2] = ["flac", "mp3"];

    struct Sandbox {
        base: PathBuf,
        outside: PathBuf,
        library: PathBuf,
    }

    impl Sandbox {
        fn new() -> Self {
            static COUNTER: AtomicUsize = AtomicUsize::new(0);
            let base = std::env::temp_dir().join(format!(
                "flaccy-import-{}-{}",
                std::process::id(),
                COUNTER.fetch_add(1, Ordering::SeqCst)
            ));
            let outside = base.join("outside");
            let library = base.join("library");
            fs::create_dir_all(&outside).unwrap();
            fs::create_dir_all(&library).unwrap();
            Self {
                base,
                outside,
                library,
            }
        }

        fn write(&self, base: &Path, path: &str, bytes: usize) -> PathBuf {
            let target = base.join(path);
            fs::create_dir_all(target.parent().unwrap()).unwrap();
            fs::write(&target, vec![7u8; bytes]).unwrap();
            target
        }

        fn plan(&self, picked: &[PathBuf]) -> Plan {
            plan(picked, &self.library, &AUDIO)
        }
    }

    impl Drop for Sandbox {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.base);
        }
    }

    fn destinations(plan: &Plan) -> Vec<String> {
        plan.items.iter().map(|i| i.destination.clone()).collect()
    }

    fn verdicts(placed: &[Placed]) -> Vec<Placement> {
        placed.iter().map(|p| p.placement.clone()).collect()
    }

    #[test]
    fn a_picked_file_lands_at_the_top_under_its_own_name() {
        let s = Sandbox::new();
        let file = s.write(&s.outside, "Downloads/song.flac", 4);

        let plan = s.plan(&[file]);

        assert_eq!(destinations(&plan), vec!["song.flac"]);
        assert_eq!(plan.items[0].kind, Kind::Audio);
        assert_eq!(plan.items[0].size, Some(4));
    }

    #[test]
    fn a_picked_folder_keeps_its_name_and_its_tree() {
        let s = Sandbox::new();
        s.write(&s.outside, "Score/CD1/01.flac", 4);
        s.write(&s.outside, "Score/CD2/01.flac", 4);

        let plan = s.plan(&[s.outside.join("Score")]);

        assert_eq!(
            destinations(&plan),
            vec!["Score/CD1/01.flac", "Score/CD2/01.flac"]
        );
    }

    #[test]
    fn only_music_and_its_lyrics_travel() {
        let s = Sandbox::new();
        for name in [
            "song.flac",
            "song.LRC",
            "song.elrc",
            "cover.jpg",
            "notes.txt",
            ".hidden.flac",
            ".DS_Store",
        ] {
            s.write(&s.outside, &format!("Album/{name}"), 4);
        }

        let plan = s.plan(&[s.outside.join("Album")]);

        assert_eq!(
            destinations(&plan),
            vec!["Album/cover.jpg", "Album/song.LRC", "Album/song.elrc", "Album/song.flac"]
        );
        let kinds: Vec<Kind> = plan.items.iter().map(|i| i.kind).collect();
        assert_eq!(kinds, vec![Kind::Cover, Kind::Lyrics, Kind::Lyrics, Kind::Audio]);
    }

    #[test]
    fn one_picture_a_folder_travels_and_only_the_cover() {
        let s = Sandbox::new();
        for name in ["01.flac", "back.jpg", "booklet 01.jpg", "folder.jpg", "front.png", "AlbumArtSmall.jpg"] {
            s.write(&s.outside, &format!("Album/{name}"), 4);
        }
        s.write(&s.outside, "Loose/02.flac", 4);
        s.write(&s.outside, "Loose/holiday.jpg", 4);

        let plan = s.plan(&[s.outside.join("Album"), s.outside.join("Loose")]);

        assert_eq!(destinations(&plan), vec!["Album/folder.jpg", "Album/01.flac", "Loose/02.flac"]);
    }

    #[test]
    fn a_picture_travels_only_where_a_song_of_the_pick_may_use_it() {
        let s = Sandbox::new();
        for path in [
            "Artist/folder.jpg",
            "Artist/Album/cover.jpg",
            "Artist/Album/01.flac",
            "Artist/Set/cover.jpg",
            "Artist/Set/CD1/01.flac",
            "Artist/Scans/cover.jpg",
        ] {
            s.write(&s.outside, path, 4);
        }

        let plan = s.plan(&[s.outside.join("Artist")]);

        assert_eq!(
            destinations(&plan),
            vec![
                "Artist/Album/cover.jpg",
                "Artist/Album/01.flac",
                "Artist/Set/cover.jpg",
                "Artist/Set/CD1/01.flac",
            ]
        );
        assert!(s.plan(&[s.outside.join("Artist/Album/cover.jpg")]).items.is_empty());
    }

    #[test]
    fn a_cover_already_there_stays_whatever_its_size() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/01.flac", 4);
        s.write(&s.outside, "Album/cover.jpg", 9);
        s.write(&s.library, "Album/cover.jpg", 5);

        let placed = placements(&s.plan(&[s.outside.join("Album")]), &s.library, None);

        assert_eq!(
            verdicts(&placed),
            vec![Placement::AlreadyPresent, Placement::Copy("Album/01.flac".into())]
        );
    }

    #[test]
    fn hidden_folders_are_not_walked() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/.git/objects/a.flac", 4);
        s.write(&s.outside, "Album/b.flac", 4);

        assert_eq!(
            destinations(&s.plan(&[s.outside.join("Album")])),
            vec!["Album/b.flac"]
        );
    }

    #[test]
    fn folders_a_system_keeps_for_itself_are_not_walked() {
        let s = Sandbox::new();
        s.write(&s.outside, "Music/$RECYCLE.BIN/S-1-5-21/$RAB12.flac", 4);
        s.write(&s.outside, "Music/#recycle/Album/a.flac", 4);
        s.write(&s.outside, "Music/Album/@eaDir/b.flac/thumb.mp3", 4);
        s.write(&s.outside, "Music/Album/b.flac", 4);

        assert_eq!(
            destinations(&s.plan(&[s.outside.join("Music")])),
            vec!["Music/Album/b.flac"]
        );
    }

    #[test]
    fn a_lyrics_file_picked_on_its_own_is_not_imported() {
        let s = Sandbox::new();
        let lyrics = s.write(&s.outside, "song.lrc", 4);

        assert!(s.plan(&[lyrics]).items.is_empty());
    }

    #[test]
    fn music_already_inside_the_library_is_counted_not_copied() {
        let s = Sandbox::new();
        s.write(&s.library, "Artist/Album/01.flac", 4);
        s.write(&s.library, "Artist/Album/02.mp3", 4);
        s.write(&s.library, "Artist/Album/02.lrc", 4);

        let plan = s.plan(&[s.library.join("Artist")]);

        assert!(plan.items.is_empty());
        assert_eq!(plan.already_in_library, 2);
    }

    #[test]
    fn the_same_file_at_the_same_path_is_already_present() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/01.flac", 4);
        s.write(&s.library, "Album/01.flac", 4);

        let placed = placements(&s.plan(&[s.outside.join("Album")]), &s.library, None);

        assert_eq!(verdicts(&placed), vec![Placement::AlreadyPresent]);
    }

    #[test]
    fn a_different_file_under_a_taken_name_gets_the_next_free_name() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/01.flac", 9);
        s.write(&s.library, "Album/01.flac", 4);

        let placed = placements(&s.plan(&[s.outside.join("Album")]), &s.library, None);

        assert_eq!(
            verdicts(&placed),
            vec![Placement::Copy("Album/01_1.flac".into())]
        );
    }

    #[test]
    fn importing_the_same_folder_twice_never_breeds_a_second_copy() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/01.flac", 9);
        s.write(&s.library, "Album/01.flac", 4);
        s.write(&s.library, "Album/01_1.flac", 9);

        let placed = placements(&s.plan(&[s.outside.join("Album")]), &s.library, None);

        assert_eq!(verdicts(&placed), vec![Placement::AlreadyPresent]);
    }

    #[test]
    fn two_picked_files_that_share_a_name_do_not_land_on_each_other() {
        let s = Sandbox::new();
        let first = s.write(&s.outside, "a/x.flac", 4);
        let second = s.write(&s.outside, "b/x.flac", 9);
        let twin = s.write(&s.outside, "c/x.flac", 4);

        let placed = placements(&s.plan(&[first, second, twin]), &s.library, None);

        assert_eq!(
            verdicts(&placed),
            vec![
                Placement::Copy("x.flac".into()),
                Placement::Copy("x_1.flac".into()),
                Placement::AlreadyPresent,
            ]
        );
    }

    #[cfg(unix)]
    #[test]
    fn a_device_named_like_a_song_or_a_cover_is_passed_over() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/01.flac", 10);
        for name in ["02.flac", "cover.jpg"] {
            std::os::unix::fs::symlink("/dev/zero", s.outside.join("Album").join(name)).unwrap();
        }
        let plan = s.plan(&[s.outside.join("Album")]);
        assert_eq!(destinations(&plan), vec!["Album/01.flac"]);
    }

    #[cfg(unix)]
    #[test]
    fn a_folder_reached_twice_through_a_symlink_is_walked_once() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/01.flac", 4);
        std::os::unix::fs::symlink(s.outside.join("Album"), s.outside.join("Album/loop")).unwrap();

        assert_eq!(
            destinations(&s.plan(&[s.outside.join("Album")])),
            vec!["Album/01.flac"]
        );
    }

    #[test]
    fn a_hidden_icloud_placeholder_is_skipped_on_linux() {
        let s = Sandbox::new();
        s.write(&s.outside, "Album/.02 Song.flac.icloud", 4);

        assert!(s.plan(&[s.outside.join("Album")]).items.is_empty());
    }

    #[test]
    fn extensions_split_like_nsstring() {
        assert_eq!(split_extension("song.flac"), ("song".into(), "flac".into()));
        assert_eq!(
            split_extension("archive.tar.gz"),
            ("archive.tar".into(), "gz".into())
        );
        assert_eq!(
            split_extension(".hidden"),
            (".hidden".into(), String::new())
        );
        assert_eq!(split_extension("noext"), ("noext".into(), String::new()));
    }

    #[test]
    fn the_report_matches_the_apple_sentences() {
        let cases = [
            ((0, 0, 0), NO_MUSIC_FOUND, false),
            ((0, 1, 0), "Already in your library.", false),
            ((0, 5, 0), "All 5 items are already in your library.", false),
            (
                (0, 2, 3),
                "Import failed — the files couldn't be copied.",
                true,
            ),
            ((1, 0, 0), "Imported 1 item", false),
            ((12, 0, 0), "Imported 12 items", false),
            ((12, 3, 0), "Imported 12, 3 already in your library", false),
            ((12, 3, 2), "Imported 12, 2 failed to copy", true),
        ];
        for ((imported, skipped, failed), sentence, failure) in cases {
            let outcome = Outcome {
                imported,
                skipped,
                failed,
                ..Default::default()
            };
            assert_eq!(report(&outcome), (sentence.to_string(), failure));
        }
    }

    fn passed_over(unplayable: &[(&str, usize)], archives: usize) -> Outcome {
        Outcome {
            unplayable: unplayable
                .iter()
                .map(|(extension, count)| (extension.to_string(), *count))
                .collect(),
            archives,
            ..Default::default()
        }
    }

    #[test]
    fn a_pick_with_nothing_playable_says_which_formats() {
        assert_eq!(
            report(&passed_over(&[("ogg", 1)], 0)),
            (
                "Flaccy can't play OGG files, so this one wasn't added. · Once converted to FLAC or MP3, this music plays in Flaccy."
                    .to_string(),
                false
            )
        );
        assert_eq!(
            report(&passed_over(&[("wv", 2), ("ape", 3), ("dsf", 9)], 0)).0,
            "Flaccy can't play APE, DSF, or WV files, so these 14 weren't added. · Once converted to FLAC or MP3, this music plays in Flaccy."
        );
    }

    #[test]
    fn protected_itunes_purchases_say_why_they_stay_out() {
        assert_eq!(
            report(&passed_over(&[("m4p", 3)], 0)).0,
            "Flaccy can't play M4P files, so these 3 weren't added. · M4P songs are iTunes Store purchases that only Apple's Music app can play."
        );
        let mut mixed = passed_over(&[("m4p", 1)], 0);
        mixed.imported = 5;
        assert_eq!(
            report(&mixed).0,
            "Imported 5 items · 1 M4P file wasn't added: Flaccy can't play it. · M4P songs are iTunes Store purchases that only Apple's Music app can play."
        );
    }

    #[test]
    fn music_inside_a_zip_says_to_extract_it() {
        assert_eq!(
            report(&passed_over(&[], 1)).0,
            "The music there is in a zip archive. Extract it, then add the folder it makes."
        );
        assert_eq!(
            report(&passed_over(&[], 3)).0,
            "The music there is in 3 zip archives. Extract each, then add the folders they make."
        );
        assert_eq!(
            report(&passed_over(&[("wma", 2)], 1)).0,
            "Flaccy can't play WMA files, so these 2 weren't added. · Once converted to FLAC or MP3, this music plays in Flaccy. · 1 zip archive wasn't opened: unzip it first."
        );
    }

    fn failed(imported: usize, failed: usize, failure: ImportFailure) -> Outcome {
        Outcome {
            imported,
            failed,
            failure: Some(failure),
            ..Default::default()
        }
    }

    #[test]
    fn songs_that_failed_say_why_and_what_to_do() {
        assert_eq!(
            report(&failed(0, 2, ImportFailure::Unreachable)),
            (
                "Import failed — the files couldn't be copied. · The network share or drive they are on didn't answer. Check the connection, then add the same songs again."
                    .to_string(),
                true
            )
        );
        assert_eq!(
            report(&failed(9, 1, ImportFailure::Missing)).0,
            "Imported 9, 1 failed to copy · They aren't where they were. Connect the drive or share they are on, or find where they moved to, then add them again."
        );
        assert_eq!(
            report(&failed(0, 3, ImportFailure::NoSpace)).0,
            "Import failed — the files couldn't be copied. · The space ran out. Free some up, then add the same songs again."
        );
        let mut mixed = failed(9, 1, ImportFailure::Other("Permission denied (os error 13)".into()));
        mixed.unplayable.insert("wma".into(), 1);
        assert_eq!(
            report(&mixed).0,
            "Imported 9, 1 failed to copy · Permission denied (os error 13). Add the same songs again to try once more. · 1 WMA file wasn't added: Flaccy can't play it."
        );
        assert_eq!(report(&failed(9, 0, ImportFailure::NoSpace)).0, "Imported 9 items");
    }

    #[test]
    fn an_import_that_does_not_fit_says_how_to_make_it_fit() {
        assert_eq!(
            shortfall_report("12 GB", "3 GB"),
            "Not enough space — this import needs 12 GB, only 3 GB is free. · Free up some space or add fewer songs, then try again."
        );
    }

    #[test]
    fn only_what_would_be_written_counts_against_the_free_space() {
        let entry = |size: Option<u64>, placement: Placement| Placed {
            item: Item {
                source: PathBuf::from("/elsewhere/a.flac"),
                destination: "a.flac".into(),
                kind: Kind::Audio,
                size,
            },
            placement,
        };
        let placed = [
            entry(Some(60), Placement::Copy("a.flac".into())),
            entry(Some(50), Placement::Replace("b.flac".into())),
            entry(Some(900), Placement::AlreadyPresent),
            entry(None, Placement::Copy("c.flac".into())),
        ];
        assert_eq!(
            Shortfall::of(&placed, Some(109)),
            Some(Shortfall { needed: 110, available: 109 })
        );
        assert_eq!(Shortfall::of(&placed, Some(110)), None);
        assert_eq!(Shortfall::of(&placed, None), None);
    }

    #[test]
    fn what_was_passed_over_follows_what_came_in() {
        let mut outcome = passed_over(&[("ape", 1), ("wv", 3)], 2);
        outcome.imported = 12;
        assert_eq!(
            report(&outcome).0,
            "Imported 12 items · 4 APE and WV files weren't added: Flaccy can't play them. · 2 zip archives weren't opened: unzip them first."
        );
        let mut single = passed_over(&[("wma", 1)], 0);
        single.skipped = 1;
        assert_eq!(
            report(&single).0,
            "Already in your library. · 1 WMA file wasn't added: Flaccy can't play it."
        );
    }

    #[test]
    fn a_pick_of_only_lyrics_says_they_were_added() {
        let lyrics = Outcome {
            lyrics: 3,
            ..Default::default()
        };
        assert_eq!(report(&lyrics), ("Added 3 lyrics files".to_string(), false));
        let mut with_notes = passed_over(&[("wma", 2)], 0);
        with_notes.lyrics = 1;
        assert_eq!(
            report(&with_notes).0,
            "Added 1 lyrics file · 2 WMA files weren't added: Flaccy can't play them."
        );
    }

    #[test]
    fn a_failure_beside_replacements_is_counted_alone() {
        let outcome = Outcome {
            skipped: 1,
            failed: 1,
            ..Default::default()
        };
        assert_eq!(
            counted_report_beside_replacements(&outcome),
            ("1 failed to copy".to_string(), true)
        );
    }

    #[test]
    fn passed_over_files_already_inside_the_library_are_not_counted() {
        let s = Sandbox::new();
        s.write(&s.library, "Old/a.wma", 4);
        s.write(&s.library, "Old/b.zip", 4);

        let plan = s.plan(&[s.library.join("Old")]);

        assert!(plan.unplayable.is_empty());
        assert_eq!(plan.archives, 0);
    }

    #[test]
    fn names_are_listed_like_foundation_lists_them() {
        let names = |list: &[&str]| list.iter().map(|n| n.to_string()).collect::<Vec<_>>();
        assert_eq!(listed(&names(&["OGG"]), "or"), "OGG");
        assert_eq!(listed(&names(&["APE", "WV"]), "or"), "APE or WV");
        assert_eq!(listed(&names(&["APE", "DSF", "WV"]), "and"), "APE, DSF, and WV");
    }

    #[test]
    fn formats_this_client_cannot_play_are_counted_by_extension() {
        let s = Sandbox::new();
        for name in ["01.flac", "02.wma", "03.WMA", "04.ape", "cover.jpg", "notes.txt"] {
            s.write(&s.outside, &format!("Album/{name}"), 4);
        }

        let plan = s.plan(&[s.outside.join("Album")]);

        assert_eq!(destinations(&plan), vec!["Album/cover.jpg", "Album/01.flac"]);
        let counted: Vec<(String, usize)> = plan.unplayable.into_iter().collect();
        assert_eq!(counted, vec![("ape".to_string(), 1), ("wma".to_string(), 2)]);
        assert_eq!(plan.archives, 0);
    }

    #[test]
    fn a_zip_archive_is_counted_not_walked() {
        let s = Sandbox::new();
        s.write(&s.outside, "Downloads/Album.zip", 4);
        s.write(&s.outside, "Downloads/Other.ZIP", 4);
        s.write(&s.outside, "Downloads/readme.rar", 4);

        let plan = s.plan(&[s.outside.join("Downloads")]);

        assert!(plan.items.is_empty());
        assert_eq!(plan.archives, 2);
        assert!(plan.unplayable.is_empty());
    }

    #[test]
    fn a_picked_file_in_an_unplayable_format_is_counted() {
        let s = Sandbox::new();
        let file = s.write(&s.outside, "song.wv", 4);

        let plan = s.plan(&[file]);

        assert!(plan.items.is_empty());
        assert_eq!(plan.unplayable.get("wv"), Some(&1));
    }

    #[derive(Default)]
    struct FakeInspector {
        fingerprints: HashMap<PathBuf, String>,
        song_keys: HashMap<PathBuf, String>,
    }

    impl FakeInspector {
        fn with_fingerprint(mut self, path: &Path, fingerprint: &str) -> Self {
            self.fingerprints
                .insert(path.to_path_buf(), fingerprint.into());
            self
        }

        fn with_song(mut self, path: &Path, key: &str) -> Self {
            self.song_keys.insert(path.to_path_buf(), key.into());
            self
        }
    }

    impl Inspector for FakeInspector {
        fn audio_fingerprint(&self, path: &Path) -> Option<String> {
            self.fingerprints.get(path).cloned()
        }

        fn song_key(&self, path: &Path) -> Option<String> {
            self.song_keys.get(path).cloned()
        }
    }

    #[test]
    fn the_same_audio_under_the_same_name_is_already_present() {
        let s = Sandbox::new();
        let picked = s.write(&s.outside, "song.flac", 4);
        let on_disk = s.write(&s.library, "song.flac", 4);
        let inspector = FakeInspector::default()
            .with_fingerprint(&picked, "flac:a")
            .with_fingerprint(&on_disk, "flac:a");

        let placed = placements(&s.plan(&[picked]), &s.library, Some(&inspector));

        assert_eq!(verdicts(&placed), vec![Placement::AlreadyPresent]);
    }

    #[test]
    fn the_same_song_retagged_at_the_same_name_replaces_the_file() {
        let s = Sandbox::new();
        let picked = s.write(&s.outside, "song.flac", 4);
        let on_disk = s.write(&s.library, "song.flac", 4);
        let inspector = FakeInspector::default()
            .with_fingerprint(&picked, "flac:b")
            .with_fingerprint(&on_disk, "flac:a")
            .with_song(&picked, "song-key")
            .with_song(&on_disk, "song-key");

        let placed = placements(&s.plan(&[picked]), &s.library, Some(&inspector));

        assert_eq!(
            verdicts(&placed),
            vec![Placement::Replace("song.flac".into())]
        );
    }

    #[test]
    fn the_same_audio_at_another_size_under_the_same_name_replaces_the_file() {
        let s = Sandbox::new();
        let picked = s.write(&s.outside, "song.flac", 9);
        let on_disk = s.write(&s.library, "song.flac", 4);
        let inspector = FakeInspector::default()
            .with_fingerprint(&picked, "flac:a")
            .with_fingerprint(&on_disk, "flac:a");

        let placed = placements(&s.plan(&[picked]), &s.library, Some(&inspector));

        assert_eq!(
            verdicts(&placed),
            vec![Placement::Replace("song.flac".into())]
        );
    }

    #[test]
    fn a_different_recording_of_another_song_under_the_same_name_takes_the_next_name() {
        let s = Sandbox::new();
        let picked = s.write(&s.outside, "song.flac", 4);
        let on_disk = s.write(&s.library, "song.flac", 4);
        let inspector = FakeInspector::default()
            .with_fingerprint(&picked, "flac:b")
            .with_fingerprint(&on_disk, "flac:a")
            .with_song(&picked, "first-key")
            .with_song(&on_disk, "second-key");

        let placed = placements(&s.plan(&[picked]), &s.library, Some(&inspector));

        assert_eq!(
            verdicts(&placed),
            vec![Placement::Copy("song_1.flac".into())]
        );
    }

    #[test]
    fn without_an_inspector_the_size_rule_still_decides() {
        let s = Sandbox::new();
        let picked = s.write(&s.outside, "song.flac", 4);
        s.write(&s.library, "song.flac", 4);

        let placed = placements(&s.plan(&[picked]), &s.library, None);

        assert_eq!(verdicts(&placed), vec![Placement::AlreadyPresent]);
    }

    #[test]
    fn a_second_newer_version_with_the_same_destination_cannot_replace_the_first() {
        let s = Sandbox::new();
        s.write(&s.library, "song.flac", 4);
        let first = s.write(&s.outside, "a/song.flac", 9);
        let second = s.write(&s.outside, "b/song.flac", 7);
        let inspector = FakeInspector::default()
            .with_fingerprint(&s.library.join("song.flac"), "flac:old")
            .with_fingerprint(&first, "flac:new-one")
            .with_fingerprint(&second, "flac:new-two")
            .with_song(&s.library.join("song.flac"), "song-key")
            .with_song(&first, "song-key")
            .with_song(&second, "song-key");

        let placed = placements(&s.plan(&[first, second]), &s.library, Some(&inspector));

        assert_eq!(
            verdicts(&placed),
            vec![
                Placement::Replace("song.flac".into()),
                Placement::Copy("song_1.flac".into()),
            ]
        );
    }
}
