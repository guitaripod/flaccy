//! How a computer reaches a volume another device sets: over a fifth of a second. A finger on another device's slider sends a
//! level at most four times a second, and each one would be heard as a step. Mirrors FlaccyCore `PlayOnVolumeGlide`.

use std::time::Duration;

pub const STEPS: u32 = 14;
pub const STEP_LENGTH: Duration = Duration::from_millis(16);

/// The level to play at after `step` of the glide's steps; the last is exactly `end`.
pub fn level(start: f64, end: f64, step: u32) -> f64 {
    if step >= STEPS {
        return end;
    }
    start + (end - start) * f64::from(step) / f64::from(STEPS)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_glide_moves_evenly_and_ends_exactly_where_it_was_sent() {
        for (start, end) in [(1.0, 0.3), (0.0, 1.0), (0.4, 0.4)] {
            let mut before = level(start, end, 0);
            assert_eq!(before, start);
            for step in 1..=STEPS {
                let now = level(start, end, step);
                assert!((now - before).abs() <= (end - start).abs() / f64::from(STEPS) + 1e-9);
                before = now;
            }
            assert_eq!(before, end);
        }
        assert_eq!(level(1.0, 0.3, STEPS + 5), 0.3);
    }

    #[test]
    fn a_glide_is_over_before_the_next_level_can_arrive() {
        assert!(STEP_LENGTH * STEPS < Duration::from_millis(250));
    }
}
