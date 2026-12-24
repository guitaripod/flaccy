//! How a cover is looked for online: what the catalogs are asked, which of
//! their answers are shown and in what order.
//!
//! Nothing here reaches the network. Mirrored in Swift as `CoverSearch` in
//! FlaccyCore; both halves are pinned by the same cases.

use crate::keys::{album_title_key, release_title};
use flaccy_shared::library_search::Query;
use std::collections::HashMap;

pub const CONFIDENT_SCORE: f64 = 0.5;
pub const CONFIDENT_MINIMUM: usize = 3;
/// Below it neither the title nor the artist is the one looked for, and a
/// catalog has only guessed.
pub const PLAUSIBLE_SCORE: f64 = 0.25;
pub const RESULT_CAP: usize = 24;

/// Words that name an edition and never a record of its own. "Version" alone
/// is not one: "1989 (Taylor's Version)" has a cover of its own, while "2011
/// Remastered Version" and "Bonus Track Version" say so with another word.
const EDITION_WORDS: [&str; 15] = [
    "deluxe", "edition", "remaster", "remastered", "remasters", "bonus", "expanded", "anniversary",
    "reissue", "reissued", "collector", "collectors", "explicit", "mono", "stereo",
];

/// The title as a catalog is asked for it, in the case it was written: without
/// its disc and without what only names its edition. A catalog asked for "The
/// Dark Side of the Moon [2011 Remastered Version]" word by word answers with
/// other records that were remastered. A title that is nothing else stays whole.
pub fn catalog_title(title: &str) -> String {
    let release = release_title(title);
    let mut kept = without_edition_brackets(&release);
    for separator in [" - ", " \u{2013} ", ": "] {
        if let Some(at) = kept.rfind(separator) {
            if names_an_edition(&kept[at + separator.len()..]) {
                kept.truncate(at);
            }
        }
    }
    let kept = kept.split_whitespace().collect::<Vec<_>>().join(" ");
    if album_title_key(&kept).is_empty() { release } else { kept }
}

fn without_edition_brackets(title: &str) -> String {
    let mut kept = String::new();
    let mut rest = title;
    while let Some(open) = rest.find(['(', '[', '{']) {
        let closing = match rest.as_bytes()[open] {
            b'(' => ')',
            b'[' => ']',
            _ => '}',
        };
        let Some(close) = rest[open..].find(closing) else { break };
        let after = open + close + 1;
        kept.push_str(&rest[..open]);
        if !names_an_edition(&rest[open..after]) {
            kept.push_str(&rest[open..after]);
        }
        rest = &rest[after..];
    }
    kept + rest
}

fn names_an_edition(text: &str) -> bool {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .any(|word| EDITION_WORDS.contains(&word))
}

/// One picture a catalog offers: which catalog it is and which place that gave
/// it, and what it is a cover of.
#[derive(Clone, Debug)]
pub struct Answer {
    pub catalog: usize,
    pub place: usize,
    pub title: String,
    pub artist: String,
    pub score: f64,
}

/// Which of `answers` are shown, best first, as their positions.
///
/// For the search the album itself makes (`words` None) the closest title and
/// artist lead, and weak answers are left out once there are enough good ones,
/// or while a catalog is still to answer, so none is shown only to go again.
/// One that shares neither the title nor the artist is never shown. For words a person typed, the answers that hold all of them lead and the
/// catalogs take turns, each in its own order, so one that answers a lot does
/// not push the others off the end.
pub fn shown(answers: &[Answer], words: Option<&str>, every_catalog_answered: bool) -> Vec<usize> {
    let mut order: Vec<usize> = (0..answers.len()).collect();
    if let Some(words) = words {
        let query = Query::new(words);
        order.sort_by_key(|&at| {
            let answer = &answers[at];
            (!query.matches(&[&answer.title, &answer.artist]), answer.place, answer.catalog)
        });
    } else {
        order.retain(|&at| answers[at].score >= PLAUSIBLE_SCORE);
        order.sort_by(|&left, &right| {
            let (left, right) = (&answers[left], &answers[right]);
            right.score.total_cmp(&left.score).then((left.catalog, left.place).cmp(&(right.catalog, right.place)))
        });
        let confident = order.iter().filter(|&&at| answers[at].score >= CONFIDENT_SCORE).count();
        if confident >= CONFIDENT_MINIMUM || !every_catalog_answered {
            order.truncate(confident);
        }
    }
    order.truncate(RESULT_CAP);
    order
}

/// The order for a shelf that already shows `settled`: those stay where they
/// are and the rest of `ranked` follows, so a catalog that answers late never
/// moves a cover from under a finger.
pub fn keeping(settled: &[String], ranked: &[String]) -> Vec<String> {
    settled.iter().chain(ranked.iter().filter(|id| !settled.contains(id))).cloned().collect()
}

/// The pictures worth a place on the shelf, in the order of `ranked`: those
/// that have arrived, each picture once. The editions of an album and the
/// catalogs that carry it mostly share one cover. `chosen` keeps its place,
/// whatever it looks like.
pub fn shelf(ranked: &[String], pictures: &HashMap<String, Fingerprint>, chosen: Option<&str>) -> Vec<String> {
    let chosen_picture = chosen.and_then(|id| pictures.get(id));
    let mut shown: Vec<&Fingerprint> = Vec::new();
    ranked
        .iter()
        .filter(|id| {
            let Some(picture) = pictures.get(*id) else { return false };
            if chosen == Some(id.as_str()) {
                return true;
            }
            if chosen_picture.into_iter().chain(shown.iter().copied()).any(|other| other.is_same_picture(picture)) {
                return false;
            }
            shown.push(picture);
            true
        })
        .cloned()
        .collect()
}

/// How far the colour of one place may lie, over red, green and blue together,
/// between two copies of one picture. Among the covers twelve searches found,
/// copies from Apple Music and Deezer lie 40 apart at most and the closest two
/// different ones 58; The White Album with its name printed and with it
/// embossed lie 60 apart.
const TOLERANCE: u32 = 48;

/// What a cover looks like, small enough to tell whether two files hold the
/// same picture: its colours on a coarse grid.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Fingerprint {
    colours: Vec<u8>,
}

impl Fingerprint {
    /// The grid is this many places wide and high.
    pub const SIDE: usize = 16;

    /// `rgb` is the picture scaled to `SIDE` by `SIDE`, three bytes a pixel,
    /// row by row from the top. None for any other amount.
    pub fn new(rgb: &[u8]) -> Option<Self> {
        (rgb.len() == Self::SIDE * Self::SIDE * 3).then(|| Self { colours: rgb.to_vec() })
    }

    /// One place that differs is enough to tell two covers apart, so a small
    /// sticker counts and the noise a file's compression leaves on a plain
    /// ground does not.
    pub fn is_same_picture(&self, other: &Self) -> bool {
        self.colours.chunks_exact(3).zip(other.colours.chunks_exact(3)).all(|(ours, theirs)| {
            ours.iter().zip(theirs).map(|(a, b)| u32::from(a.abs_diff(*b))).sum::<u32>() <= TOLERANCE
        })
    }
}

/// Mirrored in `CoverSearchTests.swift`.
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_catalog_is_asked_for_the_album_and_not_its_edition() {
        for (written, asked) in [
            ("The Dark Side Of The Moon [2011 Remastered Version]", "The Dark Side Of The Moon"),
            ("Rumours (Super Deluxe Edition)", "Rumours"),
            ("Random Access Memories (10th Anniversary Edition) [CD1]", "Random Access Memories"),
            ("Abbey Road (Super Deluxe Edition) [2019 Remix & Remaster]", "Abbey Road"),
            ("Nevermind - Remastered", "Nevermind"),
            ("Legend: Deluxe Edition", "Legend"),
            ("Score (Disc 2)", "Score"),
            ("In Rainbows", "In Rainbows"),
        ] {
            assert_eq!(catalog_title(written), asked);
        }
    }

    #[test]
    fn a_record_with_a_cover_of_its_own_keeps_its_name() {
        for title in [
            "1989 (Taylor's Version)", "Weezer (Blue Album)", "MTV Unplugged (Live)", "Greatest Hits, Vol. 2",
            "Mario: Super Hits", "÷", "Unfinished (Deluxe", "Bangarang - EP",
        ] {
            assert_eq!(catalog_title(title), title);
        }
        assert_eq!(catalog_title("1989 (Taylor's Version) [Deluxe]"), "1989 (Taylor's Version)");
        assert_eq!(catalog_title("÷ (Deluxe)"), "÷");
        assert_eq!(catalog_title("(Deluxe Edition)"), "(Deluxe Edition)");
    }

    fn answer(catalog: usize, place: usize, score: f64) -> Answer {
        titled(catalog, place, score, "Album")
    }

    fn titled(catalog: usize, place: usize, score: f64, title: &str) -> Answer {
        Answer { catalog, place, title: title.to_string(), artist: "Radiohead".to_string(), score }
    }

    #[test]
    fn the_closest_answers_lead_and_weak_ones_go_once_there_are_enough() {
        let strong = [answer(1, 0, 0.7), answer(0, 1, 1.0), answer(0, 0, 1.0)];
        let weak = answer(2, 0, 0.3);
        let all: Vec<Answer> = strong.iter().cloned().chain([weak.clone()]).collect();
        assert_eq!(shown(&all, None, true), [2, 1, 0]);
        assert_eq!(shown(&[strong[0].clone(), strong[1].clone(), weak], None, true), [1, 0, 2]);
    }

    #[test]
    fn a_weak_answer_waits_for_the_last_catalog() {
        let answers = [answer(0, 0, 0.3), answer(0, 1, 1.0)];
        assert_eq!(shown(&answers, None, false), [1]);
        assert_eq!(shown(&answers, None, true), [1, 0]);
    }

    #[test]
    fn an_answer_that_shares_nothing_is_never_shown() {
        let answers = [answer(0, 0, 0.0), answer(1, 0, 0.15), answer(1, 1, 0.3)];
        assert_eq!(shown(&answers, None, true), [2]);
    }

    #[test]
    fn covers_on_the_shelf_keep_their_places_when_a_catalog_answers_late() {
        let ids = |text: &str| text.split(' ').map(str::to_string).collect::<Vec<_>>();
        assert_eq!(keeping(&ids("b d"), &ids("a b c")), ids("b d a c"));
        assert_eq!(keeping(&[], &ids("a b")), ids("a b"));
    }

    #[test]
    fn typed_words_let_the_catalogs_take_turns() {
        let mut answers: Vec<Answer> = (0..30).map(|at| titled(0, at, 0.0, &format!("Kid A {at}"))).collect();
        answers.extend([titled(1, 0, 0.0, "Kid A"), titled(1, 1, 1.0, "Pablo Honey")]);
        let shown = shown(&answers, Some("radiohead kid a"), false);
        assert_eq!(shown.len(), RESULT_CAP);
        assert_eq!(shown[..3], [0, 30, 1]);
        assert!(!shown.contains(&31), "an answer without every word comes after all that hold them");
    }

    fn picture(seed: usize, brightness: usize) -> Fingerprint {
        let count = Fingerprint::SIDE * Fingerprint::SIDE;
        let rgb: Vec<u8> = (0..count).flat_map(|at| [((at * seed) % 97 + 60 + brightness) as u8; 3]).collect();
        Fingerprint::new(&rgb).expect("a whole grid")
    }

    fn plain(colour: [u8; 3]) -> Fingerprint {
        Fingerprint::new(&colour.repeat(Fingerprint::SIDE * Fingerprint::SIDE)).expect("a whole grid")
    }

    /// A plain grey ground where every seventh place is darker by `depth`.
    fn speckled(ground: u8, depth: u8) -> Fingerprint {
        let count = Fingerprint::SIDE * Fingerprint::SIDE;
        let rgb: Vec<u8> = (0..count).flat_map(|at| [if at % 7 == 0 { ground - depth } else { ground }; 3]).collect();
        Fingerprint::new(&rgb).expect("a whole grid")
    }

    #[test]
    fn one_picture_is_known_again_and_two_are_not() {
        assert!(picture(31, 0).is_same_picture(&picture(31, 5)));
        assert!(!picture(31, 0).is_same_picture(&picture(43, 0)));
        assert!(!plain([255; 3]).is_same_picture(&plain([0; 3])), "a white album is not a black one");
        assert!(plain([250; 3]).is_same_picture(&speckled(250, 6)), "noise on a plain ground is no other picture");
        assert!(!plain([250; 3]).is_same_picture(&speckled(250, 40)), "a mark on a plain ground is");
        assert!(Fingerprint::new(&[1, 2, 3]).is_none());
    }

    #[test]
    fn the_shelf_holds_each_picture_once_and_only_those_that_arrived() {
        let ids = |ids: &[&str]| ids.iter().map(|id| id.to_string()).collect::<Vec<_>>();
        let pictures = HashMap::from([
            ("a".to_string(), picture(31, 0)),
            ("b".to_string(), picture(31, 0)),
            ("c".to_string(), picture(43, 0)),
        ]);
        assert_eq!(shelf(&ids(&["a", "b", "missing", "c"]), &pictures, None), ids(&["a", "c"]));
        assert_eq!(shelf(&ids(&["a", "b", "c"]), &pictures, Some("b")), ids(&["b", "c"]));
    }
}
