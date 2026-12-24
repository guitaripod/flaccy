//! Reads an album's story, each part cut to whole sentences.

use std::collections::BTreeMap;

use flaccy_shared::discover::details::{StoryKind, StoryPart};

use crate::wikitext::{paragraphs, Section};

/// The longest the story's lead and each of its parts may be, in characters.
const LEAD_LENGTH: usize = 900;
const PART_LENGTH: usize = 700;

/// What the album is: the article's opening words.
pub fn about(sections: &[Section]) -> String {
    story_text(sections.first().map_or("", |lead| lead.text), LEAD_LENGTH)
}

/// The parts of the story the article has, in the order of the page, each from
/// the first section that tells it. A section that only holds others is told by
/// the first of them, which is then told nowhere else.
pub fn story(sections: &[Section]) -> Vec<StoryPart> {
    let mut parts: BTreeMap<StoryKind, String> = BTreeMap::new();
    let mut told = 0;
    for (place, section) in sections.iter().enumerate().skip(1) {
        let Some(kind) = story_kind(&section.heading) else { continue };
        if place <= told || parts.contains_key(&kind) {
            continue;
        }
        let within = sections[place + 1..].iter().take_while(|below| below.level > section.level);
        let teller = std::iter::once(section).chain(within).enumerate().map(|(below, teller)| (place + below, story_text(teller.text, PART_LENGTH))).find(|(_, text)| !text.is_empty());
        if let Some((teller, text)) = teller {
            told = teller;
            parts.insert(kind, text);
        }
    }
    parts.into_iter().map(|(kind, text)| StoryPart { kind, text }).collect()
}

fn story_kind(heading: &str) -> Option<StoryKind> {
    let heading = heading.to_lowercase();
    let has = |words: &[&str]| words.iter().any(|word| heading.contains(word));
    if has(&["track", "personnel", "chart", "certif", "reference", "note", "external", "see also", "history of release", "release history", "tour", "single", "sales", "commercial", "promotion", "accolade"]) {
        return None;
    }
    Some(if has(&["background", "conception", "context", "origin", "development"]) {
        StoryKind::Background
    } else if has(&["recording", "production", "making", "sessions"]) {
        StoryKind::Recording
    } else if has(&["legacy"]) {
        StoryKind::Legacy
    } else if has(&["reception", "critical", "reviews"]) {
        StoryKind::Reception
    } else if has(&["impact", "retrospective", "aftermath"]) {
        StoryKind::Legacy
    } else if has(&["music", "composition", "influences", "lyric", "style", "songs", "themes", "writing", "content", "sound"]) {
        StoryKind::Music
    } else if has(&["influence"]) {
        StoryKind::Legacy
    } else if has(&["artwork", "title", "packaging", "cover"]) {
        StoryKind::Artwork
    } else {
        return None;
    })
}

/// The first paragraphs of a section up to `most` characters, never ending in
/// the middle of a sentence.
fn story_text(text: &str, most: usize) -> String {
    let mut out = String::new();
    for paragraph in paragraphs(text) {
        let length = out.chars().count();
        if length > most / 2 {
            break;
        }
        let room = most - length;
        let piece = if paragraph.chars().count() <= room { paragraph } else { whole_sentences(&paragraph, room) };
        if piece.is_empty() {
            break;
        }
        if !out.is_empty() {
            out.push_str("\n\n");
        }
        out.push_str(&piece);
    }
    printed(&out)
}

/// `text` with its quotation marks and apostrophes as a printed page has them,
/// where an article has them straight. One after a number that no other opened is
/// a measure, as in a 12" single, and stays.
fn printed(text: &str) -> String {
    let characters: Vec<char> = with_single_marks(text).chars().collect();
    let mut out = String::with_capacity(text.len());
    let mut is_open = false;
    for (at, &character) in characters.iter().enumerate() {
        let before = at.checked_sub(1).map(|before| characters[before]);
        let is_loose = characters.get(at + 1).is_none_or(|next| next.is_whitespace());
        let begins = before.is_none_or(|before| before.is_whitespace() || matches!(before, '(' | '[' | '/' | '\u{2013}' | '\u{2014}' | '\u{201C}'));
        match character {
            '\n' => is_open = false,
            ' ' if is_open && out.ends_with('\u{201C}') => continue,
            _ => {}
        }
        let printed = match character {
            '"' if begins && !(is_open && is_loose) => {
                is_open = true;
                '\u{201C}'
            }
            '"' if is_open || !before.is_some_and(|before| before.is_ascii_digit()) => {
                is_open = false;
                out.truncate(out.trim_end_matches(' ').len());
                '\u{201D}'
            }
            '\'' if begins && opens_a_quotation(&characters[at + 1..]) => '\u{2018}',
            '\'' => '\u{2019}',
            _ => character,
        };
        out.push(printed);
    }
    out
}

/// `text` with a doubled quotation mark once, and without the pairs that have
/// nothing in them, which is what a left out template leaves behind.
fn with_single_marks(text: &str) -> String {
    let mut parts = text.split("\"\"");
    let mut out = parts.next().unwrap_or_default().to_string();
    for part in parts {
        let begins = out.is_empty() || out.ends_with([' ', '(', '\n']);
        if begins && !part.starts_with(char::is_alphanumeric) {
            out.push_str(part.trim_start_matches(' '));
        } else {
            out.push('"');
            out.push_str(part);
        }
    }
    out
}

/// Whether a single mark before `rest` begins a quotation that ends in the same
/// paragraph, and is not the apostrophe of the '90s or of rock 'n' roll.
fn opens_a_quotation(rest: &[char]) -> bool {
    if rest.first().is_none_or(char::is_ascii_digit) || rest.starts_with(&['n', '\'']) {
        return false;
    }
    let paragraph = rest.split(|character| *character == '\n').next().unwrap_or(rest);
    paragraph.windows(2).any(|pair| pair[0] == '\'' && !pair[1].is_alphanumeric()) || paragraph.last() == Some(&'\'')
}

/// As many whole sentences as fit in `most` characters. A full stop after an
/// initial or a short word such as "No." or "St." ends no sentence.
fn whole_sentences(text: &str, most: usize) -> String {
    let characters: Vec<char> = text.chars().collect();
    let mut end = 0;
    for at in 0..characters.len().min(most) {
        if !matches!(characters[at], '.' | '!' | '?') {
            continue;
        }
        let mut past = at + 1;
        while past < characters.len() && matches!(characters[past], '"' | '\u{201D}' | '\u{2019}' | ')' | '\'') {
            past += 1;
        }
        let next = characters.get(past..).unwrap_or(&[]);
        let begins = next.is_empty() || (next[0] == ' ' && next.get(1).is_some_and(|c| c.is_uppercase() || matches!(c, '"' | '\u{201C}' | '(') || c.is_ascii_digit()));
        let word: String = characters[..at].iter().rev().take_while(|c| c.is_alphanumeric() || **c == '.').collect::<Vec<_>>().into_iter().rev().collect();
        let is_short = characters[at] == '.' && !next.is_empty() && (word.chars().count() == 1 || matches!(word.to_lowercase().as_str(), "no" | "st" | "vs" | "mr" | "mrs" | "ms" | "dr" | "jr" | "sr" | "vol" | "feat" | "ft" | "u.s" | "u.k" | "e.g" | "i.e" | "c"));
        if begins && !is_short && past <= most {
            end = past;
        }
    }
    characters[..end].iter().collect::<String>().trim().to_string()
}

/// `text` cut at a word to at most `most` characters, with an ellipsis when
/// anything went.
pub fn shortened(text: &str, most: usize) -> String {
    if text.chars().count() <= most {
        return text.to_string();
    }
    let cut: String = text.chars().take(most).collect();
    let cut = cut.rfind(' ').map_or(cut.as_str(), |at| &cut[..at]);
    format!("{}\u{2026}", cut.trim_end_matches([',', ';', ' ', '(']))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn section(level: usize, heading: &str, text: &'static str) -> Section<'static> {
        Section { level, heading: heading.into(), text }
    }

    #[test]
    fn a_section_told_by_one_within_it_is_told_once() {
        let sections = [
            section(0, "", "An album."),
            section(2, "Music and lyrics", ""),
            section(3, "Style and influences", "They had heard a jazz record from 1970 on the way to the studio, and it stayed with all of them."),
            section(3, "Lyrics", "The words are about travel, about computers and about the news of the year they were written in."),
            section(2, "Legacy and influence", ""),
            section(3, "Influence", "Many bands heard it at the time, and a few of them have said that it is why they began to record."),
        ];
        let told: Vec<(StoryKind, String)> = story(&sections).into_iter().map(|part| (part.kind, part.text)).collect();
        assert_eq!(told, [(StoryKind::Music, "They had heard a jazz record from 1970 on the way to the studio, and it stayed with all of them.".into()), (StoryKind::Legacy, "Many bands heard it at the time, and a few of them have said that it is why they began to record.".into())]);
    }

    #[test]
    fn quotation_marks_are_set_as_in_print() {
        for (straight, curled) in [
            ("The song \"Fog Signal\" begins it.", "The song \u{201C}Fog Signal\u{201D} begins it."),
            ("\"Catch 22\" (\"the hit\") didn't", "\u{201C}Catch 22\u{201D} (\u{201C}the hit\u{201D}) didn\u{2019}t"),
            ("a 12\" single by the Neighbours' cat", "a 12\" single by the Neighbours\u{2019} cat"),
            ("in the '90s, rock 'n' roll", "in the \u{2019}90s, rock \u{2019}n\u{2019} roll"),
            ("he called it 'a mess', and left", "he called it \u{2018}a mess\u{2019}, and left"),
            ("never \"closed\n\n\"Next\" begins", "never \u{201C}closed\n\n\u{201C}Next\u{201D} begins"),
            ("the single \"Say Man\"/\"The Clock\"", "the single \u{201C}Say Man\u{201D}/\u{201C}The Clock\u{201D}"),
            ("they said \" a loose one \" and \"\"another.\"\"", "they said \u{201C}a loose one\u{201D} and \u{201C}another.\u{201D}"),
            ("the songs \"First\" and \"\" would follow", "the songs \u{201C}First\u{201D} and would follow"),
        ] {
            assert_eq!(printed(straight), curled);
        }
    }

    #[test]
    fn what_a_heading_is_about() {
        for (heading, kind) in [("Influences", StoryKind::Music), ("Influence", StoryKind::Legacy), ("Critical legacy", StoryKind::Legacy), ("Retrospective reviews", StoryKind::Reception), ("Impact and influences", StoryKind::Legacy)] {
            assert_eq!(story_kind(heading), Some(kind), "{heading}");
        }
        assert_eq!(story_kind("Tour"), None);
    }

    #[test]
    fn a_story_ends_with_a_sentence() {
        assert_eq!(whole_sentences("It went to No. 1 in the U.K. by May. Then more happened here.", 45), "It went to No. 1 in the U.K. by May.");
        assert_eq!(whole_sentences("One long sentence with no end in sight", 20), "");
        assert_eq!(shortened("vocals, guitar, bass and drums", 16), "vocals, guitar\u{2026}");
    }
}
