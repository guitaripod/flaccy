//! The artist page's rules for records: what kind each is, the chips that
//! sort them, years, order, the two featured records and the count the hero
//! states. Mirrors FlaccyCore `ArtistDiscography`.

/// The industry's line between a single or EP and an album.
const ALBUM_MINUTES: f64 = 30.0;
const LONG_TRACK_MINUTES: f64 = 10.0;

const LIVE_MARKERS: [&str; 9] = [
    "(live",
    "[live",
    "- live",
    "live at ",
    "live in ",
    "live from ",
    "unplugged",
    "in concert",
    "live!",
];

const COMPILATION_MARKERS: [&str; 7] = [
    "greatest hits",
    "best of",
    "anthology",
    "the essential",
    "the very best",
    "singles collection",
    "complete singles",
];

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ReleaseKind {
    Album,
    Ep,
    Single,
    Live,
    Compilation,
}

/// A record's kind by the rule the stores give distributors: up to three
/// songs under thirty minutes is a single (an EP if one runs ten minutes or
/// more), up to six under thirty minutes an EP, and anything longer an album.
/// Live recordings and best-ofs are told by their titles first.
pub fn release_kind(title: &str, track_seconds: &[f64]) -> ReleaseKind {
    let lowered = title.to_lowercase();
    if LIVE_MARKERS.iter().any(|marker| lowered.contains(marker)) {
        return ReleaseKind::Live;
    }
    if COMPILATION_MARKERS
        .iter()
        .any(|marker| lowered.contains(marker))
    {
        return ReleaseKind::Compilation;
    }
    let minutes = track_seconds.iter().sum::<f64>() / 60.0;
    let longest = track_seconds.iter().copied().fold(0.0, f64::max) / 60.0;
    match track_seconds.len() {
        0 => ReleaseKind::Album,
        1..=3 if minutes < ALBUM_MINUTES && longest < LONG_TRACK_MINUTES => ReleaseKind::Single,
        1..=6 if minutes < ALBUM_MINUTES => ReleaseKind::Ep,
        _ => ReleaseKind::Album,
    }
}

/// The discography's chips, each gathering one or more kinds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Shelf {
    All,
    Albums,
    SinglesAndEps,
    Live,
    Compilations,
}

impl Shelf {
    pub fn holds(self, kind: ReleaseKind) -> bool {
        match self {
            Shelf::All => true,
            Shelf::Albums => kind == ReleaseKind::Album,
            Shelf::SinglesAndEps => matches!(kind, ReleaseKind::Single | ReleaseKind::Ep),
            Shelf::Live => kind == ReleaseKind::Live,
            Shelf::Compilations => kind == ReleaseKind::Compilation,
        }
    }

    /// The chips a discography shows: All, then each shelf that holds
    /// something, only when there are two or more.
    pub fn chips(kinds: &[ReleaseKind]) -> Vec<Shelf> {
        let present: Vec<Shelf> = [
            Shelf::Albums,
            Shelf::SinglesAndEps,
            Shelf::Live,
            Shelf::Compilations,
        ]
        .into_iter()
        .filter(|shelf| kinds.iter().any(|kind| shelf.holds(*kind)))
        .collect();
        if present.len() > 1 {
            std::iter::once(Shelf::All).chain(present).collect()
        } else {
            Vec::new()
        }
    }
}

/// What the hero says the library holds of an artist.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReleaseCount {
    None,
    AppearsOn(usize),
    Albums(usize),
    Releases(usize),
}

/// One of an artist's records as the discography weighs it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Release {
    pub title: String,
    pub year_tag: Option<String>,
    /// When its newest song joined the library.
    pub latest_added: i64,
    pub plays: i64,
}

impl Release {
    pub fn year(&self) -> Option<i32> {
        year_of(self.year_tag.as_deref())
    }
}

/// The leading four-digit year of a tag like "1991" or "1991-08-12".
pub fn year_of(tag: Option<&str>) -> Option<i32> {
    let tag = tag?.trim();
    let digits: String = tag.chars().take(4).collect();
    (digits.chars().count() == 4 && digits.chars().all(|c| c.is_ascii_digit()))
        .then(|| digits.parse().ok())
        .flatten()
}

/// Positions in `releases`, newest first; undated records last, by title.
pub fn newest_first(releases: &[Release]) -> Vec<usize> {
    let mut order: Vec<usize> = (0..releases.len()).collect();
    order.sort_by(|&a, &b| {
        releases[b].year().cmp(&releases[a].year()).then_with(|| {
            releases[a]
                .title
                .to_lowercase()
                .cmp(&releases[b].title.to_lowercase())
        })
    });
    order
}

/// The newest dated release, then the one the person plays most when that is
/// another record and has been played at all.
pub fn featured(releases: &[Release]) -> (Option<usize>, Option<usize>) {
    let latest = (0..releases.len())
        .filter(|&index| releases[index].year().is_some())
        .max_by_key(|&index| (releases[index].year(), releases[index].latest_added, index));
    let favourite = (0..releases.len())
        .filter(|&index| Some(index) != latest && releases[index].plays > 0)
        .max_by_key(|&index| (releases[index].plays, std::cmp::Reverse(index)));
    (latest, favourite)
}

/// Albums when every record of theirs is one, releases otherwise; the records
/// they appear on without one of their own.
pub fn release_count(credited: &[ReleaseKind], appears_on: usize) -> ReleaseCount {
    if credited.is_empty() {
        return if appears_on > 0 {
            ReleaseCount::AppearsOn(appears_on)
        } else {
            ReleaseCount::None
        };
    }
    if credited.iter().all(|kind| *kind == ReleaseKind::Album) {
        ReleaseCount::Albums(credited.len())
    } else {
        ReleaseCount::Releases(credited.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn minutes(lengths: &[f64]) -> Vec<f64> {
        lengths.iter().map(|minutes| minutes * 60.0).collect()
    }

    fn release(title: &str, year: Option<&str>, added: i64, plays: i64) -> Release {
        Release {
            title: title.to_string(),
            year_tag: year.map(str::to_string),
            latest_added: added,
            plays,
        }
    }

    #[test]
    fn b1_kinds_follow_the_store_rules() {
        assert_eq!(release_kind("One", &minutes(&[4.0])), ReleaseKind::Single);
        assert_eq!(
            release_kind("One", &minutes(&[4.0, 4.0, 4.0])),
            ReleaseKind::Single
        );
        assert_eq!(release_kind("Long", &minutes(&[12.0])), ReleaseKind::Ep);
        assert_eq!(release_kind("Six", &minutes(&[4.0; 6])), ReleaseKind::Ep);
        assert_eq!(
            release_kind("Seven", &minutes(&[3.0; 7])),
            ReleaseKind::Album
        );
        assert_eq!(
            release_kind("Two long", &minutes(&[16.0, 16.0])),
            ReleaseKind::Album
        );
        assert_eq!(release_kind("Unknown", &[]), ReleaseKind::Album);
    }

    #[test]
    fn b2_titles_tell_live_records_and_best_ofs() {
        let full = vec![240.0; 12];
        assert_eq!(release_kind("S&M (Live)", &full), ReleaseKind::Live);
        assert_eq!(
            release_kind("MTV Unplugged in New York", &full),
            ReleaseKind::Live
        );
        assert_eq!(
            release_kind("Greatest Hits", &full),
            ReleaseKind::Compilation
        );
        assert_eq!(
            release_kind("The Very Best of Kiss", &full),
            ReleaseKind::Compilation
        );
        assert_eq!(release_kind("Delivery", &full), ReleaseKind::Album);
    }

    #[test]
    fn b3_years_read_from_the_front_of_the_tag() {
        assert_eq!(year_of(Some("1991")), Some(1991));
        assert_eq!(year_of(Some(" 1991-08-12")), Some(1991));
        assert_eq!(year_of(Some("91")), None);
        assert_eq!(year_of(Some("Unknown")), None);
        assert_eq!(year_of(None), None);
    }

    #[test]
    fn b4_newest_first_with_undated_records_last_by_title() {
        let releases = vec![
            release("b side", None, 0, 0),
            release("Old", Some("1990"), 0, 0),
            release("New", Some("2001-02-03"), 0, 0),
            release("A side", None, 0, 0),
        ];
        assert_eq!(newest_first(&releases), vec![2, 1, 3, 0]);
    }

    #[test]
    fn b5_featured_is_the_newest_then_another_most_played() {
        let releases = vec![
            release("Debut", Some("1990"), 5, 40),
            release("Latest", Some("2020"), 1, 90),
            release("Same year", Some("2020"), 9, 0),
            release("Undated", None, 99, 40),
        ];
        assert_eq!(featured(&releases), (Some(2), Some(1)));
        let ties = vec![
            release("A", Some("2000"), 1, 3),
            release("B", Some("2000"), 1, 3),
            release("C", Some("1999"), 1, 3),
        ];
        assert_eq!(featured(&ties), (Some(1), Some(0)));
        assert_eq!(featured(&[release("Only", Some("2000"), 0, 9)]).1, None);
    }

    #[test]
    fn b6_chips_and_the_count_the_hero_states() {
        assert_eq!(
            Shelf::chips(&[ReleaseKind::Album, ReleaseKind::Album]),
            vec![]
        );
        assert_eq!(
            Shelf::chips(&[
                ReleaseKind::Album,
                ReleaseKind::Single,
                ReleaseKind::Ep,
                ReleaseKind::Compilation
            ]),
            vec![
                Shelf::All,
                Shelf::Albums,
                Shelf::SinglesAndEps,
                Shelf::Compilations
            ]
        );
        assert_eq!(release_count(&[], 0), ReleaseCount::None);
        assert_eq!(release_count(&[], 3), ReleaseCount::AppearsOn(3));
        assert_eq!(
            release_count(&[ReleaseKind::Album, ReleaseKind::Album], 1),
            ReleaseCount::Albums(2)
        );
        assert_eq!(
            release_count(&[ReleaseKind::Album, ReleaseKind::Ep], 0),
            ReleaseCount::Releases(2)
        );
    }
}
