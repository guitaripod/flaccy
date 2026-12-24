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
    out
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
