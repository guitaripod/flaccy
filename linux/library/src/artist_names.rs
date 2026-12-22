//! The names a person reads for the artists behind their music.
//!
//! `hygiene::artist_key` decides which credits belong together, so it cuts at
//! every word that can join two artists, and plays, song volumes and server ids
//! are built from it, so it never changes. Shown to a person that cut is wrong:
//! it reads "Simon" for Simon & Garfunkel and "Earth, Wind" for Earth, Wind &
//! Fire. The names here leave out guests and otherwise say what the record says.
//!
//! Mirrors `ArtistNames` and `ArtistRoster` in FlaccyCore; both halves are
//! pinned by the same cases.

use std::collections::HashMap;

use flaccy_shared::album_credit::{majority, most_frequent};

use crate::hygiene;
use crate::keys::normalize;

const GUEST_SEPARATORS: [&str; 9] = [
    ";",
    " feat. ",
    " feat ",
    " ft. ",
    " ft ",
    " featuring ",
    " (feat.",
    " (ft.",
    " (featuring",
];

/// The act a credit names, its guests left out: "Pitbull feat. Ne-Yo" is
/// "Pitbull", while "Simon & Garfunkel", "Florence + The Machine" and
/// "Melleefresh vs deadmau5" stay whole.
pub fn act(credit: &str) -> &str {
    hygiene::credit_lead(credit, &GUEST_SEPARATORS)
}

/// The key credits share when the library lists them as one artist: the lead of
/// the act. Leaving the guests out first keeps "Lil Nas X feat. Cardi B" with
/// "Lil Nas X" instead of cutting it at the "X", and an act written in symbols
/// alone ("!!!") keeps a key of its own instead of sharing the empty one with
/// every other.
pub fn key(credit: &str) -> String {
    let key = hygiene::artist_key(act(credit));
    if key.is_empty() {
        format!("\u{1}{}", act(credit).to_lowercase())
    } else {
        key
    }
}

/// The artist an album is shown under, from its songs' release credits and
/// performers.
///
/// The most frequent credit is shown whole when it is the act most of the songs
/// are by, or when no song is by it, which means somebody wrote it on the
/// release. A joint credit that only some of the songs carry, as on an untagged
/// album with a different partner on every song, says too much for the whole
/// record and gives way to its lead.
pub fn album<'a>(
    credits: impl Iterator<Item = &'a str>,
    performers: impl Iterator<Item = &'a str>,
) -> String {
    let shown = majority(credits.map(act));
    let lead = hygiene::primary_artist_slice(&shown);
    if lead == shown {
        return shown;
    }
    let whole = normalize(&shown);
    let (mut carrying, mut songs) = (0, 0);
    for performer in performers {
        songs += 1;
        if normalize(act(performer)).starts_with(&whole) {
            carrying += 1;
        }
    }
    if carrying == 0 || carrying * 2 > songs {
        shown
    } else {
        lead.to_string()
    }
}

/// The artists a library lists, and the one name each is shown under.
///
/// Every credit that shares a `key` is one artist. The name is the act the
/// others only add to, in its most frequent spelling: "Kanye West" beside
/// "Kanye West & Malik Yusef", "Simon & Garfunkel" when nothing shorter is
/// there. When the credits pair one artist with several others, none of them
/// names the artist and the shared lead does: "Nick Cave" for The Bad Seeds and
/// Warren Ellis together.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Roster {
    names: HashMap<String, String>,
}

impl Roster {
    pub fn new<'a>(credits: impl Iterator<Item = &'a str>) -> Self {
        let mut counts: HashMap<&str, usize> = HashMap::new();
        for credit in credits {
            *counts.entry(credit).or_default() += 1;
        }
        let mut acts: HashMap<String, HashMap<&str, usize>> = HashMap::new();
        for (credit, count) in counts {
            *acts
                .entry(key(credit))
                .or_default()
                .entry(act(credit))
                .or_default() += count;
        }
        let names = acts
            .into_iter()
            .map(|(key, acts)| (key, name_of(&acts)))
            .collect();
        Self { names }
    }

    /// The name the library shows the artist of `credit` under, or the act
    /// itself for an artist it does not hold.
    pub fn name<'a>(&'a self, credit: &'a str) -> &'a str {
        self.names
            .get(&key(credit))
            .map_or_else(|| act(credit), String::as_str)
    }
}

fn name_of(acts: &HashMap<&str, usize>) -> String {
    let mut spellings: HashMap<String, HashMap<&str, usize>> = HashMap::new();
    for (&act, &count) in acts {
        spellings.entry(normalize(act)).or_default().insert(act, count);
    }
    let shared = spellings
        .iter()
        .find(|(candidate, _)| spellings.keys().all(|other| other.starts_with(*candidate)));
    if let Some((_, spelled)) = shared {
        return most_frequent(spelled).to_string();
    }
    let mut leads: HashMap<&str, usize> = HashMap::new();
    for (&act, &count) in acts {
        *leads.entry(hygiene::primary_artist_slice(act)).or_default() += count;
    }
    most_frequent(&leads).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(credits: &[&str], performers: &[&str]) -> String {
        album(credits.iter().copied(), performers.iter().copied())
    }

    #[test]
    fn acts_keep_their_whole_name() {
        for name in [
            "Simon & Garfunkel",
            "Earth, Wind & Fire",
            "Mumford & Sons",
            "Florence + The Machine",
            "Belle & Sebastian",
            "Nick Cave & The Bad Seeds",
            "Hall & Oates",
            "Tyler, The Creator",
            "AC/DC",
            "JAY-Z & Kanye West",
            "UKF Drum & Bass",
            "Corvid & Crane",
            "Melleefresh vs deadmau5",
            "Melleefresh vs. Deadmau5",
            "Noriko Matsueda & Takahito Eguchi",
            "Floating Points \u{00D7} Pharoah Sanders",
            "Jorgensen x BSD",
            "Pearl Jam with Neil Young",
            "Converge / Agoraphobic Nosebleed",
            "Sigur Rós",
            "東京事変",
            "!!!",
            "",
        ] {
            assert_eq!(act(name), name);
        }
    }

    #[test]
    fn guests_are_left_out() {
        for (credit, expected) in [
            ("Pitbull feat. Ne-Yo", "Pitbull"),
            ("Dyland & Lenny Feat. Pitbull & Beatriz Luengo", "Dyland & Lenny"),
            ("Lil Nas X feat. Cardi B", "Lil Nas X"),
            ("50 Cent Feat. Eminem", "50 Cent"),
            ("Simon & Garfunkel ft. Percy Faith", "Simon & Garfunkel"),
            ("Calvin Harris (feat. Rihanna)", "Calvin Harris"),
            ("Beyoncé featuring JAY-Z", "Beyoncé"),
            ("Sigur Rós FT Björk", "Sigur Rós"),
            ("Drake; PARTYNEXTDOOR", "Drake"),
            (
                "Mumford & Sons with Baaba Maal feat. The Very Best",
                "Mumford & Sons with Baaba Maal",
            ),
        ] {
            assert_eq!(act(credit), expected);
        }
    }

    #[test]
    fn credits_of_one_artist_share_a_key() {
        assert_eq!(key("Kanye West & Malik Yusef"), key("Kanye West"));
        assert_eq!(key("Beyoncé feat. JAY-Z"), key("BEYONCE"));
        assert_eq!(key("Lil Nas X feat. Cardi B"), key("Lil Nas X"));
        assert_ne!(key("Lil Nas X feat. Cardi B"), key("Lil Nas"));
        assert_ne!(key("!!!"), key("???"));
        assert_eq!(key("!!! feat. Meah Pace"), key("!!!"));
        assert_ne!(key("Crosby, Stills & Nash"), key("Crosby, Stills, Nash & Young"));
    }

    #[test]
    fn an_album_is_shown_under_the_name_on_the_release() {
        let bookends = ["Simon & Garfunkel"; 12];
        assert_eq!(shown(&bookends, &bookends), "Simon & Garfunkel");
        assert_eq!(
            shown(
                &["JAY-Z & Kanye West"; 3],
                &[
                    "JAY-Z & Kanye West feat. Frank Ocean",
                    "JAY-Z & Kanye West",
                    "JAY-Z & Kanye West ft. Beyoncé",
                ],
            ),
            "JAY-Z & Kanye West"
        );
        assert_eq!(
            shown(
                &["Nick Cave & The Bad Seeds"; 3],
                &[
                    "Nick Cave & The Bad Seeds",
                    "Nick Cave & The Bad Seeds & Kylie Minogue",
                    "Nick Cave & The Bad Seeds",
                ],
            ),
            "Nick Cave & The Bad Seeds"
        );
    }

    #[test]
    fn a_credit_no_song_carries_was_written_on_the_release() {
        assert_eq!(
            shown(
                &["Berliner Philharmoniker & Herbert von Karajan"; 2],
                &["Ludwig van Beethoven"; 2],
            ),
            "Berliner Philharmoniker & Herbert von Karajan"
        );
    }

    #[test]
    fn an_album_of_different_partners_is_shown_under_its_lead() {
        let duets = [
            "Kanye West & Jay-Z",
            "Kanye West & Rihanna",
            "Kanye West & Pusha T",
        ];
        assert_eq!(shown(&duets, &duets), "Kanye West");
        assert_eq!(shown(&["Kanye West & Jay-Z"; 3], &duets), "Kanye West");
    }

    #[test]
    fn a_compilation_keeps_its_credit() {
        assert_eq!(
            shown(
                &[flaccy_shared::album_credit::VARIOUS_ARTISTS; 4],
                &[
                    "Gerard K. Marino",
                    "Gerard K. Marino",
                    "Ron Fish",
                    "Cris Velasco & Ron Fish",
                ],
            ),
            flaccy_shared::album_credit::VARIOUS_ARTISTS
        );
    }

    #[test]
    fn a_roster_names_an_artist_by_the_act_the_others_add_to() {
        let roster = Roster::new(
            [
                "Kanye West",
                "Kanye West & Malik Yusef",
                "Kanye West; Fred Hammond",
                "Simon & Garfunkel",
                "Simon & Garfunkel ft. Percy Faith",
                "Mumford & Sons with Baaba Maal",
                "Mumford & Sons",
                "Nick Cave & The Bad Seeds",
                "Nick Cave & Warren Ellis",
                "Florence + The Machine",
                "Florence + The Machine",
                "Florence & The Machine",
                "Deadmau5 & Kaskade",
                "Lil Nas X",
                "Lil Nas X feat. Cardi B",
                "!!!",
            ]
            .into_iter(),
        );
        for (credit, name) in [
            ("Kanye West & Malik Yusef", "Kanye West"),
            ("Simon", "Simon & Garfunkel"),
            ("Simon & Garfunkel ft. Percy Faith", "Simon & Garfunkel"),
            ("Mumford & Sons with Baaba Maal", "Mumford & Sons"),
            ("Nick Cave & Warren Ellis", "Nick Cave"),
            ("Florence & The Machine", "Florence + The Machine"),
            ("deadmau5", "Deadmau5 & Kaskade"),
            ("Lil Nas X feat. Cardi B", "Lil Nas X"),
            ("!!!", "!!!"),
        ] {
            assert_eq!(roster.name(credit), name);
        }
    }

    #[test]
    fn a_shown_name_always_leads_back_to_its_artist() {
        let names = ["Simon", "SIMON", "Björk", "東京事変", "!!!", "Lil Nas", "Earth, Wind", "İbrahim"];
        let joins = [
            " & ", " + ", " x ", " \u{00D7} ", " vs. ", " with ", " / ", "; ", " feat. ", " FT ",
            " (feat. ", " Featuring ",
        ];
        let mut credits: Vec<String> = names.iter().map(|name| name.to_string()).collect();
        for first in names {
            for join in joins {
                credits.extend(names.iter().map(|second| format!("{first}{join}{second}")));
            }
        }
        let roster = Roster::new(credits.iter().map(String::as_str));
        for credit in &credits {
            assert_eq!(act(act(credit)), act(credit), "{credit}");
            assert_eq!(key(act(credit)), key(credit), "{credit}");
            assert_eq!(key(roster.name(credit)), key(credit), "{credit}");
        }
    }

    #[test]
    fn a_roster_answers_for_an_artist_it_does_not_hold() {
        let roster = Roster::new(["Sigur Rós"].into_iter());
        assert_eq!(roster.name("Hall & Oates feat. Todd Rundgren"), "Hall & Oates");
        assert_eq!(roster.name("SIGUR ROS"), "Sigur Rós");
    }

    #[test]
    fn equal_spellings_settle_the_same_way_every_time() {
        for _ in 0..50 {
            assert_eq!(majority(["deadmau5", "Deadmau5"]), "Deadmau5");
            assert_eq!(majority(["Beatles", "The Beatles"]), "Beatles");
            assert_eq!(majority(["b", "a", "b"]), "b");
            assert_eq!(Roster::new(["JAY-Z", "Jay-Z"].into_iter()).name("jay z"), "JAY-Z");
        }
    }
}
