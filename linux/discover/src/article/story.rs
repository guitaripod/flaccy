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
/// the first section that tells it.
pub fn story(sections: &[Section]) -> Vec<StoryPart> {
    let mut parts: BTreeMap<StoryKind, String> = BTreeMap::new();
    for (place, section) in sections.iter().enumerate().skip(1) {
        let Some(kind) = story_kind(&section.heading) else { continue };
        if parts.contains_key(&kind) {
            continue;
        }
        let mut text = story_text(section.text, PART_LENGTH);
        if text.is_empty() {
            text = sections[place + 1..]
                .iter()
                .take_while(|below| below.level > section.level)
                .map(|below| story_text(below.text, PART_LENGTH))
                .find(|text| !text.is_empty())
                .unwrap_or_default();
        }
        if !text.is_empty() {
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
    } else if has(&["reception", "critical", "reviews"]) {
        StoryKind::Reception
    } else if has(&["legacy", "influence", "impact", "retrospective", "aftermath"]) {
        StoryKind::Legacy
    } else if has(&["music", "composition", "lyric", "style", "songs", "themes", "writing", "content", "sound"]) {
        StoryKind::Music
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

    #[test]
    fn a_story_ends_with_a_sentence() {
        assert_eq!(whole_sentences("It went to No. 1 in the U.K. by May. Then more happened here.", 45), "It went to No. 1 in the U.K. by May.");
        assert_eq!(whole_sentences("One long sentence with no end in sight", 20), "");
        assert_eq!(shortened("vocals, guitar, bass and drums", 16), "vocals, guitar\u{2026}");
    }
}
