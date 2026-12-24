//! How Discover tells that a name in the library and one in its catalogue mean
//! the same artist or album.
//!
//! The library's own keys decide what is grouped on a page, so they keep apart
//! what only might be one. Here an album must not look missing because its
//! files say "and" for "&", "Vol. One" for "Volume 1" or "20th Anniversary
//! Edition" without brackets: the base of a title leaves out what people write
//! in more than one way, and the library's key beside it tells apart the few
//! albums this runs together.
//!
//! Mirrors `DiscoverNames.swift` in FlaccyCore; both halves are pinned by the
//! same cases.

use flaccy_shared::discover::world::{Keys, Title};

use crate::artist_names;
use crate::hygiene;
use crate::keys::{normalize, without_edition};

/// How Discover compares names.
pub const KEYS: Keys = Keys { artist, title };

/// Words people put into a name and leave out of it.
const SMALL: [&str; 2] = ["the", "and"];
/// What an edition is called by a word of its own at the end of a title.
const EDITIONS: &[&str] = &["deluxe", "edition", "reissue", "remaster", "remastered"];
/// Words that belong to such a word when they stand right before it.
const BEFORE_AN_EDITION: &[&str] = &["bonus", "collector", "collectors", "expanded", "extended", "legacy", "limited", "platinum", "special", "super", "track"];
/// Words that only say which edition right before the word "edition" itself.
const BEFORE_THE_WORD: &[&str] = &["anniversary", "diamond", "digital", "european", "gold", "international", "japan", "japanese", "standard", "tour", "uk", "us"];
/// Where in the world a pressing is from, alone in brackets.
const PLACES: &[&str] = &["australia", "eu", "europe", "germany", "import", "japan", "japanese", "uk", "us", "usa", "u.s."];
/// What begins the part of a title that says it is a film's or a game's music.
const SOUNDTRACK: &[&[&str]] = &[
    &["original", "motion", "picture"],
    &["original", "soundtrack"],
    &["original", "score"],
    &["original", "music"],
    &["original", "game"],
    &["original", "video", "game"],
    &["original", "movie"],
    &["original", "film"],
    &["original", "series"],
    &["original", "television"],
    &["original", "tv"],
    &["original", "cast"],
    &["original", "broadway"],
    &["original", "london"],
    &["motion", "picture"],
    &["music", "from"],
    &["music", "inspired"],
    &["soundtrack"],
    &["ost"],
    &["o", "s", "t"],
];
const NUMBERS: [&str; 10] = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];
const ROMAN: [&str; 10] = ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x"];

/// The keys the artist of a credit may be known by, the fullest first: "Simon
/// & Garfunkel" is looked for before "Simon", and "deadmau5 & Kaskade", whom
/// nobody lists together, is found as deadmau5.
pub fn names(credit: &str) -> Vec<String> {
    let act = artist_names::act(credit);
    let mut names = vec![artist(act)];
    let lead = artist(hygiene::primary_artist_slice(act));
    if lead != names[0] {
        names.push(lead);
    }
    names
}

/// What an artist's whole name is compared by; a name of signs alone ("!!!")
/// by the signs.
fn artist(name: &str) -> String {
    let words = without_small(words(&in_plain_letters(name)));
    if words.is_empty() { format!("\u{1}{}", name.trim().to_lowercase()) } else { words.concat() }
}

fn title(title: &str) -> Title {
    Title { base: base(title), exact: hygiene::consolidation_base_title(title) }
}

fn base(title: &str) -> String {
    let text = without_edition(&without_pressing(&in_plain_letters(title)), &hygiene::CONSOLIDATION_KEYWORDS);
    let mut words = without_small(words(without_year_in_front(&text)));
    words.truncate(before_the_edition(&words));
    words.truncate(before_the_soundtrack(&words));
    words.truncate(before_the_ep(&words));
    number_the_volumes(&mut words);
    if words.is_empty() { hygiene::consolidation_base_title(title) } else { words.concat() }
}

/// `name` in small letters, its apostrophes gone and the signs that stand for
/// a letter as that letter: "Ke$ha", "P!nk", "4×4=12".
fn in_plain_letters(name: &str) -> String {
    let letters: Vec<char> = name.chars().flat_map(char::to_lowercase).collect();
    let is_letter = |at: Option<usize>| at.and_then(|at| letters.get(at)).is_some_and(|letter| letter.is_alphabetic());
    letters
        .iter()
        .enumerate()
        .filter_map(|(at, letter)| match letter {
            '\'' | '\u{2018}' | '\u{2019}' | '\u{2bc}' => None,
            '$' => Some('s'),
            '\u{d7}' => Some('x'),
            '!' if is_letter(at.checked_sub(1)) && is_letter(Some(at + 1)) => Some('i'),
            letter => Some(*letter),
        })
        .collect()
}

fn words(text: &str) -> Vec<String> {
    text.split(|letter: char| !letter.is_alphanumeric()).map(normalize).filter(|word| !word.is_empty()).collect()
}

/// `words` without the small ones, or all of them when they are all small.
fn without_small(words: Vec<String>) -> Vec<String> {
    if words.iter().all(|word| SMALL.contains(&word.as_str())) {
        return words;
    }
    words.into_iter().filter(|word| !SMALL.contains(&word.as_str())).collect()
}

/// "1994 - Southernplayalisticadillacmuzik" without the year somebody sorts
/// their folders by.
fn without_year_in_front(title: &str) -> &str {
    match title.split_once(" - ") {
        Some((year, rest)) if is_year(year.trim()) && !rest.trim().is_empty() => rest,
        _ => title,
    }
}

/// `title` without the brackets that hold only where a pressing is from or
/// which year's mix it has.
fn without_pressing(title: &str) -> String {
    let says_only_that = |inside: &str| {
        let inside = inside.trim();
        PLACES.contains(&inside) || inside.strip_suffix(" mix").map(|year| year.trim_end_matches(" stereo")).is_some_and(is_year)
    };
    let mut out = String::with_capacity(title.len());
    let mut rest = title;
    while let Some(open) = rest.find(['(', '[']) {
        let Some(length) = rest[open + 1..].find([')', ']']) else { break };
        let close = open + 1 + length;
        out.push_str(&rest[..open]);
        if !says_only_that(&rest[open + 1..close]) {
            out.push_str(&rest[open..=close]);
        }
        rest = &rest[close + 1..];
    }
    out.push_str(rest);
    out
}

/// How many of `words` stand before those that end a title by saying which
/// edition it is, as "20th Anniversary Edition" and "2011 Remaster" do. One is
/// always left.
fn before_the_edition(words: &[String]) -> usize {
    let mut kept = words.len();
    let mut after = "";
    while kept > 1 {
        let (before, word) = (words[kept - 2].as_str(), words[kept - 1].as_str());
        let says_edition = match word {
            _ if EDITIONS.contains(&word) => true,
            "version" => BEFORE_AN_EDITION.contains(&before) || EDITIONS.contains(&before),
            "anniversary" if is_ordinal(before) => true,
            _ if is_ordinal(word) => after == "anniversary",
            _ if is_year(word) => EDITIONS.contains(&after) || after.is_empty() && EDITIONS.contains(&before),
            _ => !after.is_empty() && BEFORE_AN_EDITION.contains(&word) || matches!(after, "edition" | "version") && BEFORE_THE_WORD.contains(&word),
        };
        if !says_edition {
            break;
        }
        after = word;
        kept -= 1;
    }
    kept
}

/// How many of `words` stand before "Original Motion Picture Soundtrack" and
/// whatever else says so; all of them where it begins the title.
fn before_the_soundtrack(words: &[String]) -> usize {
    let begins = |at: usize| SOUNDTRACK.iter().any(|said| words.len() >= at + said.len() && words[at..].iter().zip(*said).all(|(word, other)| word == other));
    (1..words.len()).find(|at| begins(*at)).unwrap_or(words.len())
}

/// How many of `words` stand before the "EP" or "E.P." stores put at the end.
fn before_the_ep(words: &[String]) -> usize {
    match words {
        [_, .., last] if last == "ep" => words.len() - 1,
        [_, .., e, p] if e == "e" && p == "p" => words.len() - 2,
        _ => words.len(),
    }
}

/// Writes "Volume One", "Vol. I" and "Vol. 1" alike, and the parts of a work.
fn number_the_volumes(words: &mut [String]) {
    for at in 0..words.len() {
        let short = match words[at].as_str() {
            "volume" | "vol" => "vol",
            "part" | "pt" => "pt",
            _ => continue,
        };
        words[at] = short.into();
        if let Some(next) = words.get_mut(at + 1) {
            if let Some(number) = [NUMBERS, ROMAN].iter().find_map(|names| names.iter().position(|name| name == next)) {
                *next = (number + 1).to_string();
            }
        }
    }
}

fn is_year(word: &str) -> bool {
    word.len() == 4 && (word.starts_with("19") || word.starts_with("20")) && word.bytes().all(|digit| digit.is_ascii_digit())
}

fn is_ordinal(word: &str) -> bool {
    ["st", "nd", "rd", "th"].iter().filter_map(|end| word.strip_suffix(end)).any(|number| !number.is_empty() && number.bytes().all(|digit| digit.is_ascii_digit()))
}

/// Names that mean the same and names that do not, which both halves replay.
#[cfg(test)]
pub mod cases {
    pub const TITLES: &[(&str, &str, bool)] = &[
        ("Meteora", "Meteora 20th Anniversary Edition", true),
        ("Whitesnake 1987", "1987  30th Anniversary Edition", false),
        ("1987", "1987  30th Anniversary Edition", true),
        ("The Poison", "The Poison (Special Edition) [UK]", true),
        ("4\u{d7}4=12", "4x4=12", true),
        ("Pearl Jam", "Pearl Jam (2017 Mix)", true),
        ("Revolver", "Revolver (2022 stereo mix) [Super Deluxe]", true),
        ("Southernplayalisticadillacmuzik", "1994 - Southernplayalisticadillacmuzik", true),
        ("1984", "1984 - Remastered", true),
        ("The Dark Side of the Moon", "Dark Side Of The Moon (50th Anniversary)", true),
        ("Mellon Collie and the Infinite Sadness", "Mellon Collie & The Infinite Sadness", true),
        ("Acoustic Adventures \u{2013} Volume One", "Acoustic Adventures - Vol. 1", true),
        ("Acoustic Adventures \u{2013} Volume One", "Acoustic Adventures - Vol. II", false),
        ("Pt. II", "Part Two", true),
        ("Bangarang", "Bangarang EP", true),
        ("Sugar", "Sugar - E.P.", true),
        ("EP", "Extended Play", false),
        ("M!ssundaztood", "Missundaztood", true),
        ("Wham!", "Wham", true),
        ("WOR$T GIRL IN AMERICA", "Worst Girl in America", true),
        ("Interstellar", "Interstellar (Original Motion Picture Soundtrack) [Expanded Edition]", true),
        ("Pearl Jam Twenty", "Pearl Jam Twenty Original Motion Picture Soundtrack", true),
        ("Pulp Fiction", "Music from the Motion Picture Pulp Fiction", false),
        ("Soundtrack to Your Escape", "Soundtrack To Your Escape", true),
        ("Nevermind", "Nevermind (Remastered 2021)", true),
        ("Nevermind", "Nevermind 2021 Remaster", true),
        ("Nevermind", "Nevermind Super Deluxe", true),
        ("Nevermind", "Nevermind Bonus Track Version", true),
        ("Nevermind", "Nevermind Japanese Edition", true),
        ("1989", "1989 (Taylor's Version)", false),
        ("Solid Gold", "Solid Gold Deluxe", true),
        ("Solid", "Solid Gold", false),
        ("Something Special", "Something Special (Deluxe)", true),
        ("Live at Leeds", "Live at Leeds (Live)", false),
        ("Deluxe", "Special Edition", false),
        ("+", "\u{d7}", false),
        ("\u{f7}", "\u{f7} (Deluxe)", true),
        ("The The", "The", false),
        ("Don\u{2019}t Look Back", "Dont Look Back", true),
        ("Up in the UK", "Up in the", false),
        ("Greatest Hits", "The Greatest Hits", true),
    ];

    pub const ARTISTS: &[(&str, &str, bool)] = &[
        ("JA\u{178}-Z", "Jay Z", true),
        ("Ke$ha", "Kesha", true),
        ("P!nk", "PINK", true),
        ("A$AP Rocky", "ASAP Rocky", true),
        ("Echo & the Bunnymen", "Echo and the Bunnymen", true),
        ("Florence + the Machine", "Florence and The Machine", true),
        ("The Smashing Pumpkins", "Smashing Pumpkins", true),
        ("Guns N\u{2019} Roses", "Guns N' Roses", true),
        ("The The", "The", false),
        ("The The", "the the", true),
        ("The Band", "Band", true),
        ("!!!", "!!!", true),
        ("!!!", "???", false),
        ("AC/DC", "ACDC", true),
        ("Bj\u{f6}rk", "Bjork", true),
        ("Simon", "Simon & Garfunkel", false),
        ("Hercules & Love Affair", "Hercules and Love Affair", true),
    ];
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_that_mean_the_same_meet() {
        for (one, other, is_same) in cases::TITLES {
            assert_eq!(base(one) == base(other), *is_same, "{one} {} | {other} {}", base(one), base(other));
        }
        for (one, other, is_same) in cases::ARTISTS {
            assert_eq!(artist(one) == artist(other), *is_same, "{one} {} | {other} {}", artist(one), artist(other));
        }
    }

    #[test]
    fn a_title_keeps_the_librarys_key_beside_its_base() {
        let title = title("The Greatest Hits, Vol. One (Deluxe Edition)");
        assert_eq!((title.base.as_str(), title.exact.as_str()), ("greatesthitsvol1", "thegreatesthitsvolone"));
    }

    #[test]
    fn a_credit_is_looked_for_whole_and_then_by_its_lead() {
        assert_eq!(names("Simon & Garfunkel"), ["simongarfunkel", "simon"]);
        assert_eq!(names("Radiohead"), ["radiohead"]);
        assert_eq!(names("Pitbull feat. Ne-Yo"), ["pitbull"]);
        assert_eq!(names("!!!"), ["\u{1}!!!"]);
    }
}
