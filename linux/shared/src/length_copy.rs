//! How long music lasts, in the same words on every page: "38 min", "1 hr 38 min", "2 hr". Mirrors
//! `Features/Library/LengthCopy.swift`.

use crate::load_progress::group_digits;

/// Whole minutes as people say them; an hour on the dot goes without its zero minutes.
pub fn length(minutes: usize) -> String {
    match (minutes / 60, minutes % 60) {
        (0, rest) => format!("{rest} min"),
        (hours, 0) => format!("{} hr", group_digits(hours)),
        (hours, rest) => format!("{} hr {rest} min", group_digits(hours)),
    }
}

/// How much of it is still to come: "18 min left", "1 hr 5 min left".
pub fn length_left(minutes: usize) -> String {
    format!("{} left", length(minutes))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_hour_on_the_dot_has_no_minutes() {
        assert_eq!(length(0), "0 min");
        assert_eq!(length(59), "59 min");
        assert_eq!(length(60), "1 hr");
        assert_eq!(length(61), "1 hr 1 min");
        assert_eq!(length(98), "1 hr 38 min");
        assert_eq!(length(72_000), "1,200 hr");
    }

    #[test]
    fn what_is_left_says_so() {
        assert_eq!(length_left(18), "18 min left");
        assert_eq!(length_left(65), "1 hr 5 min left");
        assert_eq!(length_left(120), "2 hr left");
    }
}
