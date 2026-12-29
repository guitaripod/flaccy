//! `flaccy-server tag`: writes what the server knows about each song into the
//! songs' own files, for every other player to read, and takes it out again.
//!
//! The server never does this by itself. A file that a torrent client shares
//! has to stay as it was downloaded, and only its owner knows which ones do.

use std::collections::{BTreeMap, HashSet};
use std::path::{Component, Path, PathBuf};

use clap::{Args, Subcommand};
use flaccy_library::db::{Db, NamedTag};
use flaccy_library::sound_tags::{self, LeftAlone, SoundTag};
use flaccy_library::{fingerprint, logger};
use flaccy_shared::remote::subsonic_response::ReplayGain;

use crate::admin::say;
use crate::catalog::{Album, Catalog, Song};
use crate::config::Config;
use crate::store::Store;

/// How often a long run says how far it is, in songs.
const SAY_EVERY: usize = 1000;

/// `flaccy-server tag ...`
#[derive(Subcommand, Debug)]
pub enum TagAction {
    /// Say what `tag write` would add, and to how many files. Changes nothing.
    Preview(TagArgs),
    /// Add tempo, key, energy, ReplayGain, year and genre to the files that lack them.
    ///
    /// A tag that is there is never changed. The sound stays the same to the last bit, the file keeps its date, and each change is noted, so `tag undo` can take it out again.
    Write(TagArgs),
    /// Take out every tag `tag write` added, where it still says the same.
    Undo(TagArgs),
}

/// Which files to leave alone.
#[derive(Args, Debug, Default)]
pub struct TagArgs {
    /// A text file with a path on each line, of songs or whole folders to leave alone, in full or from the music folder on.
    ///
    /// A torrent client can no longer share a file whose tags have changed. List the ones it shares here.
    #[arg(long, value_name = "FILE")]
    pub skip_list: Option<PathBuf>,
}

/// What a run came to.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Tagged {
    pub files: usize,
    /// How many files each tag was for.
    pub tags: BTreeMap<String, usize>,
    pub skipped: usize,
    pub complete: usize,
    pub left_alone: BTreeMap<LeftAlone, Vec<String>>,
}

impl Tagged {
    fn note(&mut self, tags: &[NamedTag]) {
        self.files += 1;
        for (name, _) in tags {
            *self.tags.entry(name.clone()).or_default() += 1;
        }
    }

    fn leave(&mut self, reason: LeftAlone, rel_path: &str) {
        self.left_alone.entry(reason).or_default().push(rel_path.to_owned());
    }

    fn describe(&self, deed: &str) -> String {
        let mut lines = vec![format!("{deed} {} files.", self.files)];
        lines.extend(self.tags.iter().map(|(name, count)| format!("  {name}: {count}")));
        if self.complete > 0 {
            lines.push(format!("{} files need nothing.", self.complete));
        }
        if self.skipped > 0 {
            lines.push(format!("{} files are on your list and were left alone.", self.skipped));
        }
        for (reason, paths) in &self.left_alone {
            lines.push(format!("{} files {}, for example {}", paths.len(), reason.reason(), paths[0]));
        }
        lines.join("\n")
    }
}

/// Runs `flaccy-server tag ...`, beside a running server or without one.
pub async fn command(config: &Config, action: TagAction) -> Result<(), String> {
    logger::init(&config.data_dir());
    let config = config.clone();
    let told = tokio::task::spawn_blocking(move || run(&config, &action))
        .await
        .map_err(|error| format!("Tagging stopped unexpectedly: {error}. Run it again; what is done stays done."))??;
    say(&told);
    Ok(())
}

fn run(config: &Config, action: &TagAction) -> Result<String, String> {
    let db = Db::open(&config.database_path()).map_err(|error| format!("Could not open the library database: {error}."))?;
    let root = &config.music_folder;
    match action {
        TagAction::Preview(args) => {
            let catalog = Catalog::build(&db, &Store::open(&config.database_path())?, root);
            let tagged = write(&db, &catalog, root, &SkipList::read(args, root)?, false)?;
            Ok(format!("{}\nNothing was changed; `flaccy-server tag write` does it.", tagged.describe("Tags are missing in")))
        }
        TagAction::Write(args) => {
            let catalog = Catalog::build(&db, &Store::open(&config.database_path())?, root);
            let tagged = write(&db, &catalog, root, &SkipList::read(args, root)?, true)?;
            Ok(tagged.describe("Added tags to"))
        }
        TagAction::Undo(args) => Ok(undo(&db, root, &SkipList::read(args, root)?)?.describe("Took the added tags out of")),
    }
}

/// Adds to every song's file what it lacks, or only counts that.
pub fn write(db: &Db, catalog: &Catalog, root: &Path, skip: &SkipList, for_real: bool) -> Result<Tagged, String> {
    let mut tagged = Tagged::default();
    for (index, song) in catalog.songs_in_order().enumerate() {
        if index > 0 && index % SAY_EVERY == 0 {
            eprintln!("{index} of {} songs", catalog.song_count());
        }
        let rel_path = &song.row.rel_path;
        if skip.holds(rel_path) {
            tagged.skipped += 1;
            continue;
        }
        let path = root.join(rel_path);
        let missing = match sound_tags::missing(&path, &wanted(catalog, song)) {
            Ok(missing) if missing.is_empty() => {
                tagged.complete += 1;
                continue;
            }
            Ok(missing) => missing,
            Err(reason) => {
                tagged.leave(reason, rel_path);
                continue;
            }
        };
        if for_real {
            if let Err(reason) = add(db, rel_path, &path, &missing)? {
                tagged.leave(reason, rel_path);
                continue;
            }
        }
        tagged.note(&missing);
    }
    Ok(tagged)
}

/// Adds tags to one file, noted first so that a run that is cut short can still be undone.
fn add(db: &Db, rel_path: &str, path: &Path, tags: &[NamedTag]) -> Result<Result<(), LeftAlone>, String> {
    let keep = |error| format!("Could not note a change in the library database: {error}. Nothing was written to {rel_path}.");
    let earlier = db.tags_added_to(rel_path).map_err(keep)?;
    db.note_added_tags(rel_path, tags).map_err(keep)?;
    let added = following(db, rel_path, path, || sound_tags::add(path, tags));
    if added.is_err() {
        db.forget_added_tags(rel_path).and_then(|()| db.note_added_tags(rel_path, &earlier)).map_err(keep)?;
    }
    Ok(added)
}

/// Takes every added tag out of its file again.
pub fn undo(db: &Db, root: &Path, skip: &SkipList) -> Result<Tagged, String> {
    let failed = |error| format!("Could not read or change the library database: {error}.");
    let mut tagged = Tagged::default();
    for (rel_path, tags) in db.added_tags().map_err(failed)? {
        if skip.holds(&rel_path) {
            tagged.skipped += 1;
            continue;
        }
        let path = root.join(&rel_path);
        match following(db, &rel_path, &path, || sound_tags::take_back(&path, &tags)) {
            Ok(()) => {
                db.forget_added_tags(&rel_path).map_err(failed)?;
                tagged.note(&tags);
            }
            Err(reason) => tagged.leave(reason, &rel_path),
        }
    }
    Ok(tagged)
}

/// Changes a file's tags and files its measurements under its new size.
fn following(db: &Db, rel_path: &str, path: &Path, change: impl FnOnce() -> Result<(), LeftAlone>) -> Result<(), LeftAlone> {
    let size = || fingerprint::signature(path).map(|signature| signature.size);
    let before = size();
    change()?;
    if let (Some(before), Some(after)) = (before, size()) {
        if before != after {
            if let Err(error) = db.follow_retagged_file(rel_path, before, after) {
                logger::warn("tag", &format!("{rel_path} will be measured again: {error}"));
            }
        }
    }
    Ok(())
}

/// Everything the server knows that a file can say.
fn wanted(catalog: &Catalog, song: &Song) -> Vec<(SoundTag, String)> {
    let sound = catalog.sound(song.row.id);
    let gain = catalog.loudness(song.row.id).and_then(|(lufs, peak)| ReplayGain::of_track(Some(lufs), peak));
    let album = catalog.album(&song.album_id);
    let genre = |album: &Album| {
        let names: Vec<&str> = album.genres.iter().map(|genre| genre.name.as_str()).collect();
        (!names.is_empty()).then(|| names.join("; "))
    };
    let all = [
        (SoundTag::Tempo, sound.and_then(|sound| sound.tempo).map(|tempo| format!("{tempo:.0}"))),
        (SoundTag::Key, sound.and_then(|sound| sound.key.clone())),
        (SoundTag::Energy, sound.and_then(|sound| sound.energy).map(|energy| energy.to_string())),
        (SoundTag::Gain, gain.as_ref().and_then(|gain| gain.track_gain).map(|gain| format!("{gain:.2} dB"))),
        (SoundTag::Peak, gain.as_ref().and_then(|gain| gain.track_peak).map(|peak| format!("{peak:.6}"))),
        (SoundTag::Year, album.and_then(|album| album.year).map(|year| year.to_string())),
        (SoundTag::Genre, album.and_then(genre)),
    ];
    all.into_iter().filter_map(|(tag, value)| value.map(|value| (tag, value))).collect()
}

/// Songs and folders that are to be left alone, from the music folder on.
#[derive(Clone, Debug, Default)]
pub struct SkipList(HashSet<PathBuf>);

impl SkipList {
    fn read(args: &TagArgs, root: &Path) -> Result<Self, String> {
        let Some(file) = &args.skip_list else {
            return Ok(Self::default());
        };
        let text = std::fs::read_to_string(file).map_err(|error| format!("Could not read {}: {error}. Nothing was changed.", file.display()))?;
        Self::parse(&text, root)
    }

    /// Reads a path a line. A path outside the music folder is a mistake somebody should hear of before files change.
    pub fn parse(text: &str, root: &Path) -> Result<Self, String> {
        let real_root = root.canonicalize().unwrap_or_else(|_| root.to_path_buf());
        let inside = |line: &str| {
            let path = Path::new(line);
            if path.is_relative() {
                return Some(path.to_path_buf());
            }
            path.strip_prefix(root).or_else(|_| path.strip_prefix(&real_root)).ok().map(Path::to_path_buf)
        };
        let lines = text.lines().map(|line| line.trim_end_matches('\r')).filter(|line| !line.trim().is_empty());
        lines
            .map(|line| {
                let path = inside(line).ok_or_else(|| format!("{line} is not in the music folder {}. Nothing was changed.", root.display()))?;
                Ok(path.components().filter(|part| !matches!(part, Component::CurDir)).collect())
            })
            .collect::<Result<_, _>>()
            .map(Self)
    }

    fn holds(&self, rel_path: &str) -> bool {
        !self.0.is_empty() && Path::new(rel_path).ancestors().any(|path| self.0.contains(path))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_skip_list_holds_songs_and_folders_in_full_or_from_the_music_folder_on() {
        let list = SkipList::parse("/music/Shared Album\n\nLoose/01 One.flac\r\n./Other/\n", Path::new("/music")).unwrap();
        for held in ["Shared Album/CD1/01.flac", "Shared Album/02.mp3", "Loose/01 One.flac", "Other/1.flac"] {
            assert!(list.holds(held), "{held}");
        }
        for free in ["Shared Album 2/01.flac", "Loose/02 Two.flac", "01 One.flac"] {
            assert!(!list.holds(free), "{free}");
        }
        assert!(SkipList::parse("/elsewhere/Album", Path::new("/music")).is_err());
        assert!(!SkipList::default().holds("Any/1.flac"));
        assert!(SkipList::parse("/music", Path::new("/music")).unwrap().holds("Any/1.flac"));
    }
}
