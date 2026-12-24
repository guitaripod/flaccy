//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverAlbum.swift`.
//!
//! What Discover knows of an album before its page is opened: enough for a
//! card, for the filters and for picking what suits a person.

use serde::{Deserialize, Serialize};

/// The sorts of music the chips and the filters offer. The order here is the
/// order they stand in for someone whose own music says nothing yet.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Family {
    Rock,
    Pop,
    HipHop,
    Alternative,
    Electronic,
    Soul,
    Metal,
    Jazz,
    Folk,
    Punk,
    Country,
    Classical,
    Latin,
    Blues,
    Reggae,
    World,
    Soundtrack,
}

impl Family {
    pub const ALL: [Family; 17] = [
        Family::Rock,
        Family::Pop,
        Family::HipHop,
        Family::Alternative,
        Family::Electronic,
        Family::Soul,
        Family::Metal,
        Family::Jazz,
        Family::Folk,
        Family::Punk,
        Family::Country,
        Family::Classical,
        Family::Latin,
        Family::Blues,
        Family::Reggae,
        Family::World,
        Family::Soundtrack,
    ];

    /// How the catalogue writes it.
    pub fn key(self) -> &'static str {
        match self {
            Family::Rock => "rock",
            Family::Pop => "pop",
            Family::HipHop => "hiphop",
            Family::Alternative => "alternative",
            Family::Electronic => "electronic",
            Family::Soul => "soul",
            Family::Metal => "metal",
            Family::Jazz => "jazz",
            Family::Folk => "folk",
            Family::Punk => "punk",
            Family::Country => "country",
            Family::Classical => "classical",
            Family::Latin => "latin",
            Family::Blues => "blues",
            Family::Reggae => "reggae",
            Family::World => "world",
            Family::Soundtrack => "soundtrack",
        }
    }

    pub fn from_key(key: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|family| family.key() == key)
    }
}

/// What sort of release it is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    #[default]
    Album,
    Ep,
    Live,
    Compilation,
    Soundtrack,
    Mixtape,
    Remix,
}

impl Kind {
    pub const ALL: [Kind; 7] = [Kind::Album, Kind::Ep, Kind::Live, Kind::Compilation, Kind::Soundtrack, Kind::Mixtape, Kind::Remix];

    /// How the catalogue writes it.
    pub fn letter(self) -> &'static str {
        match self {
            Kind::Album => "a",
            Kind::Ep => "e",
            Kind::Live => "l",
            Kind::Compilation => "c",
            Kind::Soundtrack => "s",
            Kind::Mixtape => "m",
            Kind::Remix => "r",
        }
    }

    pub fn from_letter(letter: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|kind| kind.letter() == letter)
    }

    /// Whether it is one of the records an artist is judged by, which the
    /// personal shelves pick from: not a live tape, a hits collection or a set
    /// of remixes.
    pub fn is_a_work(self) -> bool {
        matches!(self, Kind::Album | Kind::Mixtape | Kind::Soundtrack)
    }
}

/// An album as Discover lists it. `artists` and `genres` are places in the
/// catalogue's lists.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Album {
    /// "Q46529" for one with a Wikidata item, "a1109714933" for one only
    /// Apple's stores name.
    pub id: String,
    pub title: String,
    /// What else it is called: its title in the letters of its own language,
    /// "The White Album", the name it has in another country.
    pub also: Vec<String>,
    /// Who it is by, as the record words it.
    pub credit: String,
    pub artists: Vec<usize>,
    /// "2007-10-10", "2007-10" or "2007"; empty when nobody knows.
    pub date: String,
    pub kind: Kind,
    pub genres: Vec<usize>,
    /// The critics out of 100, 0 when too few of them wrote.
    pub score: u32,
    /// How many reviews the score stands on.
    pub reviews: u32,
    /// How well known it is among the albums here, 100 the best known.
    pub popularity: u32,
    /// How many songs it has, 0 when nobody counted.
    pub songs: u32,
    /// Its id in Apple's stores, 0 when it has none.
    pub apple: u64,
    /// The cover's place on Apple's picture servers; `covers::address` writes
    /// it out.
    pub art: String,
    /// The colour the cover is mostly in, as 0xRRGGBB.
    pub colour: u32,
}

impl Album {
    /// Whether only Apple's store has it, and not the catalogue.
    pub fn is_only_apples(&self) -> bool {
        self.id.starts_with('a')
    }

    /// Its title and everything else it is called.
    pub fn names(&self) -> impl Iterator<Item = &str> {
        std::iter::once(self.title.as_str()).chain(self.also.iter().map(String::as_str))
    }

    /// The year it came out, 0 when nobody knows.
    pub fn year(&self) -> i32 {
        self.date.get(..4).and_then(|year| year.parse().ok()).unwrap_or(0)
    }

    /// The decade it came out in, "1970" for the seventies, 0 when nobody
    /// knows.
    pub fn decade(&self) -> i32 {
        self.year() / 10 * 10
    }

    /// Whether it is still to come on `today`, a full date. One with a month
    /// or a year alone is to come until that month or year has passed.
    pub fn is_coming(&self, today: &str) -> bool {
        !self.date.is_empty() && today.get(..self.date.len()).is_some_and(|now| if self.date.len() == 10 { self.date.as_str() > now } else { self.date.as_str() >= now })
    }

    /// The score it is ranked by: its own drawn towards the usual one by how
    /// little it stands on, so three kind reviews do not lead a year. 0 when
    /// too few critics wrote.
    pub fn standing(&self) -> f64 {
        if self.score == 0 {
            return 0.0;
        }
        weighted(self.score, self.reviews)
    }
}

/// `score` as if six more critics had given the usual 77.
pub fn weighted(score: u32, reviews: u32) -> f64 {
    const USUAL: f64 = 77.0;
    const STAND_IN: f64 = 6.0;
    (f64::from(score) * f64::from(reviews) + USUAL * STAND_IN) / (f64::from(reviews) + STAND_IN)
}

/// Someone who makes the albums.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Artist {
    /// The MusicBrainz id.
    pub id: String,
    pub name: String,
    /// What else they are or were called: "Snoop Lion", a name in other
    /// letters.
    pub also: Vec<String>,
    /// Who is heard with them, by place in the catalogue's list, with how
    /// closely out of 99; the closest first.
    pub near: Vec<(usize, u32)>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Genre {
    pub name: String,
    pub family: Option<Family>,
}

/// A prize with the albums that won it, the newest first.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Prize {
    pub key: String,
    pub title: String,
    pub family: Option<Family>,
    pub albums: Vec<usize>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a1_every_family_and_kind_reads_back_what_it_writes() {
        assert!(Family::ALL.into_iter().all(|family| Family::from_key(family.key()) == Some(family)));
        assert!(Kind::ALL.into_iter().all(|kind| Kind::from_letter(kind.letter()) == Some(kind)));
        assert_eq!((Family::from_key("polka"), Kind::from_letter("z")), (None, None));
    }

    #[test]
    fn a2_a_date_that_stops_short_is_to_come_until_it_has_passed() {
        let album = |date: &str| Album { date: date.into(), ..Album::default() };
        assert!(album("2026-12-24").is_coming("2026-12-23"));
        assert!(!album("2026-12-23").is_coming("2026-12-23"));
        assert!(album("2026-12").is_coming("2026-12-23"));
        assert!(!album("2026-11").is_coming("2026-12-23"));
        assert!(album("2027").is_coming("2026-12-23"));
        assert!(!album("").is_coming("2026-12-23"));
        assert_eq!((album("1977-02-04").year(), album("1977-02-04").decade(), album("").decade()), (1977, 1970, 0));
    }

    #[test]
    fn a3_few_reviews_draw_a_score_towards_the_usual_one() {
        let album = |score, reviews| Album { score, reviews, ..Album::default() };
        assert_eq!(album(95, 3).standing(), 83.0);
        assert_eq!(album(90, 30).standing(), 3162.0 / 36.0);
        assert_eq!(album(0, 0).standing(), 0.0);
        assert!(album(95, 3).standing() < album(90, 30).standing());
    }
}
