use super::{Document, OVERLAP_LOOKBACK};
use std::ops::Range;

/// What the floating lyrics show at one moment.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FloatingScene {
    /// The song's name beside its cover.
    Card,
    /// The words, with the line that leads and every line that sounds.
    Words { primary: usize, sung: Vec<usize> },
}

/// What shows at a moment, and what it still comes from while it moves.
#[derive(Clone, Debug, PartialEq)]
pub struct FloatingMoment {
    pub now: FloatingScene,
    pub before: Option<FloatingScene>,
    /// How far it has got from one to the other, from 0 to 1.
    pub share: f64,
}

impl FloatingMoment {
    fn still(now: FloatingScene) -> Self {
        Self {
            now,
            before: None,
            share: 1.0,
        }
    }

    pub fn moves(&self) -> bool {
        self.before.is_some()
    }
}

/// When the floating lyrics of one song change, as a pure function of the
/// song's own time. Mirrors FlaccyCore's `FloatingLyricsTimeline`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FloatingTimeline {
    pub document: Option<Document>,
    /// The person's correction in seconds, positive when every line comes later.
    pub offset: f64,
}

impl FloatingTimeline {
    /// How long before its first line a song's name gives way to its words.
    pub const LEAD_IN: f64 = 4.0;
    pub const MOVES: f64 = 0.45;

    /// Whether there are words to follow at all.
    pub fn sings(&self) -> bool {
        self.document.as_ref().is_some_and(Document::has_synced)
    }

    pub fn moment(&self, position: f64) -> FloatingMoment {
        let time = position - self.offset;
        let Some(changed) = self
            .last_change(time)
            .filter(|changed| time - changed < Self::MOVES)
        else {
            return FloatingMoment::still(self.scene(time));
        };
        let before = self.scene(changed - 0.001);
        let now = self.scene(time);
        if before == now {
            return FloatingMoment::still(now);
        }
        FloatingMoment {
            now,
            before: Some(before),
            share: (time - changed).max(0.0) / Self::MOVES,
        }
    }

    /// The next time after `position` at which something may begin to move, so
    /// that nobody has to look before it.
    pub fn next_change(&self, position: f64) -> Option<f64> {
        let (document, first) = self.words()?;
        let time = position - self.offset;
        if time < first - Self::LEAD_IN {
            return Some(first - Self::LEAD_IN + self.offset);
        }
        document
            .lines
            .iter()
            .flat_map(|line| [line.start, line.end])
            .filter(|at| *at > time)
            .reduce(f64::min)
            .map(|at| at + self.offset)
    }

    /// The words, and when the singing begins. What is played before it is a
    /// line of its own in the lyrics, without words.
    fn words(&self) -> Option<(&Document, f64)> {
        let document = self.document.as_ref()?;
        let first = document.lines.iter().find(|line| !line.is_interlude())?;
        Some((document, first.start))
    }

    fn scene(&self, time: f64) -> FloatingScene {
        match self.words() {
            Some((document, first)) if time >= first - Self::LEAD_IN => FloatingScene::Words {
                primary: document.primary_index(time).unwrap_or(0),
                sung: document.highlighted(time),
            },
            _ => FloatingScene::Card,
        }
    }

    /// The last time anything changed: the words came, a line began, or one
    /// that sounded beside another ended.
    fn last_change(&self, time: f64) -> Option<f64> {
        let (document, first) = self.words()?;
        let came = first - Self::LEAD_IN;
        if time < came {
            return None;
        }
        let primary = document.primary_index(time).unwrap_or(0);
        document.lines[primary.saturating_sub(OVERLAP_LOOKBACK)..=primary]
            .iter()
            .flat_map(|line| [line.start, line.end])
            .chain([came])
            .filter(|at| *at <= time)
            .reduce(f64::max)
    }
}

/// Where the lines of a song stand in the floating picture, in its pixels: one
/// under another, moving up so that the line being sung stays a little above
/// the middle and the next ones can be read before they are due. The picture is
/// always as wide, and as high as the shape of its window asks. Mirrors
/// FlaccyCore's `FloatingLyricsLayout`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FloatingLayout {
    pub height: f64,
    pub tops: Vec<f64>,
    pub heights: Vec<f64>,
}

impl FloatingLayout {
    pub const WIDTH: f64 = 1280.0;
    pub const SIDE: f64 = 64.0;
    pub const GAP: f64 = 34.0;
    /// Where the middle of the line being sung goes, as a share of the height.
    pub const EYE: f64 = 0.4;
    /// The sizes the words are tried in, largest first.
    pub const SIZES: [f64; 4] = [84.0, 72.0, 60.0, 50.0];

    pub fn new(heights: Vec<f64>, height: f64) -> Self {
        let mut top = 0.0;
        let tops = heights
            .iter()
            .map(|line| {
                let at = top;
                top += line + Self::GAP;
                at
            })
            .collect();
        Self {
            height,
            tops,
            heights,
        }
    }

    /// The least room between the sung line and the top.
    pub fn edge(height: f64) -> f64 {
        (height * 0.0725).min(52.0)
    }

    /// The most of the picture one line may take before it is set smaller.
    pub fn tallest(height: f64) -> f64 {
        height * if height < 400.0 { 0.85 } else { 0.62 }
    }

    /// How far the lines have moved up while `index` is sung. A line too tall
    /// for its place keeps its beginning in the picture.
    pub fn offset(&self, index: usize) -> f64 {
        let edge = Self::edge(self.height);
        let (Some(top), Some(line)) = (self.tops.get(index), self.heights.get(index)) else {
            return -edge;
        };
        let eye = if self.height < 400.0 { 0.5 } else { Self::EYE };
        (top + line / 2.0 - self.height * eye).min(top - edge)
    }

    /// The lines that reach into the picture at `offset`.
    pub fn visible(&self, offset: f64) -> Range<usize> {
        let count = self.tops.len();
        let first = (0..count)
            .find(|index| self.tops[*index] + self.heights[*index] > offset)
            .unwrap_or(count);
        let end = (first..count)
            .find(|index| self.tops[*index] >= offset + self.height)
            .unwrap_or(count);
        first..end
    }

    /// How strongly a line shows: lines already sung step back at once, and a
    /// line being cut off by an edge fades toward it.
    pub fn strength(&self, index: usize, sung: &[usize], primary: usize, offset: f64) -> f64 {
        if sung.contains(&index) {
            return 1.0;
        }
        let base = if index < primary { 0.22 } else { 0.5 };
        let (top, line) = (self.tops[index], self.heights[index]);
        if offset > top {
            return base * (1.0 - (offset - top) / 30.0).max(0.0);
        }
        let cut = top + line - offset - self.height;
        if cut <= 0.0 {
            return base;
        }
        base * (1.0 - cut / (line * 0.35).max(1.0)).max(0.0)
    }

    /// Starts fast and comes to rest, from 0 to 1.
    pub fn eased(share: f64) -> f64 {
        1.0 - (1.0 - share.clamp(0.0, 1.0)).powi(3)
    }
}

/// What is known of the playing song's words.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FloatingWords {
    /// Still being looked for, which leaves everything as it was.
    Looking,
    Timed,
    None,
}

/// Whether the floating lyrics are on show. They come when they are asked for,
/// and by themselves only for a person who switched that on, over a song that
/// has words to follow, while Flaccy is out of sight and the music plays.
/// Mirrors FlaccyCore's `FloatingLyricsPresence`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FloatingPresence {
    /// The person's setting: open when Flaccy is left.
    pub opens_when_away: bool,
    is_away: bool,
    /// Flaccy was in front once: an app that is still starting is out of
    /// sight too, and nobody left it.
    was_here: bool,
    was_opened: bool,
    /// Closed by hand, which keeps it from coming back by itself until it is
    /// opened by hand again.
    was_closed: bool,
    has_words: bool,
    silent_since: Option<f64>,
}

impl FloatingPresence {
    /// How long the music may pause before a window that came by itself goes.
    pub const PATIENCE: f64 = 8.0;

    pub fn new(opens_when_away: bool) -> Self {
        Self {
            opens_when_away,
            ..Self::default()
        }
    }

    pub fn open(&mut self) {
        self.was_opened = true;
        self.was_closed = false;
    }

    pub fn close(&mut self) {
        self.was_opened = false;
        self.was_closed = true;
    }

    pub fn set_away(&mut self, away: bool) {
        self.was_here |= !away;
        self.is_away = away && self.was_here;
    }

    pub fn set_words(&mut self, words: FloatingWords) {
        if words != FloatingWords::Looking {
            self.has_words = words == FloatingWords::Timed;
        }
    }

    /// Notes at `now`, in seconds of any clock, whether the music plays.
    pub fn set_playing(&mut self, plays: bool, now: f64) {
        self.silent_since = if plays {
            None
        } else {
            self.silent_since.or(Some(now))
        };
    }

    pub fn shows(&self, now: f64) -> bool {
        if self.was_opened {
            return true;
        }
        let heard = self
            .silent_since
            .is_none_or(|since| now - since < Self::PATIENCE);
        self.opens_when_away && self.is_away && !self.was_closed && self.has_words && heard
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::lyrics::RawLine;

    fn layout() -> FloatingLayout {
        FloatingLayout::new(
            vec![100.0, 200.0, 100.0, 440.0, 100.0, 100.0, 100.0, 100.0],
            720.0,
        )
    }

    /// Three lines after twenty seconds of music, which are line 0.
    fn song() -> FloatingTimeline {
        let lines = [(20.0, 24.0), (24.0, 30.0), (28.0, 34.0)]
            .map(|(start, end)| RawLine {
                start,
                end: Some(end),
                text: "la".into(),
                words: Vec::new(),
            })
            .to_vec();
        FloatingTimeline {
            document: Some(Document::resolve(lines, None, false)),
            offset: 0.0,
        }
    }

    fn words(primary: usize, sung: &[usize]) -> FloatingScene {
        FloatingScene::Words {
            primary,
            sung: sung.to_vec(),
        }
    }

    fn sorted(scene: FloatingScene) -> FloatingScene {
        match scene {
            FloatingScene::Words { primary, mut sung } => {
                sung.sort_unstable();
                FloatingScene::Words { primary, sung }
            }
            FloatingScene::Card => FloatingScene::Card,
        }
    }

    #[test]
    fn the_sung_line_stays_whole() {
        for height in [200.0, 300.0, 399.0, 400.0, 720.0, 1000.0] {
            let tallest = FloatingLayout::tallest(height);
            let layout = FloatingLayout::new(vec![tallest, 60.0, tallest, 60.0], height);
            for index in 0..4 {
                let top = layout.tops[index] - layout.offset(index);
                assert!(top >= 0.0);
                assert!(top + layout.heights[index] <= height);
            }
        }
    }

    #[test]
    fn the_next_line_is_in_sight_before_it_is_sung() {
        let layout = layout();
        for index in 0..7 {
            let offset = layout.offset(index);
            assert!(layout.visible(offset).contains(&(index + 1)));
            assert!(layout.strength(index + 1, &[index], index, offset) > 0.1);
        }
    }

    #[test]
    fn lines_out_of_the_picture_are_not_drawn() {
        let layout = layout();
        assert!(layout.visible(layout.offset(7)).start > 0);
        assert!(layout.visible(layout.offset(0)).end < 8);
        assert!(layout.visible(100_000.0).is_empty());
        assert!(FloatingLayout::new(Vec::new(), 720.0)
            .visible(0.0)
            .is_empty());
    }

    #[test]
    fn a_long_beginning_shows_the_songs_name() {
        let song = song();
        assert_eq!(song.moment(3.0).now, FloatingScene::Card);
        assert_eq!(song.moment(15.9).now, FloatingScene::Card);
        assert_eq!(song.moment(16.1).before, Some(FloatingScene::Card));
        assert_eq!(song.moment(18.0), FloatingMoment::still(words(0, &[0])));
    }

    #[test]
    fn a_line_moves_in_when_it_is_sung() {
        let moving = song().moment(24.2);
        assert_eq!(moving.now, words(2, &[2]));
        assert_eq!(moving.before, Some(words(1, &[1])));
        assert!((moving.share - 0.2 / 0.45).abs() < 0.001);
        assert!(!song().moment(25.0).moves());
    }

    #[test]
    fn a_voice_beside_another_goes_out_by_itself() {
        let song = song();
        assert_eq!(sorted(song.moment(29.0).now), words(3, &[2, 3]));
        assert_eq!(
            song.moment(30.1).before.map(sorted),
            Some(words(3, &[2, 3]))
        );
        assert_eq!(song.moment(31.0).now, words(3, &[3]));
    }

    #[test]
    fn a_correction_moves_every_line() {
        let late = FloatingTimeline {
            offset: 2.0,
            ..song()
        };
        assert_eq!(late.moment(25.0).now, words(1, &[1]));
        assert_eq!(late.next_change(25.0), Some(26.0));
    }

    #[test]
    fn a_song_without_words_stays_on_its_name() {
        let silent = FloatingTimeline::default();
        assert_eq!(
            silent.moment(50.0),
            FloatingMoment::still(FloatingScene::Card)
        );
        assert_eq!(silent.next_change(0.0), None);
        assert!(!silent.sings());
    }

    #[test]
    fn nothing_moves_before_the_next_change() {
        let song = song();
        let mut time = 0.0;
        while let Some(next) = song.next_change(time) {
            assert!(next > time);
            if next - time > FloatingTimeline::MOVES + 0.01 {
                let still = song.moment(next - 0.001);
                assert!(!still.moves());
                assert_eq!(
                    song.moment(time + FloatingTimeline::MOVES + 0.001).now,
                    still.now
                );
            }
            time = next;
        }
        assert_eq!(time, 34.0);
    }

    #[test]
    fn it_stays_away_until_it_is_asked_for() {
        let mut presence = FloatingPresence::default();
        presence.set_words(FloatingWords::Timed);
        presence.set_playing(true, 0.0);
        presence.set_away(true);
        assert!(!presence.shows(1.0));
        presence.open();
        assert!(presence.shows(1.0));
        presence.set_away(false);
        presence.set_words(FloatingWords::None);
        presence.set_playing(false, 2.0);
        assert!(presence.shows(1000.0));
        presence.close();
        assert!(!presence.shows(1000.0));
    }

    #[test]
    fn it_comes_by_itself_only_over_words_while_flaccy_is_away() {
        let mut presence = FloatingPresence::new(true);
        presence.set_away(false);
        presence.set_playing(true, 0.0);
        presence.set_away(true);
        assert!(!presence.shows(1.0));
        presence.set_words(FloatingWords::Timed);
        assert!(presence.shows(1.0));
        presence.set_words(FloatingWords::Looking);
        assert!(presence.shows(1.0));
        presence.set_words(FloatingWords::None);
        assert!(!presence.shows(1.0));
        presence.set_words(FloatingWords::Timed);
        presence.set_away(false);
        assert!(!presence.shows(1.0));
    }

    #[test]
    fn a_pause_sends_it_away_and_the_music_brings_it_back() {
        let mut presence = FloatingPresence::new(true);
        presence.set_away(false);
        presence.set_words(FloatingWords::Timed);
        presence.set_away(true);
        presence.set_playing(false, 10.0);
        presence.set_playing(false, 17.0);
        assert!(presence.shows(17.9));
        assert!(!presence.shows(18.0));
        presence.set_playing(true, 30.0);
        assert!(presence.shows(30.0));
    }

    #[test]
    fn closed_by_hand_it_does_not_come_back_by_itself() {
        let mut presence = FloatingPresence::new(true);
        presence.set_away(false);
        presence.set_words(FloatingWords::Timed);
        presence.set_playing(true, 0.0);
        presence.set_away(true);
        presence.close();
        presence.set_away(false);
        presence.set_away(true);
        assert!(!presence.shows(1.0));
        presence.open();
        presence.set_away(false);
        assert!(presence.shows(1.0));
    }

    #[test]
    fn an_app_that_starts_behind_another_was_not_left() {
        let mut presence = FloatingPresence::new(true);
        presence.set_words(FloatingWords::Timed);
        presence.set_playing(true, 0.0);
        presence.set_away(true);
        assert!(!presence.shows(1.0));
        presence.set_away(false);
        presence.set_away(true);
        assert!(presence.shows(1.0));
    }
}
