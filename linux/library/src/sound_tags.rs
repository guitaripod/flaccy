//! What is known about a song, written into its own file for every other player
//! to read: tempo, key, energy, ReplayGain, and a year and genre where the file
//! has none. A tag that is there is never touched. FLAC and MP3 files take
//! them; every other format is told apart by all of its bytes, so a new tag
//! would make Flaccy take the file for another recording.

use crate::db::NamedTag;
use crate::fingerprint;
use crate::id3_frames::{self, Id3Error, TextFrame};
use crate::sound_analysis::MusicalKey;
use flaccy_shared::flac_tag::{self, FlacTagError};
use lofty::config::ParseOptions;
use lofty::file::{TaggedFile, TaggedFileExt};
use lofty::probe::Probe;
use lofty::tag::{ItemKey, TagItem};
use std::fs::{File, FileTimes};
use std::path::Path;

/// A tag Flaccy Server may add, by the name Vorbis comments give it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SoundTag {
    Tempo,
    Key,
    Energy,
    Gain,
    Peak,
    Year,
    Genre,
}

impl SoundTag {
    pub const ALL: [SoundTag; 7] =
        [Self::Tempo, Self::Key, Self::Energy, Self::Gain, Self::Peak, Self::Year, Self::Genre];

    pub fn name(self) -> &'static str {
        match self {
            Self::Tempo => "BPM",
            Self::Key => "INITIALKEY",
            Self::Energy => "ENERGYLEVEL",
            Self::Gain => "REPLAYGAIN_TRACK_GAIN",
            Self::Peak => "REPLAYGAIN_TRACK_PEAK",
            Self::Year => "DATE",
            Self::Genre => "GENRE",
        }
    }

    fn named(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|tag| tag.name() == name)
    }

    fn frame(self) -> TextFrame<'static> {
        match self {
            Self::Tempo => TextFrame::Known(*b"TBPM"),
            Self::Key => TextFrame::Known(*b"TKEY"),
            Self::Year => TextFrame::Year,
            Self::Genre => TextFrame::Known(*b"TCON"),
            Self::Energy | Self::Gain | Self::Peak => TextFrame::Named(self.name()),
        }
    }

    /// Whether a tag of a file says what this one would.
    fn is_said_by(self, key: &ItemKey) -> bool {
        match key {
            ItemKey::Bpm | ItemKey::IntegerBpm => self == Self::Tempo,
            ItemKey::InitialKey => self == Self::Key,
            ItemKey::ReplayGainTrackGain | ItemKey::ReplayGainTrackPeak => matches!(self, Self::Gain | Self::Peak),
            ItemKey::RecordingDate | ItemKey::Year | ItemKey::OriginalReleaseDate | ItemKey::ReleaseDate => self == Self::Year,
            ItemKey::Genre => self == Self::Genre,
            ItemKey::Unknown(name) => match name.to_ascii_uppercase().as_str() {
                "TEMPO" => self == Self::Tempo,
                "ENERGYLEVEL" => self == Self::Energy,
                _ => false,
            },
            _ => false,
        }
    }
}

/// Why a file was left alone.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum LeftAlone {
    OtherFormat,
    Shared,
    Unreadable,
    UnusualTags,
    Unwritable,
    SoundChanged,
}

impl LeftAlone {
    pub fn reason(self) -> &'static str {
        match self {
            Self::OtherFormat => "are neither FLAC nor MP3",
            Self::Shared => "share their data with another file (hard links)",
            Self::Unreadable => "could not be read",
            Self::UnusualTags => "have tags of a kind that is not safe to change, such as an ID3 tag in front of a FLAC",
            Self::Unwritable => "could not be written",
            Self::SoundChanged => "would not have sounded the same, so they were put back",
        }
    }
}

impl From<FlacTagError> for LeftAlone {
    fn from(error: FlacTagError) -> Self {
        match error {
            FlacTagError::NotFlac | FlacTagError::Malformed => Self::UnusualTags,
            FlacTagError::Unreadable => Self::Unreadable,
            FlacTagError::Unwritable => Self::Unwritable,
        }
    }
}

impl From<Id3Error> for LeftAlone {
    fn from(error: Id3Error) -> Self {
        match error {
            Id3Error::Unsupported => Self::UnusualTags,
            Id3Error::Unreadable => Self::Unreadable,
            Id3Error::Unwritable => Self::Unwritable,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Format {
    Flac,
    Mp3,
}

/// The tempo and key somebody wrote into the file at `path`. Tags in `ours` are
/// not somebody's.
pub fn stated(path: &Path, ours: &[NamedTag]) -> (Option<f64>, Option<MusicalKey>) {
    let Some(tagged) = read(path) else {
        return (None, None);
    };
    let said = |tag: SoundTag| {
        let text = fields(&tagged).find(|item| tag.is_said_by(item.key()))?.value().text()?.trim().to_owned();
        let is_ours = ours.iter().any(|(name, value)| name == tag.name() && *value == text);
        (!is_ours).then_some(text)
    };
    let tempo = said(SoundTag::Tempo).and_then(|text| text.replace(',', ".").parse().ok());
    (tempo.filter(|tempo| (20.0..=400.0).contains(tempo)), said(SoundTag::Key).and_then(|text| MusicalKey::parse(&text)))
}

/// The tags of `wanted` the file at `path` lacks, which [`add`] would put in.
pub fn missing(path: &Path, wanted: &[(SoundTag, String)]) -> Result<Vec<NamedTag>, LeftAlone> {
    check(path, format(path)?)?;
    let tagged = read(path).ok_or(LeftAlone::Unreadable)?;
    let is_said = |tag: SoundTag| fields(&tagged).any(|item| tag.is_said_by(item.key()));
    let lacking = wanted.iter().filter(|(tag, _)| !is_said(*tag));
    Ok(lacking.map(|(tag, value)| (tag.name().to_owned(), value.clone())).collect())
}

/// Adds tags to the file at `path`, whose sound and date stay as they were.
pub fn add(path: &Path, tags: &[NamedTag]) -> Result<(), LeftAlone> {
    change(path, tags, Change::Add)
}

/// Takes tags out of the file at `path` again, each only where it still says
/// what was added.
pub fn take_back(path: &Path, tags: &[NamedTag]) -> Result<(), LeftAlone> {
    change(path, tags, Change::TakeBack)
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Change {
    Add,
    TakeBack,
}

impl Change {
    fn opposite(self) -> Self {
        match self {
            Self::Add => Self::TakeBack,
            Self::TakeBack => Self::Add,
        }
    }
}

/// Makes one change, then listens whether the file is still the same recording, and undoes the change if it is not.
fn change(path: &Path, tags: &[NamedTag], change: Change) -> Result<(), LeftAlone> {
    let format = format(path)?;
    let facts = path.metadata().map_err(|_| LeftAlone::Unreadable)?;
    let sound = fingerprint::fingerprint(path).ok_or(LeftAlone::Unreadable)?;
    write(path, format, tags, change)?;
    if fingerprint::fingerprint(path).as_deref() != Some(&sound) {
        write(path, format, tags, change.opposite())?;
        return Err(LeftAlone::SoundChanged);
    }
    if let (Ok(modified), Ok(file)) = (facts.modified(), File::options().append(true).open(path)) {
        let _ = file.set_times(FileTimes::new().set_modified(modified));
    }
    Ok(())
}

fn write(path: &Path, format: Format, tags: &[NamedTag], change: Change) -> Result<(), LeftAlone> {
    match format {
        Format::Flac => {
            let comments: Vec<(&str, &str)> = tags.iter().map(|(name, value)| (name.as_str(), value.as_str())).collect();
            let written = match change {
                Change::Add => flac_tag::append(path, &comments),
                Change::TakeBack => flac_tag::take_back(path, &comments),
            };
            written.map_err(LeftAlone::from)
        }
        Format::Mp3 => {
            let frames: Vec<(TextFrame<'_>, &str)> =
                tags.iter().filter_map(|(name, value)| Some((SoundTag::named(name)?.frame(), value.as_str()))).collect();
            let written = match change {
                Change::Add => id3_frames::append(path, &frames),
                Change::TakeBack => id3_frames::take_back(path, &frames),
            };
            written.map_err(LeftAlone::from)
        }
    }
}

/// Whether the tags the file has can be added to.
fn check(path: &Path, format: Format) -> Result<(), LeftAlone> {
    match format {
        Format::Flac => flac_tag::check(path)?,
        Format::Mp3 => id3_frames::check(path)?,
    }
    Ok(())
}

/// What kind of file it is, for one that may be written.
fn format(path: &Path) -> Result<Format, LeftAlone> {
    let extension = path.extension().and_then(|text| text.to_str()).unwrap_or_default().to_ascii_lowercase();
    let format = match extension.as_str() {
        "flac" => Format::Flac,
        "mp3" => Format::Mp3,
        _ => return Err(LeftAlone::OtherFormat),
    };
    let facts = path.metadata().map_err(|_| LeftAlone::Unreadable)?;
    if is_shared(&facts) {
        return Err(LeftAlone::Shared);
    }
    Ok(format)
}

#[cfg(unix)]
fn is_shared(facts: &std::fs::Metadata) -> bool {
    std::os::unix::fs::MetadataExt::nlink(facts) > 1
}

#[cfg(not(unix))]
fn is_shared(_facts: &std::fs::Metadata) -> bool {
    false
}

fn read(path: &Path) -> Option<TaggedFile> {
    let options = ParseOptions::new().read_properties(false).read_cover_art(false);
    Probe::open(path).ok()?.options(options).read().ok()
}

fn fields(tagged: &TaggedFile) -> impl Iterator<Item = &TagItem> {
    let says_something = |item: &&TagItem| item.value().text().is_some_and(|text| !text.trim().is_empty());
    tagged.tags().iter().flat_map(|tag| tag.items()).filter(says_something)
}
