//! Where the names of the months stand above the calendar of a listening
//! history (the Apple clients' `StreakCalendar.labelPlaces`).

const LABEL_GAP: f64 = 4.0;

/// Where each of a row of labels goes, or `None` for one that would run into
/// the next. The newest comes first: it moves back from the end of the row
/// where it would be cut there, and an older one that is in its way is left
/// out.
pub fn label_places(starts: &[f64], widths: &[f64], room: f64) -> Vec<Option<f64>> {
    let mut places = vec![None; starts.len()];
    let mut end = room;
    let mut newest = true;
    for (index, (&start, &width)) in starts.iter().zip(widths).enumerate().rev() {
        let start = if newest { start.min(room - width) } else { start };
        if start < 0.0 || start + width > end {
            continue;
        }
        places[index] = Some(start);
        end = start - LABEL_GAP;
        newest = false;
    }
    places
}

#[cfg(test)]
mod tests {
    use super::label_places;

    #[test]
    fn no_name_runs_into_the_next_or_off_the_end_of_the_row() {
        let places = |starts: &[f64], width: f64, room: f64| {
            label_places(starts, &vec![width; starts.len()], room)
        };
        assert_eq!(
            places(&[0.0, 20.0, 54.0], 18.0, 100.0),
            [None, Some(20.0), Some(54.0)]
        );
        assert_eq!(
            places(&[0.0, 22.0, 54.0], 18.0, 100.0),
            [Some(0.0), Some(22.0), Some(54.0)]
        );
        assert_eq!(
            places(&[0.0, 34.0, 68.0, 95.0], 18.0, 100.0),
            [Some(0.0), Some(34.0), None, Some(82.0)]
        );
        assert_eq!(
            places(&[0.0, 34.0, 68.0, 102.0], 32.0, 200.0),
            [None, Some(34.0), None, Some(102.0)]
        );
        assert_eq!(places(&[0.0], 30.0, 20.0), [None]);
        assert_eq!(places(&[], 30.0, 20.0), []);
    }
}
