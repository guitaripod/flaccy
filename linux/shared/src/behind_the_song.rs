//! Behind the Song, the cards under the player: which cards show for the song playing,
//! in which order, and what its Credits card says. Mirrors FlaccyCore
//! `BehindTheSong`; the tests assert the same cases.

use crate::lyrics::Document;

/// The longest year a release may carry; anything past it is a typo.
pub const LATEST_YEAR: i32 = 2999;

/// One card of Behind the Song, in the order they show.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Card {
    Lyrics,
    You,
    Sound,
    Artist,
    Credits,
    UpNext,
}

impl Card {
    /// The stable identifier the clients use for widget names and debug routes.
    pub fn id(self) -> &'static str {
        match self {
            Card::Lyrics => "lyrics",
            Card::You => "you",
            Card::Sound => "sound",
            Card::Artist => "artist",
            Card::Credits => "credits",
            Card::UpNext => "upNext",
        }
    }
}

/// How many lines the Lyrics card shows at once.
pub const LYRICS_WINDOW_SIZE: usize = 4;

/// The fewest slots the You card's year chart is drawn in, so two or three
/// years read as slim bars at the timeline's recent end rather than blocks.
pub const YEAR_CHART_MINIMUM_SLOTS: usize = 6;

/// How many slots the year chart has for `count` years: one per year, never
/// fewer than the minimum. The years fill the last slots, the newest at the
/// trailing edge, and the slots before them are drawn as empty ticks.
pub fn year_chart_slots(count: usize) -> usize {
    count.max(YEAR_CHART_MINIMUM_SLOTS)
}

/// A few lines of the lyrics seen through the Lyrics card's slot: the line
/// before the one being sung, that line and the ones after it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LyricsWindow {
    pub lines: Vec<String>,
    /// The line being sung within `lines`; `None` before the first line and
    /// for lyrics without timing.
    pub current: Option<usize>,
    /// Which sung line the window rests on, -1 before the first, so a card
    /// redraws only when it moves.
    pub position: isize,
    pub synced: bool,
}

impl LyricsWindow {
    /// Whether a line shows at full strength: the one being sung, the first
    /// before the song reaches it, and every line of lyrics without timing.
    pub fn is_lit(&self, index: usize) -> bool {
        if !self.synced {
            return true;
        }
        match self.current {
            Some(current) => current == index,
            None => index == 0,
        }
    }
}

/// What the client knows about the song playing, enough to choose the cards
/// worth showing.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Inputs<'a> {
    pub has_lyrics: bool,
    pub has_sound_path: bool,
    pub artist: &'a str,
    pub up_next_count: usize,
}

/// A line of the Credits card: who or what.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CreditRole {
    Performer,
    AlbumArtist,
    Album,
    Track,
    Disc,
    Released,
    Genre,
    File,
    Size,
    Length,
    Source,
}

/// A credit's fact, typed so each client words and formats it itself.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum CreditValue {
    Text(String),
    Position {
        number: i64,
        of: Option<i64>,
    },
    Year(i32),
    File {
        codec: String,
        bit_depth: Option<i64>,
        sample_rate: Option<i64>,
        channels: Option<i64>,
    },
    Bytes(i64),
    Seconds(i64),
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct CreditLine {
    pub role: CreditRole,
    pub value: CreditValue,
}

impl CreditLine {
    pub fn new(role: CreditRole, value: CreditValue) -> CreditLine {
        CreditLine { role, value }
    }
}

/// Everything the Credits card may say about a song, as the library has it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SongCreditFacts {
    pub artist: String,
    pub album: String,
    pub album_artist: Option<String>,
    pub track_number: i64,
    pub track_count: Option<i64>,
    pub disc_number: Option<i64>,
    pub disc_count: Option<i64>,
    pub year: Option<i32>,
    pub genre: Option<String>,
    pub codec: Option<String>,
    pub bit_depth: Option<i64>,
    pub sample_rate: Option<i64>,
    pub channels: Option<i64>,
    pub bytes: Option<i64>,
    pub seconds: i64,
    /// The server the song plays from; `None` for a file on this computer.
    pub server: Option<String>,
}

/// The cards for a song: its lyrics first when there are any, then the
/// person's own history with it, how it reaches them, its artist, its credits
/// and what plays after it, each only when it has something to say.
pub fn cards(inputs: &Inputs) -> Vec<Card> {
    let mut cards = Vec::new();
    if inputs.has_lyrics {
        cards.push(Card::Lyrics);
    }
    cards.push(Card::You);
    if inputs.has_sound_path {
        cards.push(Card::Sound);
    }
    if !inputs.artist.trim().is_empty() {
        cards.push(Card::Artist);
    }
    cards.push(Card::Credits);
    if inputs.up_next_count > 0 {
        cards.push(Card::UpNext);
    }
    cards
}

/// The Credits card's lines, each only when the library knows it: who
/// performs it, the release's own credit when it differs, the album, the
/// song's place on it, the release year and genre, the file, and where it
/// plays from.
pub fn credits(facts: &SongCreditFacts) -> Vec<CreditLine> {
    let mut lines = Vec::new();
    let artist = facts.artist.trim();
    if !artist.is_empty() {
        lines.push(CreditLine::new(
            CreditRole::Performer,
            CreditValue::Text(artist.to_string()),
        ));
    }
    if let Some(credit) = facts.album_artist.as_deref().map(str::trim) {
        if !credit.is_empty() && credit.to_lowercase() != artist.to_lowercase() {
            lines.push(CreditLine::new(
                CreditRole::AlbumArtist,
                CreditValue::Text(credit.to_string()),
            ));
        }
    }
    let album = facts.album.trim();
    if !album.is_empty() {
        lines.push(CreditLine::new(
            CreditRole::Album,
            CreditValue::Text(album.to_string()),
        ));
    }
    if facts.track_number > 0 {
        lines.push(CreditLine::new(
            CreditRole::Track,
            CreditValue::Position {
                number: facts.track_number,
                of: total(facts.track_count, facts.track_number),
            },
        ));
    }
    if let Some(disc) = facts.disc_number.filter(|disc| *disc > 0) {
        if disc > 1 || facts.disc_count.unwrap_or(0) > 1 {
            lines.push(CreditLine::new(
                CreditRole::Disc,
                CreditValue::Position {
                    number: disc,
                    of: total(facts.disc_count, disc),
                },
            ));
        }
    }
    if let Some(year) = facts
        .year
        .filter(|year| (1000..=LATEST_YEAR).contains(year))
    {
        lines.push(CreditLine::new(
            CreditRole::Released,
            CreditValue::Year(year),
        ));
    }
    if let Some(genre) = facts.genre.as_deref().map(str::trim) {
        if !genre.is_empty() {
            lines.push(CreditLine::new(
                CreditRole::Genre,
                CreditValue::Text(genre.to_string()),
            ));
        }
    }
    if let Some(codec) = facts.codec.as_deref().map(str::trim) {
        if !codec.is_empty() {
            lines.push(CreditLine::new(
                CreditRole::File,
                CreditValue::File {
                    codec: codec.to_uppercase(),
                    bit_depth: facts.bit_depth.filter(|value| *value > 0),
                    sample_rate: facts.sample_rate.filter(|value| *value > 0),
                    channels: facts.channels.filter(|value| *value > 0),
                },
            ));
        }
    }
    if let Some(bytes) = facts.bytes.filter(|bytes| *bytes > 0) {
        lines.push(CreditLine::new(CreditRole::Size, CreditValue::Bytes(bytes)));
    }
    if facts.seconds > 0 {
        lines.push(CreditLine::new(
            CreditRole::Length,
            CreditValue::Seconds(facts.seconds),
        ));
    }
    if let Some(server) = facts.server.as_deref().map(str::trim) {
        if !server.is_empty() {
            lines.push(CreditLine::new(
                CreditRole::Source,
                CreditValue::Text(server.to_string()),
            ));
        }
    }
    lines
}

/// The Lyrics card's lines at `time` on the song's own clock: interludes and
/// empty lines are skipped, the window starts one line before the one being
/// sung, and lyrics without timing show their opening lines.
pub fn lyrics_window(document: &Document, time: f64) -> LyricsWindow {
    if !document.has_synced() {
        let lines = document
            .plain
            .as_deref()
            .unwrap_or_default()
            .lines()
            .map(str::trim)
            .filter(|line| !line.is_empty())
            .take(LYRICS_WINDOW_SIZE)
            .map(str::to_string)
            .collect();
        return LyricsWindow {
            lines,
            current: None,
            position: 0,
            synced: false,
        };
    }
    let sung: Vec<usize> = (0..document.lines.len())
        .filter(|index| {
            let line = &document.lines[*index];
            !line.is_interlude() && !line.text.trim().is_empty()
        })
        .collect();
    let position = document
        .primary_index(time)
        .map(|index| {
            sung.iter()
                .rposition(|sung| *sung <= index)
                .map_or(-1, |at| at as isize)
        })
        .unwrap_or(-1);
    let start = (position - 1).max(0) as usize;
    let end = (start + LYRICS_WINDOW_SIZE).min(sung.len());
    let lines = sung[start.min(end)..end]
        .iter()
        .map(|index| document.lines[*index].text.clone())
        .collect();
    LyricsWindow {
        lines,
        current: (position >= 0).then(|| position as usize - start),
        position,
        synced: true,
    }
}

/// A sample rate in kilohertz with at most one decimal: 44.1, 96, 352.8.
pub fn kilohertz(hertz: i64) -> f64 {
    (hertz as f64 / 100.0).round() / 10.0
}

fn total(count: Option<i64>, at_least: i64) -> Option<i64> {
    count.filter(|count| *count >= at_least && *count > 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(value: &str) -> CreditValue {
        CreditValue::Text(value.to_string())
    }

    #[test]
    fn every_card_shows_when_there_is_something_to_say() {
        let inputs = Inputs {
            has_lyrics: true,
            has_sound_path: true,
            artist: "Meridian Wolde",
            up_next_count: 3,
        };
        assert_eq!(
            cards(&inputs),
            vec![
                Card::Lyrics,
                Card::You,
                Card::Sound,
                Card::Artist,
                Card::Credits,
                Card::UpNext
            ]
        );
    }

    #[test]
    fn cards_with_nothing_to_say_stay_away() {
        let inputs = Inputs {
            has_lyrics: false,
            has_sound_path: false,
            artist: "  ",
            up_next_count: 0,
        };
        assert_eq!(cards(&inputs), vec![Card::You, Card::Credits]);
    }

    #[test]
    fn credits_name_every_known_fact_in_order() {
        let facts = SongCreditFacts {
            artist: " Meridian Wolde ".into(),
            album: "Parallax Hours".into(),
            album_artist: Some("Various Artists".into()),
            track_number: 3,
            track_count: Some(11),
            disc_number: Some(2),
            disc_count: Some(2),
            year: Some(2023),
            genre: Some("Progressive".into()),
            codec: Some("flac".into()),
            bit_depth: Some(24),
            sample_rate: Some(96_000),
            channels: Some(2),
            bytes: Some(61_000_000),
            seconds: 371,
            server: Some("arch".into()),
        };
        assert_eq!(
            credits(&facts),
            vec![
                CreditLine::new(CreditRole::Performer, text("Meridian Wolde")),
                CreditLine::new(CreditRole::AlbumArtist, text("Various Artists")),
                CreditLine::new(CreditRole::Album, text("Parallax Hours")),
                CreditLine::new(
                    CreditRole::Track,
                    CreditValue::Position {
                        number: 3,
                        of: Some(11)
                    }
                ),
                CreditLine::new(
                    CreditRole::Disc,
                    CreditValue::Position {
                        number: 2,
                        of: Some(2)
                    }
                ),
                CreditLine::new(CreditRole::Released, CreditValue::Year(2023)),
                CreditLine::new(CreditRole::Genre, text("Progressive")),
                CreditLine::new(
                    CreditRole::File,
                    CreditValue::File {
                        codec: "FLAC".into(),
                        bit_depth: Some(24),
                        sample_rate: Some(96_000),
                        channels: Some(2)
                    }
                ),
                CreditLine::new(CreditRole::Size, CreditValue::Bytes(61_000_000)),
                CreditLine::new(CreditRole::Length, CreditValue::Seconds(371)),
                CreditLine::new(CreditRole::Source, text("arch")),
            ]
        );
    }

    #[test]
    fn credits_leave_out_what_the_library_does_not_know() {
        let facts = SongCreditFacts {
            artist: "Virelle".into(),
            album_artist: Some("virelle".into()),
            disc_number: Some(1),
            disc_count: Some(1),
            year: Some(12),
            genre: Some(" ".into()),
            bytes: Some(0),
            ..SongCreditFacts::default()
        };
        assert_eq!(
            credits(&facts),
            vec![CreditLine::new(CreditRole::Performer, text("Virelle"))]
        );
    }

    #[test]
    fn a_total_smaller_than_the_position_is_dropped() {
        let facts = SongCreditFacts {
            artist: "A".into(),
            album: "B".into(),
            track_number: 14,
            track_count: Some(12),
            disc_number: Some(3),
            ..SongCreditFacts::default()
        };
        assert_eq!(
            credits(&facts),
            vec![
                CreditLine::new(CreditRole::Performer, text("A")),
                CreditLine::new(CreditRole::Album, text("B")),
                CreditLine::new(
                    CreditRole::Track,
                    CreditValue::Position {
                        number: 14,
                        of: None
                    }
                ),
                CreditLine::new(
                    CreditRole::Disc,
                    CreditValue::Position {
                        number: 3,
                        of: None
                    }
                ),
            ]
        );
    }

    #[test]
    fn unknown_file_details_stay_unknown() {
        let facts = SongCreditFacts {
            artist: "A".into(),
            codec: Some("mp3".into()),
            bit_depth: Some(0),
            sample_rate: Some(44_100),
            channels: Some(0),
            ..SongCreditFacts::default()
        };
        assert_eq!(
            credits(&facts).last(),
            Some(&CreditLine::new(
                CreditRole::File,
                CreditValue::File {
                    codec: "MP3".into(),
                    bit_depth: None,
                    sample_rate: Some(44_100),
                    channels: None
                }
            ))
        );
    }

    #[test]
    fn kilohertz_keeps_one_decimal() {
        assert_eq!(kilohertz(44_100), 44.1);
        assert_eq!(kilohertz(96_000), 96.0);
        assert_eq!(kilohertz(352_800), 352.8);
        assert_eq!(kilohertz(22_050), 22.1);
    }

    fn line(start: f64, end: f64, text: &str, interlude: bool) -> crate::lyrics::Line {
        crate::lyrics::Line {
            start,
            end,
            text: text.to_string(),
            words: Vec::new(),
            kind: if interlude {
                crate::lyrics::LineKind::Interlude
            } else {
                crate::lyrics::LineKind::Text
            },
            background: false,
        }
    }

    fn song() -> Document {
        Document {
            lines: vec![
                line(5.0, 9.0, "First light", false),
                line(9.0, 13.0, "Over the water", false),
                line(13.0, 20.0, "", true),
                line(20.0, 24.0, "  ", false),
                line(24.0, 28.0, "Hold the line", false),
                line(28.0, 32.0, "Carry me home", false),
                line(32.0, 36.0, "Last word", false),
            ],
            plain: None,
            instrumental: false,
        }
    }

    #[test]
    fn the_lyrics_window_opens_on_the_first_line_before_the_song_reaches_it() {
        let window = lyrics_window(&song(), 1.0);
        assert_eq!(
            window.lines,
            [
                "First light",
                "Over the water",
                "Hold the line",
                "Carry me home"
            ]
        );
        assert_eq!(window.current, None);
        assert_eq!(window.position, -1);
        let lit: Vec<bool> = (0..4).map(|index| window.is_lit(index)).collect();
        assert_eq!(lit, [true, false, false, false]);
    }

    #[test]
    fn the_lyrics_window_keeps_one_line_before_the_one_being_sung() {
        let first = lyrics_window(&song(), 6.0);
        assert_eq!(first.lines[0], "First light");
        assert_eq!(first.current, Some(0));
        let third = lyrics_window(&song(), 25.0);
        assert_eq!(
            third.lines,
            [
                "Over the water",
                "Hold the line",
                "Carry me home",
                "Last word"
            ]
        );
        assert_eq!(third.current, Some(1));
        assert_eq!(third.position, 2);
    }

    #[test]
    fn the_lyrics_window_holds_the_last_sung_line_through_a_break() {
        let window = lyrics_window(&song(), 15.0);
        assert_eq!(window.position, 1);
        assert_eq!(window.lines[0], "First light");
        assert_eq!(window.current, Some(1));
    }

    #[test]
    fn the_lyrics_window_shrinks_at_the_end() {
        let window = lyrics_window(&song(), 40.0);
        assert_eq!(window.lines, ["Carry me home", "Last word"]);
        assert_eq!(window.current, Some(1));
    }

    #[test]
    fn lyrics_without_timing_show_their_opening_lines_all_lit() {
        let document = Document {
            lines: Vec::new(),
            plain: Some("Line one\n\n  Line two \nLine three\nLine four\nLine five".to_string()),
            instrumental: false,
        };
        let window = lyrics_window(&document, 30.0);
        assert_eq!(
            window.lines,
            ["Line one", "Line two", "Line three", "Line four"]
        );
        assert_eq!(window.current, None);
        assert!((0..4).all(|index| window.is_lit(index)));
    }

    #[test]
    fn the_year_chart_keeps_six_slots_until_the_years_need_more() {
        assert_eq!(year_chart_slots(2), 6);
        assert_eq!(year_chart_slots(6), 6);
        assert_eq!(year_chart_slots(9), 9);
    }
}
