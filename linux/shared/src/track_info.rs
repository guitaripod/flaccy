//! Get Info: the song details a person sets by hand, the rules a typed value
//! passes before it reaches the library, and the dialog's state.
//!
//! Mirrors `TrackInfoEdit.swift` and `TrackInfoForm.swift` in
//! `Core/FlaccyCore/Sources/FlaccyCore/Library`; the tests assert the same cases.

use crate::song_times::{self, SongTimes};

/// A set of the details Get Info edits. The bits are stored in the database
/// (`trackEdits.fields`) and read by its trigger, so they never change meaning.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct Field(pub i64);

impl Field {
    pub const NONE: Field = Field(0);
    pub const TITLE: Field = Field(1);
    pub const ARTIST: Field = Field(2);
    pub const ALBUM_TITLE: Field = Field(4);
    pub const ALBUM_ARTIST: Field = Field(8);
    pub const TRACK_NUMBER: Field = Field(16);
    pub const DISC_NUMBER: Field = Field(32);
    pub const ALL: Field = Field(63);

    /// Every single field, in the order the dialog shows them.
    pub const EACH: [Field; 6] = [
        Field::TITLE,
        Field::ARTIST,
        Field::ALBUM_TITLE,
        Field::ALBUM_ARTIST,
        Field::TRACK_NUMBER,
        Field::DISC_NUMBER,
    ];

    pub fn contains(self, other: Field) -> bool {
        other.0 != 0 && self.0 & other.0 == other.0
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }

    pub fn union(self, other: Field) -> Field {
        Field(self.0 | other.0)
    }

    pub fn intersection(self, other: Field) -> Field {
        Field(self.0 & other.0)
    }

    pub fn insert(&mut self, other: Field) {
        self.0 |= other.0;
    }
}

/// One song's details as Get Info shows them. `album_artist` None files the
/// song under its own artist; `track_number` 0 is no place on the release;
/// `disc_number` None leaves the disc to the folder the file sits in.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Values {
    pub title: String,
    pub artist: String,
    pub album_title: String,
    pub album_artist: Option<String>,
    pub track_number: i64,
    pub disc_number: Option<i64>,
}

/// What a Get Info dialog changes: the fields it sets and their values. A
/// field outside `fields` is left as each song has it, which is how one dialog
/// edits a whole album without flattening every title.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Edit {
    pub fields: Field,
    pub values: Values,
}

impl Edit {
    pub fn is_empty(&self) -> bool {
        self.fields.is_empty()
    }

    /// The fields where `edited` differs from `original`, carrying the edited values.
    pub fn between(original: &Values, edited: &Values) -> Edit {
        let mut fields = Field::NONE;
        if original.title != edited.title {
            fields.insert(Field::TITLE);
        }
        if original.artist != edited.artist {
            fields.insert(Field::ARTIST);
        }
        if original.album_title != edited.album_title {
            fields.insert(Field::ALBUM_TITLE);
        }
        if original.album_artist != edited.album_artist {
            fields.insert(Field::ALBUM_ARTIST);
        }
        if original.track_number != edited.track_number {
            fields.insert(Field::TRACK_NUMBER);
        }
        if original.disc_number != edited.disc_number {
            fields.insert(Field::DISC_NUMBER);
        }
        Edit {
            fields,
            values: edited.clone(),
        }
    }

    /// `values` with this edit's fields laid over it.
    pub fn applied_to(&self, values: &Values) -> Values {
        let mut result = values.clone();
        if self.fields.contains(Field::TITLE) {
            result.title = self.values.title.clone();
        }
        if self.fields.contains(Field::ARTIST) {
            result.artist = self.values.artist.clone();
        }
        if self.fields.contains(Field::ALBUM_TITLE) {
            result.album_title = self.values.album_title.clone();
        }
        if self.fields.contains(Field::ALBUM_ARTIST) {
            result.album_artist = self.values.album_artist.clone();
        }
        if self.fields.contains(Field::TRACK_NUMBER) {
            result.track_number = self.values.track_number;
        }
        if self.fields.contains(Field::DISC_NUMBER) {
            result.disc_number = self.values.disc_number;
        }
        result
    }
}

/// The longest text a field keeps, in Unicode scalars; a pasted page is cut
/// here rather than stored whole.
pub const MAX_TEXT_LENGTH: usize = 500;
pub const MAX_NUMBER: i64 = 999;

/// What a number field holds once typed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Number {
    None,
    Value(i64),
    Invalid,
}

/// What a year field holds once typed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum YearEntry {
    None,
    Value(String),
    Invalid,
}

/// Typed text as the library stores it: whitespace and control characters
/// become spaces, runs of spaces fold into one, the ends are trimmed and the
/// result stops at `MAX_TEXT_LENGTH` Unicode scalars. Format characters such
/// as the joiner inside 👨‍👩‍👧 are text and stay.
pub fn cleaned_text(raw: &str) -> String {
    let mut text = String::with_capacity(raw.len());
    let mut length = 0;
    let mut pending_space = false;
    for ch in raw.chars() {
        if ch.is_whitespace() || ch.is_control() {
            pending_space = length > 0;
            continue;
        }
        let needed = if pending_space { 2 } else { 1 };
        if length + needed > MAX_TEXT_LENGTH {
            break;
        }
        if pending_space {
            text.push(' ');
        }
        text.push(ch);
        length += needed;
        pending_space = false;
    }
    text
}

/// A track or disc number field: empty is none, `7` or `7/12` is 7, anything
/// else, zero or above `MAX_NUMBER` is invalid. Decimal digits of any script
/// count, so «٧» is 7; a Roman numeral or a fraction does not.
pub fn number_from_text(raw: &str) -> Number {
    let text = cleaned_text(raw);
    if text.is_empty() {
        return Number::None;
    }
    let position = text.split('/').next().unwrap_or("").trim();
    match decimal_value(position) {
        Some(value) if (1..=MAX_NUMBER).contains(&value) => Number::Value(value),
        _ => Number::Invalid,
    }
}

/// The text a number field shows for a stored number: blank for none.
pub fn number_text(value: Option<i64>) -> String {
    match value {
        Some(value) if value > 0 => value.to_string(),
        _ => String::new(),
    }
}

/// The release year an album field holds: empty is none, a year from 1000 to
/// 2999 is kept, a date that starts with one (`1977-05-25`) keeps its year,
/// anything else is invalid.
pub fn year_from_text(raw: &str) -> YearEntry {
    let text = cleaned_text(raw);
    if text.is_empty() {
        return YearEntry::None;
    }
    let digits: String = text.chars().take(4).collect();
    let rest: String = text.chars().skip(4).collect();
    if digits.chars().count() != 4 || !(rest.is_empty() || rest.starts_with(['-', '/', '.'])) {
        return YearEntry::Invalid;
    }
    match decimal_value(&digits) {
        Some(value) if (1000..=2999).contains(&value) => YearEntry::Value(value.to_string()),
        _ => YearEntry::Invalid,
    }
}

/// The one value every item shares, or None when they differ, which a dialog
/// shows as «Mixed».
pub fn shared<T: PartialEq + Clone>(values: &[T]) -> Option<T> {
    let first = values.first()?;
    values.iter().all(|value| value == first).then(|| first.clone())
}

/// The first code point of every run of ten Unicode decimal digits (general
/// category Nd), so a digit of any script reads as its value the way Swift's
/// `Unicode.Scalar.Properties.numericType == .decimal` does. From Unicode 16.
const DECIMAL_ZEROS: [u32; 76] = [
    0x30, 0x660, 0x6F0, 0x7C0, 0x966, 0x9E6, 0xA66, 0xAE6, 0xB66, 0xBE6, 0xC66, 0xCE6, 0xD66,
    0xDE6, 0xE50, 0xED0, 0xF20, 0x1040, 0x1090, 0x17E0, 0x1810, 0x1946, 0x19D0, 0x1A80, 0x1A90,
    0x1B50, 0x1BB0, 0x1C40, 0x1C50, 0xA620, 0xA8D0, 0xA900, 0xA9D0, 0xA9F0, 0xAA50, 0xABF0,
    0xFF10, 0x104A0, 0x10D30, 0x10D40, 0x11066, 0x110F0, 0x11136, 0x111D0, 0x112F0, 0x11450,
    0x114D0, 0x11650, 0x116C0, 0x116D0, 0x116DA, 0x11730, 0x118E0, 0x11950, 0x11BF0, 0x11C50,
    0x11D50, 0x11DA0, 0x11F50, 0x16130, 0x16A60, 0x16AC0, 0x16B50, 0x16D70, 0x1CCF0, 0x1D7CE,
    0x1D7D8, 0x1D7E2, 0x1D7EC, 0x1D7F6, 0x1E140, 0x1E2F0, 0x1E4F0, 0x1E5F1, 0x1E950, 0x1FBF0,
];

/// The value of one decimal digit of any script, or None for any other sign.
pub(crate) fn decimal_digit(ch: char) -> Option<i64> {
    let code = ch as u32;
    DECIMAL_ZEROS
        .iter()
        .find(|zero| (**zero..**zero + 10).contains(&code))
        .map(|zero| i64::from(code - zero))
}

/// The number a run of decimal digits spells, in any script, or None when it
/// is empty, holds anything else or runs past six digits.
pub(crate) fn decimal_value(text: &str) -> Option<i64> {
    if text.is_empty() || text.chars().count() > 6 {
        return None;
    }
    text.chars()
        .try_fold(0_i64, |value, ch| Some(value * 10 + decimal_digit(ch)?))
}

/// The first reason a Get Info dialog cannot be saved.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Problem {
    MissingTitle,
    MissingArtist,
    MissingAlbum,
    BadTrackNumber,
    BadDiscNumber,
    BadYear,
    BadStart,
    BadStop,
    StartPastEnd,
    StopPastEnd,
    TooShort,
}

impl Problem {
    /// Whether the problem belongs to the start and stop fields rather than the song's details.
    pub fn is_times(self) -> bool {
        matches!(
            self,
            Problem::BadStart | Problem::BadStop | Problem::StartPastEnd | Problem::StopPastEnd | Problem::TooShort
        )
    }
}

/// The Get Info dialog's state: the text in each field, which fields the
/// person has touched, what stops a save and the edit a save applies. One song
/// shows every field; several songs (an album, a selection) hide the title and
/// track number, show a value they share and leave a field they differ in
/// blank as «Mixed», and change only the fields the person typed in. One song
/// also shows where it starts and stops playing.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Form {
    songs: Vec<Values>,
    original_year: Option<String>,
    original_genre: Option<String>,
    title: String,
    artist: String,
    album_title: String,
    album_artist: String,
    track_number: String,
    disc_number: String,
    year: String,
    genre: String,
    touched: Field,
    year_touched: bool,
    genre_touched: bool,
    original_times: SongTimes,
    duration_ms: i64,
    start_time: String,
    stop_time: String,
    times_touched: bool,
}

impl Form {
    pub fn new(songs: Vec<Values>, year: Option<&str>, genre: Option<&str>) -> Form {
        let pick = |values: Vec<String>| shared(&values).unwrap_or_default();
        let original_year = year.filter(|year| !year.is_empty()).map(str::to_owned);
        let original_genre = genre.filter(|genre| !genre.is_empty()).map(str::to_owned);
        Form {
            title: pick(songs.iter().map(|song| song.title.clone()).collect()),
            artist: pick(songs.iter().map(|song| song.artist.clone()).collect()),
            album_title: pick(songs.iter().map(|song| song.album_title.clone()).collect()),
            album_artist: shared(&songs.iter().map(|song| song.album_artist.clone()).collect::<Vec<_>>())
                .flatten()
                .unwrap_or_default(),
            track_number: number_text(shared(
                &songs.iter().map(|song| song.track_number).collect::<Vec<_>>(),
            )),
            disc_number: number_text(
                shared(&songs.iter().map(|song| song.disc_number).collect::<Vec<_>>()).flatten(),
            ),
            year: original_year.clone().unwrap_or_default(),
            genre: original_genre.clone().unwrap_or_default(),
            songs,
            original_year,
            original_genre,
            touched: Field::NONE,
            year_touched: false,
            genre_touched: false,
            original_times: SongTimes::default(),
            duration_ms: 0,
            start_time: String::new(),
            stop_time: String::new(),
            times_touched: false,
        }
    }

    /// The form with a song's start and stop times and its length in
    /// milliseconds (0 when unknown), which the times must fall inside.
    pub fn with_times(mut self, times: SongTimes, duration_ms: i64) -> Form {
        self.original_times = times;
        self.duration_ms = duration_ms;
        self.start_time = if times.start_ms > 0 { SongTimes::label(times.start_ms) } else { String::new() };
        self.stop_time = times.stop_ms.map(SongTimes::label).unwrap_or_default();
        self
    }

    pub fn duration_ms(&self) -> i64 {
        self.duration_ms
    }

    pub fn start_time(&self) -> &str {
        &self.start_time
    }

    pub fn stop_time(&self) -> &str {
        &self.stop_time
    }

    pub fn set_start_time(&mut self, text: &str) {
        self.start_time = text.to_owned();
        self.times_touched = true;
    }

    pub fn set_stop_time(&mut self, text: &str) {
        self.stop_time = text.to_owned();
        self.times_touched = true;
    }

    /// The times the two fields hold: an empty start plays from the beginning
    /// and an empty stop, or one at the song's very end, plays to the end.
    fn typed_times(&self) -> Result<SongTimes, Problem> {
        let start = if cleaned_text(&self.start_time).is_empty() {
            0
        } else {
            SongTimes::parse(&self.start_time).ok_or(Problem::BadStart)?
        };
        let mut stop = if cleaned_text(&self.stop_time).is_empty() {
            None
        } else {
            Some(SongTimes::parse(&self.stop_time).ok_or(Problem::BadStop)?)
        };
        if self.duration_ms > 0 {
            if stop.is_some_and(|typed| typed > self.duration_ms + 999) {
                return Err(Problem::StopPastEnd);
            }
            if stop.is_some_and(|typed| typed >= self.duration_ms) {
                stop = None;
            }
            if start >= self.duration_ms {
                return Err(Problem::StartPastEnd);
            }
        }
        let times = SongTimes::new(start, stop);
        let end = stop.unwrap_or(self.duration_ms);
        if (end != 0 && end - start < song_times::MINIMUM_LENGTH_MS) || !times.is_valid() {
            return Err(Problem::TooShort);
        }
        Ok(times)
    }

    /// Where a save makes the song start and stop; `None` when that stays as it was.
    pub fn times_change(&self) -> Option<SongTimes> {
        if !self.is_single_song() || !self.times_touched {
            return None;
        }
        self.typed_times().ok().filter(|times| *times != self.original_times)
    }

    pub fn songs(&self) -> &[Values] {
        &self.songs
    }

    pub fn is_single_song(&self) -> bool {
        self.songs.len() == 1
    }

    pub fn touched(&self) -> Field {
        self.touched
    }

    /// The text a field shows now.
    pub fn text(&self, field: Field) -> &str {
        match field {
            Field::TITLE => &self.title,
            Field::ARTIST => &self.artist,
            Field::ALBUM_TITLE => &self.album_title,
            Field::ALBUM_ARTIST => &self.album_artist,
            Field::TRACK_NUMBER => &self.track_number,
            Field::DISC_NUMBER => &self.disc_number,
            _ => "",
        }
    }

    /// Takes what the person typed into a field.
    pub fn set(&mut self, field: Field, text: &str) {
        let slot = match field {
            Field::TITLE => &mut self.title,
            Field::ARTIST => &mut self.artist,
            Field::ALBUM_TITLE => &mut self.album_title,
            Field::ALBUM_ARTIST => &mut self.album_artist,
            Field::TRACK_NUMBER => &mut self.track_number,
            Field::DISC_NUMBER => &mut self.disc_number,
            _ => return,
        };
        *slot = text.to_owned();
        self.touched.insert(field);
    }

    pub fn year(&self) -> &str {
        &self.year
    }

    pub fn genre(&self) -> &str {
        &self.genre
    }

    pub fn set_year(&mut self, text: &str) {
        self.year = text.to_owned();
        self.year_touched = true;
    }

    pub fn set_genre(&mut self, text: &str) {
        self.genre = text.to_owned();
        self.genre_touched = true;
    }

    /// The fields this dialog shows: a title and track number belong to one song only.
    pub fn shown_fields(&self) -> Field {
        if self.is_single_song() {
            Field::ALL
        } else {
            Field::ARTIST
                .union(Field::ALBUM_TITLE)
                .union(Field::ALBUM_ARTIST)
                .union(Field::DISC_NUMBER)
        }
    }

    /// Whether the songs disagree on a field, so its blank stands for «Mixed» and not for «none».
    pub fn is_mixed(&self, field: Field) -> bool {
        let songs = &self.songs;
        match field {
            Field::TITLE => shared(&songs.iter().map(|s| &s.title).collect::<Vec<_>>()).is_none(),
            Field::ARTIST => shared(&songs.iter().map(|s| &s.artist).collect::<Vec<_>>()).is_none(),
            Field::ALBUM_TITLE => {
                shared(&songs.iter().map(|s| &s.album_title).collect::<Vec<_>>()).is_none()
            }
            Field::ALBUM_ARTIST => {
                shared(&songs.iter().map(|s| &s.album_artist).collect::<Vec<_>>()).is_none()
            }
            Field::TRACK_NUMBER => {
                shared(&songs.iter().map(|s| s.track_number).collect::<Vec<_>>()).is_none()
            }
            Field::DISC_NUMBER => {
                shared(&songs.iter().map(|s| s.disc_number).collect::<Vec<_>>()).is_none()
            }
            _ => false,
        }
    }

    /// Whether any field the dialog shows stands for values the songs disagree on.
    pub fn has_mixed_field(&self) -> bool {
        Field::EACH
            .iter()
            .any(|field| self.shown_fields().contains(*field) && self.is_mixed(*field))
    }

    /// The first reason the dialog cannot be saved, in the order the fields appear.
    pub fn problem(&self) -> Option<Problem> {
        let fields = self.touched.intersection(self.shown_fields());
        if fields.contains(Field::TITLE) && cleaned_text(&self.title).is_empty() {
            return Some(Problem::MissingTitle);
        }
        if fields.contains(Field::ARTIST) && cleaned_text(&self.artist).is_empty() {
            return Some(Problem::MissingArtist);
        }
        if fields.contains(Field::ALBUM_TITLE)
            && !self.is_single_song()
            && cleaned_text(&self.album_title).is_empty()
        {
            return Some(Problem::MissingAlbum);
        }
        if fields.contains(Field::TRACK_NUMBER) && number_from_text(&self.track_number) == Number::Invalid {
            return Some(Problem::BadTrackNumber);
        }
        if fields.contains(Field::DISC_NUMBER) && number_from_text(&self.disc_number) == Number::Invalid {
            return Some(Problem::BadDiscNumber);
        }
        if self.year_touched && year_from_text(&self.year) == YearEntry::Invalid {
            return Some(Problem::BadYear);
        }
        if self.is_single_song() && self.times_touched {
            if let Err(problem) = self.typed_times() {
                return Some(problem);
            }
        }
        None
    }

    /// The song fields a save writes: the touched ones whose value differs from at least one song's.
    pub fn edit(&self) -> Edit {
        let values = Values {
            title: cleaned_text(&self.title),
            artist: cleaned_text(&self.artist),
            album_title: cleaned_text(&self.album_title),
            album_artist: optional_text(&self.album_artist),
            track_number: number_value(&self.track_number).unwrap_or(0),
            disc_number: number_value(&self.disc_number),
        };
        let mut fields = Field::NONE;
        for song in &self.songs {
            fields.insert(Edit::between(song, &values).fields);
        }
        Edit {
            fields: fields.intersection(self.touched).intersection(self.shown_fields()),
            values,
        }
    }

    /// The album year a save writes: `Some(None)` clears it, None leaves it.
    pub fn year_change(&self) -> Option<Option<String>> {
        if !self.year_touched {
            return None;
        }
        let value = match year_from_text(&self.year) {
            YearEntry::Invalid => return None,
            YearEntry::None => None,
            YearEntry::Value(year) => Some(year),
        };
        (value != self.original_year).then_some(value)
    }

    /// The album genre a save writes: `Some(None)` clears it, None leaves it.
    pub fn genre_change(&self) -> Option<Option<String>> {
        if !self.genre_touched {
            return None;
        }
        let value = optional_text(&self.genre);
        (value != self.original_genre).then_some(value)
    }

    /// Whether saving would change anything.
    pub fn has_changes(&self) -> bool {
        !self.edit().is_empty()
            || self.year_change().is_some()
            || self.genre_change().is_some()
            || self.times_change().is_some()
    }

    pub fn can_save(&self) -> bool {
        self.has_changes() && self.problem().is_none()
    }
}

fn optional_text(raw: &str) -> Option<String> {
    Some(cleaned_text(raw)).filter(|text| !text.is_empty())
}

fn number_value(raw: &str) -> Option<i64> {
    match number_from_text(raw) {
        Number::Value(value) => Some(value),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn song() -> Values {
        Values {
            title: "Intro".into(),
            artist: "M83".into(),
            album_title: "Hurry Up, We're Dreaming".into(),
            album_artist: None,
            track_number: 1,
            disc_number: None,
        }
    }

    #[test]
    fn cleaned_text_folds_line_breaks_controls_and_spaces() {
        assert_eq!(cleaned_text("  Midnight\n\tCity \u{0007} "), "Midnight City");
        assert_eq!(cleaned_text("a   b"), "a b");
        assert_eq!(cleaned_text(" \n "), "");
        assert_eq!(cleaned_text("Sigur Rós\u{00A0}"), "Sigur Rós");
        assert_eq!(
            cleaned_text("Family 👨\u{200D}👩\u{200D}👧"),
            "Family 👨\u{200D}👩\u{200D}👧"
        );
    }

    #[test]
    fn cleaned_text_cuts_at_the_limit() {
        assert_eq!(cleaned_text(&"a".repeat(600)).chars().count(), MAX_TEXT_LENGTH);
        let spaced = format!("{} b", "a".repeat(499));
        assert_eq!(cleaned_text(&spaced), "a".repeat(499));
    }

    #[test]
    fn numbers() {
        assert_eq!(number_from_text(""), Number::None);
        assert_eq!(number_from_text(" 7 "), Number::Value(7));
        assert_eq!(number_from_text("07/12"), Number::Value(7));
        assert_eq!(number_from_text("٧"), Number::Value(7));
        assert_eq!(number_from_text("１２"), Number::Value(12));
        assert_eq!(number_from_text("Ⅻ"), Number::Invalid);
        assert_eq!(number_from_text("½"), Number::Invalid);
        assert_eq!(number_from_text("²"), Number::Invalid);
        assert_eq!(number_from_text("0"), Number::Invalid);
        assert_eq!(number_from_text("1000"), Number::Invalid);
        assert_eq!(number_from_text("7a"), Number::Invalid);
        assert_eq!(number_from_text("-3"), Number::Invalid);
        assert_eq!(number_text(Some(0)), "");
        assert_eq!(number_text(None), "");
        assert_eq!(number_text(Some(12)), "12");
    }

    #[test]
    fn years() {
        assert_eq!(year_from_text(""), YearEntry::None);
        assert_eq!(year_from_text("1977"), YearEntry::Value("1977".into()));
        assert_eq!(year_from_text("1977-05-25"), YearEntry::Value("1977".into()));
        assert_eq!(year_from_text("۱۹۷۷"), YearEntry::Value("1977".into()));
        assert_eq!(year_from_text("1977-\u{301}05-25"), YearEntry::Value("1977".into()));
        assert_eq!(year_from_text("197\u{301}7"), YearEntry::Invalid);
        assert_eq!(year_from_text("77"), YearEntry::Invalid);
        assert_eq!(year_from_text("19777"), YearEntry::Invalid);
        assert_eq!(year_from_text("0999"), YearEntry::Invalid);
        assert_eq!(year_from_text("Summer"), YearEntry::Invalid);
    }

    #[test]
    fn shared_value() {
        assert_eq!(shared(&["a", "a"]), Some("a"));
        assert_eq!(shared(&["a", "b"]), None);
        assert_eq!(shared::<&str>(&[]), None);
    }

    #[test]
    fn edit_between_names_only_changed_fields() {
        let mut edited = song();
        edited.title = "Intro (feat. Zola Jesus)".into();
        edited.disc_number = Some(1);
        let edit = Edit::between(&song(), &edited);
        assert_eq!(edit.fields, Field::TITLE.union(Field::DISC_NUMBER));
        assert_eq!(edit.applied_to(&song()), edited);
    }

    #[test]
    fn field_bits_never_change() {
        assert_eq!(Field::TITLE.0, 1);
        assert_eq!(Field::ARTIST.0, 2);
        assert_eq!(Field::ALBUM_TITLE.0, 4);
        assert_eq!(Field::ALBUM_ARTIST.0, 8);
        assert_eq!(Field::TRACK_NUMBER.0, 16);
        assert_eq!(Field::DISC_NUMBER.0, 32);
        assert_eq!(Field::ALL.0, 63);
    }

    #[test]
    fn untouched_form_saves_nothing() {
        let form = Form::new(vec![song()], Some("2011"), Some("Electronic"));
        assert_eq!(form.text(Field::TITLE), "Intro");
        assert_eq!(form.text(Field::TRACK_NUMBER), "1");
        assert_eq!(form.text(Field::DISC_NUMBER), "");
        assert_eq!(form.text(Field::ALBUM_ARTIST), "");
        assert!(!form.has_changes());
        assert!(!form.can_save());
    }

    #[test]
    fn typing_the_same_value_back_saves_nothing() {
        let mut form = Form::new(vec![song()], Some("2011"), None);
        form.set(Field::TITLE, "Intro ");
        form.set_year("2011");
        assert!(!form.has_changes());
    }

    #[test]
    fn single_song_edit() {
        let mut form = Form::new(vec![song()], None, None);
        form.set(Field::TITLE, "  Intro  (Live) ");
        form.set(Field::TRACK_NUMBER, "2/22");
        form.set(Field::ALBUM_ARTIST, "M83");
        form.set_year("2011-10-18");
        form.set_genre(" Dream Pop ");
        assert!(form.can_save());
        let edit = form.edit();
        assert_eq!(
            edit.fields,
            Field::TITLE.union(Field::TRACK_NUMBER).union(Field::ALBUM_ARTIST)
        );
        assert_eq!(edit.values.title, "Intro (Live)");
        assert_eq!(edit.values.track_number, 2);
        assert_eq!(edit.values.album_artist.as_deref(), Some("M83"));
        assert_eq!(form.year_change(), Some(Some("2011".into())));
        assert_eq!(form.genre_change(), Some(Some("Dream Pop".into())));
    }

    #[test]
    fn clearing_a_number_and_the_album_artist() {
        let credited = Values {
            title: "A".into(),
            artist: "B".into(),
            album_title: "C".into(),
            album_artist: Some("Various Artists".into()),
            track_number: 3,
            disc_number: Some(2),
        };
        let mut form = Form::new(vec![credited], Some("1999"), Some("Rock"));
        form.set(Field::TRACK_NUMBER, "");
        form.set(Field::DISC_NUMBER, "");
        form.set(Field::ALBUM_ARTIST, " ");
        form.set_year("");
        form.set_genre("");
        assert!(form.can_save());
        let edit = form.edit();
        assert_eq!(
            edit.fields,
            Field::TRACK_NUMBER.union(Field::DISC_NUMBER).union(Field::ALBUM_ARTIST)
        );
        assert_eq!(edit.values.track_number, 0);
        assert_eq!(edit.values.disc_number, None);
        assert_eq!(edit.values.album_artist, None);
        assert_eq!(form.year_change(), Some(None));
        assert_eq!(form.genre_change(), Some(None));
    }

    #[test]
    fn problems_block_saving() {
        let mut form = Form::new(vec![song()], None, None);
        form.set(Field::TITLE, " ");
        assert_eq!(form.problem(), Some(Problem::MissingTitle));
        assert!(!form.can_save());
        form.set(Field::TITLE, "Intro");
        form.set(Field::ARTIST, "");
        assert_eq!(form.problem(), Some(Problem::MissingArtist));
        form.set(Field::ARTIST, "M83");
        form.set(Field::TRACK_NUMBER, "x");
        assert_eq!(form.problem(), Some(Problem::BadTrackNumber));
        form.set(Field::TRACK_NUMBER, "1");
        form.set(Field::DISC_NUMBER, "0");
        assert_eq!(form.problem(), Some(Problem::BadDiscNumber));
        form.set(Field::DISC_NUMBER, "");
        form.set_year("soon");
        assert_eq!(form.problem(), Some(Problem::BadYear));
        assert_eq!(form.year_change(), None);
        form.set_year("");
        assert_eq!(form.problem(), None);
    }

    #[test]
    fn several_songs_show_shared_values_and_mixed_blanks() {
        let second = Values {
            title: "Midnight City".into(),
            artist: "M83".into(),
            album_title: "Hurry Up, We're Dreaming".into(),
            album_artist: Some("M83".into()),
            track_number: 2,
            disc_number: None,
        };
        let form = Form::new(vec![song(), second], None, None);
        assert!(!form.is_single_song());
        assert_eq!(
            form.shown_fields(),
            Field::ARTIST
                .union(Field::ALBUM_TITLE)
                .union(Field::ALBUM_ARTIST)
                .union(Field::DISC_NUMBER)
        );
        assert_eq!(form.text(Field::ARTIST), "M83");
        assert_eq!(form.text(Field::ALBUM_TITLE), "Hurry Up, We're Dreaming");
        assert_eq!(form.text(Field::ALBUM_ARTIST), "");
        assert!(form.is_mixed(Field::ALBUM_ARTIST));
        assert!(!form.is_mixed(Field::ARTIST));
        assert!(!form.is_mixed(Field::DISC_NUMBER));
        assert!(form.has_mixed_field());
    }

    #[test]
    fn several_songs_change_only_touched_fields() {
        let second = Values {
            title: "Midnight City".into(),
            artist: "M83 feat. Someone".into(),
            album_title: "Hurry Up".into(),
            album_artist: None,
            track_number: 2,
            disc_number: None,
        };
        let mut form = Form::new(vec![song(), second.clone()], None, None);
        form.set(Field::ALBUM_TITLE, "Hurry Up, We're Dreaming");
        assert_eq!(form.edit().fields, Field::ALBUM_TITLE);
        assert_eq!(form.edit().applied_to(&second).artist, "M83 feat. Someone");
        assert_eq!(form.edit().applied_to(&second).title, "Midnight City");
        form.set(Field::TITLE, "ignored");
        assert_eq!(form.edit().fields, Field::ALBUM_TITLE);
    }

    #[test]
    fn an_album_edit_needs_an_album_title() {
        let second = Values {
            title: "B".into(),
            track_number: 2,
            ..song()
        };
        let mut form = Form::new(vec![song(), second], None, None);
        form.set(Field::ALBUM_TITLE, "");
        assert_eq!(form.problem(), Some(Problem::MissingAlbum));
    }

    #[test]
    fn a_single_song_may_leave_its_album() {
        let mut form = Form::new(vec![song()], None, None);
        form.set(Field::ALBUM_TITLE, "");
        assert_eq!(form.problem(), None);
        assert_eq!(form.edit().fields, Field::ALBUM_TITLE);
        assert_eq!(form.edit().values.album_title, "");
    }

    fn timed_form(times: SongTimes) -> Form {
        let song = Values {
            title: "Song".into(),
            artist: "Artist".into(),
            album_title: "Album".into(),
            album_artist: None,
            track_number: 1,
            disc_number: None,
        };
        Form::new(vec![song], None, None).with_times(times, 200_000)
    }

    #[test]
    fn the_form_saves_typed_times_and_only_when_they_change() {
        let mut form = timed_form(SongTimes::new(30_000, None));
        assert_eq!(form.start_time(), "0:30");
        assert_eq!(form.stop_time(), "");
        form.set_start_time("0:30");
        assert!(!form.has_changes());
        form.set_stop_time("3:00");
        assert_eq!(form.times_change(), Some(SongTimes::new(30_000, Some(180_000))));
        assert!(form.can_save());
        assert!(form.edit().is_empty());
        form.set_start_time("");
        form.set_stop_time("3:20");
        assert_eq!(form.times_change(), Some(SongTimes::default()));
    }

    #[test]
    fn the_form_names_what_is_wrong_with_a_time() {
        let mut form = timed_form(SongTimes::default());
        form.set_start_time("abc");
        assert_eq!(form.problem(), Some(Problem::BadStart));
        form.set_start_time("3:30");
        assert_eq!(form.problem(), Some(Problem::StartPastEnd));
        form.set_start_time("1:00");
        form.set_stop_time("4:00");
        assert_eq!(form.problem(), Some(Problem::StopPastEnd));
        form.set_stop_time("1:00.5");
        assert_eq!(form.problem(), Some(Problem::TooShort));
        form.set_stop_time("x");
        assert_eq!(form.problem(), Some(Problem::BadStop));
        form.set_stop_time("2:00");
        assert_eq!(form.problem(), None);
    }

    #[test]
    fn several_songs_never_change_times() {
        let song = Values {
            title: "Song".into(),
            artist: "Artist".into(),
            album_title: "Album".into(),
            album_artist: None,
            track_number: 1,
            disc_number: None,
        };
        let mut form = Form::new(vec![song.clone(), song], None, None);
        form.set_start_time("0:10");
        assert_eq!(form.times_change(), None);
        assert_eq!(form.problem(), None);
    }
}
