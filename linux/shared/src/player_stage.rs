//! How large the words of a song are sung in the room the full-window player gives them, and how much of that room they
//! get beside the cover. Number for number what `PlayerStage.swift` does in FlaccyCore.

/// The narrowest the cover's column gets before a panel gives way to it.
pub const COVER_LEAST: f64 = 250.0;
/// The words get more of what the list panels leave than the cover does: they are read from across a room.
const LYRICS_SHARE: f64 = 0.57;
const LYRICS_MOST: f64 = 980.0;

/// How much of the room that the lists leave to the cover and the words goes to the words.
pub fn lyrics_width(shared: f64) -> f64 {
    (shared * LYRICS_SHARE)
        .min(LYRICS_MOST)
        .min((shared - COVER_LEAST).max(shared / 2.0))
}

/// The size a line is sung at in a column this wide: it grows with the column, so a wide window is filled by the words
/// rather than by the room around them, and a column that changes its width keeps its lines broken alike.
pub fn lyric_size(column_width: f64) -> f64 {
    ((column_width * 0.05 * 2.0).round() / 2.0).clamp(19.0, 44.0)
}

/// A release at least this fast, in pixels per second, goes the way it was heading wherever it lets go.
const FLICK: f64 = 260.0;
/// How long, in seconds, fingers must have rested before they let go for the release to count as still.
const STILL_AFTER: f64 = 0.08;

/// The speed a release really had: fingers that rested before letting go let go at no speed at all. What the Apple clients
/// ask `BehindTheSongSwipe`.
pub fn release_velocity(velocity: f64, rested_for: f64) -> f64 {
    if velocity.is_finite() && rested_for <= STILL_AFTER {
        velocity
    } else {
        0.0
    }
}

/// Whether a swipe goes where it was heading rather than back: a flick goes the way it was going, a slower release to
/// whichever side it had mostly reached.
pub fn finishes(progress: f64, velocity: f64) -> bool {
    if velocity.abs() >= FLICK {
        velocity > 0.0
    } else {
        progress >= 0.5
    }
}

/// How far an edge gives under `overshoot` pixels of travel past it, never more than `limit`.
pub fn stretch(overshoot: f64, limit: f64) -> f64 {
    if overshoot <= 0.0 {
        return 0.0;
    }
    limit * (1.0 - 1.0 / (overshoot * 0.55 / limit + 1.0))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_flick_goes_where_it_was_heading_and_a_slow_release_to_the_nearer_side() {
        assert!(finishes(0.05, 300.0) && !finishes(0.9, -300.0));
        assert!(finishes(0.5, 100.0) && !finishes(0.49, 100.0));
        assert_eq!((release_velocity(500.0, 0.02), release_velocity(500.0, 0.2), release_velocity(f64::NAN, 0.0)), (500.0, 0.0, 0.0));
    }

    #[test]
    fn an_edge_gives_ever_less_and_never_past_its_limit() {
        assert_eq!(stretch(-5.0, 44.0), 0.0);
        let gives = [10.0, 50.0, 500.0, 1e9].map(|overshoot| stretch(overshoot, 44.0));
        assert!(gives.windows(2).all(|pair| pair[0] < pair[1]) && gives[3] <= 44.0);
    }

    #[test]
    fn words_grow_with_their_column_and_stay_readable() {
        let mut last = 0.0;
        for width in (200..=1200).step_by(20) {
            let size = lyric_size(f64::from(width));
            assert!(size >= last && (19.0..=44.0).contains(&size));
            last = size;
        }
        assert_eq!(lyric_size(600.0), 30.0);
    }

    #[test]
    fn the_words_get_more_than_the_cover_and_leave_it_its_least() {
        for shared in (600..3000).step_by(20).map(f64::from) {
            let words = lyrics_width(shared);
            assert!(words > shared - words || words == 980.0 || shared - words == COVER_LEAST);
            assert!(shared - words >= COVER_LEAST);
        }
        assert_eq!((lyrics_width(1000.0), lyrics_width(500.0), lyrics_width(400.0)), (570.0, 250.0, 200.0));
    }
}
