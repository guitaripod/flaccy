//! The text keys the library layer shares: diacritic-folded normalization and
//! the edition-free base title, so SQL, grouping and the wantlist agree.

/// Strips diacritics and every non-alphanumeric character, lowercased —
/// the iOS WantlistOwnership.normalize.
pub fn normalize(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for c in value.chars() {
        push_normalized(&mut out, c);
    }
    out
}

/// What an album's title is compared by: its letters and digits, or the signs
/// themselves when it has neither, so Ed Sheeran's "+", "÷" and "=" are three
/// records and not one. A song's title never takes this key, because what plays
/// are counted under does not change. Mirrors `LibraryHygiene.albumTitleKey`.
pub fn album_title_key(title: &str) -> String {
    let key = normalize(title);
    if key.is_empty() {
        title.chars().filter(|c| !c.is_whitespace()).collect()
    } else {
        key
    }
}

/// What an album is compared by whatever its edition: the key of its title
/// without the words that name one, or of the whole title when nothing else is
/// left.
pub fn album_base_title(raw: &str, keywords: &[&str]) -> String {
    let key = album_title_key(&without_edition(raw, keywords));
    if key.is_empty() {
        album_title_key(raw)
    } else {
        key
    }
}

/// A title tagged with its track number in front of it — "03 - Heartless",
/// "01. Dark Fantasy", "(07) Song", "A2 - Song" — loses the number, which no
/// video is titled with. A number that is the title or starts it without a
/// separator ("99 Problems", "1979", "7 Rings") stays.
pub fn without_track_number(title: &str) -> &str {
    let trimmed = title.trim_start();
    let bracketed = trimmed.starts_with('(') || trimmed.starts_with('[');
    let body = if bracketed { &trimmed[1..] } else { trimmed };
    let side = body
        .chars()
        .next()
        .filter(|first| matches!(first, 'A'..='D' | 'a'..='d'))
        .filter(|_| body.chars().nth(1).is_some_and(|second| second.is_ascii_digit()))
        .map_or(0, char::len_utf8);
    let digits = body[side..].chars().take_while(char::is_ascii_digit).count();
    if digits == 0 || digits > 3 {
        return title;
    }
    let after_number = &body[side + digits..];
    let rest = if bracketed {
        after_number.strip_prefix([')', ']'])
    } else {
        after_number
            .trim_start()
            .strip_prefix(['-', '.', '\u{2013}', '\u{2014}', '_', ')'])
    };
    let Some(rest) = rest.map(str::trim_start) else {
        return title;
    };
    if rest.chars().any(char::is_alphabetic) {
        rest
    } else {
        title
    }
}

/// The title a person should see: the track number taken off when it is a tag
/// prefix, and whitespace runs folded to one space. A space-only prefix is
/// removed only when it equals the row's own track number, so a real title
/// such as "99 Problems" or "7 Rings" survives.
pub fn display_title(raw: &str, track_number: i32) -> String {
    let stripped = without_track_number(raw);
    let candidate = if std::ptr::eq(stripped, raw) && track_number > 0 {
        strip_number_space(raw, track_number).unwrap_or(stripped)
    } else {
        stripped
    };
    let collapsed = candidate.split_whitespace().collect::<Vec<_>>().join(" ");
    if collapsed.is_empty() {
        raw.trim().to_string()
    } else {
        collapsed
    }
}

fn strip_number_space(raw: &str, track_number: i32) -> Option<&str> {
    let trimmed = raw.trim_start();
    let expected = format!("{track_number:02}");
    if !expected.starts_with('0') || !trimmed.starts_with(&expected) {
        return None;
    }
    let after = trimmed.get(expected.len()..)?;
    if !after.starts_with(char::is_whitespace) {
        return None;
    }
    let rest = after.trim_start();
    rest.chars().any(char::is_alphabetic).then_some(rest)
}

/// The key a library list sorts a name by, the Linux mirror of `LibraryCollation.key` in
/// FlaccyCore for the languages that file an accent with its base letter: lowercased, accents
/// folded, every other character kept, so "Über den Wolken" sorts among the U's and "Straße"
/// beside "Strasse".
pub fn sort_key(value: &str) -> String {
    if value.is_ascii() {
        return value.to_ascii_lowercase();
    }
    let mut out = String::with_capacity(value.len());
    for letter in value.chars().flat_map(char::to_lowercase) {
        if ('\u{300}'..='\u{36f}').contains(&letter) {
            continue;
        }
        match fold_diacritic(letter) {
            Some(folded) => out.push_str(folded),
            None if !letter.is_ascii() && !letter.is_alphanumeric() => {
                out.push('\u{1}');
                out.push(letter);
            }
            None => out.push(letter),
        }
    }
    out
}

/// Appends the normalized form of one character: nothing for punctuation and
/// spaces, the folded lowercase letters for a known diacritic, the lowercase
/// expansion for any other alphanumeric.
fn push_normalized(out: &mut String, c: char) {
    if c.is_ascii() {
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase());
        }
        return;
    }
    if let Some(folded) = fold_diacritic(c) {
        out.extend(folded.chars().map(|letter| letter.to_ascii_lowercase()));
    } else if c.is_alphanumeric() {
        out.extend(c.to_lowercase());
    }
}

/// ASCII-folds the Latin-1/Latin Extended diacritics that occur in practice in
/// music metadata; other scripts pass through untouched (`None`).
fn fold_diacritic(c: char) -> Option<&'static str> {
    let folded = match c {
        'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' | 'ā' | 'ă' | 'ą' => "a",
        'À' | 'Á' | 'Â' | 'Ã' | 'Ä' | 'Å' | 'Ā' => "A",
        'è' | 'é' | 'ê' | 'ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' => "e",
        'È' | 'É' | 'Ê' | 'Ë' | 'Ē' => "E",
        'ì' | 'í' | 'î' | 'ï' | 'ī' | 'į' | 'ı' => "i",
        'Ì' | 'Í' | 'Î' | 'Ï' => "I",
        'ò' | 'ó' | 'ô' | 'õ' | 'ö' | 'ø' | 'ō' | 'ő' => "o",
        'Ò' | 'Ó' | 'Ô' | 'Õ' | 'Ö' | 'Ø' => "O",
        'ù' | 'ú' | 'û' | 'ü' | 'ū' | 'ů' | 'ű' => "u",
        'Ù' | 'Ú' | 'Û' | 'Ü' => "U",
        'ý' | 'ÿ' => "y",
        'ñ' | 'ń' | 'ň' => "n",
        'Ñ' => "N",
        'ç' | 'ć' | 'č' => "c",
        'Ç' => "C",
        'ß' => "ss",
        'š' | 'ś' => "s",
        'ž' | 'ź' | 'ż' => "z",
        'ł' => "l",
        'đ' => "d",
        'ţ' | 'ť' => "t",
        'ř' => "r",
        'ğ' => "g",
        'æ' => "ae",
        'Æ' => "AE",
        'œ' => "oe",
        _ => return None,
    };
    Some(folded)
}

/// The album title with its disc marker removed, so every disc of one release
/// shares a title: "Score (Disc 2)", "Score - CD 2", "Score Disc 2" and
/// "Score [Side A]" all read "Score", and so does "Score (Disc 2) [SHM-CD,
/// UICR-1094]" — everything after the marker is release decoration. A title
/// carrying no marker comes back unchanged, which is what keeps "Greatest Hits
/// Vol. 1" and "Vol. 2" apart — a volume is a release of its own, a disc is part
/// of one. Mirrors `LibraryHygiene.releaseTitle`.
pub fn release_title(raw: &str) -> String {
    let title = raw.trim();
    if title.is_empty() {
        return raw.to_string();
    }
    let mut cuts = bracketed_disc_cuts(title);
    if let Some(separated) = separated_disc_start(title) {
        cuts.push(separated);
    }
    if let Some(trailing) = trailing_word_disc_start(title) {
        cuts.push(trailing);
    }
    cuts.sort_unstable();
    for cut in cuts {
        let stripped = trim_release_tail(&title[..cut]);
        if !stripped.is_empty() {
            return stripped;
        }
    }
    raw.to_string()
}

fn bracketed_disc_cuts(title: &str) -> Vec<usize> {
    let brackets = [('(', ')'), ('[', ']'), ('{', '}')];
    let mut cuts = Vec::new();
    let mut cursor = 0usize;
    while cursor < title.len() {
        let character = title[cursor..].chars().next().expect("cursor is in bounds");
        let Some((open, close)) = brackets
            .iter()
            .copied()
            .find(|(open, _)| *open == character)
        else {
            cursor += character.len_utf8();
            continue;
        };
        let inner_start = cursor + open.len_utf8();
        let Some(close_offset) = title[inner_start..].find(close) else {
            break;
        };
        let close_index = inner_start + close_offset;
        if is_disc_marker(&title[inner_start..close_index]) {
            cuts.push(cursor);
        }
        cursor = close_index + close.len_utf8();
    }
    cuts
}

fn separated_disc_start(title: &str) -> Option<usize> {
    let mut start: Option<usize> = None;
    for separator in [" - ", " – ", " — ", ": "] {
        let Some(index) = title.rfind(separator) else {
            continue;
        };
        if is_disc_marker(&title[index + separator.len()..]) {
            start = Some(start.map_or(index, |current| current.max(index)));
        }
    }
    start
}

fn trailing_word_disc_start(title: &str) -> Option<usize> {
    let mut search_end = title.len();
    for _ in 0..2 {
        let index = title[..search_end].rfind(char::is_whitespace)?;
        if is_disc_marker(&title[index..]) {
            return Some(index);
        }
        search_end = index;
    }
    None
}

fn trim_release_tail(value: &str) -> String {
    value
        .trim_end_matches(|c: char| c.is_whitespace() || matches!(c, '-' | '–' | '—' | ':' | ','))
        .trim()
        .to_string()
}

fn is_disc_marker(segment: &str) -> bool {
    let words: Vec<String> = segment
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|word| !word.is_empty())
        .map(str::to_string)
        .collect();
    let Some(first) = words.first() else {
        return false;
    };
    if words.len() == 1 {
        return is_joined_disc_word(first);
    }
    if first == "side" {
        return words.len() == 2 && is_side_letter(&words[1]);
    }
    if !is_disc_word(first) {
        return false;
    }
    if words.len() == 2 {
        return is_disc_number(&words[1]);
    }
    words.len() == 4 && is_disc_number(&words[1]) && words[2] == "of" && is_disc_number(&words[3])
}

fn is_disc_word(word: &str) -> bool {
    matches!(word, "disc" | "disk" | "cd")
}

fn is_side_letter(word: &str) -> bool {
    word.len() == 1 && word.as_bytes()[0].is_ascii_lowercase()
}

fn is_disc_number(word: &str) -> bool {
    if !word.is_empty() && word.bytes().all(|byte| byte.is_ascii_digit()) {
        return matches!(word.parse::<u32>(), Ok(value) if (1..=99).contains(&value));
    }
    matches!(
        word,
        "one"
            | "two"
            | "three"
            | "four"
            | "five"
            | "six"
            | "seven"
            | "eight"
            | "nine"
            | "ten"
            | "eleven"
            | "twelve"
    )
}

fn is_joined_disc_word(word: &str) -> bool {
    for prefix in ["disc", "disk", "cd"] {
        let Some(number) = word.strip_prefix(prefix) else {
            continue;
        };
        if !number.is_empty()
            && number.bytes().all(|byte| byte.is_ascii_digit())
            && matches!(number.parse::<u32>(), Ok(value) if (1..=99).contains(&value))
        {
            return true;
        }
    }
    false
}

/// Whether a bracketed or suffix segment carries one of the edition keywords.
pub fn contains_edition_keyword(segment: &str, keywords: &[&str]) -> bool {
    let lowered = segment.to_lowercase();
    let words = lowered
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty());
    for word in words {
        if keywords.contains(&word) {
            return true;
        }
    }
    keywords.contains(&"ft.") && lowered.contains("ft.")
}

/// Removes every bracket group whose content carries an edition keyword.
pub fn strip_decorated_brackets(value: &str, keywords: &[&str]) -> String {
    let mut result = value.to_string();
    for (open, close) in [('(', ')'), ('[', ']'), ('{', '}')] {
        let mut search_from = 0usize;
        while let Some(open_offset) = result[search_from..].find(open) {
            let open_index = search_from + open_offset;
            let Some(close_offset) = result[open_index + open.len_utf8()..].find(close) else {
                break;
            };
            let close_index = open_index + open.len_utf8() + close_offset;
            let segment = &result[open_index + open.len_utf8()..close_index];
            if contains_edition_keyword(segment, keywords) {
                result.replace_range(open_index..close_index + close.len_utf8(), "");
                search_from = 0;
            } else {
                search_from = close_index + close.len_utf8();
            }
        }
    }
    result
}

/// The keyword-parametrized base-title reduction backing both the wantlist
/// (`WANTLIST_KEYWORDS`) and library consolidation (`CONSOLIDATION_KEYWORDS`)
/// so the strip logic is never forked.
pub fn base_title_with(raw: &str, keywords: &[&str]) -> String {
    normalize(&without_edition(raw, keywords))
}

/// The lowercased title without the words that tell one edition from another.
pub(crate) fn without_edition(raw: &str, keywords: &[&str]) -> String {
    let mut title = strip_decorated_brackets(&raw.to_lowercase(), keywords);
    for separator in [" - ", ": ", " – "] {
        if let Some(index) = title.find(separator) {
            let suffix = &title[index + separator.len()..];
            if contains_edition_keyword(suffix, keywords) {
                title.truncate(index);
            }
        }
    }
    title
}

#[cfg(test)]
pub(crate) mod legacy_keys {
    pub fn fold_diacritic(c: char) -> Vec<char> {
        let folded: &str = match c {
            'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' | 'ā' | 'ă' | 'ą' => "a",
            'À' | 'Á' | 'Â' | 'Ã' | 'Ä' | 'Å' | 'Ā' => "A",
            'è' | 'é' | 'ê' | 'ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' => "e",
            'È' | 'É' | 'Ê' | 'Ë' | 'Ē' => "E",
            'ì' | 'í' | 'î' | 'ï' | 'ī' | 'į' | 'ı' => "i",
            'Ì' | 'Í' | 'Î' | 'Ï' => "I",
            'ò' | 'ó' | 'ô' | 'õ' | 'ö' | 'ø' | 'ō' | 'ő' => "o",
            'Ò' | 'Ó' | 'Ô' | 'Õ' | 'Ö' | 'Ø' => "O",
            'ù' | 'ú' | 'û' | 'ü' | 'ū' | 'ů' | 'ű' => "u",
            'Ù' | 'Ú' | 'Û' | 'Ü' => "U",
            'ý' | 'ÿ' => "y",
            'ñ' | 'ń' | 'ň' => "n",
            'Ñ' => "N",
            'ç' | 'ć' | 'č' => "c",
            'Ç' => "C",
            'ß' => "ss",
            'š' | 'ś' => "s",
            'ž' | 'ź' | 'ż' => "z",
            'ł' => "l",
            'đ' => "d",
            'ţ' | 'ť' => "t",
            'ř' => "r",
            'ğ' => "g",
            'æ' => "ae",
            'Æ' => "AE",
            'œ' => "oe",
            _ => return vec![c],
        };
        folded.chars().collect()
    }

    pub fn normalize(value: &str) -> String {
        value
            .chars()
            .flat_map(fold_diacritic)
            .filter(|c| c.is_alphanumeric())
            .flat_map(|c| c.to_lowercase())
            .collect()
    }

    pub fn primary_artist(raw: &str) -> String {
        let lower = raw.to_lowercase();
        let mut cut = raw.len();
        for sep in [
            ";",
            " / ",
            " \u{00D7} ",
            " x ",
            " & ",
            " + ",
            " vs. ",
            " vs ",
            " feat. ",
            " feat ",
            " ft. ",
            " ft ",
            " featuring ",
            " (feat.",
            " (ft.",
            " (featuring",
            " with ",
        ] {
            if let Some(idx) = lower.find(sep) {
                cut = cut.min(idx);
            }
        }
        let result = raw[..cut].trim();
        if result.is_empty() {
            raw.trim().to_string()
        } else {
            result.to_string()
        }
    }

    pub fn artist_key(credit: &str) -> String {
        normalize(&primary_artist(credit))
    }

    /// Runs `compute`, mapping a panic to `None` so old and new can be compared
    /// even where the original slices a non-char-boundary offset.
    pub fn outcome(compute: impl FnOnce() -> String + std::panic::UnwindSafe) -> Option<String> {
        std::panic::catch_unwind(compute).ok()
    }

    pub fn corpus() -> Vec<String> {
        let names = [
            "Sigur Rós", "Beyoncé", "deadmau5", "Deadmau5", "Jay-Z", "AC/DC", "Björk", "Mötley Crüe",
            "Æon Flux", "Œuvre", "Straße", "Łódź", "Đorđe", "Škoda", "Ťažký", "Řeřicha", "Ğ", "Ñandú",
            "İstanbul", "ΣΑΣ", "Ǆ", "ǅ", "ß", "ŉ", "ﬁne", "ﬃ", "Ⅷ", "²", "٣", "①", "日本語", "坂本龍一",
            "Ёлка", "Кино", "한국어", "🎵 Emoji 🎶", "👨‍👩‍👧", "e\u{301}", "a\u{308}", "x", "X", "",
            " ", "   ", "(feat. Someone)", "feat. Nobody", "Corvid & Crane", "Simon, Garfunkel",
        ];
        let separators = [
            ";", " / ", " \u{00D7} ", " x ", " X ", " & ", " + ", " vs. ", " VS ", " vs ", " feat. ",
            " Feat. ", " feat ", " ft. ", " FT ", " ft ", " featuring ", " Featuring ", " (feat.",
            " (ft.", " (Featuring", " with ", " With ", ",", "/", "x", "feat.", "&", "-", "'", "  ",
        ];
        let mut corpus: Vec<String> = names.iter().map(|name| name.to_string()).collect();
        for first in names {
            for separator in separators {
                for second in ["Kaskade", "Sia", "Déjà Vu", "", "日本"] {
                    corpus.push(format!("{first}{separator}{second}"));
                    corpus.push(format!("{separator}{first}{separator}{second}"));
                }
            }
        }
        corpus
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_disc_spelling_folds_to_the_release_title() {
        for variant in [
            "Final Fantasy XIII-2 OST (Disc 1)",
            "Final Fantasy XIII-2 OST (Disc 2)",
            "Final Fantasy XIII-2 OST [Disc 3]",
            "Final Fantasy XIII-2 OST {Disc 4}",
            "Final Fantasy XIII-2 OST - Disc 1",
            "Final Fantasy XIII-2 OST – CD 2",
            "Final Fantasy XIII-2 OST — Disc 3",
            "Final Fantasy XIII-2 OST: Disc 4",
            "Final Fantasy XIII-2 OST Disc 1",
            "Final Fantasy XIII-2 OST CD2",
            "Final Fantasy XIII-2 OST CD 3",
            "Final Fantasy XIII-2 OST Disk 4",
            "Final Fantasy XIII-2 OST (Disc 1 of 4)",
            "Final Fantasy XIII-2 OST (Disc One)",
            "Final Fantasy XIII-2 OST [Side A]",
            "Final Fantasy XIII-2 OST Side B",
            "Lulu (Disc 1) [SHM-CD, UICR-1093]",
            "Lulu (Disc 2) [SHM-CD, UICR-1094]",
        ] {
            let expected = if variant.starts_with("Lulu") {
                "Lulu"
            } else {
                "Final Fantasy XIII-2 OST"
            };
            assert_eq!(release_title(variant), expected, "{variant:?}");
        }
    }

    #[test]
    fn titles_without_a_disc_marker_come_back_untouched() {
        for title in [
            "Greatest Hits Vol. 1",
            "Greatest Hits Vol. 2",
            "Disc",
            "The CD",
            "Disc 0",
            "1979",
            "Score (Original Soundtrack)",
            "Score (Remastered 2011)",
            "",
        ] {
            assert_eq!(release_title(title), title, "{title:?}");
        }
    }

    #[test]
    fn a_release_title_keeps_its_own_case_and_words() {
        assert_eq!(release_title("  Abbey Road (Disc 1) "), "Abbey Road");
        assert_eq!(release_title("Café del Mar [CD 2]"), "Café del Mar");
    }

    #[test]
    fn sort_key_files_umlauts_with_their_base_letter() {
        assert_eq!(sort_key("Über den Wolken"), "uber den wolken");
        assert_eq!(sort_key("Straße"), sort_key("STRASSE"));
        assert_eq!(sort_key("U\u{308}ber"), "uber");
        assert_eq!(sort_key("Йорш"), "йорш");
        let mut names = vec!["Zappa", "東京事変", "🌊 Waves 🌊", "15 Step", "Abba"];
        names.sort_by_cached_key(|name| sort_key(name));
        assert_eq!(names, vec!["🌊 Waves 🌊", "15 Step", "Abba", "Zappa", "東京事変"]);
        let mut shelf = vec![
            "Zwischen den Welten", "Über den Wolken", "Ärger im Paradies", "Abenteuerland", "Öffentliche Ruhe",
            "Ohne dich", "Männer", "Mädchen", "Mut", "Straßenkinder", "Strassenfeger", "Sturm", "Ufo", "Übermorgen",
        ];
        shelf.sort_by_cached_key(|name| sort_key(name));
        assert_eq!(
            shelf,
            vec![
                "Abenteuerland", "Ärger im Paradies", "Mädchen", "Männer", "Mut", "Öffentliche Ruhe", "Ohne dich",
                "Strassenfeger", "Straßenkinder", "Sturm", "Über den Wolken", "Übermorgen", "Ufo", "Zwischen den Welten",
            ]
        );
    }

    #[test]
    fn display_titles_lose_only_a_real_track_number_prefix() {
        for (raw, number, title) in [
            ("04 - Jesus Walks", 4, "Jesus Walks"),
            ("01. Dark Fantasy", 1, "Dark Fantasy"),
            ("07 - Jesus Walks", 7, "Jesus Walks"),
            ("(07) Song", 7, "Song"),
            ("A2 - Song", 1, "Song"),
            ("01 Rise of the Speedmen - We Don't Care", 1, "Rise of the Speedmen - We Don't Care"),
            ("Interviews  (Interlude)", 14, "Interviews (Interlude)"),
            ("99 Problems", 1, "99 Problems"),
            ("1979", 1, "1979"),
            ("7 Rings", 1, "7 Rings"),
            ("2. On", 3, "On"),
            ("1 Thing", 1, "1 Thing"),
            ("10 Song", 10, "10 Song"),
        ] {
            assert_eq!(display_title(raw, number), title, "{raw:?}");
        }
        assert_eq!(display_title("  Song  ", 0), "Song");
        assert_eq!(display_title("", 0), "");
    }

    #[test]
    fn without_track_number_keeps_numbers_that_are_the_title() {
        for title in ["99 Problems", "1979", "7 Rings", "2001", "Song"] {
            assert_eq!(without_track_number(title), title, "{title:?}");
        }
    }

    /// The same cases as `testAnAlbumTitledInSignsHasAKeyOfItsOwn` in Swift.
    #[test]
    fn an_album_titled_in_signs_has_a_key_of_its_own() {
        for (title, key) in [
            ("OK Computer", "okcomputer"),
            ("+", "+"),
            ("÷", "÷"),
            ("=", "="),
            (" - ", "-"),
            ("( )", "()"),
            ("★", "★"),
            ("x", "x"),
            ("+4", "4"),
            ("", ""),
            ("  ", ""),
        ] {
            assert_eq!(album_title_key(title), key, "{title:?}");
        }
        let editions = ["deluxe", "edition", "tour", "remixes"];
        for (title, key) in [
            ("OK Computer (Deluxe Edition)", "okcomputer"),
            ("÷ (Deluxe)", "÷"),
            ("= (Tour Edition)", "="),
            ("- (Deluxe)", "-"),
            ("( )", "()"),
            ("(Remixes)", "remixes"),
            ("", ""),
        ] {
            assert_eq!(album_base_title(title, &editions), key, "{title:?}");
        }
    }

    #[test]
    fn normalize_strips_diacritics_and_punctuation() {
        assert_eq!(normalize("Sigur Rós"), "sigurros");
        assert_eq!(normalize("Beyoncé!"), "beyonce");
        assert_eq!(normalize("AC/DC"), "acdc");
        assert_eq!(normalize("Björk"), "bjork");
    }

    #[test]
    fn normalize_matches_the_original_over_every_scalar_value() {
        for code in 0..=0x10FFFFu32 {
            let Some(c) = char::from_u32(code) else {
                continue;
            };
            let single = c.to_string();
            assert_eq!(normalize(&single), legacy_keys::normalize(&single), "U+{code:04X}");
            let wrapped = format!("A{c}b");
            assert_eq!(normalize(&wrapped), legacy_keys::normalize(&wrapped), "U+{code:04X}");
        }
    }

    #[test]
    fn normalize_matches_the_original_over_the_corpus() {
        for text in legacy_keys::corpus() {
            assert_eq!(normalize(&text), legacy_keys::normalize(&text), "{text:?}");
        }
    }

    #[test]
    #[ignore]
    fn normalize_matches_the_original_over_the_real_library() {
        for text in crate::library::perf_fixture::distinct_strings() {
            assert_eq!(normalize(&text), legacy_keys::normalize(&text), "{text:?}");
        }
    }
}
