//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverDates.swift`.
//!
//! Counts days between dates written "2026-12-23", which is how the catalogue
//! has them and how a client names its own day.

/// The days from 1970-01-01 to a full date, `None` for one that stops short.
pub fn days(date: &str) -> Option<i64> {
    let mut parts = date.split('-');
    let (year, month, day): (i64, i64, i64) = (parts.next()?.parse().ok()?, parts.next()?.parse().ok()?, parts.next()?.parse().ok()?);
    if parts.next().is_some() || !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let year_of_era = year.rem_euclid(400);
    let day_of_year = (153 * (month + if month > 2 { -3 } else { 9 }) + 2) / 5 + day - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    Some(era * 146_097 + day_of_era - 719_468)
}

/// How many days `date` lies after `today`, negative for one gone by.
pub fn ahead(date: &str, today: &str) -> Option<i64> {
    Some(days(date)? - days(today)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn t1_days_are_counted_from_1970() {
        assert_eq!(days("1970-01-01"), Some(0));
        assert_eq!(days("2000-03-01"), Some(11_017));
        assert_eq!(days("2026-12-23"), Some(20_810));
        assert_eq!(days("1967-05-26"), Some(-951));
        assert_eq!(days("2026-12"), None);
        assert_eq!(days("2026-13-01"), None);
        assert_eq!(ahead("2027-01-08", "2026-12-23"), Some(16));
        assert_eq!(ahead("2024-02-28", "2024-03-01"), Some(-2));
    }
}
