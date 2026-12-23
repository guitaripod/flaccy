//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Lyrics/KoreanWords.swift`.
//!
//! Korean is written in words parted by spaces, yet text engines let a line end
//! between any two of its syllables, as it may between two Chinese characters.

use std::ops::Range;

/// The Korean words of `text` that a line could end in the middle of, as byte
/// ranges: letters and digits side by side, more than one of them and at least
/// one of them Korean, so "Love를" and "2024년에" are one word each.
pub fn korean_words(text: &str) -> Vec<Range<usize>> {
    let mut words = Vec::new();
    let mut run: Option<Range<usize>> = None;
    for (offset, character) in text.char_indices() {
        let end = offset + character.len_utf8();
        if is_letter_or_digit(character) {
            run = Some(run.map_or(offset, |begun| begun.start)..end);
        } else {
            words.extend(run.take());
        }
    }
    words.extend(run);
    words.retain(|word| {
        let word = &text[word.clone()];
        word.chars().any(is_hangul) && word.chars().nth(1).is_some()
    });
    words
}

fn is_hangul(character: char) -> bool {
    matches!(character as u32, 0x1100..=0x11FF | 0x3130..=0x318F | 0xA960..=0xA97F | 0xAC00..=0xD7FF)
}

/// Whether the character is a letter or a digit of a script that parts its
/// words with spaces, which leaves out Chinese characters and kana.
fn is_letter_or_digit(character: char) -> bool {
    if is_hangul(character) {
        return true;
    }
    match character as u32 {
        0x2E80..=0xA4CF | 0xF900..=0xFAFF | 0xFF66..=0xFF9D | 0x20000..=0x3FFFF => false,
        _ => character.is_alphanumeric(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(text: &str) -> Vec<&str> {
        korean_words(text).into_iter().map(|range| &text[range]).collect()
    }

    #[test]
    fn every_word_of_more_than_one_syllable_is_found() {
        assert_eq!(words("나는 오늘도 너를 기다려"), ["나는", "오늘도", "너를", "기다려"]);
        assert!(words("그 밤 별").is_empty());
    }

    #[test]
    fn words_mixed_with_latin_letters_and_digits_stay_whole() {
        assert_eq!(words("Love를 2024년에 봤어"), ["Love를", "2024년에", "봤어"]);
    }

    #[test]
    fn punctuation_ends_a_word() {
        assert_eq!(words("(사랑해, 너를!)"), ["사랑해", "너를"]);
        assert_eq!(words("봄-여름"), ["여름"]);
    }

    #[test]
    fn chinese_and_japanese_are_left_to_the_text_engine() {
        assert!(words("夜空中最亮的星").is_empty());
        assert!(words("雨が降る夜に").is_empty());
        assert_eq!(words("사랑愛하는"), ["사랑", "하는"]);
    }

    #[test]
    fn other_scripts_have_none_and_counts_are_in_bytes() {
        assert!(words("Only passing through").is_empty());
        assert_eq!(korean_words("🎵 노래 끝"), [5..11]);
        assert!(korean_words("").is_empty());
    }
}
