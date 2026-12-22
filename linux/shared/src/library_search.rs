//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/LibrarySearch.swift`.
//!
//! How a typed query finds an album, an artist, a song or a playlist, the same
//! on every client. Text is folded before it is compared: case and accents go,
//! and punctuation is read both as a word break and as nothing at all, so
//! "ac dc", "acdc" and "AC/DC" all meet. A query is cut into words and every
//! word must be found somewhere in the row, in any order and in any field, so
//! "beatles abbey" finds Abbey Road.
//!
//! Names hold signs that nobody types. "And", in the listener's own language,
//! finds "&", "+" and "'n'", so "simon and garfunkel" and "guns and roses" find
//! both acts. A sign that stands for a letter is read as that letter as well,
//! so "asap rocky" finds A$AP Rocky. A sign typed beside words rules no row
//! out; typed alone it finds the names that hold it, so "÷" finds "÷ (Deluxe)".
//!
//! `rank` says how well a name answers the query, which is the order results
//! are shown in.

use std::borrow::Cow;
use std::cell::RefCell;
use std::sync::LazyLock;

/// Keeps the fields of one haystack, and the readings of one field, apart. A
/// query word can never contain it, so a match can never straddle two.
pub const FIELD_BREAK: char = '\n';

/// How well a name answers a query, best first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Rank {
    /// The name is the query.
    Exact,
    /// The name begins with the query as typed.
    Prefix,
    /// Every word of the query begins a word of the name.
    WordPrefix,
    /// Every word of the query is somewhere in the name.
    Contains,
    /// The name alone does not answer it; the row's other fields do.
    Elsewhere,
}

/// What each letter with a mark, each ligature and each variant of a letter is
/// read as, lowercase only. Letters outside it are compared as written.
const LETTER_FOLDS: [(&str, &str); 63] = [
    ("1", "¹"),
    ("2", "²"),
    ("3", "³"),
    ("a", "àáâãäåāăąǎǟǡǻȁȃȧḁạảấầẩẫậắằẳẵặª"),
    ("b", "ḃḅḇ"),
    ("c", "çćĉċčḉ"),
    ("d", "ďḋḍḏḑḓđð"),
    ("e", "èéêëēĕėęěȅȇȩḕḗḙḛḝẹẻẽếềểễệ"),
    ("f", "ḟ"),
    ("g", "ĝğġģǧǵḡ"),
    ("h", "ĥȟḣḥḧḩḫẖħ"),
    ("i", "ìíîïĩīĭįǐȉȋḭḯỉịı"),
    ("j", "ĵǰ"),
    ("k", "ķǩḱḳḵ"),
    ("l", "ĺļľḷḹḻḽł"),
    ("m", "ḿṁṃ"),
    ("n", "ñńņňǹṅṇṉṋŋ"),
    ("o", "òóôõöōŏőơǒǫǭȍȏȫȭȯȱṍṏṑṓọỏốồổỗộớờởỡợøǿº"),
    ("p", "ṕṗ"),
    ("r", "ŕŗřȑȓṙṛṝṟ"),
    ("s", "śŝşšșṡṣṥṧṩ"),
    ("t", "ţťțṫṭṯṱẗŧ"),
    ("u", "ùúûüũūŭůűųưǔǖǘǚǜȕȗṳṵṷṹṻụủứừửữự"),
    ("v", "ṽṿ"),
    ("w", "ŵẁẃẅẇẉẘ"),
    ("x", "ẋẍ"),
    ("y", "ýÿŷȳẏẙỳỵỷỹ"),
    ("z", "źżžẑẓẕ"),
    ("α", "άἀἁἂἃἄἅἆἇὰάᾀᾁᾂᾃᾄᾅᾆᾇᾰᾱᾲᾳᾴᾶᾷ"),
    ("ε", "έἐἑἒἓἔἕὲέ"),
    ("η", "ήἠἡἢἣἤἥἦἧὴήᾐᾑᾒᾓᾔᾕᾖᾗῂῃῄῆῇ"),
    ("ι", "ΐίϊἰἱἲἳἴἵἶἷὶίῐῑῒΐῖῗ"),
    ("ο", "όὀὁὂὃὄὅὸό"),
    ("ρ", "ῤῥ"),
    ("σ", "ς"),
    ("υ", "ΰϋύὐὑὒὓὔὕὖὗὺύῠῡῢΰῦῧ"),
    ("ω", "ώὠὡὢὣὤὥὦὧὼώᾠᾡᾢᾣᾤᾥᾦᾧῲῳῴῶῷ"),
    ("а", "ӑӓ"),
    ("г", "ѓ"),
    ("е", "ѐёӗ"),
    ("ж", "ӂӝ"),
    ("з", "ӟ"),
    ("и", "йѝӣӥ"),
    ("к", "ќ"),
    ("о", "ӧ"),
    ("у", "ўӯӱӳ"),
    ("ч", "ӵ"),
    ("ы", "ӹ"),
    ("э", "ӭ"),
    ("і", "ї"),
    ("ѵ", "ѷ"),
    ("ә", "ӛ"),
    ("ө", "ӫ"),
    ("ا", "أإآٱ"),
    ("ه", "ة"),
    ("و", "ؤ"),
    ("ي", "ىئ"),
    ("ae", "æǣǽ"),
    ("ij", "ĳ"),
    ("no", "№"),
    ("oe", "œ"),
    ("ss", "ß"),
    ("th", "þ"),
];

static FOLDED_LETTERS: LazyLock<Vec<(char, &'static str)>> = LazyLock::new(|| {
    let mut table: Vec<(char, &'static str)> = LETTER_FOLDS
        .iter()
        .flat_map(|&(folded, letters)| letters.chars().map(move |letter| (letter, folded)))
        .collect();
    table.sort_unstable();
    table
});

fn fold_letter(letter: char) -> Option<&'static str> {
    FOLDED_LETTERS
        .binary_search_by_key(&letter, |&(known, _)| known)
        .ok()
        .map(|at| FOLDED_LETTERS[at].1)
}

/// The words for "and", folded, in the languages Flaccy speaks that write it
/// apart from its neighbours, and the "n" of rock 'n' roll.
const AND_WORDS: [&str; 17] =
    ["and", "n", "und", "et", "y", "e", "ed", "og", "och", "en", "ja", "dan", "i", "и", "ve", "va", "و"];

/// Whether `word` is how a name writes "and".
fn is_written_and(word: &str) -> bool {
    matches!(word, "&" | "+" | "n" | "and")
}

/// Whether some name in `haystack` joins two words with an "and" of its own.
fn holds_and(haystack: &str) -> bool {
    [" & ", " + ", " n ", " and "].iter().any(|and| haystack.contains(and))
}

/// A mark that belongs to the letter before it: an accent, an Arabic vowel, or
/// the stroke that stretches an Arabic word.
fn is_mark(c: char) -> bool {
    matches!(c, '\u{0300}'..='\u{036F}' | '\u{0640}' | '\u{064B}'..='\u{065F}' | '\u{0670}')
}

/// The plain form of a full-width letter, digit or sign, which is how Japanese
/// tags may write a Latin name.
fn half_width(c: char) -> char {
    match c {
        '\u{FF01}'..='\u{FF5E}' => char::from_u32(c as u32 - 0xFEE0).unwrap_or(c),
        _ => c,
    }
}

/// What a character is to the word it stands in.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Kind {
    Letter,
    Mark,
    Sign,
    Space,
}

/// Hands the folded letters of `c` to `keep` and says what `c` is.
fn fold_char(c: char, mut keep: impl FnMut(char)) -> Kind {
    if c.is_ascii() {
        if c.is_ascii_alphanumeric() {
            keep(c.to_ascii_lowercase());
            return Kind::Letter;
        }
        return if c.is_ascii_whitespace() { Kind::Space } else { Kind::Sign };
    }
    if c.is_whitespace() {
        return Kind::Space;
    }
    if is_mark(c) {
        return Kind::Mark;
    }
    let mut kind = Kind::Sign;
    for lower in c.to_lowercase() {
        if let Some(letters) = fold_letter(lower) {
            letters.chars().for_each(&mut keep);
            kind = Kind::Letter;
        } else if is_mark(lower) {
            kind = Kind::Letter;
        } else if lower.is_alphanumeric() {
            keep(lower);
            kind = Kind::Letter;
        }
    }
    kind
}

fn break_word(text: &mut String) {
    if !text.is_empty() && !text.ends_with(' ') {
        text.push(' ');
    }
}

fn end_word(text: &mut String) {
    if text.ends_with(' ') {
        text.pop();
    }
}

/// A text made only of signs, as it is compared: "÷", "&", "!!!".
fn push_signs(out: &mut String, signs: &str) {
    out.extend(signs.chars().map(half_width).flat_map(char::to_lowercase));
}

/// One name or one typed word in every way it can be read. Each reading is
/// lowercase and unaccented and holds single spaces between words with none at
/// either end.
#[derive(Default)]
struct Folded {
    /// Punctuation read as a word break: "ac dc".
    spaced: String,
    /// Punctuation read as nothing: "acdc".
    joined: String,
    /// Signs that stand for a letter read as that letter: "asap rocky" for
    /// "A$AP Rocky". Empty when there is none.
    lettered: String,
    /// Words made only of signs kept in their place: "simon & garfunkel".
    /// Empty when there is none, or nothing else.
    signed: String,
}

impl Folded {
    fn clear(&mut self) {
        self.spaced.clear();
        self.joined.clear();
        self.lettered.clear();
        self.signed.clear();
    }

    fn fill(&mut self, text: &str) {
        self.clear();
        let Self { spaced, joined, .. } = self;
        let (mut word_has_letters, mut word_has_signs) = (false, false);
        let (mut holds_sign_words, mut may_hold_letter_signs) = (false, false);
        for c in text.chars().map(half_width) {
            let kind = fold_char(c, |letter| {
                spaced.push(letter);
                joined.push(letter);
            });
            match kind {
                Kind::Letter => word_has_letters = true,
                Kind::Mark => {}
                Kind::Sign => {
                    break_word(spaced);
                    word_has_signs = true;
                    holds_sign_words |= matches!(c, '&' | '+');
                    may_hold_letter_signs |= matches!(c, '$' | '!' | '×');
                }
                Kind::Space => {
                    break_word(spaced);
                    break_word(joined);
                    holds_sign_words |= word_has_signs && !word_has_letters;
                    (word_has_letters, word_has_signs) = (false, false);
                }
            }
        }
        holds_sign_words |= word_has_signs && !word_has_letters;
        end_word(spaced);
        end_word(joined);
        if spaced.is_empty() {
            return;
        }
        if may_hold_letter_signs {
            self.fill_lettered(text);
        }
        if holds_sign_words {
            self.fill_signed(text);
        }
    }

    /// "$" is an s and "×" an x wherever they stand, and "!" is an i between
    /// two letters: A$AP Rocky, SPY×FAMILY and P!nk, but not Help!
    fn fill_lettered(&mut self, text: &str) {
        let lettered = &mut self.lettered;
        let mut after_letter = false;
        let mut rest = text.chars().map(half_width).peekable();
        while let Some(c) = rest.next() {
            let read = match c {
                '$' => 's',
                '×' => 'x',
                '!' if after_letter && rest.peek().is_some_and(|next| next.is_alphanumeric()) => 'i',
                _ => c,
            };
            let kind = fold_char(read, |letter| lettered.push(letter));
            if kind == Kind::Space {
                break_word(lettered);
            }
            after_letter = kind == Kind::Letter;
        }
        end_word(lettered);
        if *lettered == self.joined {
            lettered.clear();
        }
    }

    /// Keeps the words made only of signs, and gives "&" and "+" a place of
    /// their own even where a name writes them against its words.
    fn fill_signed(&mut self, text: &str) {
        let signed = &mut self.signed;
        for word in text.split_whitespace() {
            break_word(signed);
            let start = signed.len();
            let mut has_letters = false;
            for c in word.chars().map(half_width) {
                match fold_char(c, |letter| signed.push(letter)) {
                    Kind::Letter => has_letters = true,
                    Kind::Sign => {
                        break_word(signed);
                        if matches!(c, '&' | '+') {
                            signed.push(c);
                            signed.push(' ');
                        }
                    }
                    Kind::Mark | Kind::Space => {}
                }
            }
            if !has_letters {
                signed.truncate(start);
                push_signs(signed, word);
            }
        }
        end_word(signed);
    }

    /// Every reading that says something the ones before it do not.
    fn readings(&self) -> impl Iterator<Item = &str> {
        let all = [&self.spaced, &self.joined, &self.lettered, &self.signed];
        (0..all.len())
            .filter(move |&at| !all[at].is_empty() && !all[..at].contains(&all[at]))
            .map(move |at| all[at].as_str())
    }
}

thread_local! {
    static FOLD_SCRATCH: RefCell<Folded> = RefCell::new(Folded::default());
    static HAYSTACK_SCRATCH: RefCell<String> = const { RefCell::new(String::new()) };
}

/// Appends one field to a haystack in every way it can be read, or the signs
/// themselves for a name made of nothing else ("÷", "!!!"), which would
/// otherwise fold away.
fn push_field(out: &mut String, field: &str) {
    FOLD_SCRATCH.with(|scratch| {
        let mut folded = scratch.borrow_mut();
        folded.fill(field);
        if !out.is_empty() {
            out.push(FIELD_BREAK);
        }
        if folded.spaced.is_empty() {
            push_signs(out, field.trim());
            return;
        }
        for (at, reading) in folded.readings().enumerate() {
            if at > 0 {
                out.push(FIELD_BREAK);
            }
            out.push_str(reading);
        }
    });
}

/// What a query is matched against for one row: every field folded and kept
/// apart. Build it once per row and keep it when the rows outlive a keystroke.
pub fn haystack(fields: &[&str]) -> String {
    let mut out = String::with_capacity(fields.iter().map(|field| field.len() + 1).sum());
    for field in fields {
        push_field(&mut out, field);
    }
    out
}

/// One word of a typed query.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Word {
    /// Every way it can be read, the one without its punctuation first.
    readings: Vec<String>,
    /// Whether it may stand for the "and" a name writes in its own way.
    is_and: bool,
    /// Whether a row that does not hold it is ruled out. A sign typed beside
    /// words rules nothing out, for names are written with it and without.
    is_required: bool,
}

impl Word {
    /// The word at `index` of a query of `count` words. The first is never an
    /// "and", and a single letter is one only between two words: the "y" that
    /// ends "simon y" may be the start of the next.
    fn new(text: &str, index: usize, count: usize, folded: &mut Folded) -> Self {
        folded.fill(text);
        if folded.spaced.is_empty() {
            let mut signs = String::new();
            push_signs(&mut signs, text);
            let is_and = index > 0 && is_written_and(&signs);
            return Self { readings: vec![signs], is_and, is_required: false };
        }
        let mut readings = vec![folded.joined.clone()];
        for reading in [&folded.spaced, &folded.lettered] {
            if !reading.is_empty() && !readings.contains(reading) {
                readings.push(reading.clone());
            }
        }
        let is_and = index > 0
            && AND_WORDS.contains(&folded.joined.as_str())
            && (index + 1 < count || folded.joined.chars().nth(1).is_some());
        Self { readings, is_and, is_required: true }
    }

    fn is_in(&self, haystack: &str) -> bool {
        self.readings.iter().any(|reading| haystack.contains(reading.as_str()))
            || (self.is_and && holds_and(haystack))
    }

    fn begins_a_word(&self, haystack: &str) -> bool {
        let begins = |reading: &String| {
            haystack
                .match_indices(reading.as_str())
                .any(|(at, _)| at == 0 || matches!(haystack.as_bytes()[at - 1], b' ' | b'\n'))
        };
        self.readings.iter().any(begins) || (self.is_and && holds_and(haystack))
    }

    /// The word read the `way`-th way, or without its punctuation when it has
    /// fewer.
    fn reading(&self, way: usize) -> &str {
        self.readings.get(way).unwrap_or(&self.readings[0])
    }
}

/// A typed query, cut into folded words.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Query {
    words: Vec<Word>,
}

impl Query {
    pub fn new(text: &str) -> Self {
        let mut folded = Folded::default();
        let typed: Vec<&str> = text.split_whitespace().collect();
        let mut words: Vec<Word> = typed
            .iter()
            .enumerate()
            .map(|(index, word)| Word::new(word, index, typed.len(), &mut folded))
            .collect();
        if !words.iter().any(|word| word.is_required) {
            for word in &mut words {
                word.is_required = true;
                word.is_and = false;
            }
        }
        Self { words }
    }

    /// A query of nothing but spaces asks for nothing and matches every row.
    pub fn is_empty(&self) -> bool {
        self.words.is_empty()
    }

    /// Whether every word of the query is in a haystack built by [`haystack`].
    pub fn matches_haystack(&self, haystack: &str) -> bool {
        self.words.iter().all(|word| !word.is_required || word.is_in(haystack))
    }

    /// Whether every word of the query is in one of `fields`. Folds the fields
    /// into a buffer it keeps, so filtering a long list allocates nothing.
    pub fn matches(&self, fields: &[&str]) -> bool {
        if self.is_empty() {
            return true;
        }
        HAYSTACK_SCRATCH.with(|scratch| {
            let mut scratch = scratch.borrow_mut();
            scratch.clear();
            for field in fields {
                push_field(&mut scratch, field);
            }
            self.matches_haystack(&scratch)
        })
    }

    /// How well a row named `name` answers the query, or `None` when the name
    /// and the row's `other` fields together do not hold every word of it. The
    /// name is judged by the whole query and by the words the other fields do
    /// not answer (the title in "metallica one"), and the better of the two
    /// counts, so the song called One comes before a song that merely mentions
    /// both words in its title.
    pub fn rank(&self, name: &str, other: &[&str]) -> Option<Rank> {
        if self.is_empty() {
            return None;
        }
        let name_text = haystack(&[name]);
        let other_text = haystack(other);
        let all: Vec<&Word> = self.words.iter().collect();
        let left: Vec<&Word> = self.words.iter().filter(|word| !word.is_in(&other_text)).collect();
        let by_all = Self::rank_in_name(&all, &name_text);
        if left.len() == all.len() {
            return by_all;
        }
        by_all.into_iter().chain(Self::rank_in_name(&left, &name_text)).min()
    }

    /// How well a name answers `words`, or `None` when it lacks one it must
    /// hold. A sign it does not hold says nothing about it.
    fn rank_in_name(words: &[&Word], name_text: &str) -> Option<Rank> {
        let mut held: Vec<&Word> = Vec::with_capacity(words.len());
        for word in words {
            if word.is_in(name_text) {
                held.push(word);
            } else if word.is_required {
                return None;
            }
        }
        if held.is_empty() {
            return Some(Rank::Elsewhere);
        }
        let mut names: Vec<Cow<'_, str>> = name_text.split(FIELD_BREAK).map(Cow::Borrowed).collect();
        if holds_and(name_text) {
            let without: Vec<Cow<'_, str>> = names.iter().map(|name| Cow::Owned(without_ands(name))).collect();
            names.extend(without);
        }
        let phrases = Self::phrases(&held);
        let run_together: String = held.iter().map(|word| word.reading(0)).collect();
        if names.iter().any(|name| *name == run_together || phrases.iter().any(|phrase| name == phrase)) {
            return Some(Rank::Exact);
        }
        if names.iter().any(|name| phrases.iter().any(|phrase| name.starts_with(phrase.as_str()))) {
            return Some(Rank::Prefix);
        }
        if held.iter().all(|word| word.begins_a_word(name_text)) {
            return Some(Rank::WordPrefix);
        }
        Some(Rank::Contains)
    }

    /// `words` as one phrase: once for each way they can be read, and once
    /// more without the "and"s among them.
    fn phrases(words: &[&Word]) -> Vec<String> {
        let ways = words.iter().map(|word| word.readings.len()).max().unwrap_or(0);
        let phrase = |way: usize, with_ands: bool| {
            let read: Vec<&str> =
                words.iter().filter(|word| with_ands || !word.is_and).map(|word| word.reading(way)).collect();
            read.join(" ")
        };
        let mut phrases: Vec<String> = (0..ways).map(|way| phrase(way, true)).collect();
        if words.iter().any(|word| word.is_and) && !words.iter().all(|word| word.is_and) {
            phrases.extend((0..ways).map(|way| phrase(way, false)));
        }
        phrases
    }
}

/// A folded name without the "and"s that join its words: "guns roses". One
/// that begins or ends it joins nothing and stays.
pub fn without_ands(name: &str) -> String {
    let words: Vec<&str> = name.split(' ').collect();
    let joins = |at: usize| at > 0 && at + 1 < words.len() && is_written_and(words[at]);
    let kept: Vec<&str> = (0..words.len()).filter(|&at| !joins(at)).map(|at| words[at]).collect();
    kept.join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    const HAYSTACKS: [(&[&str], &str); 28] = [
        (&["Abbey Road", "The Beatles"], "abbey road\nthe beatles"),
        (&["AC/DC"], "ac dc\nacdc"),
        (&["Sigur Rós", "Ágætis byrjun"], "sigur ros\nagaetis byrjun"),
        (&["Don't Stop Me Now"], "don t stop me now\ndont stop me now"),
        (&["R.E.M."], "r e m\nrem"),
        (&["÷"], "÷"),
        (&["  !!!  "], "!!!"),
        (&["Motörhead", "Björk", "Mötley Crüe"], "motorhead\nbjork\nmotley crue"),
        (&["Straße", "ŁÓDŹ", "İstanbul"], "strasse\nlodz\nistanbul"),
        (&["Beyonce\u{0301}"], "beyonce"),
        (&["東京事変  スポーツ"], "東京事変 スポーツ"),
        (&["Jay-Z", ""], "jay z\njayz\n"),
        (&["Simon & Garfunkel"], "simon garfunkel\nsimon & garfunkel"),
        (&["Florence + the Machine"], "florence the machine\nflorence + the machine"),
        (&["Tom&Jerry"], "tom jerry\ntomjerry\ntom & jerry"),
        (&["Guns N' Roses"], "guns n roses"),
        (&["÷ (Deluxe)"], "deluxe\n÷ deluxe"),
        (&["A$AP Rocky"], "a ap rocky\naap rocky\nasap rocky"),
        (&["$uicideboy$"], "uicideboy\nsuicideboys"),
        (&["P!nk", "Help!"], "p nk\npnk\npink\nhelp"),
        (&["Hunter × Hunter"], "hunter hunter\nhunter x hunter\nhunter × hunter"),
        (&["Sơn Tùng M-TP"], "son tung m tp\nson tung mtp"),
        (&["Ștefan Bănică"], "stefan banica"),
        (&["Артём Ёлкин"], "артем елкин"),
        (&["Νότης Σφακιανάκης"], "νοτησ σφακιανακησ"),
        (&["أُمّ كُلْثُوم"], "ام كلثوم"),
        (&["Ｐｅｒｆｕｍｅ＆Ｃｏ"], "perfume co\nperfumeco\nperfume & co"),
        (&["E=MC²"], "e mc2\nemc2"),
    ];

    const MATCHES: [(&str, &[&str], bool); 58] = [
        ("", &["anything"], true),
        ("   ", &["anything"], true),
        ("ROAD", &["Abbey Road", "The Beatles"], true),
        ("beatles abbey", &["Abbey Road", "The Beatles"], true),
        ("abbey beatles road", &["Abbey Road", "The Beatles"], true),
        ("beatles revolver", &["Abbey Road", "The Beatles"], false),
        ("sigur ros", &["Sigur Rós"], true),
        ("SIGUR RÓS", &["Sigur Ros"], true),
        ("acdc", &["AC/DC"], true),
        ("ac dc", &["AC/DC"], true),
        ("ac/dc", &["AC/DC"], true),
        ("ac-dc", &["ACDC"], true),
        ("ac/dc", &["AC DC"], true),
        ("jay-z", &["Jay Z"], true),
        ("dont stop", &["Don't Stop Me Now"], true),
        ("don't", &["Dont Stop Me Now"], true),
        ("rem", &["R.E.M."], true),
        ("r.e.m.", &["REM"], true),
        ("÷", &["÷"], true),
        ("÷", &["÷ (Deluxe)"], true),
        ("÷", &["Divide"], false),
        ("!!!", &["!!!"], true),
        ("roadthe", &["Abbey Road", "The Beatles"], false),
        ("jayz", &["Jay-Z"], true),
        ("東京", &["東京事変"], true),
        ("simon and garfunkel", &["Simon & Garfunkel"], true),
        ("simon & garfunkel", &["Simon & Garfunkel"], true),
        ("simon & garfunkel", &["Simon and Garfunkel"], true),
        ("simon and", &["Simon & Garfunkel"], true),
        ("simon and garfunkel", &["Paul Simon"], false),
        ("guns and roses", &["Guns N' Roses"], true),
        ("guns & roses", &["Guns N' Roses"], true),
        ("guns n roses", &["Guns & Roses"], true),
        ("florence and the machine", &["Florence + the Machine"], true),
        ("earth wind and fire", &["Earth, Wind & Fire"], true),
        ("tom and jerry", &["Tom&Jerry"], true),
        ("ich und ich", &["Ich & Ich"], true),
        ("chino y nacho", &["Chino & Nacho"], true),
        ("bigflo et oli", &["Bigflo & Oli"], true),
        ("samir och viktor", &["Samir & Viktor"], true),
        ("and", &["Simon & Garfunkel"], false),
        ("you and i", &["You & Me"], false),
        ("rock and roll", &["Rock Steady", "Rolling Stones"], false),
        ("ed sheeran ÷", &["Divide", "Ed Sheeran"], true),
        ("+", &["Florence + the Machine"], true),
        ("+", &["Simon & Garfunkel"], false),
        ("asap rocky", &["A$AP Rocky"], true),
        ("a$ap", &["ASAP Rocky"], true),
        ("suicideboys", &["$uicideboy$"], true),
        ("pink", &["P!nk"], true),
        ("p!nk", &["Pink"], true),
        ("helpi", &["Help!"], false),
        ("spy x family", &["SPY×FAMILY"], true),
        ("son tung", &["Sơn Tùng M-TP"], true),
        ("ام كلثوم", &["أم كلثوم"], true),
        ("perfume", &["Ｐｅｒｆｕｍｅ"], true),
        ("สว", &["สวัสดี"], true),
        ("ส", &["สิ่งของ"], true),
    ];

    const RANKS: [(&str, &str, &[&str], Option<Rank>); 44] = [
        ("abbey road", "Abbey Road", &[], Some(Rank::Exact)),
        ("acdc", "AC/DC", &[], Some(Rank::Exact)),
        ("ac dc", "AC/DC", &[], Some(Rank::Exact)),
        ("ac/dc", "AC DC", &[], Some(Rank::Exact)),
        ("abbey", "Abbey Road", &[], Some(Rank::Prefix)),
        ("abbey ro", "Abbey Road", &[], Some(Rank::Prefix)),
        ("road", "Abbey Road", &[], Some(Rank::WordPrefix)),
        ("ro ab", "Abbey Road", &[], Some(Rank::WordPrefix)),
        ("bey", "Abbey Road", &[], Some(Rank::Contains)),
        ("road bey", "Abbey Road", &[], Some(Rank::Contains)),
        ("beatles", "Abbey Road", &["The Beatles"], Some(Rank::Elsewhere)),
        ("beatles abbey", "Abbey Road", &["The Beatles"], Some(Rank::Prefix)),
        ("abbey road", "Come Together", &["The Beatles", "Abbey Road"], Some(Rank::Elsewhere)),
        ("abbey road", "Abbey Road", &["The Beatles", "Abbey Road"], Some(Rank::Exact)),
        ("abbey road", "Abbey Road Medley", &["Abbey"], Some(Rank::Prefix)),
        ("metallica one", "One", &["Metallica", "...And Justice for All"], Some(Rank::Exact)),
        ("metallica one", "One [Live cover on Metallica]", &["KoRn", "Live & Rare"], Some(Rank::WordPrefix)),
        ("metallica one", "Spit Out the Bone", &["Metallica", "Hardwired"], Some(Rank::Contains)),
        ("metallica two", "One", &["Metallica", "...And Justice for All"], None),
        ("stones", "Abbey Road", &["The Beatles"], None),
        ("", "Abbey Road", &[], None),
        ("bjork", "Björk", &[], Some(Rank::Exact)),
        ("simon and garfunkel", "Simon & Garfunkel", &[], Some(Rank::Exact)),
        ("simon & garfunkel", "Simon & Garfunkel", &[], Some(Rank::Exact)),
        ("simon & garfunkel", "Simon and Garfunkel", &[], Some(Rank::Exact)),
        ("simon garfunkel", "Simon & Garfunkel", &[], Some(Rank::Exact)),
        ("simon garfunkel", "Simon and Garfunkel", &[], Some(Rank::Exact)),
        ("simon and", "Simon & Garfunkel", &[], Some(Rank::Prefix)),
        ("simon and gar", "Simon & Garfunkel", &[], Some(Rank::Prefix)),
        ("garfunkel and simon", "Simon & Garfunkel", &[], Some(Rank::WordPrefix)),
        ("simon and garfunkel bookends", "Bookends", &["Simon & Garfunkel"], Some(Rank::Exact)),
        ("simon and garfunkel hearts and bones", "Hearts and Bones", &["Simon & Garfunkel"], Some(Rank::Exact)),
        ("metallica and", "Love & Hate", &["Metallica"], Some(Rank::WordPrefix)),
        ("and justice for all", "...And Justice for All", &["Metallica"], Some(Rank::Exact)),
        ("guns and roses", "Guns N' Roses", &[], Some(Rank::Exact)),
        ("you and me", "You and Me", &["Alice & Bob"], Some(Rank::Exact)),
        ("a$ap rocky", "ASAP Rocky", &[], Some(Rank::Exact)),
        ("asap", "A$AP Rocky", &[], Some(Rank::Prefix)),
        ("÷", "÷", &[], Some(Rank::Exact)),
        ("÷", "÷ (Deluxe)", &[], Some(Rank::Prefix)),
        ("ed sheeran ÷", "÷", &["Ed Sheeran"], Some(Rank::Exact)),
        ("ed sheeran ÷", "÷ (Deluxe)", &["Ed Sheeran"], Some(Rank::Prefix)),
        ("ed sheeran ÷", "+", &["Ed Sheeran"], Some(Rank::Elsewhere)),
        ("ed sheeran ÷", "Ed Sheeran", &[], Some(Rank::Exact)),
    ];

    #[test]
    fn haystacks_match_the_shared_vectors() {
        for (fields, expected) in HAYSTACKS {
            assert_eq!(haystack(fields), expected, "{fields:?}");
        }
    }

    #[test]
    fn matches_agree_with_the_shared_vectors() {
        for (query, fields, expected) in MATCHES {
            let query_words = Query::new(query);
            assert_eq!(query_words.matches(fields), expected, "{query:?} in {fields:?}");
            if !query_words.is_empty() {
                assert_eq!(
                    query_words.matches_haystack(&haystack(fields)),
                    expected,
                    "{query:?} in the haystack of {fields:?}"
                );
            }
        }
    }

    #[test]
    fn ranks_agree_with_the_shared_vectors() {
        for (query, name, other, expected) in RANKS {
            assert_eq!(Query::new(query).rank(name, other), expected, "{query:?} for {name:?}");
        }
    }

    /// Every row a query matches has a rank and every row it does not has none,
    /// so no list can hold a row the ranked results leave out.
    #[test]
    fn a_row_has_a_rank_exactly_when_it_matches() {
        for (query, _, _) in MATCHES {
            let query = Query::new(query);
            for (_, fields, _) in MATCHES {
                let ranked = query.rank(fields[0], &fields[1..]).is_some();
                assert_eq!(ranked, !query.is_empty() && query.matches(fields), "{query:?} for {fields:?}");
            }
        }
    }

    #[test]
    fn no_letter_is_folded_two_ways() {
        for pair in FOLDED_LETTERS.windows(2) {
            assert_ne!(pair[0].0, pair[1].0, "{pair:?}");
        }
    }

    #[test]
    fn ranks_order_best_first() {
        let mut ranks = [Rank::Elsewhere, Rank::Contains, Rank::Exact, Rank::WordPrefix, Rank::Prefix];
        ranks.sort();
        assert_eq!(
            ranks,
            [Rank::Exact, Rank::Prefix, Rank::WordPrefix, Rank::Contains, Rank::Elsewhere]
        );
    }
}
