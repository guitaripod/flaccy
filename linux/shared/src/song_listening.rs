//! One song's listening history as Behind the Song under the player tells it:
//! how often, since when, in which years, and where it ranks among the
//! artist's songs and every song played. Mirrors FlaccyCore `SongListening`.

use crate::artist::listening::FALLBACK_PLAY_SECONDS;
use crate::home::EARLIEST_DATED;
use chrono::{Local, TimeZone};
use std::collections::HashMap;

/// The deepest rank the card names; past it the card counts plays only.
pub const NAMED_RANK_LIMIT: usize = 100;

/// One stored play of a song: when, and for how long.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SongPlay {
    pub timestamp_unix: i64,
    /// Seconds played, 0 for a play pulled from Last.fm without a length.
    pub duration: i64,
}

/// How Behind the Song speaks of the person and the song playing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Standing {
    FirstListen,
    MostPlayed { plays: i64 },
    Ranked { rank: usize, plays: i64 },
    ArtistFavorite { plays: i64 },
    Played { plays: i64 },
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SongListening {
    pub plays: i64,
    pub first_unix: Option<i64>,
    pub last_unix: Option<i64>,
    pub measured_seconds: i64,
    /// Plays stored without a length, which count as the song's own length.
    pub unmeasured_plays: i64,
    /// Plays per local calendar year, oldest first, quiet years as zero.
    pub years: Vec<(i32, i64)>,
    /// 1 for the artist's song played most; `None` without plays.
    pub rank_in_artist: Option<usize>,
    /// How many of the artist's songs have been played at all.
    pub artist_songs_played: usize,
    /// 1 for the most played song in the whole history; `None` without plays.
    pub rank: Option<usize>,
}

impl SongListening {
    /// Time spent with the song: every measured play as measured, every other
    /// play as `length` seconds, or [`FALLBACK_PLAY_SECONDS`] without one.
    pub fn seconds(&self, length: i64) -> i64 {
        let each = if length > 0 {
            length
        } else {
            FALLBACK_PLAY_SECONDS
        };
        self.measured_seconds + self.unmeasured_plays * each
    }

    /// The year with the most plays, the latest of a tie.
    pub fn peak_year(&self) -> Option<(i32, i64)> {
        self.years
            .iter()
            .copied()
            .filter(|(_, plays)| *plays > 0)
            .max_by_key(|(year, plays)| (*plays, *year))
    }

    /// The last `limit` years of the timeline.
    pub fn timeline(&self, limit: usize) -> &[(i32, i64)] {
        let start = self.years.len().saturating_sub(limit);
        &self.years[start..]
    }

    /// The card's headline: the person's most played song, a place in their
    /// top hundred, their favourite by this artist, plays alone, or a first
    /// listen.
    pub fn standing(&self) -> Standing {
        if self.plays <= 0 {
            return Standing::FirstListen;
        }
        let plays = self.plays;
        match self.rank {
            Some(1) => return Standing::MostPlayed { plays },
            Some(rank) if rank <= NAMED_RANK_LIMIT => return Standing::Ranked { rank, plays },
            _ => {}
        }
        if self.rank_in_artist == Some(1) && self.artist_songs_played >= 2 {
            return Standing::ArtistFavorite { plays };
        }
        Standing::Played { plays }
    }

    /// Whole days from the first dated play to `now_unix`.
    pub fn days_since_first(&self, now_unix: i64) -> Option<i64> {
        self.first_unix
            .map(|first| ((now_unix - first) / 86_400).max(0))
    }
}

/// Folds a song's plays into its history, the timeline running through
/// `through_year`. Plays before 2002 count towards the total but carry no date.
pub fn tally(plays: &[SongPlay], through_year: i32) -> SongListening {
    tally_in(plays, through_year, local_year)
}

/// `tally` with the calendar year of a timestamp given, so tests can pin UTC.
pub fn tally_in(plays: &[SongPlay], through_year: i32, year_of: fn(i64) -> i32) -> SongListening {
    let mut listening = SongListening {
        plays: plays.len() as i64,
        ..SongListening::default()
    };
    let mut years: HashMap<i32, i64> = HashMap::new();
    for play in plays {
        if play.duration > 0 {
            listening.measured_seconds += play.duration;
        } else {
            listening.unmeasured_plays += 1;
        }
        if play.timestamp_unix < EARLIEST_DATED {
            continue;
        }
        *years.entry(year_of(play.timestamp_unix)).or_insert(0) += 1;
        listening.first_unix = Some(
            listening
                .first_unix
                .map_or(play.timestamp_unix, |at| at.min(play.timestamp_unix)),
        );
        listening.last_unix = Some(
            listening
                .last_unix
                .map_or(play.timestamp_unix, |at| at.max(play.timestamp_unix)),
        );
    }
    if let Some(&start) = years.keys().min() {
        let end = through_year.max(*years.keys().max().unwrap_or(&start));
        listening.years = (start..=end)
            .map(|year| (year, years.get(&year).copied().unwrap_or(0)))
            .collect();
    }
    listening
}

fn local_year(unix: i64) -> i32 {
    use chrono::Datelike;
    Local
        .timestamp_opt(unix, 0)
        .single()
        .map(|at| at.year())
        .unwrap_or(1970)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn utc_year(unix: i64) -> i32 {
        use chrono::Datelike;
        chrono::Utc
            .timestamp_opt(unix, 0)
            .single()
            .map(|at| at.year())
            .unwrap_or(1970)
    }

    fn play(timestamp_unix: i64, duration: i64) -> SongPlay {
        SongPlay {
            timestamp_unix,
            duration,
        }
    }

    #[test]
    fn tally_counts_every_play_but_dates_only_real_ones() {
        let plays = [
            play(900_000_000, 0),
            play(1_546_300_800, 200),
            play(1_609_459_200, 0),
            play(1_640_995_200, 210),
        ];
        let listening = tally_in(&plays, 2023, utc_year);
        assert_eq!(listening.plays, 4);
        assert_eq!(listening.first_unix, Some(1_546_300_800));
        assert_eq!(listening.last_unix, Some(1_640_995_200));
        assert_eq!(listening.measured_seconds, 410);
        assert_eq!(listening.unmeasured_plays, 2);
        assert_eq!(
            listening.years,
            vec![(2019, 1), (2020, 0), (2021, 1), (2022, 1), (2023, 0)]
        );
        assert_eq!(listening.seconds(300), 1010);
        assert_eq!(listening.seconds(0), 410 + 2 * FALLBACK_PLAY_SECONDS);
        assert_eq!(listening.timeline(2), &[(2022, 1), (2023, 0)]);
        assert_eq!(listening.peak_year(), Some((2022, 1)));
    }

    #[test]
    fn an_undated_history_has_no_timeline() {
        let listening = tally_in(&[play(0, 0)], 2026, utc_year);
        assert_eq!(listening.plays, 1);
        assert_eq!(listening.first_unix, None);
        assert!(listening.years.is_empty());
        assert_eq!(listening.days_since_first(1_800_000_000), None);
    }

    #[test]
    fn standing_prefers_the_whole_history_then_the_artist() {
        let with = |plays: i64,
                    rank_in_artist: Option<usize>,
                    artist_songs_played: usize,
                    rank: Option<usize>| SongListening {
            plays,
            rank_in_artist,
            artist_songs_played,
            rank,
            ..SongListening::default()
        };
        assert_eq!(SongListening::default().standing(), Standing::FirstListen);
        assert_eq!(
            with(80, None, 0, Some(1)).standing(),
            Standing::MostPlayed { plays: 80 }
        );
        assert_eq!(
            with(40, Some(1), 9, Some(12)).standing(),
            Standing::Ranked {
                rank: 12,
                plays: 40
            }
        );
        assert_eq!(
            with(9, Some(1), 4, Some(101)).standing(),
            Standing::ArtistFavorite { plays: 9 }
        );
        assert_eq!(
            with(3, Some(1), 1, Some(400)).standing(),
            Standing::Played { plays: 3 }
        );
        assert_eq!(
            with(3, Some(2), 5, None).standing(),
            Standing::Played { plays: 3 }
        );
    }

    #[test]
    fn days_since_the_first_play() {
        let listening = SongListening {
            plays: 1,
            first_unix: Some(1_700_000_000),
            ..SongListening::default()
        };
        assert_eq!(
            listening.days_since_first(1_700_000_000 + 86_400 * 10 + 5),
            Some(10)
        );
        assert_eq!(listening.days_since_first(1_600_000_000), Some(0));
    }
}
