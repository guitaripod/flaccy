//! Smart playlists: rules that pick songs from the library, and the editor's
//! form. Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/SmartPlaylist.swift`
//! and `SmartPlaylistForm.swift` line for line; the tests at the bottom are the
//! Swift `SmartPlaylistTests`, with the same songs, rules and expected keys.

use crate::track_info::{cleaned_text, decimal_value};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// A song's facts the rules read. `key` identifies the song (its path) and
/// breaks every tie.
#[derive(Clone, Debug, PartialEq)]
pub struct SmartSong {
    pub key: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub album_artist: Option<String>,
    pub genre: Option<String>,
    pub year: Option<i64>,
    pub plays: i64,
    pub duration: f64,
    pub date_added: i64,
    pub last_played: Option<i64>,
    pub loved: bool,
    pub lossless: bool,
    pub disc: Option<i64>,
    pub track: i64,
}

impl SmartSong {
    /// The credit the album is filed under: its album artist, or the song's
    /// artist when it has none.
    pub fn credit(&self) -> &str {
        match &self.album_artist {
            Some(credit) if !credit.is_empty() => credit,
            _ => &self.artist,
        }
    }

    /// The year an `albumInfo.year` text names: its first four digits when
    /// they start it ("1999", "1999-05-01").
    pub fn year_from_text(text: Option<&str>) -> Option<i64> {
        let digits: String = text?.trim().chars().take(4).collect();
        if digits.chars().count() != 4 || !digits.chars().all(|c| c.is_ascii_digit()) {
            return None;
        }
        digits.parse().ok()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmartField {
    Title,
    Artist,
    Album,
    AlbumArtist,
    Genre,
    Year,
    Plays,
    Duration,
    DateAdded,
    LastPlayed,
    Loved,
    Lossless,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FieldKind {
    Text,
    Number,
    Date,
    Flag,
}

impl SmartField {
    pub const ALL: [SmartField; 12] = [
        SmartField::Title,
        SmartField::Artist,
        SmartField::Album,
        SmartField::AlbumArtist,
        SmartField::Genre,
        SmartField::Year,
        SmartField::Plays,
        SmartField::Duration,
        SmartField::DateAdded,
        SmartField::LastPlayed,
        SmartField::Loved,
        SmartField::Lossless,
    ];

    pub fn kind(self) -> FieldKind {
        match self {
            SmartField::Title
            | SmartField::Artist
            | SmartField::Album
            | SmartField::AlbumArtist
            | SmartField::Genre => FieldKind::Text,
            SmartField::Year | SmartField::Plays | SmartField::Duration => FieldKind::Number,
            SmartField::DateAdded | SmartField::LastPlayed => FieldKind::Date,
            SmartField::Loved | SmartField::Lossless => FieldKind::Flag,
        }
    }

    /// The operators a condition on this field can use, the first being the
    /// one a new condition starts with.
    pub fn operators(self) -> &'static [SmartOperator] {
        use SmartOperator::*;
        match self.kind() {
            FieldKind::Text => &[Contains, DoesNotContain, Is, IsNot, BeginsWith, EndsWith],
            FieldKind::Number => &[Is, IsNot, GreaterThan, LessThan, Between],
            FieldKind::Date => &[InTheLast, NotInTheLast],
            FieldKind::Flag => &[IsTrue, IsFalse],
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmartOperator {
    Contains,
    DoesNotContain,
    Is,
    IsNot,
    BeginsWith,
    EndsWith,
    GreaterThan,
    LessThan,
    Between,
    InTheLast,
    NotInTheLast,
    IsTrue,
    IsFalse,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmartDateUnit {
    Days,
    Weeks,
    Months,
}

impl SmartDateUnit {
    pub const ALL: [SmartDateUnit; 3] = [
        SmartDateUnit::Days,
        SmartDateUnit::Weeks,
        SmartDateUnit::Months,
    ];

    /// A month is thirty days, so a rule reads the same on every day of the
    /// year.
    pub fn seconds(self) -> i64 {
        match self {
            SmartDateUnit::Days => 86_400,
            SmartDateUnit::Weeks => 604_800,
            SmartDateUnit::Months => 2_592_000,
        }
    }
}

/// One rule. `text` is a text field's value, `number` a number field's
/// value, its lower bound for `between` or a date rule's count of `unit`s;
/// `upper` is the upper bound for `between`. Duration is in minutes.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SmartCondition {
    pub field: SmartField,
    pub op: SmartOperator,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub number: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upper: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unit: Option<SmartDateUnit>,
}

impl SmartCondition {
    pub fn new(field: SmartField, op: SmartOperator) -> Self {
        Self {
            field,
            op,
            text: None,
            number: None,
            upper: None,
            unit: None,
        }
    }

    pub fn matches(&self, song: &SmartSong, now: i64) -> bool {
        match self.field.kind() {
            FieldKind::Text => self.matches_text(Self::text_of(self.field, song)),
            FieldKind::Number => self.matches_number(Self::number_of(self.field, song)),
            FieldKind::Date => {
                let value = if self.field == SmartField::DateAdded {
                    Some(song.date_added)
                } else {
                    song.last_played
                };
                self.matches_date(value, now)
            }
            FieldKind::Flag => {
                let value = if self.field == SmartField::Loved {
                    song.loved
                } else {
                    song.lossless
                };
                value == (self.op == SmartOperator::IsTrue)
            }
        }
    }

    fn text_of(field: SmartField, song: &SmartSong) -> &str {
        match field {
            SmartField::Title => &song.title,
            SmartField::Artist => &song.artist,
            SmartField::Album => &song.album,
            SmartField::AlbumArtist => song.credit(),
            _ => song.genre.as_deref().unwrap_or(""),
        }
    }

    fn number_of(field: SmartField, song: &SmartSong) -> Option<f64> {
        match field {
            SmartField::Year => song.year.map(|year| year as f64),
            SmartField::Plays => Some(song.plays as f64),
            _ => Some(song.duration / 60.0),
        }
    }

    fn matches_text(&self, value: &str) -> bool {
        let have = fold(value);
        let want = fold(self.text.as_deref().unwrap_or(""));
        match self.op {
            SmartOperator::Contains => have.contains(want.as_str()),
            SmartOperator::DoesNotContain => want.is_empty() || !have.contains(want.as_str()),
            SmartOperator::Is => have == want,
            SmartOperator::IsNot => have != want,
            SmartOperator::BeginsWith => have.starts_with(want.as_str()),
            SmartOperator::EndsWith => have.ends_with(want.as_str()),
            _ => false,
        }
    }

    fn matches_number(&self, value: Option<f64>) -> bool {
        let (Some(value), Some(number)) = (value, self.number) else {
            return self.op == SmartOperator::IsNot && self.number.is_some();
        };
        match self.op {
            SmartOperator::Is => value == number,
            SmartOperator::IsNot => value != number,
            SmartOperator::GreaterThan => value > number,
            SmartOperator::LessThan => value < number,
            SmartOperator::Between => match self.upper {
                Some(upper) => value >= number.min(upper) && value <= number.max(upper),
                None => false,
            },
            _ => false,
        }
    }

    fn matches_date(&self, value: Option<i64>, now: i64) -> bool {
        let (Some(number), Some(unit)) = (self.number, self.unit) else {
            return false;
        };
        let since = now - (number as i64) * unit.seconds();
        let recent = value.is_some_and(|value| value >= since);
        if self.op == SmartOperator::InTheLast {
            recent
        } else {
            !recent
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmartSelection {
    Random,
    Title,
    Album,
    Artist,
    MostPlayed,
    LeastPlayed,
    RecentlyAdded,
    RecentlyPlayed,
    LeastRecentlyPlayed,
}

impl SmartSelection {
    pub const ALL: [SmartSelection; 9] = [
        SmartSelection::Random,
        SmartSelection::Title,
        SmartSelection::Album,
        SmartSelection::Artist,
        SmartSelection::MostPlayed,
        SmartSelection::LeastPlayed,
        SmartSelection::RecentlyAdded,
        SmartSelection::RecentlyPlayed,
        SmartSelection::LeastRecentlyPlayed,
    ];
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmartLimitUnit {
    Songs,
    Minutes,
    Hours,
}

impl SmartLimitUnit {
    pub const ALL: [SmartLimitUnit; 3] = [
        SmartLimitUnit::Songs,
        SmartLimitUnit::Minutes,
        SmartLimitUnit::Hours,
    ];
}

/// Keeps only the first `count` songs, or as many as fit in `count` minutes
/// or hours, in the order `by` picks them.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SmartLimit {
    pub count: i64,
    pub unit: SmartLimitUnit,
    pub by: SmartSelection,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Match {
    All,
    Any,
}

/// A smart playlist's rules: which songs match, and how many to keep. `seed`
/// fixes a random selection until the rules are saved again.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SmartPlaylistRules {
    #[serde(rename = "match")]
    pub match_: Match,
    pub conditions: Vec<SmartCondition>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub limit: Option<SmartLimit>,
    pub seed: u64,
}

impl Default for SmartPlaylistRules {
    fn default() -> Self {
        Self {
            match_: Match::All,
            conditions: Vec::new(),
            limit: None,
            seed: 0,
        }
    }
}

impl SmartPlaylistRules {
    pub fn matches(&self, song: &SmartSong, now: i64) -> bool {
        if self.conditions.is_empty() {
            return true;
        }
        match self.match_ {
            Match::All => self
                .conditions
                .iter()
                .all(|condition| condition.matches(song, now)),
            Match::Any => self
                .conditions
                .iter()
                .any(|condition| condition.matches(song, now)),
        }
    }

    /// The playlist's songs in the order it plays them: the matching songs by
    /// artist, album, disc and track, or, with a limit, the ones the limit
    /// keeps in the order it picked them.
    pub fn songs<'a>(&self, library: &'a [SmartSong], now: i64) -> Vec<&'a SmartSong> {
        let mut matching: Vec<&SmartSong> = library
            .iter()
            .filter(|song| self.matches(song, now))
            .collect();
        let Some(limit) = self.limit else {
            matching.sort_by_cached_key(|song| library_key(song));
            return matching;
        };
        let picked = sorted(matching, limit.by, self.seed);
        match limit.unit {
            SmartLimitUnit::Songs => picked
                .into_iter()
                .take(limit.count.max(0) as usize)
                .collect(),
            SmartLimitUnit::Minutes | SmartLimitUnit::Hours => {
                let per = if limit.unit == SmartLimitUnit::Minutes {
                    60.0
                } else {
                    3600.0
                };
                let budget = limit.count as f64 * per;
                let mut total = 0.0;
                let mut kept = Vec::new();
                for song in picked {
                    if total + song.duration > budget {
                        break;
                    }
                    total += song.duration;
                    kept.push(song);
                }
                kept
            }
        }
    }

    pub fn encoded(&self) -> String {
        serde_json::to_string(self).unwrap_or_else(|_| "{}".to_string())
    }

    pub fn decoded(text: &str) -> Option<Self> {
        serde_json::from_str(text).ok()
    }
}

/// A song's place in the library order (artist, album, disc, track, title,
/// key), its texts folded once per song rather than in every comparison.
fn library_key(song: &SmartSong) -> (String, String, i64, i64, String, String) {
    (
        fold(song.credit()),
        fold(&song.album),
        song.disc.unwrap_or(0),
        song.track,
        fold(&song.title),
        song.key.clone(),
    )
}

/// The folded texts an order compares, in the order it compares them, worked
/// out once per song.
fn order_texts(song: &SmartSong, selection: SmartSelection) -> Vec<String> {
    match selection {
        SmartSelection::Random | SmartSelection::Title => {
            vec![fold(&song.title), fold(&song.artist)]
        }
        SmartSelection::Album => vec![fold(&song.album)],
        SmartSelection::Artist => vec![fold(&song.artist), fold(&song.album)],
        _ => Vec::new(),
    }
}

/// The orders a limit picks songs in. Every order ends on the song's key, so
/// two clients holding the same songs keep the same ones.
fn sorted(mut songs: Vec<&SmartSong>, selection: SmartSelection, seed: u64) -> Vec<&SmartSong> {
    if selection == SmartSelection::Random {
        let ranks: HashMap<&str, u64> = songs
            .iter()
            .map(|song| (song.key.as_str(), random_rank(&song.key, seed)))
            .collect();
        songs.sort_by(|a, b| {
            ranks[a.key.as_str()]
                .cmp(&ranks[b.key.as_str()])
                .then_with(|| a.key.as_bytes().cmp(b.key.as_bytes()))
        });
        return songs;
    }
    let never = i64::MIN;
    let mut keyed: Vec<(Vec<String>, &SmartSong)> = songs
        .into_iter()
        .map(|song| (order_texts(song, selection), song))
        .collect();
    keyed.sort_by(|(a_texts, a), (b_texts, b)| {
        let order = match selection {
            SmartSelection::Random | SmartSelection::Title => a_texts.cmp(b_texts),
            SmartSelection::Artist => a_texts.cmp(b_texts).then_with(|| a.track.cmp(&b.track)),
            SmartSelection::Album => a_texts
                .cmp(b_texts)
                .then_with(|| a.disc.unwrap_or(0).cmp(&b.disc.unwrap_or(0)))
                .then_with(|| a.track.cmp(&b.track)),
            SmartSelection::MostPlayed => b.plays.cmp(&a.plays),
            SmartSelection::LeastPlayed => a.plays.cmp(&b.plays),
            SmartSelection::RecentlyAdded => b.date_added.cmp(&a.date_added),
            SmartSelection::RecentlyPlayed => b
                .last_played
                .unwrap_or(never)
                .cmp(&a.last_played.unwrap_or(never)),
            SmartSelection::LeastRecentlyPlayed => a
                .last_played
                .unwrap_or(never)
                .cmp(&b.last_played.unwrap_or(never)),
        };
        order.then_with(|| a.key.as_bytes().cmp(b.key.as_bytes()))
    });
    keyed.into_iter().map(|(_, song)| song).collect()
}

/// A random order that a seed fixes: each song ranks by SplitMix64 of the
/// seed mixed with the FNV-1a hash of its key.
pub fn random_rank(key: &str, seed: u64) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in key.bytes() {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    let mut z = (seed ^ hash).wrapping_add(0x9e37_79b9_7f4a_7c15);
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

/// How rules compare text: trimmed, lowercased, and with the accents music
/// metadata carries folded away, char by char, combining accents (U+0300 to
/// U+036F) dropped.
pub fn fold(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.trim().chars() {
        if ('\u{300}'..='\u{36F}').contains(&c) {
            continue;
        }
        match folded(c) {
            Some(letters) => out.push_str(letters),
            None => out.extend(c.to_lowercase()),
        }
    }
    out
}

fn folded(c: char) -> Option<&'static str> {
    Some(match c {
        'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' | 'ā' | 'ă' | 'ą' | 'À' | 'Á' | 'Â' | 'Ã' | 'Ä' | 'Å'
        | 'Ā' | 'Ă' | 'Ą' => "a",
        'è' | 'é' | 'ê' | 'ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' | 'È' | 'É' | 'Ê' | 'Ë' | 'Ē' | 'Ĕ'
        | 'Ė' | 'Ę' | 'Ě' => "e",
        'ì' | 'í' | 'î' | 'ï' | 'ī' | 'į' | 'ı' | 'Ì' | 'Í' | 'Î' | 'Ï' | 'Ī' | 'Į' | 'İ' => {
            "i"
        }
        'ò' | 'ó' | 'ô' | 'õ' | 'ö' | 'ø' | 'ō' | 'ő' | 'Ò' | 'Ó' | 'Ô' | 'Õ' | 'Ö' | 'Ø' | 'Ō'
        | 'Ő' => "o",
        'ù' | 'ú' | 'û' | 'ü' | 'ū' | 'ů' | 'ű' | 'ų' | 'Ù' | 'Ú' | 'Û' | 'Ü' | 'Ū' | 'Ů' | 'Ű'
        | 'Ų' => "u",
        'ý' | 'ÿ' | 'Ý' | 'Ÿ' => "y",
        'ñ' | 'ń' | 'ň' | 'Ñ' | 'Ń' | 'Ň' => "n",
        'ç' | 'ć' | 'č' | 'Ç' | 'Ć' | 'Č' => "c",
        'ś' | 'š' | 'ş' | 'Ś' | 'Š' | 'Ş' => "s",
        'ź' | 'ż' | 'ž' | 'Ź' | 'Ż' | 'Ž' => "z",
        'ł' | 'Ł' => "l",
        'đ' | 'ď' | 'Đ' | 'Ď' => "d",
        'ţ' | 'ť' | 'Ţ' | 'Ť' => "t",
        'ř' | 'Ř' => "r",
        'ğ' | 'Ğ' => "g",
        'ß' => "ss",
        'æ' | 'Æ' => "ae",
        'œ' | 'Œ' => "oe",
        _ => return None,
    })
}

/// Whether a rule row shows a text field, one number, two numbers
/// (`between`), a count and a unit, or nothing more.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Shows {
    Text,
    Number,
    Range,
    Period,
    Nothing,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Row {
    pub id: usize,
    pub field: SmartField,
    pub op: SmartOperator,
    pub text: String,
    pub number: String,
    pub upper: String,
    pub unit: SmartDateUnit,
}

impl Row {
    pub fn shows(&self) -> Shows {
        match self.field.kind() {
            FieldKind::Text => Shows::Text,
            FieldKind::Number if self.op == SmartOperator::Between => Shows::Range,
            FieldKind::Number => Shows::Number,
            FieldKind::Date => Shows::Period,
            FieldKind::Flag => Shows::Nothing,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Problem {
    MissingName,
    MissingText { row: usize },
    BadNumber { row: usize },
    BadLimit,
}

/// The smart playlist editor's state: the name, all-or-any, one row per rule
/// with the text in its fields, the limit, what stops a save and the rules a
/// save stores.
#[derive(Clone, Debug, PartialEq)]
pub struct SmartPlaylistForm {
    pub name: String,
    pub match_: Match,
    rows: Vec<Row>,
    pub limited: bool,
    pub limit_count: String,
    pub limit_unit: SmartLimitUnit,
    pub limit_by: SmartSelection,
    next_id: usize,
    original: Option<SmartPlaylistRules>,
}

impl SmartPlaylistForm {
    /// A new smart playlist starts with one rule (Artist contains) and no
    /// limit; an existing one shows its rules.
    pub fn new(name: &str, rules: Option<&SmartPlaylistRules>) -> Self {
        let conditions = rules
            .map(|rules| rules.conditions.clone())
            .unwrap_or_else(|| {
                vec![SmartCondition::new(
                    SmartField::Artist,
                    SmartOperator::Contains,
                )]
            });
        let rows: Vec<Row> = conditions
            .iter()
            .enumerate()
            .map(|(id, condition)| row_from(id, condition))
            .collect();
        let limit = rules.and_then(|rules| rules.limit);
        Self {
            name: name.to_string(),
            match_: rules.map_or(Match::All, |rules| rules.match_),
            next_id: rows.len(),
            rows,
            limited: limit.is_some(),
            limit_count: limit.map_or(25, |limit| limit.count).to_string(),
            limit_unit: limit.map_or(SmartLimitUnit::Songs, |limit| limit.unit),
            limit_by: limit.map_or(SmartSelection::Random, |limit| limit.by),
            original: rules.cloned(),
        }
    }

    pub fn rows(&self) -> &[Row] {
        &self.rows
    }

    /// Adds a rule on the same field as the one before it (or Artist), with
    /// that field's first operator, and returns its id.
    pub fn add_row(&mut self) -> usize {
        let field = self.rows.last().map_or(SmartField::Artist, |row| row.field);
        let id = self.next_id;
        self.next_id += 1;
        self.rows.push(Row {
            id,
            field,
            op: field.operators()[0],
            text: String::new(),
            number: String::new(),
            upper: String::new(),
            unit: SmartDateUnit::Days,
        });
        id
    }

    /// Removes a rule; the last one cannot go.
    pub fn remove_row(&mut self, id: usize) {
        if self.rows.len() > 1 {
            self.rows.retain(|row| row.id != id);
        }
    }

    pub fn can_remove_rows(&self) -> bool {
        self.rows.len() > 1
    }

    fn row_mut(&mut self, id: usize) -> Option<&mut Row> {
        self.rows.iter_mut().find(|row| row.id == id)
    }

    /// Changes a rule's field. A field of another kind starts over with its
    /// own first operator and empty values.
    pub fn set_field(&mut self, field: SmartField, id: usize) {
        let Some(row) = self.row_mut(id) else {
            return;
        };
        let before = row.field;
        row.field = field;
        if before.kind() != field.kind() {
            row.op = field.operators()[0];
            row.text.clear();
            row.number.clear();
            row.upper.clear();
            row.unit = SmartDateUnit::Days;
        } else if !field.operators().contains(&row.op) {
            row.op = field.operators()[0];
        }
    }

    pub fn set_operator(&mut self, op: SmartOperator, id: usize) {
        if let Some(row) = self.row_mut(id) {
            if row.field.operators().contains(&op) {
                row.op = op;
            }
        }
    }

    pub fn set_text(&mut self, text: &str, id: usize) {
        if let Some(row) = self.row_mut(id) {
            row.text = text.to_string();
        }
    }

    pub fn set_number(&mut self, text: &str, id: usize) {
        if let Some(row) = self.row_mut(id) {
            row.number = text.to_string();
        }
    }

    pub fn set_upper(&mut self, text: &str, id: usize) {
        if let Some(row) = self.row_mut(id) {
            row.upper = text.to_string();
        }
    }

    pub fn set_unit(&mut self, unit: SmartDateUnit, id: usize) {
        if let Some(row) = self.row_mut(id) {
            row.unit = unit;
        }
    }

    /// The first reason the editor cannot save, top to bottom. `row` is the
    /// rule's position.
    pub fn problem(&self) -> Option<Problem> {
        if cleaned_text(&self.name).is_empty() {
            return Some(Problem::MissingName);
        }
        for (position, row) in self.rows.iter().enumerate() {
            match row.shows() {
                Shows::Text => {
                    if row.op != SmartOperator::Is
                        && row.op != SmartOperator::IsNot
                        && cleaned_text(&row.text).is_empty()
                    {
                        return Some(Problem::MissingText { row: position });
                    }
                }
                Shows::Number | Shows::Period => {
                    if count(&row.number).is_none() {
                        return Some(Problem::BadNumber { row: position });
                    }
                }
                Shows::Range => {
                    if count(&row.number).is_none() || count(&row.upper).is_none() {
                        return Some(Problem::BadNumber { row: position });
                    }
                }
                Shows::Nothing => {}
            }
        }
        if self.limited && count(&self.limit_count).unwrap_or(0) < 1 {
            return Some(Problem::BadLimit);
        }
        None
    }

    /// The rules a save stores, or None while there is a problem. A random
    /// limit keeps its old seed unless the limit or rules changed.
    pub fn rules(&self, new_seed: u64) -> Option<SmartPlaylistRules> {
        if self.problem().is_some() {
            return None;
        }
        let conditions: Vec<SmartCondition> = self.rows.iter().map(condition_from).collect();
        let limit = self.limited.then(|| SmartLimit {
            count: count(&self.limit_count).unwrap_or(1),
            unit: self.limit_unit,
            by: self.limit_by,
        });
        let keeps_seed = self
            .original
            .as_ref()
            .is_some_and(|original| original.limit == limit && original.conditions == conditions);
        let seed = match (&self.original, keeps_seed) {
            (Some(original), true) => original.seed,
            _ => new_seed,
        };
        Some(SmartPlaylistRules {
            match_: self.match_,
            conditions,
            limit,
            seed,
        })
    }

    pub fn cleaned_name(&self) -> String {
        cleaned_text(&self.name)
    }
}

/// A whole number of zero or more in any script's digits, at most six of
/// them, or None.
pub fn count(text: &str) -> Option<i64> {
    decimal_value(&cleaned_text(text))
}

fn row_from(id: usize, condition: &SmartCondition) -> Row {
    Row {
        id,
        field: condition.field,
        op: condition.op,
        text: condition.text.clone().unwrap_or_default(),
        number: condition
            .number
            .map(|n| (n as i64).to_string())
            .unwrap_or_default(),
        upper: condition
            .upper
            .map(|n| (n as i64).to_string())
            .unwrap_or_default(),
        unit: condition.unit.unwrap_or(SmartDateUnit::Days),
    }
}

fn condition_from(row: &Row) -> SmartCondition {
    let number = || count(&row.number).map(|n| n as f64);
    let mut condition = SmartCondition::new(row.field, row.op);
    match row.shows() {
        Shows::Text => condition.text = Some(cleaned_text(&row.text)),
        Shows::Number => condition.number = number(),
        Shows::Range => {
            condition.number = number();
            condition.upper = count(&row.upper).map(|n| n as f64);
        }
        Shows::Period => {
            condition.number = number();
            condition.unit = Some(row.unit);
        }
        Shows::Nothing => {}
    }
    condition
}

#[cfg(test)]
mod tests {
    use super::*;
    use SmartField as F;
    use SmartOperator as O;

    const NOW: i64 = 1_800_000_000;
    const DAY: i64 = 86_400;

    struct S {
        key: &'static str,
        title: &'static str,
        artist: &'static str,
        album: &'static str,
        album_artist: Option<&'static str>,
        genre: Option<&'static str>,
        year: Option<i64>,
        plays: i64,
        duration: f64,
        added_days_ago: i64,
        played_days_ago: Option<i64>,
        loved: bool,
        lossless: bool,
        disc: Option<i64>,
        track: i64,
    }

    const BASE: S = S {
        key: "",
        title: "Song",
        artist: "Artist",
        album: "Album",
        album_artist: None,
        genre: None,
        year: None,
        plays: 0,
        duration: 200.0,
        added_days_ago: 100,
        played_days_ago: None,
        loved: false,
        lossless: false,
        disc: None,
        track: 1,
    };

    fn song(s: S) -> SmartSong {
        SmartSong {
            key: s.key.into(),
            title: s.title.into(),
            artist: s.artist.into(),
            album: s.album.into(),
            album_artist: s.album_artist.map(Into::into),
            genre: s.genre.map(Into::into),
            year: s.year,
            plays: s.plays,
            duration: s.duration,
            date_added: NOW - s.added_days_ago * DAY,
            last_played: s.played_days_ago.map(|days| NOW - days * DAY),
            loved: s.loved,
            lossless: s.lossless,
            disc: s.disc,
            track: s.track,
        }
    }

    fn library() -> Vec<SmartSong> {
        vec![
            song(S {
                key: "a",
                title: "Halo",
                artist: "Beyoncé",
                album: "I Am",
                genre: Some("Pop"),
                year: Some(2008),
                plays: 12,
                duration: 261.0,
                added_days_ago: 3,
                played_days_ago: Some(1),
                loved: true,
                lossless: true,
                track: 2,
                ..BASE
            }),
            song(S {
                key: "b",
                title: "Hoppípolla",
                artist: "Sigur Ro\u{301}s",
                album: "Takk",
                genre: Some("Post-Rock"),
                year: Some(2005),
                plays: 4,
                duration: 271.0,
                added_days_ago: 40,
                played_days_ago: Some(20),
                lossless: true,
                track: 4,
                ..BASE
            }),
            song(S {
                key: "c",
                title: "Glósóli",
                artist: "Sigur Rós",
                album: "Takk",
                genre: Some("Post-Rock"),
                year: Some(2005),
                plays: 4,
                duration: 375.0,
                added_days_ago: 40,
                track: 3,
                ..BASE
            }),
            song(S {
                key: "d",
                title: "Teardrop",
                artist: "Massive Attack",
                album: "Mezzanine",
                album_artist: Some("Massive Attack"),
                genre: Some("Trip Hop"),
                year: Some(1998),
                plays: 30,
                duration: 330.0,
                added_days_ago: 400,
                played_days_ago: Some(200),
                loved: true,
                disc: Some(1),
                track: 3,
                ..BASE
            }),
            song(S {
                key: "e",
                title: "Unknown",
                artist: "Nobody",
                album: "Demos",
                plays: 0,
                duration: 95.0,
                added_days_ago: 1,
                ..BASE
            }),
        ]
    }

    fn keys(rules: &SmartPlaylistRules) -> Vec<String> {
        let library = library();
        rules
            .songs(&library, NOW)
            .into_iter()
            .map(|song| song.key.clone())
            .collect()
    }

    fn one(condition: SmartCondition) -> SmartPlaylistRules {
        SmartPlaylistRules {
            conditions: vec![condition],
            ..Default::default()
        }
    }

    fn text(field: SmartField, op: SmartOperator, value: &str) -> SmartCondition {
        SmartCondition {
            text: Some(value.into()),
            ..SmartCondition::new(field, op)
        }
    }

    fn number(field: SmartField, op: SmartOperator, value: f64) -> SmartCondition {
        SmartCondition {
            number: Some(value),
            ..SmartCondition::new(field, op)
        }
    }

    fn period(
        field: SmartField,
        op: SmartOperator,
        value: f64,
        unit: SmartDateUnit,
    ) -> SmartCondition {
        SmartCondition {
            number: Some(value),
            unit: Some(unit),
            ..SmartCondition::new(field, op)
        }
    }

    fn limited(
        count: i64,
        unit: SmartLimitUnit,
        by: SmartSelection,
        seed: u64,
    ) -> SmartPlaylistRules {
        SmartPlaylistRules {
            limit: Some(SmartLimit { count, unit, by }),
            seed,
            ..Default::default()
        }
    }

    #[test]
    fn text_folds_case_and_accents_either_way_they_are_written() {
        assert_eq!(keys(&one(text(F::Artist, O::Contains, "beyonce"))), ["a"]);
        assert_eq!(
            keys(&one(text(F::Artist, O::Is, "  SIGUR ROS "))),
            ["c", "b"]
        );
        assert_eq!(keys(&one(text(F::Title, O::BeginsWith, "hopp"))), ["b"]);
        assert_eq!(keys(&one(text(F::Title, O::EndsWith, "SOLI"))), ["c"]);
        assert_eq!(
            keys(&one(text(F::Genre, O::DoesNotContain, "rock"))),
            ["a", "d", "e"]
        );
        assert_eq!(keys(&one(text(F::Genre, O::Is, ""))), ["e"]);
        assert_eq!(
            keys(&one(text(F::AlbumArtist, O::IsNot, "massive attack"))),
            ["a", "e", "c", "b"]
        );
    }

    #[test]
    fn all_needs_every_rule_and_any_needs_one() {
        let loved = SmartCondition::new(F::Loved, O::IsTrue);
        let lossless = SmartCondition::new(F::Lossless, O::IsTrue);
        let all = SmartPlaylistRules {
            conditions: vec![loved.clone(), lossless.clone()],
            ..Default::default()
        };
        assert_eq!(keys(&all), ["a"]);
        let any = SmartPlaylistRules {
            match_: Match::Any,
            ..all
        };
        assert_eq!(keys(&any), ["a", "d", "b"]);
        assert_eq!(
            keys(&one(SmartCondition::new(F::Lossless, O::IsFalse))),
            ["d", "e", "c"]
        );
        assert_eq!(keys(&SmartPlaylistRules::default()).len(), 5);
    }

    #[test]
    fn numbers_compare_and_a_song_without_a_year_only_passes_is_not() {
        let between = SmartCondition {
            upper: Some(1998.0),
            ..number(F::Year, O::Between, 2006.0)
        };
        assert_eq!(keys(&one(between)), ["d", "c", "b"]);
        assert_eq!(
            keys(&one(number(F::Year, O::IsNot, 2005.0))),
            ["a", "d", "e"]
        );
        assert_eq!(
            keys(&one(number(F::Year, O::LessThan, 3000.0))),
            ["a", "d", "c", "b"]
        );
        assert_eq!(
            keys(&one(number(F::Plays, O::GreaterThan, 4.0))),
            ["a", "d"]
        );
        assert_eq!(keys(&one(number(F::Plays, O::Is, 4.0))), ["c", "b"]);
        assert_eq!(
            keys(&one(number(F::Duration, O::GreaterThan, 5.0))),
            ["d", "c"]
        );
    }

    #[test]
    fn dates_count_back_from_now_and_a_never_played_song_is_not_recent() {
        use SmartDateUnit::*;
        assert_eq!(
            keys(&one(period(F::DateAdded, O::InTheLast, 1.0, Weeks))),
            ["a", "e"]
        );
        assert_eq!(
            keys(&one(period(F::DateAdded, O::InTheLast, 2.0, Months))),
            ["a", "e", "c", "b"]
        );
        assert_eq!(
            keys(&one(period(F::LastPlayed, O::InTheLast, 30.0, Days))),
            ["a", "b"]
        );
        assert_eq!(
            keys(&one(period(F::LastPlayed, O::NotInTheLast, 30.0, Days))),
            ["d", "e", "c"]
        );
    }

    #[test]
    fn a_limit_keeps_the_songs_its_order_picks_in_that_order() {
        use SmartLimitUnit::Songs;
        use SmartSelection::*;
        assert_eq!(keys(&limited(3, Songs, MostPlayed, 0)), ["d", "a", "b"]);
        assert_eq!(
            keys(&limited(10, Songs, RecentlyPlayed, 0)),
            ["a", "b", "d", "c", "e"]
        );
        assert_eq!(
            keys(&limited(10, Songs, LeastRecentlyPlayed, 0)),
            ["c", "e", "d", "b", "a"]
        );
        assert_eq!(keys(&limited(2, Songs, RecentlyAdded, 0)), ["e", "a"]);
        assert_eq!(
            keys(&limited(10, Songs, Title, 0)),
            ["c", "a", "b", "d", "e"]
        );
        assert_eq!(
            keys(&limited(10, Songs, Album, 0)),
            ["e", "a", "d", "c", "b"]
        );
        assert_eq!(
            keys(&limited(10, Songs, Artist, 0)),
            ["a", "d", "e", "c", "b"]
        );
    }

    #[test]
    fn a_time_limit_stops_at_the_first_song_that_does_not_fit() {
        assert_eq!(
            keys(&limited(
                10,
                SmartLimitUnit::Minutes,
                SmartSelection::MostPlayed,
                0
            )),
            ["d", "a"]
        );
        assert_eq!(
            keys(&limited(
                1,
                SmartLimitUnit::Hours,
                SmartSelection::LeastPlayed,
                0
            )),
            ["e", "b", "c", "a", "d"]
        );
    }

    #[test]
    fn a_random_limit_is_fixed_by_its_seed() {
        let first = limited(5, SmartLimitUnit::Songs, SmartSelection::Random, 42);
        assert_eq!(keys(&first), keys(&first));
        assert_eq!(keys(&first), ["a", "e", "c", "d", "b"]);
        assert_eq!(
            keys(&limited(
                5,
                SmartLimitUnit::Songs,
                SmartSelection::Random,
                7
            )),
            ["d", "b", "c", "e", "a"]
        );
        assert_eq!(random_rank("a", 42), 3_630_054_059_982_681_624);
    }

    #[test]
    fn rules_round_trip_through_the_stored_json() {
        let json = r#"{"conditions":[{"field":"year","number":1990,"op":"between","upper":1999},{"field":"lastPlayed","number":2,"op":"notInTheLast","unit":"weeks"}],"limit":{"by":"mostPlayed","count":25,"unit":"songs"},"match":"any","seed":99}"#;
        let rules = SmartPlaylistRules::decoded(json).expect("decodes");
        assert_eq!(
            rules,
            SmartPlaylistRules {
                match_: Match::Any,
                conditions: vec![
                    SmartCondition {
                        upper: Some(1999.0),
                        ..number(F::Year, O::Between, 1990.0)
                    },
                    period(F::LastPlayed, O::NotInTheLast, 2.0, SmartDateUnit::Weeks),
                ],
                limit: Some(SmartLimit {
                    count: 25,
                    unit: SmartLimitUnit::Songs,
                    by: SmartSelection::MostPlayed
                }),
                seed: 99,
            }
        );
        assert_eq!(SmartPlaylistRules::decoded(&rules.encoded()), Some(rules));
        assert_eq!(SmartPlaylistRules::decoded(r#"{"match":"some"}"#), None);
    }

    #[test]
    fn year_text_reads_its_first_four_digits() {
        assert_eq!(SmartSong::year_from_text(Some("1999")), Some(1999));
        assert_eq!(SmartSong::year_from_text(Some(" 1977-05-25")), Some(1977));
        assert_eq!(SmartSong::year_from_text(Some("99")), None);
        assert_eq!(SmartSong::year_from_text(Some("c. 1990")), None);
        assert_eq!(SmartSong::year_from_text(None), None);
    }

    #[test]
    fn a_new_form_starts_with_one_artist_rule_and_needs_a_name_and_text() {
        let mut form = SmartPlaylistForm::new("", None);
        assert_eq!(form.rows().len(), 1);
        assert_eq!(
            (form.rows()[0].field, form.rows()[0].op),
            (F::Artist, O::Contains)
        );
        assert_eq!(form.problem(), Some(Problem::MissingName));
        form.name = "  Mine ".into();
        assert_eq!(form.problem(), Some(Problem::MissingText { row: 0 }));
        let id = form.rows()[0].id;
        form.set_text("Bjork", id);
        assert_eq!(form.problem(), None);
        form.remove_row(id);
        assert_eq!(form.rows().len(), 1);
        assert_eq!(form.cleaned_name(), "Mine");
    }

    #[test]
    fn changing_a_field_to_another_kind_starts_the_rule_over() {
        let mut form = SmartPlaylistForm::new("x", None);
        let id = form.rows()[0].id;
        form.set_text("Bjork", id);
        form.set_field(F::Album, id);
        assert!(form.rows()[0].text == "Bjork" && form.rows()[0].op == O::Contains);
        form.set_field(F::Year, id);
        assert!(
            form.rows()[0].text.is_empty()
                && form.rows()[0].op == O::Is
                && form.rows()[0].shows() == Shows::Number
        );
        assert_eq!(form.problem(), Some(Problem::BadNumber { row: 0 }));
        form.set_operator(O::Between, id);
        form.set_number("１９９０", id);
        assert_eq!(form.problem(), Some(Problem::BadNumber { row: 0 }));
        form.set_upper("1999", id);
        assert_eq!(form.problem(), None);
        form.set_operator(O::InTheLast, id);
        assert_eq!(form.rows()[0].op, O::Between);
        form.set_field(F::Loved, id);
        assert!(form.rows()[0].op == O::IsTrue && form.rows()[0].shows() == Shows::Nothing);
        let added = form.add_row();
        assert!(form
            .rows()
            .last()
            .is_some_and(|row| row.id == added && row.field == F::Loved));
        form.set_field(F::DateAdded, added);
        form.set_number("2", added);
        form.set_unit(SmartDateUnit::Weeks, added);
        assert_eq!(
            form.rules(1).map(|rules| rules.conditions),
            Some(vec![
                SmartCondition::new(F::Loved, O::IsTrue),
                period(F::DateAdded, O::InTheLast, 2.0, SmartDateUnit::Weeks)
            ])
        );
    }

    #[test]
    fn a_limit_needs_a_count_and_a_random_one_keeps_its_seed_until_the_limit_or_rules_change() {
        let stored = SmartPlaylistRules {
            conditions: vec![SmartCondition::new(F::Loved, O::IsTrue)],
            limit: Some(SmartLimit {
                count: 25,
                unit: SmartLimitUnit::Songs,
                by: SmartSelection::Random,
            }),
            seed: 5,
            ..Default::default()
        };
        let mut form = SmartPlaylistForm::new("Loved", Some(&stored));
        assert!(
            form.limited && form.limit_count == "25" && form.limit_by == SmartSelection::Random
        );
        form.name = "Loved songs".into();
        assert_eq!(form.rules(9).map(|rules| rules.seed), Some(5));
        form.limit_count = "0".into();
        assert_eq!(form.problem(), Some(Problem::BadLimit));
        form.limit_count = "30".into();
        assert_eq!(form.rules(9).map(|rules| rules.seed), Some(9));
        form.limited = false;
        form.limit_count = String::new();
        assert_eq!(form.problem(), None);
        assert_eq!(form.rules(9).and_then(|rules| rules.limit), None);
        assert_eq!(SmartPlaylistForm::new("", None).rules(3), None);
    }
}
