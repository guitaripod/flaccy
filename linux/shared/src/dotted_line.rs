//! What stands between two facts on one line, such as "FLAC · 24 bit · 1,411 kbps". Mirrors
//! `Appearance/DottedLine.swift`.

/// `text` with every dot kept beside the fact before it, so a line of facts that wraps ends with the dot and never
/// begins with one, and with every number kept beside what it counts.
pub fn dots_kept(text: &str) -> String {
    numbers_kept(&text.replace("  ·", "\u{a0}\u{a0}·").replace(" ·", "\u{a0}·"))
}

/// The words with every number kept beside the one after it, so that no line ends in "9" and the next begins with
/// "hours of music".
fn numbers_kept(text: &str) -> String {
    let mut kept = String::with_capacity(text.len());
    let mut before = None;
    let mut rest = text.chars().peekable();
    while let Some(character) = rest.next() {
        let joins = character == ' ' && before.is_some_and(char::is_numeric) && rest.peek().is_some_and(|next| next.is_alphabetic());
        kept.push(if joins { '\u{a0}' } else { character });
        before = Some(character);
    }
    kept
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_dot_stays_with_the_fact_before_it() {
        assert_eq!(dots_kept("FLAC · 24 bit · 1,411 kbps"), "FLAC\u{a0}· 24\u{a0}bit\u{a0}· 1,411\u{a0}kbps");
        assert_eq!(dots_kept("1 album  ·  2 songs"), "1\u{a0}album\u{a0}\u{a0}·  2\u{a0}songs");
    }

    #[test]
    fn a_number_stays_with_what_it_counts() {
        assert_eq!(numbers_kept("9 hours of music"), "9\u{a0}hours of music");
        assert_eq!(numbers_kept("2 hr 14 min"), "2\u{a0}hr 14\u{a0}min");
        assert_eq!(numbers_kept("Dec 24 and 7 - 9"), "Dec 24\u{a0}and 7 - 9");
        assert_eq!(numbers_kept("Hours: 9"), "Hours: 9");
    }

    #[test]
    fn words_without_a_dot_and_a_line_done_before_stay_as_they_are() {
        assert_eq!(dots_kept("Nothing playing"), "Nothing playing");
        assert_eq!(dots_kept(&dots_kept("Smart · 12 songs")), "Smart\u{a0}· 12\u{a0}songs");
    }
}
