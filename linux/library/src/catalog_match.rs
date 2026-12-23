//! Whether what an outside catalogue answers is what it was asked about.
//!
//! MusicBrainz, Deezer, iTunes and Apple Music answer a search with the nearest
//! thing they have. For a private recording, a small band or a release they do
//! not carry, that is somebody else's: The Band's "Greatest Hits" came back as
//! Queen's, and Umm Kulthum with the face of Fairuz. So no cover, year,
//! portrait, preview or link is used before the answer's title and artist agree
//! with the question here, and an answer that does not is no answer.
//!
//! Spelling decides nothing: case, accents, punctuation, "&" beside "and", a
//! leading "The" and the words that only name an edition are read past. A name
//! in another script never agrees by itself, because a catalogue that cannot
//! read a script drops the name and answers with the title alone; it agrees
//! once MusicBrainz lists it among the artist's names ([`Wanted::known_as`]).
//!
//! Mirrors `CatalogMatch` in FlaccyCore; both halves are pinned by the same
//! cases.

use std::collections::{BTreeSet, HashMap};

use flaccy_shared::album_credit::{settled, VARIOUS_ARTISTS};
use flaccy_shared::library_search::{haystack, without_ands, FIELD_BREAK};
use flaccy_shared::lyrics::{clean_title, EDITION_KEYWORDS};

use crate::artist_names::act;
use crate::keys::release_title;

/// How well two titles agree, the weakest first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum TitleMatch {
    /// One is the other without its subtitle, without the artist's name in
    /// front of it, or the half of it in one script: "Legend" and "Legend: The
    /// Best of Bob Marley", "Gold" and "ABBA Gold".
    Loose,
    /// The same once the brackets of one of them are gone: "1989" and "1989
    /// (Taylor's Version)". Two that each say something else in theirs are two
    /// records: "Weezer (Blue Album)" and "Weezer (Green Album)".
    Bare,
    /// The same once the words that only name an edition are gone.
    Clean,
    /// The same as written.
    Written,
}

/// How well two artists agree, the weakest first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ArtistMatch {
    /// One is credited with the other, or they share at least two words: "Nick
    /// Cave" and "Nick Cave & The Bad Seeds", "Hall & Oates" and "Daryl Hall &
    /// John Oates".
    Related,
    /// The same name.
    Same,
}

/// How well an answer agrees with the question, compared by its title first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Agreement {
    pub title: TitleMatch,
    pub artist: ArtistMatch,
}

/// One album or song a catalogue is asked about.
#[derive(Clone, Debug)]
pub struct Wanted {
    text: String,
    credit: String,
    title: Title,
    /// The one it is credited to, then every other name of theirs.
    artists: Vec<Artist>,
}

impl Wanted {
    /// `None` when there is nothing to go by: a song or album without a name or
    /// an artist, or filed under the names that stand in for a missing one. No
    /// catalogue is asked about those.
    pub fn new(title: &str, artist: &str) -> Option<Self> {
        (is_known_title(title) && is_known_artist(artist)).then(|| Self::by(vec![Artist::new(artist)], artist, title))
    }

    fn by(artists: Vec<Artist>, credit: &str, title: &str) -> Self {
        Self { text: release_title(title), credit: credit.to_string(), title: Title::new(title, &artists), artists }
    }

    /// The artist it is credited to, without their guests.
    pub fn artist(&self) -> &str {
        act(&self.credit)
    }

    /// Whether `known_as` has told it more than the name it is credited to.
    pub fn is_known_by_other_names(&self) -> bool {
        self.artists.len() > 1
    }

    /// The same record by an artist who also goes by `names`: in another script
    /// ("宇多田ヒカル" is "Hikaru Utada") or in another year ("Dixie Chicks" are
    /// "The Chicks").
    pub fn known_as(&self, names: &[String]) -> Self {
        let others = names.iter().map(|name| Artist::new(name));
        Self::by(self.artists.iter().cloned().chain(others).collect(), &self.credit, &self.text)
    }

    /// Whether this is a compilation, which a catalogue files under no artist.
    pub fn is_by_various_artists(&self) -> bool {
        self.artists[0].is_various
    }

    /// How well an answer called `title` and credited to any of `credits`
    /// agrees, or `None` when it is something else.
    pub fn agreement<'a>(&self, title: &str, credits: impl IntoIterator<Item = &'a str>) -> Option<Agreement> {
        let artist = credits
            .into_iter()
            .map(Artist::new)
            .filter_map(|credit| self.artists.iter().filter_map(|artist| artist.compared(&credit)).max())
            .max()?;
        self.agreement_by(&Title::new(title, &self.artists), artist)
    }

    /// How well an answer called `title` agrees when its artist does as well as
    /// `artist`, or `None` when it is something else.
    fn agreement_by(&self, title: &Title, artist: ArtistMatch) -> Option<Agreement> {
        let title = self.title.compared(title)?;
        let is_enough = match title {
            TitleMatch::Written | TitleMatch::Clean => true,
            TitleMatch::Bare => !self.is_by_various_artists(),
            TitleMatch::Loose => artist == ArtistMatch::Same && !self.is_by_various_artists(),
        };
        is_enough.then_some(Agreement { title, artist })
    }

    /// The answer that agrees best, the first of equals. `reads` gives an
    /// answer's title and its credit, or `None` for one that is no use.
    pub fn best<'a, T>(&self, found: &'a [T], reads: impl Fn(&'a T) -> Option<(&'a str, &'a str)>) -> Option<&'a T> {
        let mut best: Option<(Agreement, &T)> = None;
        for answer in found {
            let Some(agreement) = reads(answer).and_then(|(title, credit)| self.agreement(title, [credit])) else {
                continue;
            };
            if best.is_none_or(|(kept, _)| agreement > kept) {
                best = Some((agreement, answer));
            }
        }
        best.map(|(_, answer)| answer)
    }

    /// Whether one of `titles` is this record's, so an answer under another
    /// artist may still be it and the artist's other names are worth asking for.
    pub fn is_titled_as_one_of<'a>(&self, titles: impl IntoIterator<Item = &'a str>) -> bool {
        !self.is_by_various_artists()
            && titles.into_iter().any(|title| self.title.compared(&Title::new(title, &self.artists)).is_some())
    }

    /// What to search a catalogue for, in the order to try it: the title as it is
    /// tagged, then without its brackets and edition where that is another
    /// title. A compilation is searched by its title alone, since every
    /// catalogue has its own word for its credit.
    pub fn searches(&self) -> Vec<String> {
        let own = own_title(&self.text, &self.artists).trim();
        let plain = self.plain_title();
        let titles = [Some(own), (plain != own).then_some(plain.as_str())];
        let words = |title| if self.is_by_various_artists() { String::from(title) } else { format!("{} {title}", self.artist()) };
        titles.into_iter().flatten().map(words).collect()
    }

    /// Its title without its brackets, its edition and the dots it trails off
    /// with, which some searches cannot read.
    pub fn plain_title(&self) -> String {
        let own = own_title(&self.text, &self.artists).trim();
        let bare = without_brackets(&cleaned(own));
        let plain = bare.trim_end_matches(['.', '\u{2026}', ' ']);
        String::from(if keys(plain).is_empty() { own } else { plain })
    }
}

/// The songs of a library, kept so that the ones a title and an artist name are
/// found without comparing them all: only the artists who share a name or a word
/// with the one asked for are looked at, and an artist's titles are read the
/// first time one of their songs is asked for.
#[derive(Debug, Default)]
pub struct Shelf<'a> {
    acts: Vec<Act<'a>>,
    named: HashMap<String, Vec<usize>>,
    asked: HashMap<String, Vec<(usize, ArtistMatch)>>,
}

#[derive(Debug)]
struct Act<'a> {
    artist: Artist,
    songs: Vec<(usize, &'a str)>,
    titles: Vec<Title>,
}

impl<'a> Shelf<'a> {
    /// `songs` as their titles and artists, in the order their indices count.
    pub fn new(songs: impl IntoIterator<Item = (&'a str, &'a str)>) -> Self {
        let mut shelf = Self::default();
        let mut known: HashMap<&str, usize> = HashMap::new();
        for (index, (title, artist)) in songs.into_iter().enumerate() {
            let act = *known.entry(artist).or_insert_with(|| shelf.add(Artist::new(artist)));
            shelf.acts[act].songs.push((index, title));
        }
        shelf
    }

    fn add(&mut self, artist: Artist) -> usize {
        for name in artist.names() {
            self.named.entry(name.to_owned()).or_default().push(self.acts.len());
        }
        self.acts.push(Act { artist, songs: Vec::new(), titles: Vec::new() });
        self.acts.len() - 1
    }

    /// Every song that agrees with `title` by `artist`, by its index in the list
    /// this was made with, and how well.
    pub fn songs(&mut self, title: &str, artist: &str) -> Vec<(usize, Agreement)> {
        let Some(wanted) = Wanted::new(title, artist) else {
            return Vec::new();
        };
        let mut found = Vec::new();
        for (act, artist_match) in self.acts_like(&wanted.artists[0], artist) {
            let act = &mut self.acts[act];
            if act.titles.is_empty() {
                let by = std::slice::from_ref(&act.artist);
                act.titles = act.songs.iter().map(|(_, title)| Title::new(title, by)).collect();
            }
            for ((index, _), title) in act.songs.iter().zip(&act.titles) {
                found.extend(wanted.agreement_by(title, artist_match).map(|agreement| (*index, agreement)));
            }
        }
        found
    }

    fn acts_like(&mut self, artist: &Artist, credit: &str) -> Vec<(usize, ArtistMatch)> {
        if let Some(known) = self.asked.get(credit) {
            return known.clone();
        }
        let close: BTreeSet<usize> = artist.names().filter_map(|name| self.named.get(name)).flatten().copied().collect();
        let agreeing: Vec<(usize, ArtistMatch)> =
            close.into_iter().filter_map(|act| Some((act, artist.compared(&self.acts[act].artist)?))).collect();
        self.asked.insert(credit.to_owned(), agreeing.clone());
        agreeing
    }
}

/// Whether `name` and `other` are one artist's name, however it is spelled.
/// Stricter than what an album needs: sharing a member or a word is not enough
/// to show one act the other's face.
pub fn is_same_artist(name: &str, other: &str) -> bool {
    Artist::new(name).compared(&Artist::new(other)) == Some(ArtistMatch::Same)
}

/// Whether `artist` is somebody a catalogue can be asked about. A name that
/// stands in for a missing tag and a compilation's credit are nobody, though
/// Last.fm has a biography of either.
pub fn is_somebody(artist: &str) -> bool {
    is_known_artist(artist) && !is_various_artists(artist)
}

fn is_known_artist(name: &str) -> bool {
    is_known(name, &["unknown", "unknownartist"])
}

fn is_various_artists(name: &str) -> bool {
    settled(name.trim()) == VARIOUS_ARTISTS
}

fn is_known_title(title: &str) -> bool {
    is_known(title, &["unknown", "unknownalbum", "unknowntitle"])
}

fn is_known(name: &str, stand_ins: &[&str]) -> bool {
    let keys = keys(name);
    !keys.is_empty() && !keys.iter().any(|key| stand_ins.contains(&key.as_str()))
}

/// A title in every way it is compared.
#[derive(Clone, Debug)]
struct Title {
    written: Vec<String>,
    clean: Vec<String>,
    bare: Vec<String>,
    loose: Vec<String>,
}

impl Title {
    /// `artists` are the names whose record it is said to be. One disc of a set
    /// goes by the name of the set.
    fn new(text: &str, artists: &[Artist]) -> Self {
        let text = release_title(text);
        let cleaned = cleaned(own_title(&text, artists));
        let mut loose: Vec<String> = artists.iter().filter_map(|artist| without_artist(&cleaned, artist)).collect();
        if let Some((main, _)) = split_off_subtitle(&cleaned) {
            loose.extend(keys(&keeping_numbers(main, &cleaned)));
        }
        loose.extend(parts_by_script(&cleaned).iter().flat_map(|part| keys(&keeping_numbers(part, &cleaned))));
        Self {
            written: keys(&text),
            clean: keys_of(&cleaned, without_edition),
            bare: keys_of(&without_brackets(&cleaned), without_edition),
            loose,
        }
    }

    fn compared(&self, other: &Self) -> Option<TitleMatch> {
        if meet(&self.written, &other.written) {
            Some(TitleMatch::Written)
        } else if meet(&self.clean, &other.clean) {
            Some(TitleMatch::Clean)
        } else if meet(&self.bare, &other.clean) || meet(&self.clean, &other.bare) {
            Some(TitleMatch::Bare)
        } else {
            (meet(&self.loose, &other.clean) || meet(&self.clean, &other.loose)).then_some(TitleMatch::Loose)
        }
    }
}

/// `title` without the artist's name in front of it, as folders and some stores
/// write it: "Fugees - The Score". An album named after its artist keeps its
/// name where only an edition follows it.
fn own_title<'t>(title: &'t str, artists: &[Artist]) -> &'t str {
    match split_off_subtitle(title) {
        Some((main, rest)) if artists.iter().any(|artist| meet(&keys(main), &artist.whole)) && !names_an_edition(rest) => rest,
        _ => title,
    }
}

/// An artist's name in every way it is compared, its guests left out.
#[derive(Clone, Debug)]
struct Artist {
    is_various: bool,
    /// The whole name, and each half of one written in two scripts.
    whole: Vec<String>,
    /// The name without its brackets, and each act a joint credit names.
    joint: Vec<String>,
    words: Vec<String>,
}

impl Artist {
    fn new(credit: &str) -> Self {
        let name = with_article_first(act(credit));
        let mut whole = keys(&name);
        whole.extend(parts_by_script(&name).iter().flat_map(|part| keys(part)));
        let mut joint = keys(&without_groups(&name, |_| true));
        joint.extend(joined_acts(&name).into_iter().flat_map(keys));
        Self { is_various: is_various_artists(&name), whole, joint, words: words(&name) }
    }

    fn compared(&self, other: &Self) -> Option<ArtistMatch> {
        if self.is_various || other.is_various {
            return (self.is_various && other.is_various).then_some(ArtistMatch::Same);
        }
        if meet(&self.whole, &other.whole) {
            return Some(ArtistMatch::Same);
        }
        let is_related = meet(&self.joint, &other.joint)
            || meet(&self.whole, &other.joint)
            || meet(&self.joint, &other.whole)
            || self.shares_words(other);
        is_related.then_some(ArtistMatch::Related)
    }

    /// Everything two names that agree have at least one of, each once.
    fn names(&self) -> impl Iterator<Item = &str> {
        let words = self.words.iter().filter(|word| word.chars().nth(1).is_some());
        self.whole.iter().chain(&self.joint).chain(words).map(String::as_str).collect::<BTreeSet<_>>().into_iter()
    }

    /// Whether every word of the shorter name is in the longer one, and at
    /// least two of them have more than a letter: one word says too little, for
    /// "The Band" is not "Local Band".
    fn shares_words(&self, other: &Self) -> bool {
        let (shorter, longer) =
            if self.words.len() <= other.words.len() { (&self.words, &other.words) } else { (&other.words, &self.words) };
        shorter.iter().filter(|word| word.chars().nth(1).is_some()).count() >= 2
            && shorter.iter().all(|word| longer.contains(word))
    }
}

fn meet(some: &[String], others: &[String]) -> bool {
    some.iter().any(|key| others.contains(key))
}

/// `name` in every way it can be read, each run together without its spaces,
/// the "and"s that join its words and the "The" it begins with.
fn keys(name: &str) -> Vec<String> {
    keys_of(name, |words| words)
}

/// The keys of what `kept` leaves of each reading's words.
fn keys_of(name: &str, kept: impl for<'r, 'w> Fn(&'r [&'w str]) -> &'r [&'w str]) -> Vec<String> {
    let mut keys = Vec::new();
    for reading in haystack(&[name]).split(FIELD_BREAK) {
        let reading = without_ands(reading);
        let key = run_together(kept(without_article(&reading.split(' ').collect::<Vec<_>>())));
        if !key.is_empty() && !keys.contains(&key) {
            keys.push(key);
        }
    }
    keys
}

/// The words of `name` with its punctuation read as word breaks, without the
/// "and"s and the leading "The".
fn words(name: &str) -> Vec<String> {
    let text = haystack(&[name]);
    let spaced = without_ands(text.split(FIELD_BREAK).next().unwrap_or_default());
    without_article(&spaced.split(' ').collect::<Vec<_>>()).iter().map(|word| word.to_string()).collect()
}

fn without_article<'r, 'w>(words: &'r [&'w str]) -> &'r [&'w str] {
    match words {
        ["the", rest @ ..] if !rest.is_empty() => rest,
        _ => words,
    }
}

/// Words as one key. "Volume II" is "Vol. 2"; a name made only of signs keeps
/// them, each in its plainest form: Ed Sheeran's "×" is sold as "x".
fn run_together(words: &[&str]) -> String {
    if words.iter().any(|word| word.contains(char::is_alphanumeric)) {
        return in_digits(words).concat();
    }
    words
        .iter()
        .flat_map(|word| word.chars())
        .map(|sign| match sign {
            '\u{00D7}' => 'x',
            '\u{2010}'..='\u{2015}' | '\u{2212}' => '-',
            _ => sign,
        })
        .collect()
}

/// `words` with every number that says which of several releases this is in
/// digits, behind the shortest form of its word: "Volume II", "Vol. Two" and
/// "vol2" are all "vol" and "2".
fn in_digits(words: &[&str]) -> Vec<String> {
    let mut read: Vec<String> = Vec::with_capacity(words.len());
    for &word in words {
        let split = word.find(|c: char| c.is_ascii_digit()).map(|at| word.split_at(at));
        let joined = split.and_then(|(before, rest)| Some((numbered(before)?, number(rest)?)));
        let apart = read.last().and_then(|before| Some((numbered(before)?, number(word)?)));
        if apart.is_some() {
            read.pop();
        }
        match joined.or(apart) {
            Some((before, number)) => read.extend([before.to_string(), number.to_string()]),
            None => read.push(word.to_string()),
        }
    }
    read
}

/// `word` in its shortest form where a number behind it says which of several
/// releases this is.
fn numbered(word: &str) -> Option<&'static str> {
    Some(match word {
        "vol" | "volume" => "vol",
        "pt" | "part" => "pt",
        _ => {
            const OTHERS: [&str; 10] =
                ["act", "book", "chapter", "episode", "season", "folge", "parte", "partie", "teil", "tome"];
            OTHERS.into_iter().find(|other| *other == word)?
        }
    })
}

/// The number `word` is: in digits, in Roman ones or spelled out.
fn number(word: &str) -> Option<u32> {
    const ROMAN: [&str; 12] = ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x", "xi", "xii"];
    const SPELLED: [&str; 12] =
        ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"];
    let listed = ROMAN.iter().zip(SPELLED).position(|(roman, spelled)| *roman == word || spelled == word);
    listed.map_or_else(|| word.parse().ok(), |at| Some(at as u32 + 1))
}

/// `kept`, cut out of `title`, with every number the cut took that says which
/// of several releases it is: "Greatest Hits (Vol. 2)" is another record than
/// "Greatest Hits" and than "Greatest Hits (Vol. 1)".
fn keeping_numbers(kept: &str, title: &str) -> String {
    let left = numbers(kept);
    let lost = numbers(title).into_iter().filter(|number| !left.contains(number));
    std::iter::once(kept.to_string()).filter(|kept| !kept.is_empty()).chain(lost).collect::<Vec<_>>().join(" ")
}

/// What says which of several releases `title` is, each as "vol 2".
fn numbers(title: &str) -> Vec<String> {
    let words = words(title);
    in_digits(&words.iter().map(String::as_str).collect::<Vec<_>>())
        .windows(2)
        .filter(|pair| numbered(&pair[0]).is_some() && number(&pair[1]).is_some())
        .map(|pair| pair.join(" "))
        .collect()
}

/// Words that end a title only to name its edition: "Rumours Deluxe Edition".
const EDITION_ENDINGS: [&str; 8] =
    ["remaster", "remastered", "deluxe", "edition", "expanded", "reissue", "soundtrack", "ost"];

/// Words that stand before one of those and belong to it.
const EDITION_FILLERS: [&str; 20] = [
    "the", "super", "special", "limited", "digital", "legacy", "collectors", "anniversary", "bonus", "track", "version",
    "original", "official", "motion", "picture", "movie", "film", "game", "tv", "series",
];

/// Words that end a title only to say how long the record is: "Bangarang EP".
const FORMATS: [&str; 2] = ["ep", "single"];

/// The words of a folded title without the ones at its end that name its format
/// or its edition. One word is always left.
fn without_edition<'r, 'w>(words: &'r [&'w str]) -> &'r [&'w str] {
    let mut kept = words;
    if let [rest @ .., last] = kept {
        if !rest.is_empty() && FORMATS.contains(last) {
            kept = rest;
        }
    }
    if !kept.last().is_some_and(|word| EDITION_ENDINGS.contains(word)) {
        return kept;
    }
    while kept.len() > 1 {
        let last = kept[kept.len() - 1];
        let names_an_edition =
            EDITION_ENDINGS.contains(&last) || EDITION_FILLERS.contains(&last) || is_year(last) || is_ordinal(last);
        if !names_an_edition {
            break;
        }
        kept = &kept[..kept.len() - 1];
    }
    kept
}

fn is_year(word: &str) -> bool {
    word.len() == 4 && (word.starts_with("19") || word.starts_with("20")) && word.bytes().all(|byte| byte.is_ascii_digit())
}

fn is_ordinal(word: &str) -> bool {
    ["st", "nd", "rd", "th"]
        .iter()
        .filter_map(|ending| word.strip_suffix(ending))
        .any(|number| !number.is_empty() && number.bytes().all(|byte| byte.is_ascii_digit()))
}

/// Words that mark a bracket or a subtitle as naming the film or show a
/// soundtrack is from, beside the ones that name an edition.
const SOUNDTRACK_WORDS: [&str; 7] = ["soundtrack", "soundtracks", "ost", "score", "picture", "inspired", "cast"];

/// A title without what only says which edition it is: its brackets and
/// subtitle where they name an edition, a soundtrack or a year, and its guests.
fn cleaned(title: &str) -> String {
    let edition_free = clean_title(title);
    let mut kept = without_groups(&edition_free, is_decoration);
    if let Some((main, rest)) = split_off_subtitle(&kept) {
        if is_decoration(rest) {
            kept = main.to_string();
        }
    }
    if keys(&kept).is_empty() {
        title.trim().to_string()
    } else {
        keeping_numbers(&kept, title)
    }
}

fn is_decoration(text: &str) -> bool {
    names_an_edition(text) || words(text).iter().any(|word| SOUNDTRACK_WORDS.contains(&word.as_str()))
}

fn names_an_edition(text: &str) -> bool {
    let words = words(text);
    words.iter().any(|word| EDITION_KEYWORDS.contains(&word.as_str()))
        || words.iter().all(|word| is_year(word) || FORMATS.contains(&word.as_str()))
}

/// `title` without its brackets.
fn without_brackets(title: &str) -> String {
    keeping_numbers(&without_groups(title, |_| true), title)
}

/// `title` without the bracketed parts `drops` names, trimmed. A bracket that
/// never closes runs to the end, which is how a tag cut short looks.
fn without_groups(title: &str, drops: impl Fn(&str) -> bool) -> String {
    let mut kept = String::with_capacity(title.len());
    let mut rest = title;
    while let Some(open) = rest.find(['(', '[', '{']) {
        kept.push_str(&rest[..open]);
        let end = end_of_group(&rest[open..]);
        let group = &rest[open..open + end];
        if !drops(group) {
            kept.push_str(group);
        }
        rest = &rest[open + end..];
    }
    kept.push_str(rest);
    kept.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Where the bracket that begins `text` ends, past its last sign.
fn end_of_group(text: &str) -> usize {
    let mut depth = 0usize;
    for (at, sign) in text.char_indices() {
        match sign {
            '(' | '[' | '{' => depth += 1,
            ')' | ']' | '}' => depth -= 1,
            _ => {}
        }
        if depth == 0 {
            return at + sign.len_utf8();
        }
    }
    text.len()
}

const SUBTITLE_SEPARATORS: [&str; 4] = [" - ", " \u{2013} ", " \u{2014} ", ": "];

/// What stands before and after the first sign that sets a subtitle apart.
fn split_off_subtitle(title: &str) -> Option<(&str, &str)> {
    let (at, length) =
        SUBTITLE_SEPARATORS.iter().filter_map(|sign| title.find(sign).map(|at| (at, sign.len()))).min()?;
    let (main, rest) = (title[..at].trim(), title[at + length..].trim());
    (!main.is_empty() && !rest.is_empty()).then_some((main, rest))
}

/// The key of a title that begins with its artist's name without it: "Gold"
/// for ABBA's "ABBA Gold". `None` when it does not, or is nothing else.
fn without_artist(title: &str, artist: &Artist) -> Option<String> {
    let title = words(title);
    let rest = title.strip_prefix(artist.words.as_slice()).filter(|rest| !rest.is_empty() && !artist.words.is_empty())?;
    let rest: Vec<&str> = rest.iter().map(String::as_str).collect();
    Some(run_together(without_edition(&rest)))
}

/// "Beatles, The" as it is said.
fn with_article_first(name: &str) -> String {
    const ENDING: &str = ", the";
    match name.len().checked_sub(ENDING.len()).and_then(|at| name.split_at_checked(at)) {
        Some((rest, ending)) if ending.eq_ignore_ascii_case(ENDING) => format!("The {rest}"),
        _ => name.to_string(),
    }
}

/// What joins the acts of a joint credit.
const JOINERS: [&str; 11] =
    [";", ",", " / ", " \u{00D7} ", " x ", " & ", " + ", " vs. ", " vs ", " with ", " and "];

/// Each act a joint credit names, or none for a credit that names one.
fn joined_acts(name: &str) -> Vec<&str> {
    let lowered = name.to_ascii_lowercase();
    let mut acts = Vec::new();
    let mut start = 0;
    while let Some((at, length)) =
        JOINERS.iter().filter_map(|joiner| lowered[start..].find(joiner).map(|at| (start + at, joiner.len()))).min()
    {
        acts.push(name[start..at].trim());
        start = at + length;
    }
    if acts.is_empty() {
        return acts;
    }
    acts.push(name[start..].trim());
    acts
}

/// The halves of a name written in two scripts, one a script: "BTS" and
/// "방탄소년단" for "BTS (방탄소년단)". None for a name in one script, or with both in
/// one word, which is how "Official髭男dism" is written.
fn parts_by_script(name: &str) -> Vec<String> {
    let mut parts: Vec<(u32, String)> = Vec::new();
    let mut current = None;
    for word in name.split(|c: char| c.is_whitespace() || "()[]{}/|".contains(c)).filter(|word| !word.is_empty()) {
        let mut scripts = word.chars().filter_map(script);
        if let Some(first) = scripts.next() {
            if scripts.any(|script| script != first) {
                return Vec::new();
            }
            current = Some(first);
        }
        let Some(script) = current else { continue };
        match parts.iter_mut().find(|(known, _)| *known == script) {
            Some((_, part)) => {
                part.push(' ');
                part.push_str(word);
            }
            None => parts.push((script, word.to_string())),
        }
    }
    if parts.len() < 2 {
        return Vec::new();
    }
    parts.into_iter().map(|(_, part)| part).filter(|part| part.chars().filter_map(script).nth(1).is_some()).collect()
}

/// Which script a letter belongs to, `None` for a digit or a sign. Chinese
/// characters and both Japanese syllabaries count as one, since a name mixes
/// them; scripts without a number of their own are told apart by where they
/// stand in Unicode.
fn script(c: char) -> Option<u32> {
    if !c.is_alphabetic() {
        return None;
    }
    Some(match c as u32 {
        0x0000..=0x024F | 0x1E00..=0x1EFF | 0x2C60..=0x2C7F | 0xA720..=0xA7FF | 0xFB00..=0xFB06 | 0xFF21..=0xFF5A => 0,
        0x0370..=0x03FF | 0x1F00..=0x1FFF => 1,
        0x0400..=0x052F | 0x2DE0..=0x2DFF | 0xA640..=0xA69F => 2,
        0x0600..=0x06FF | 0x0750..=0x077F | 0x08A0..=0x08FF | 0xFB50..=0xFDFF | 0xFE70..=0xFEFF => 3,
        0x1100..=0x11FF | 0x3130..=0x318F | 0xA960..=0xA97F | 0xAC00..=0xD7FF => 4,
        0x3005..=0x3007
        | 0x3040..=0x30FF
        | 0x31F0..=0x31FF
        | 0x3400..=0x9FFF
        | 0xF900..=0xFAFF
        | 0xFF66..=0xFF9F
        | 0x20000..=0x3FFFF => 5,
        other => 0x100 + (other >> 7),
    })
}

#[cfg(test)]
mod tests {
    use super::ArtistMatch as A;
    use super::TitleMatch as T;
    use super::*;

    /// A title and who it is by.
    type Name = (&'static str, &'static str);
    type Agreement = Option<(TitleMatch, ArtistMatch)>;

    /// What was asked for, what came back, and how well they agree.
    const ALBUMS: [(Name, Name, Agreement); 95] = [
        (("Lungs", "Florence + The Machine"), ("Lungs", "Florence + The Machine"), Some((T::Written, A::Same))),
        (("Lungs", "Florence and the Machine"), ("LUNGS", "Florence + the Machine"), Some((T::Written, A::Same))),
        (("Bookends", "Simon and Garfunkel"), ("Bookends", "Simon & Garfunkel"), Some((T::Written, A::Same))),
        (("Appetite for Destruction", "Guns N' Roses"), ("Appetite For Destruction (Super Deluxe Edition)", "Guns N’ Roses"), Some((T::Clean, A::Same))),
        (("The Black Album", "Jay Z"), ("The Black Album", "JAŸ-Z"), Some((T::Written, A::Same))),
        (("Straight Outta Compton", "N.W.A."), ("Straight Outta Compton", "N.W.A"), Some((T::Written, A::Same))),
        (("M!ssundaztood", "Pink"), ("M!ssundaztood (Expanded Edition)", "P!nk"), Some((T::Clean, A::Same))),
        (("Long.Live.ASAP", "ASAP Rocky"), ("LONG.LIVE.A$AP", "A$AP Rocky"), Some((T::Written, A::Same))),
        (("Ágætis byrjun", "Sigur Ros"), ("Agaetis Byrjun", "Sigur Rós"), Some((T::Written, A::Same))),
        (("Soul Mining", "The The"), ("Soul Mining", "The The"), Some((T::Written, A::Same))),
        (("Abbey Road (Remastered)", "Beatles, The"), ("Abbey Road (Remastered 2009)", "The Beatles"), Some((T::Clean, A::Same))),
        (("Abbey Road", "The Beatles"), ("Abbey Road (2019 Mix)", "The Beatles"), Some((T::Bare, A::Same))),
        (("1989", "Taylor Swift"), ("1989 (Deluxe)", "Taylor Swift"), Some((T::Clean, A::Same))),
        (("1989", "Taylor Swift"), ("1989 (Taylor's Version)", "Taylor Swift"), Some((T::Bare, A::Same))),
        (("Rumours Deluxe Edition", "Fleetwood Mac"), ("Rumours", "Fleetwood Mac"), Some((T::Clean, A::Same))),
        (("Ready to Die", "The Notorious B.I.G."), ("Ready To Die the Remaster", "The Notorious B.I.G."), Some((T::Clean, A::Same))),
        (("Exodus", "Bob Marley & The Wailers"), ("Exodus 30th Anniversary Edition", "Bob Marley & The Wailers"), Some((T::Clean, A::Same))),
        (("Bangarang EP", "Skrillex"), ("Bangarang", "Skrillex"), Some((T::Clean, A::Same))),
        (("Dance No More - Single", "Harry Styles"), ("Dance No More", "Harry Styles"), Some((T::Clean, A::Same))),
        (("Burial - EP", "Burial"), ("Burial", "Burial"), Some((T::Clean, A::Same))),
        (("Queen - Deluxe Edition", "Queen"), ("Queen (2011 Remaster)", "Queen"), Some((T::Clean, A::Same))),
        (("Bangarang (EP)", "Skrillex"), ("Bangarang", "Skrillex"), Some((T::Clean, A::Same))),
        (("Interstellar OST", "Hans Zimmer"), ("Interstellar (Original Motion Picture Soundtrack)", "Hans Zimmer"), Some((T::Clean, A::Same))),
        (("Hot Fuss, Volume 2", "The Killers"), ("Hot Fuss, Vol. 2", "The Killers"), Some((T::Written, A::Same))),
        (("Pink Floyd - The Wall (1979)", "Pink Floyd"), ("The Wall", "Pink Floyd"), Some((T::Clean, A::Same))),
        (("The Band - Music from Big Pink", "The Band"), ("Music From Big Pink", "The Band"), Some((T::Clean, A::Same))),
        (("The Score", "Fugees"), ("Fugees - The Score", "Fugees"), Some((T::Clean, A::Same))),
        (("Gold", "ABBA"), ("ABBA Gold", "ABBA"), Some((T::Loose, A::Same))),
        (("Legend", "Bob Marley & The Wailers"), ("Legend: The Best of Bob Marley and the Wailers (Deluxe Edition)", "Bob Marley & The Wailers"), Some((T::Loose, A::Same))),
        (("÷", "Ed Sheeran"), ("÷ (Deluxe)", "Ed Sheeran"), Some((T::Clean, A::Same))),
        (("×", "Ed Sheeran"), ("x (Deluxe Edition)", "Ed Sheeran"), Some((T::Clean, A::Same))),
        (("( )", "Sigur Rós"), ("()", "Sigur Rós"), Some((T::Written, A::Same))),
        (("Louden Up Now", "!!!"), ("Louden Up Now", "!!!"), Some((T::Written, A::Same))),
        (("Private Eyes", "Hall & Oates"), ("Private Eyes (Expanded Edition)", "Daryl Hall & John Oates"), Some((T::Clean, A::Related))),
        (("Doggystyle", "Snoop Doggy Dogg"), ("Doggystyle", "Snoop Dogg"), Some((T::Written, A::Related))),
        (("Purple Rain", "Prince and The Revolution"), ("Purple Rain", "Prince"), Some((T::Written, A::Related))),
        (("Watch the Throne", "Kanye West & Jay-Z"), ("Watch The Throne (Deluxe)", "JAY Z"), Some((T::Clean, A::Related))),
        (("Band on the Run", "Paul McCartney & Wings"), ("Band On The Run", "Wings"), Some((T::Written, A::Related))),
        (("Moon Safari", "Air (French Band)"), ("Moon Safari", "Air"), Some((T::Written, A::Related))),
        (("Beethoven: Symphonies Nos. 5 & 6", "Herbert von Karajan"), ("Beethoven: Symphonies Nos. 5 & 6", "Berliner Philharmoniker, Herbert von Karajan"), Some((T::Written, A::Related))),
        (("Timber", "Pitbull feat. Ke$ha"), ("Timber (feat. Kesha)", "Pitbull"), Some((T::Clean, A::Same))),
        (("First Love", "宇多田ヒカル"), ("First Love (Remastered 2014)", "Hikaru Utada"), None),
        (("LOVE", "中島美嘉"), ("LOVE", "Mika Nakashima"), None),
        (("Группа крови", "Кино"), ("Группа крови", "Kino"), None),
        (("Fantasy", "周杰倫 (Jay Chou)"), ("Fantasy", "Jay Chou"), Some((T::Written, A::Same))),
        (("Map of the Soul : 7", "BTS (방탄소년단)"), ("MAP OF THE SOUL : 7", "방탄소년단"), Some((T::Written, A::Same))),
        (("范特西 Fantasy", "周杰倫"), ("范特西", "周杰伦"), None),
        (("范特西", "周杰倫"), ("范特西", "周杰伦"), None),
        (("范特西 Fantasy", "Jay Chou"), ("Fantasy", "Jay Chou"), Some((T::Loose, A::Same))),
        (("화양연화 pt.1", "BTS"), ("The Most Beautiful Moment in Life, Pt. 1", "BTS"), None),
        (("화양연화", "BTS"), ("The Most Beautiful Moment in Life", "BTS"), None),
        (("范特西", "周杰倫"), ("Score", "2CELLOS"), None),
        (("Pulp Fiction", "Various Artists"), ("Pulp Fiction (Music From The Motion Picture)", "Various Artists"), Some((T::Clean, A::Same))),
        (("Pulp Fiction", "V.A."), ("Pulp Fiction: Music From the Motion Picture", "Various"), Some((T::Clean, A::Same))),
        (("Greatest Hits", "Various Artists"), ("Greatest Hits (80s)", "Various Artists"), None),
        (("Score", "Various Artists"), ("Score", "2CELLOS"), None),
        (("Pulp Fiction", "Dick Dale"), ("Pulp Fiction", "Various Artists"), None),
        (("Greatest Hits", "The Band"), ("Greatest Hits II", "Queen"), None),
        (("Greatest Hits", "Local Band"), ("Greatest Hits", "The Band"), None),
        (("Greatest Hits", "Queen"), ("Greatest Hits II", "Queen"), None),
        (("Led Zeppelin IV", "Led Zeppelin"), ("Led Zeppelin II (Deluxe Edition)", "Led Zeppelin"), None),
        (("Led Zeppelin", "Led Zeppelin"), ("Led Zeppelin II", "Led Zeppelin"), None),
        (("÷", "Ed Sheeran"), ("x (Deluxe Edition)", "Ed Sheeran"), None),
        (("+", "Ed Sheeran"), ("=", "Ed Sheeran"), None),
        (("Thriller", "Uncle Bob and the Tractors"), ("Thriller", "Eddie & the Hot Rods"), None),
        (("Hello", "Sisters of the Lake"), ("Hello", "Eyes of Autumn"), None),
        (("The Album", "Velvet Teacups"), ("Russian Roulette - The 3rd Mini Album", "Red Velvet"), None),
        (("Soul Mining", "The The"), ("Mining the Soul", "Rita MacNeil"), None),
        (("The Interview", "Night Owls"), ("The Interview Sessions", "Night Owls"), None),
        (("The Black Album", "Jay Z"), ("Collision Course", "JAY Z"), None),
        (("Lungs", "Florence + The Machine"), ("Between Two Lungs", "Florence + The Machine"), None),
        (("Map of the Soul : 7", "BTS"), ("MAP OF THE SOUL : PERSONA", "BTS"), None),
        (("Demo", "Sunday Choir"), ("Demo", "Sunday Service Choir"), Some((T::Written, A::Related))),
        (("Hybrid Theory (20th Anniversary Edition)", "Linkin Park"), ("Hybrid Theory (20th anniversary edition)", "Linkin Park"), Some((T::Written, A::Same))),
        (("Album Title (Deluxe Edi", "Night Owls"), ("Album Title", "Night Owls"), Some((T::Clean, A::Same))),
        (("Album Title (Live at the Fi", "Night Owls"), ("Album Title", "Night Owls"), Some((T::Bare, A::Same))),
        (("1989 (Deluxe)", "Taylor Swift"), ("1989 (Taylor's Version)", "Taylor Swift"), Some((T::Bare, A::Same))),
        (("Weezer (Blue Album)", "Weezer"), ("Weezer", "Weezer"), Some((T::Bare, A::Same))),
        (("Weezer (Blue Album)", "Weezer"), ("Weezer (Green Album)", "Weezer"), None),
        (("Closer (Live)", "Night Owls"), ("Closer (Acoustic)", "Night Owls"), None),
        (("Greatest Hits (Vol. 1)", "Queen"), ("Greatest Hits (Vol. 2)", "Queen"), None),
        (("Greatest Hits (Vol. 2)", "Queen"), ("Greatest Hits", "Queen"), None),
        (("Greatest Hits", "Queen"), ("Greatest Hits: Vol. 2", "Queen"), None),
        (("Greatest Hits (Vol. 2 Deluxe Edition)", "Queen"), ("Greatest Hits", "Queen"), None),
        (("Greatest Hits (Vol. 2)", "Queen"), ("Greatest Hits, Volume II", "Queen"), Some((T::Written, A::Same))),
        (("Greatest Hits (Vol. 2) [FLAC]", "Queen"), ("Greatest Hits, Vol. 2", "Queen"), Some((T::Bare, A::Same))),
        (("Greatest Hits: Volume Two - Remastered", "Queen"), ("Greatest Hits, Vol.2", "Queen"), Some((T::Clean, A::Same))),
        (("Another Brick in the Wall (Part 2)", "Pink Floyd"), ("Another Brick In The Wall, Pt. 2", "Pink Floyd"), Some((T::Written, A::Same))),
        (("Another Brick in the Wall (Part 2)", "Pink Floyd"), ("Another Brick In The Wall, Pt. 1", "Pink Floyd"), None),
        (("화양연화 pt.1", "BTS"), ("화양연화 pt.2", "BTS"), None),
        (("화양연화 pt.1", "BTS"), ("화양연화", "BTS"), None),
        (("The Score (Disc 2)", "Fugees"), ("The Score", "Fugees"), Some((T::Written, A::Same))),
        (("The Score CD1", "Fugees"), ("The Score (Expanded Edition)", "Fugees"), Some((T::Clean, A::Same))),
        (("Pulp Fiction (CD 1)", "Various Artists"), ("Pulp Fiction (Music From The Motion Picture)", "Various Artists"), Some((T::Clean, A::Same))),
        (("Queen - Disc 1", "Queen"), ("Queen", "Queen"), Some((T::Written, A::Same))),
    ];

    /// The same, with the other names its artist goes by.
    const KNOWN: [(Name, &[&str], Name, Agreement); 10] = [
        (("First Love", "宇多田ヒカル"), &["Hikaru Utada", "宇多田光"], ("First Love (Remastered 2014)", "Hikaru Utada"), Some((T::Clean, A::Same))),
        (("Группа крови", "Kino"), &["Кино", "Kino"], ("Группа крови", "Кино"), Some((T::Written, A::Same))),
        (("范特西", "周杰伦"), &["周杰倫", "Jay Chou"], ("范特西", "周杰倫"), Some((T::Written, A::Same))),
        (("Traveler", "Official髭男dism"), &["OFFICIAL HIGE DANDISM"], ("Traveler", "OFFICIAL HIGE DANDISM"), Some((T::Written, A::Same))),
        (("Kifak Inta", "Fairuz"), &["فيروز", "Fairouz"], ("Kifak Inta", "Fairouz"), Some((T::Written, A::Same))),
        (("Home", "Dixie Chicks"), &["The Chicks", "Dixie Chicks"], ("Home", "The Chicks"), Some((T::Written, A::Same))),
        (("Dixie Chicks - Home", "The Chicks"), &["Dixie Chicks"], ("Home", "The Chicks"), Some((T::Clean, A::Same))),
        (("Greatest Hits", "วงข้างบ้าน"), &[], ("Greatest Hits", "The Cure"), None),
        (("Fantasy", "周杰倫"), &["Jay Chou"], ("Score", "2CELLOS"), None),
        (("Live", "Кино"), &["Kino"], ("Live", "AC/DC"), None),
    ];

    const UNKNOWN: [(&str, &str); 5] = [
        ("Unknown Album", "Queen"),
        ("Greatest Hits", "Unknown Artist"),
        ("Greatest Hits", "[unknown]"),
        ("", "Queen"),
        ("Greatest Hits", "  "),
    ];

    const ARTISTS: [(&str, &str, bool); 22] = [
        ("Simon and Garfunkel", "Simon & Garfunkel", true),
        ("Beatles", "The Beatles", true),
        ("Beatles, The", "The Beatles", true),
        ("Beyonce", "Beyoncé", true),
        ("Kesha", "Ke$ha", true),
        ("AC/DC", "ACDC", true),
        ("!!!", "!!!", true),
        ("Pitbull feat. Ne-Yo", "Pitbull", true),
        ("鄧麗君", "鄧麗君 (Teresa Teng)", true),
        ("BTS (방탄소년단)", "BTS", true),
        ("Local Band", "The Local Band", true),
        ("The The", "The Theme", false),
        ("The Four Neighbours", "4 Non Blondes", false),
        ("Sunday Choir", "Sunday Service Choir", false),
        ("Simon & Garfunkel", "Simon", false),
        ("Kanye West & Jay-Z", "Jay-Z", false),
        ("Nirvana (UK)", "Nirvana", false),
        ("أم كلثوم", "Fairuz", false),
        ("Various Artists", "George Gershwin", false),
        ("宇多田ヒカル", "Hikaru Utada", false),
        ("Snoop Doggy Dogg", "Snoop Dogg", false),
        ("Garage Kids", "Garage King", false),
    ];

    #[test]
    fn an_answer_counts_only_when_its_title_and_artist_agree() {
        for ((title, artist), (found, by), expected) in ALBUMS {
            let wanted = Wanted::new(title, artist).unwrap();
            let agreement = wanted.agreement(found, [by]).map(|agreement| (agreement.title, agreement.artist));
            assert_eq!(agreement, expected, "{title} by {artist} against {found} by {by}");
        }
    }

    #[test]
    fn agreeing_works_both_ways() {
        for ((title, artist), (found, by), expected) in ALBUMS {
            let turned = Wanted::new(found, by).unwrap().agreement(title, [artist]);
            assert_eq!(turned.map(|agreement| (agreement.title, agreement.artist)), expected, "{found} by {by} against {title} by {artist}");
        }
    }

    #[test]
    fn an_artist_is_found_under_every_name_they_go_by_and_under_no_other() {
        for ((title, artist), names, (found, by), expected) in KNOWN {
            let names: Vec<String> = names.iter().map(|name| name.to_string()).collect();
            let agreement = Wanted::new(title, artist).unwrap().known_as(&names).agreement(found, [by]);
            assert_eq!(agreement.map(|found| (found.title, found.artist)), expected, "{title} by {artist} against {found} by {by}");
        }
        let four_seasons = Wanted::new("Four Seasons", "Orchestra of the Third Floor").unwrap();
        assert_eq!(four_seasons.agreement("Four Seasons", ["Vivaldi; The Bach Orchestra", "Vivaldi", "Вивальди"]), None);
        assert_eq!(four_seasons.known_as(&[]).agreement("Four Seasons", ["Orchestra of the Third Floor"]).map(|found| found.artist), Some(A::Same));
    }

    #[test]
    fn a_record_is_searched_as_tagged_and_then_plainly() {
        let searches = |title: &str, artist: &str| Wanted::new(title, artist).unwrap().searches();
        assert_eq!(searches("Pink Floyd - The Wall (1979) [FLAC]", "Pink Floyd"), ["Pink Floyd The Wall (1979) [FLAC]", "Pink Floyd The Wall"]);
        assert_eq!(searches("Timber - Single", "Pitbull feat. Ke$ha"), ["Pitbull Timber - Single", "Pitbull Timber"]);
        assert_eq!(searches("Abbey Road (2019 Mix)", "The Beatles"), ["The Beatles Abbey Road (2019 Mix)", "The Beatles Abbey Road"]);
        assert_eq!(searches("(What's the Story) Morning Glory?", "Oasis"), ["Oasis (What's the Story) Morning Glory?", "Oasis Morning Glory?"]);
        assert_eq!(searches("The Wall", "Pink Floyd"), ["Pink Floyd The Wall"]);
        assert_eq!(searches("( )", "Sigur Rós"), ["Sigur Rós ( )"]);
        assert_eq!(searches("Pulp Fiction", "V.A."), ["Pulp Fiction"]);
        let plain = |title: &str| Wanted::new(title, "Nirvana").unwrap().plain_title();
        assert_eq!(plain("Silver For Monsters..."), "Silver For Monsters");
        assert_eq!(plain("Lithium (Remastered 2021)"), "Lithium");
        assert_eq!(plain("Hello (feat. X)"), "Hello");
        assert_eq!(plain("Bleach (Volume II) [FLAC]"), "Bleach vol 2");
        assert_eq!(searches("Bleach (Disc 2)", "Nirvana"), ["Nirvana Bleach"]);
        assert_eq!(plain("..."), "...");
    }

    #[test]
    fn only_a_title_that_agrees_makes_the_artists_other_names_worth_asking_for() {
        let wanted = Wanted::new("First Love", "宇多田ヒカル").unwrap();
        assert!(wanted.is_titled_as_one_of(["Deep River", "First Love (Remastered 2014)"]));
        assert!(!wanted.is_titled_as_one_of(["Deep River", "Hello"]));
        assert!(!Wanted::new("Greatest Hits", "Various Artists").unwrap().is_titled_as_one_of(["Greatest Hits"]));
    }

    #[test]
    fn nothing_is_asked_about_a_record_without_a_name() {
        for (title, artist) in UNKNOWN {
            assert!(Wanted::new(title, artist).is_none(), "{title} by {artist}");
        }
        assert!(Wanted::new("Unknown Pleasures", "Joy Division").is_some());
    }

    #[test]
    fn a_name_that_stands_in_for_another_is_nobody() {
        for name in ["", " ", "Unknown", "unknown artist", "[unknown]", "<Unknown Artist>", "Various Artists", "various", "V.A."] {
            assert!(!is_somebody(name), "{name}");
        }
        for name in ["The Unknowns", "Unknown Mortal Orchestra", "!!!", "周杰伦", "Various Cruelties"] {
            assert!(is_somebody(name), "{name}");
        }
    }

    #[test]
    fn one_artist_is_never_taken_for_another() {
        for (name, other, are_one) in ARTISTS {
            assert_eq!(is_same_artist(name, other), are_one, "{name} and {other}");
            assert_eq!(is_same_artist(other, name), are_one, "{other} and {name}");
        }
    }

    #[test]
    fn the_best_answer_is_taken_wherever_it_stands_and_the_first_of_equals() {
        let found = [
            ("1989 (Taylor's Version)", "Taylor Swift", 1),
            ("1989 (Deluxe)", "Taylor Swift", 2),
            ("1989", "Ryan Adams", 3),
            ("1989 (Deluxe Edition)", "Taylor Swift", 4),
        ];
        let wanted = Wanted::new("1989", "Taylor Swift").unwrap();
        assert_eq!(wanted.best(&found, |&(title, artist, _)| Some((title, artist))).map(|found| found.2), Some(2));
        assert_eq!(wanted.best(&found[2..3], |&(title, artist, _)| Some((title, artist))), None);
        assert_eq!(wanted.best(&found, |_| None), None);
    }

    #[test]
    fn a_name_of_any_shape_is_read_without_a_panic() {
        let pieces = ["(", ")", "[", "", " - ", ": ", "é", "×", "÷", "The ", ", The", "範", "ß", "İ", "&", " and ", "\u{301}", "👩‍🎤", "1989", " x "];
        for a in pieces {
            for b in pieces {
                for c in pieces {
                    let name = format!("{a}{b}{c}");
                    assert_eq!(is_same_artist(&name, &name), !keys(&name).is_empty(), "{name:?}");
                    if let Some(wanted) = Wanted::new(&name, &name) {
                        assert_eq!(wanted.agreement(&name, [name.as_str()]).map(|found| found.title), Some(T::Written), "{name:?}");
                    }
                }
            }
        }
    }
}
