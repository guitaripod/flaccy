//! An hour of the day as the reader's own clock shows it, for the listening clock and the cards that name one (the Apple
//! clients' `ListeningHour`), and the few times of day the client writes.

use std::sync::atomic::{AtomicBool, Ordering};

static TWELVE_HOURS: AtomicBool = AtomicBool::new(false);

/// Says which clock the person reads, once when the client starts. Until then it is one of twenty-four hours.
pub fn set_twelve_hours(twelve: bool) {
    TWELVE_HOURS.store(twelve, Ordering::Relaxed);
}

/// "1 PM", or "13:00" where a day has twenty-four hours: the bare number would say nothing there.
pub fn label(hour: usize) -> String {
    hour_on(hour, TWELVE_HOURS.load(Ordering::Relaxed))
}

/// "1:05 PM" or "13:05".
pub fn time(hour: u32, minute: u32) -> String {
    time_on(hour, minute, TWELVE_HOURS.load(Ordering::Relaxed))
}

/// The hour with the most plays, the earliest of several, and none without a play.
pub fn peak(plays: &[i64]) -> Option<usize> {
    let most = plays.iter().copied().max().filter(|most| *most > 0)?;
    plays.iter().position(|count| *count == most)
}

fn hour_on(hour: usize, twelve: bool) -> String {
    if twelve {
        let (hour, half) = halves(hour as u32);
        format!("{hour} {half}")
    } else {
        format!("{hour:02}:00")
    }
}

fn time_on(hour: u32, minute: u32, twelve: bool) -> String {
    if twelve {
        let (hour, half) = halves(hour);
        format!("{hour}:{minute:02} {half}")
    } else {
        format!("{hour:02}:{minute:02}")
    }
}

fn halves(hour: u32) -> (u32, &'static str) {
    let half = if hour < 12 { "AM" } else { "PM" };
    ((hour + 11) % 12 + 1, half)
}

#[cfg(test)]
mod tests {
    use super::{hour_on, peak, time_on};

    #[test]
    fn an_hour_is_written_as_the_readers_clock_shows_it() {
        assert_eq!([0, 1, 12, 13, 23].map(|hour| hour_on(hour, true)), ["12 AM", "1 AM", "12 PM", "1 PM", "11 PM"]);
        assert_eq!([0, 9, 22].map(|hour| hour_on(hour, false)), ["00:00", "09:00", "22:00"]);
    }

    #[test]
    fn a_time_keeps_its_minutes_on_both_clocks() {
        assert_eq!([time_on(0, 5, true), time_on(15, 30, true)], ["12:05 AM", "3:30 PM"]);
        assert_eq!([time_on(0, 5, false), time_on(15, 30, false)], ["00:05", "15:30"]);
    }

    #[test]
    fn the_peak_is_the_earliest_of_the_fullest_hours() {
        let mut plays = [0; 24];
        assert_eq!(peak(&plays), None);
        assert_eq!(peak(&[]), None);
        plays[7] = 3;
        plays[21] = 5;
        plays[23] = 5;
        assert_eq!(peak(&plays), Some(21));
    }
}
