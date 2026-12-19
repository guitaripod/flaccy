//! A listener's chart as a flaccy.link page: the whole chart rides in the
//! address, so the page needs no storage and the same chart is the same
//! address on every client. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Charts/ChartShareLink.swift` and
//! `decodeChart` in `services/flaccy-link`.
//!
//! The code is base64url, without padding, of the UTF-8 text
//! `1<kind><span>` followed by one `\n<title>\t<artist>\t<plays>` per entry.

pub const HOST: &str = "flaccy.midgarcorp.cc";
pub const MAX_ENTRIES: usize = 10;
pub const MAX_FIELD_LENGTH: usize = 64;
pub const MAX_PLAYS: i64 = 9_999_999;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Artists,
    Albums,
    Tracks,
}

impl Kind {
    fn code(self) -> char {
        match self {
            Kind::Artists => 'a',
            Kind::Albums => 'l',
            Kind::Tracks => 't',
        }
    }

    fn from_code(code: char) -> Option<Self> {
        match code {
            'a' => Some(Kind::Artists),
            'l' => Some(Kind::Albums),
            't' => Some(Kind::Tracks),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Span {
    Week,
    Month,
    ThreeMonths,
    SixMonths,
    Year,
    AllTime,
}

impl Span {
    fn code(self) -> char {
        match self {
            Span::Week => 'w',
            Span::Month => 'm',
            Span::ThreeMonths => 'q',
            Span::SixMonths => 'h',
            Span::Year => 'y',
            Span::AllTime => 'o',
        }
    }

    fn from_code(code: char) -> Option<Self> {
        match code {
            'w' => Some(Span::Week),
            'm' => Some(Span::Month),
            'q' => Some(Span::ThreeMonths),
            'h' => Some(Span::SixMonths),
            'y' => Some(Span::Year),
            'o' => Some(Span::AllTime),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    pub title: String,
    pub artist: String,
    pub plays: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Chart {
    pub kind: Kind,
    pub span: Span,
    pub entries: Vec<Entry>,
}

/// The page address for `chart`, or nothing when it has no entry to show.
pub fn url(chart: &Chart) -> Option<String> {
    code(chart).map(|code| format!("https://{HOST}/c/{code}"))
}

pub fn code(chart: &Chart) -> Option<String> {
    let lines: Vec<String> = chart
        .entries
        .iter()
        .map(|entry| {
            let artist = if chart.kind == Kind::Artists { String::new() } else { field(&entry.artist) };
            (field(&entry.title), artist, entry.plays.clamp(0, MAX_PLAYS))
        })
        .filter(|(title, _, _)| !title.is_empty())
        .take(MAX_ENTRIES)
        .map(|(title, artist, plays)| format!("{title}\t{artist}\t{plays}"))
        .collect();
    if lines.is_empty() {
        return None;
    }
    let header = format!("1{}{}", chart.kind.code(), chart.span.code());
    let text = std::iter::once(header).chain(lines).collect::<Vec<_>>().join("\n");
    Some(base64url(text.as_bytes()))
}

pub fn chart_from_code(code: &str) -> Option<Chart> {
    if code.is_empty() || code.len() > 2048 || !code.bytes().all(is_code_byte) {
        return None;
    }
    let bytes = decode_base64url(code)?;
    let text = String::from_utf8(bytes).ok()?;
    let mut lines = text.split('\n');
    let header: Vec<char> = lines.next()?.chars().collect();
    if header.len() != 3 || header[0] != '1' {
        return None;
    }
    let kind = Kind::from_code(header[1])?;
    let span = Span::from_code(header[2])?;
    let mut entries = Vec::new();
    for line in lines {
        let parts: Vec<&str> = line.split('\t').collect();
        if parts.len() != 3 {
            return None;
        }
        let plays: i64 = parts[2].parse().ok()?;
        let title_length = parts[0].chars().count();
        if !(0..=MAX_PLAYS).contains(&plays)
            || title_length == 0
            || title_length > MAX_FIELD_LENGTH
            || parts[1].chars().count() > MAX_FIELD_LENGTH
        {
            return None;
        }
        entries.push(Entry { title: parts[0].to_owned(), artist: parts[1].to_owned(), plays });
    }
    if entries.is_empty() || entries.len() > MAX_ENTRIES {
        return None;
    }
    Some(Chart { kind, span, entries })
}

/// One field as it travels: line breaks and tabs become spaces, the ends are
/// trimmed and anything past `MAX_FIELD_LENGTH` characters is cut.
pub fn field(raw: &str) -> String {
    let flattened: String = raw
        .chars()
        .map(|character| if matches!(character, '\t' | '\n' | '\r') { ' ' } else { character })
        .collect();
    let kept: String = flattened.trim().chars().take(MAX_FIELD_LENGTH).collect();
    kept.trim_end().to_owned()
}

fn is_code_byte(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_'
}

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

fn base64url(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let value = (chunk[0] as u32) << 16
            | (*chunk.get(1).unwrap_or(&0) as u32) << 8
            | *chunk.get(2).unwrap_or(&0) as u32;
        for index in 0..=chunk.len() {
            out.push(ALPHABET[(value >> (18 - 6 * index) & 63) as usize] as char);
        }
    }
    out
}

fn decode_base64url(code: &str) -> Option<Vec<u8>> {
    if code.len() % 4 == 1 {
        return None;
    }
    let values: Vec<u32> = code
        .bytes()
        .map(|byte| ALPHABET.iter().position(|&a| a == byte).map(|p| p as u32))
        .collect::<Option<_>>()?;
    let mut out = Vec::with_capacity(values.len() * 3 / 4);
    for chunk in values.chunks(4) {
        let value = chunk.iter().enumerate().fold(0u32, |acc, (i, v)| acc | v << (18 - 6 * i));
        for index in 0..chunk.len() - 1 {
            out.push((value >> (16 - 8 * index) & 0xFF) as u8);
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(title: &str, artist: &str, plays: i64) -> Entry {
        Entry { title: title.to_owned(), artist: artist.to_owned(), plays }
    }

    #[test]
    fn the_golden_chart_encodes_to_the_code_every_client_and_the_worker_agree_on() {
        let chart = Chart {
            kind: Kind::Albums,
            span: Span::Month,
            entries: vec![
                entry("Blue Lines", "Massive Attack", 42),
                entry("Mezzanine", "Massive Attack", 7),
                entry("Dummy", "Portishead", 3),
            ],
        };
        let golden = "MWxtCkJsdWUgTGluZXMJTWFzc2l2ZSBBdHRhY2sJNDIKTWV6emFuaW5lCU1hc3NpdmUgQXR0YWNrCTcKRHVtbXkJUG9ydGlzaGVhZAkz";
        assert_eq!(code(&chart).as_deref(), Some(golden));
        assert_eq!(url(&chart), Some(format!("https://flaccy.midgarcorp.cc/c/{golden}")));
        assert_eq!(chart_from_code(golden), Some(chart));
    }

    #[test]
    fn an_artist_chart_carries_no_second_column_and_a_unicode_name_round_trips() {
        let chart = Chart {
            kind: Kind::Artists,
            span: Span::AllTime,
            entries: vec![entry("Sigur Rós", "ignored", 1_234), entry("坂本龍一", "", 99)],
        };
        let encoded = code(&chart).unwrap();
        assert_eq!(encoded, "MWFvClNpZ3VyIFLDs3MJCTEyMzQK5Z2C5pys6b6N5LiACQk5OQ");
        assert_eq!(
            chart_from_code(&encoded).unwrap().entries,
            vec![entry("Sigur Rós", "", 1_234), entry("坂本龍一", "", 99)]
        );
    }

    #[test]
    fn fields_lose_their_breaks_and_tabs_and_stop_at_sixty_four_characters() {
        assert_eq!(field("  A\tB\nC\r  "), "A B C");
        assert_eq!(field(&"é".repeat(80)).chars().count(), 64);
        assert_eq!(field(&format!("{} b", "a".repeat(63))), "a".repeat(63));
    }

    #[test]
    fn only_ten_entries_travel_and_blank_or_negative_ones_are_cleaned_up() {
        let entries: Vec<Entry> = (1..=14)
            .map(|n| {
                let title = if n == 2 { "   ".to_owned() } else { format!("Song {n}") };
                entry(&title, "A", if n == 3 { -5 } else { n })
            })
            .collect();
        let chart = chart_from_code(&code(&Chart { kind: Kind::Tracks, span: Span::Week, entries }).unwrap()).unwrap();
        assert_eq!(chart.entries.len(), 10);
        assert_eq!(chart.entries[0].title, "Song 1");
        assert_eq!(chart.entries[1].title, "Song 3");
        assert_eq!(chart.entries[1].plays, 0);
        assert_eq!(code(&Chart { kind: Kind::Tracks, span: Span::Week, entries: vec![entry(" ", "", 1)] }), None);
    }

    #[test]
    fn a_broken_or_foreign_code_is_refused() {
        assert_eq!(chart_from_code(""), None);
        assert_eq!(chart_from_code("MWxt"), None);
        assert_eq!(chart_from_code("a+b/"), None);
        assert_eq!(chart_from_code(&base64url(b"2lm\nA\tB\t1")), None);
        assert_eq!(chart_from_code(&base64url(b"1lm\nA\tB")), None);
        assert_eq!(chart_from_code(&base64url(b"1lm\nA\tB\t99999999")), None);
    }
}
