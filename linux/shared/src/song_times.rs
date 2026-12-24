//! Where a song starts and stops playing, as the person set it in Get Info: a
//! song plays from `start_ms` and moves on at `stop_ms`, on every client and
//! every copy of the song. Flaccy Server carries it as `pref/times/<song key>`,
//! a small object every server release accepts. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Playback/SongTimes.swift`; the tests
//! assert the same cases.

use serde_json::{json, Value};

use crate::track_info::decimal_digit;

pub const SCALAR_PREFIX: &str = "pref/times/";

/// The longest song a time may point into, which keeps a typo from becoming a
/// song that never ends.
pub const MAX_MS: i64 = 24 * 60 * 60 * 1000;

/// The shortest stretch a song may be cut to, so a start and a stop never
/// leave nothing to hear.
pub const MINIMUM_LENGTH_MS: i64 = 1000;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct SongTimes {
    pub start_ms: i64,
    pub stop_ms: Option<i64>,
}

impl SongTimes {
    pub fn new(start_ms: i64, stop_ms: Option<i64>) -> Self {
        Self { start_ms, stop_ms }
    }

    /// True when the song plays whole, which is what a song with no times of
    /// its own does.
    pub fn is_empty(&self) -> bool {
        self.start_ms == 0 && self.stop_ms.is_none()
    }

    /// True when the times can be kept: inside a day, and the stop at least a
    /// second after the start.
    pub fn is_valid(&self) -> bool {
        if !(0..=MAX_MS).contains(&self.start_ms) {
            return false;
        }
        match self.stop_ms {
            None => true,
            Some(stop) => stop <= MAX_MS && stop - self.start_ms >= MINIMUM_LENGTH_MS,
        }
    }

    /// The times a song of `duration_ms` can honour: a start past the end, or
    /// a stop at or past it, plays as if unset. A song whose length is unknown
    /// keeps both.
    pub fn within(&self, duration_ms: i64) -> SongTimes {
        if duration_ms <= 0 {
            return *self;
        }
        let mut times = *self;
        if times.stop_ms.is_some_and(|stop| stop >= duration_ms) {
            times.stop_ms = None;
        }
        if times.start_ms >= times.stop_ms.unwrap_or(duration_ms) - MINIMUM_LENGTH_MS {
            times.start_ms = 0;
        }
        times
    }

    pub fn scalar_key(song_key: &str) -> String {
        format!("{SCALAR_PREFIX}{song_key}")
    }

    pub fn to_json(&self) -> Value {
        json!({ "v": 1, "start": self.start_ms, "stop": self.stop_ms })
    }

    /// Reads a document; `None` for anything that is not a valid pair of times.
    pub fn from_json(value: &Value) -> Option<Self> {
        let object = value.as_object()?;
        let start = match object.get("start") {
            None => 0,
            Some(start) => start.as_i64()?,
        };
        let stop = match object.get("stop") {
            None | Some(Value::Null) => None,
            Some(stop) => Some(stop.as_i64()?),
        };
        let times = SongTimes::new(start, stop);
        times.is_valid().then_some(times)
    }

    /// A time as Get Info shows it: `m:ss`, with tenths only when they are not zero.
    pub fn label(ms: i64) -> String {
        let tenths = (ms % 1000) / 100;
        let seconds = ms / 1000;
        let clock = format!("{}:{:02}", seconds / 60, seconds % 60);
        if tenths == 0 {
            clock
        } else {
            format!("{clock}.{tenths}")
        }
    }

    /// Reads a time typed as `m:ss`, `h:mm:ss`, `ss` or any of them with a
    /// decimal fraction of a second, in the digits and signs of any keyboard;
    /// `None` for anything else, and for an empty field.
    pub fn parse(text: &str) -> Option<i64> {
        let plain = plain_signs(text);
        let trimmed = plain.trim();
        if trimmed.is_empty() {
            return None;
        }
        let parts: Vec<&str> = trimmed.split(':').collect();
        if !(1..=3).contains(&parts.len()) {
            return None;
        }
        let mut total = 0.0_f64;
        for (index, part) in parts.iter().enumerate() {
            let is_last = index == parts.len() - 1;
            let well_formed = !part.is_empty()
                && part.chars().all(|ch| ch.is_ascii_digit() || (is_last && ch == '.'))
                && part.matches('.').count() <= 1
                && !part.starts_with('.')
                && !part.ends_with('.');
            if !well_formed {
                return None;
            }
            let value: f64 = part.parse().ok()?;
            if index > 0 && value >= 60.0 {
                return None;
            }
            total = total * 60.0 + value;
        }
        let ms = (total * 1000.0).round() as i64;
        (ms <= MAX_MS).then_some(ms)
    }
}

/// What was typed in the signs `SongTimes::parse` knows: the digits of any
/// script as 0 to 9, a comma, the Arabic decimal sign and the wide signs of a
/// Chinese or Japanese keyboard as a point or a colon, and none of the
/// invisible marks that only turn the direction of a text.
fn plain_signs(typed: &str) -> String {
    typed
        .chars()
        .filter(|sign| !matches!(sign, '\u{200E}' | '\u{200F}' | '\u{061C}'))
        .map(|sign| match sign {
            ',' | '\u{060C}' | '\u{066B}' | '\u{FF0C}' | '\u{FF0E}' => '.',
            '\u{FF1A}' => ':',
            sign => decimal_digit(sign)
                .and_then(|digit| char::from_digit(digit as u32, 10))
                .unwrap_or(sign),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn typed_times_read_as_milliseconds() {
        assert_eq!(SongTimes::parse("1:05"), Some(65_000));
        assert_eq!(SongTimes::parse(" 0:30.5 "), Some(30_500));
        assert_eq!(SongTimes::parse("1:02:03"), Some(3_723_000));
        assert_eq!(SongTimes::parse("45"), Some(45_000));
        assert_eq!(SongTimes::parse("2,25"), Some(2_250));
        assert_eq!(SongTimes::parse("3:5"), Some(185_000));
        for bad in ["", "1:60", "a", "1::2", "1:", ":30", "1.2:30", "1:30.", "-5", "25:00:00"] {
            assert_eq!(SongTimes::parse(bad), None, "{bad}");
        }
    }

    #[test]
    fn typed_times_read_in_the_digits_and_signs_of_any_keyboard() {
        assert_eq!(SongTimes::parse("\u{0661}:\u{0660}\u{0665}"), Some(65_000));
        assert_eq!(SongTimes::parse("\u{0660}:\u{0663}\u{0660}\u{066B}\u{0665}"), Some(30_500));
        assert_eq!(SongTimes::parse("\u{06F0}:\u{06F3}\u{06F0}\u{060C}\u{06F5}"), Some(30_500));
        assert_eq!(
            SongTimes::parse("\u{FF11}\u{FF1A}\u{FF10}\u{FF15}\u{FF0E}\u{FF15}"),
            Some(65_500)
        );
        assert_eq!(SongTimes::parse("\u{0E51}:\u{0E50}\u{0E55}"), Some(65_000));
        assert_eq!(SongTimes::parse("\u{200F} 0:30\u{200F}"), Some(30_000));
        for bad in ["\u{2161}:30", "\u{00BD}", "0:3\u{00B2}", "1\u{066C}5", "\u{0661}:\u{0666}\u{0660}"] {
            assert_eq!(SongTimes::parse(bad), None, "{bad}");
        }
    }

    #[test]
    fn labels_show_tenths_only_when_set() {
        assert_eq!(SongTimes::label(0), "0:00");
        assert_eq!(SongTimes::label(65_000), "1:05");
        assert_eq!(SongTimes::label(30_550), "0:30.5");
        assert_eq!(SongTimes::parse(&SongTimes::label(754_300)), Some(754_300));
    }

    #[test]
    fn documents_round_trip_and_refuse_nonsense() {
        let times = SongTimes::new(12_000, Some(200_500));
        assert_eq!(times.to_json(), json!({"v": 1, "start": 12_000, "stop": 200_500}));
        assert_eq!(SongTimes::from_json(&times.to_json()), Some(times));
        assert_eq!(
            SongTimes::from_json(&json!({"start": 5_000, "stop": null})),
            Some(SongTimes::new(5_000, None))
        );
        assert_eq!(SongTimes::from_json(&json!({"start": 5_000, "stop": 5_500})), None);
        assert_eq!(SongTimes::from_json(&json!({"start": -1})), None);
        assert_eq!(SongTimes::from_json(&json!({"stop": "3:00"})), None);
        assert_eq!(SongTimes::from_json(&json!("x")), None);
        assert_eq!(SongTimes::scalar_key("ab"), "pref/times/ab");
    }

    #[test]
    fn times_outside_the_song_play_it_whole() {
        assert_eq!(
            SongTimes::new(10_000, Some(300_000)).within(200_000),
            SongTimes::new(10_000, None)
        );
        assert_eq!(SongTimes::new(250_000, None).within(200_000), SongTimes::default());
        assert_eq!(SongTimes::new(250_000, None).within(0), SongTimes::new(250_000, None));
    }
}
