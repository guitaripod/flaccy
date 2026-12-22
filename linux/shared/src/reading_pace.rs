//! How long a message that goes away by itself stays up: long enough to read it once without hurrying. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Appearance/ReadingPace.swift`.

pub const SHORTEST: f64 = 2.5;
pub const LONGEST: f64 = 10.0;
const LETTERS_PER_SECOND: f64 = 15.0;

pub fn seconds(message: &str) -> f64 {
    let letters: f64 = message.chars().map(weight).sum();
    (letters / LETTERS_PER_SECOND).clamp(SHORTEST, LONGEST)
}

/// A Chinese, Japanese or Korean character says about as much as two letters and takes as long to read.
fn weight(letter: char) -> f64 {
    match u32::from(letter) {
        0x1100..=0x11FF
        | 0x3040..=0x30FF
        | 0x3400..=0x4DBF
        | 0x4E00..=0x9FFF
        | 0xAC00..=0xD7AF
        | 0xF900..=0xFAFF => 2.0,
        _ => 1.0,
    }
}

/// Mirrored in `Core/FlaccyCore/Tests/FlaccyCoreTests/ReadingPaceTests.swift`.
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_short_word_stays_long_enough_to_notice() {
        assert_eq!(seconds(""), 2.5);
        assert_eq!(seconds("Added to queue"), 2.5);
    }

    #[test]
    fn a_sentence_stays_as_long_as_it_takes_to_read() {
        assert_eq!(seconds(&"a".repeat(90)), 6.0);
    }

    #[test]
    fn a_paragraph_does_not_stay_forever() {
        assert_eq!(seconds(&"a".repeat(900)), 10.0);
    }

    #[test]
    fn chinese_japanese_and_korean_count_for_two_letters_each() {
        for letter in ["曲", "あ", "곡"] {
            assert_eq!(seconds(&letter.repeat(45)), 6.0);
        }
    }
}
