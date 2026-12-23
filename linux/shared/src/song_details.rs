//! The year and the genres a song's own file states, and what an album shows
//! from those of its songs. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Library/SongDetails.swift`.
//!
//! The other words of a tag were read from the start, while an album's year and
//! genre came from online sources alone. A library its owner had tagged with
//! care showed neither until a lookup had named them, and never what a lookup
//! did not know.

use std::collections::HashSet;

use crate::genres;
use crate::track_info::{year_from_text, YearEntry};

/// What one file states, `None` for what it does not name.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SongDetails {
    /// The year the music came out, in four digits.
    pub year: Option<String>,
    /// The genres, joined with `"; "`.
    pub genre: Option<String>,
}

/// What a tag's field says for Flaccy. The dates stand in the order they are
/// believed: a reissue carries the year of the music beside its own.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Field {
    OriginalDate,
    Date,
    Year,
    ReleaseDate,
    Genre,
}

impl Field {
    /// The field `name` stands for, whichever format's name it is, or `None` for
    /// one that says neither a date of the release nor a genre.
    pub(crate) fn named(name: &str) -> Option<Field> {
        let name: String = name.chars().filter(|c| !matches!(c, ' ' | '_' | '-')).collect();
        Some(match name.to_ascii_uppercase().as_str() {
            "ORIGINALDATE" | "ORIGINALYEAR" | "ORIGINALRELEASEDATE" | "ORIGINALRELEASEYEAR" | "ORIGDATE" | "ORIGYEAR" => {
                Field::OriginalDate
            }
            "TDOR" | "TORY" | "TOR" => Field::OriginalDate,
            "DATE" | "TDRC" | "TYER" | "TYE" => Field::Date,
            "YEAR" => Field::Year,
            "RELEASEDATE" | "TDRL" => Field::ReleaseDate,
            "GENRE" | "TCON" | "TCO" => Field::Genre,
            _ => return None,
        })
    }
}

/// Whether a tag's field may say something about the year or the genre.
pub fn is_wanted(name: &str) -> bool {
    Field::named(name).is_some()
}

/// The most genres one song is filed under. Longer lists are the keywords of a
/// video.
const MOST_GENRES: usize = 10;

/// The longest name, in characters, that is still a genre and not a sentence.
const LONGEST_GENRE: usize = 60;

/// What a file states, given every field of its tag by name, in the order of the
/// file. A field that holds several values comes once for each.
pub fn stated<'a>(fields: impl IntoIterator<Item = (&'a str, &'a str)>) -> SongDetails {
    let mut dates: Vec<(Field, &str)> = Vec::new();
    let mut genres: Vec<&str> = Vec::new();
    for (name, text) in fields {
        match Field::named(name) {
            Some(Field::Genre) => genres.push(text),
            Some(date) => dates.push((date, text)),
            None => {}
        }
    }
    dates.sort_by_key(|(field, _)| *field);
    SongDetails {
        year: dates.into_iter().find_map(|(_, text)| match year_from_text(text) {
            YearEntry::Value(year) => Some(year),
            _ => None,
        }),
        genre: genre_text(&genres),
    }
}

/// The genres `values` name, each once, without the words that name none.
fn genre_text(values: &[&str]) -> Option<String> {
    let mut seen = HashSet::new();
    let mut names: Vec<&str> = Vec::new();
    for name in values.iter().flat_map(|value| genres::pieces(value)).flat_map(numbers_named) {
        let key = genres::key(name);
        if names.len() < MOST_GENRES && name.chars().count() <= LONGEST_GENRE && says_something(&key) && seen.insert(key) {
            names.push(name);
        }
    }
    (!names.is_empty()).then(|| names.join("; "))
}

/// The names behind one genre. ID3 gives the first 192 a number, and a tag may
/// say `17`, `(17)`, `(17)Hard Rock` or `(51)(39)`; `((` stands for a bracket
/// that belongs to the name. Files converted from an MP3 carry the numbers into
/// every other format. `(RX)` and `(CR)` call a song a remix or a cover, which
/// is no genre.
fn numbers_named(piece: &str) -> Vec<&str> {
    let mut names = Vec::new();
    let mut rest = piece;
    while let Some((code, after)) = rest.strip_prefix('(').and_then(|inner| inner.split_once(')')) {
        if !is_number(code) && !matches!(code, "RX" | "CR") {
            break;
        }
        names.extend(name_of(code));
        rest = after.trim_start();
    }
    if is_number(rest) {
        names.extend(name_of(rest));
    } else if !rest.is_empty() {
        names.push(if rest.starts_with("((") { &rest[1..] } else { rest });
    }
    names
}

fn is_number(code: &str) -> bool {
    (1..=3).contains(&code.len()) && code.bytes().all(|byte| byte.is_ascii_digit())
}

fn name_of(code: &str) -> Option<&'static str> {
    ID3_GENRES.get(code.parse::<usize>().ok()?).copied()
}

/// Whether a genre with this key files a song anywhere: a year or another number
/// does not, nor does a word that stands for a genre nobody chose.
fn says_something(key: &str) -> bool {
    !key.chars().all(|c| c.is_ascii_digit()) && !PLACEHOLDERS.contains(&key)
}

/// What a ripper, a shop or a video site writes in the genre field when nobody
/// chose a genre, as keys. A file's word alone is measured against them, never
/// what a person typed or a lookup found.
const PLACEHOLDERS: &[&str] = &[
    "altro",
    "andere",
    "anderes",
    "autosandvehicles",
    "autre",
    "autres",
    "default",
    "desconhecido",
    "desconocido",
    "divers",
    "education",
    "entertainment",
    "filmandanimation",
    "gaming",
    "genre",
    "howtoandstyle",
    "inconnu",
    "misc",
    "miscellaneous",
    "music",
    "musica",
    "musik",
    "musique",
    "na",
    "newsandpolitics",
    "none",
    "nonprofitsandactivism",
    "null",
    "other",
    "otro",
    "otros",
    "outro",
    "outros",
    "peopleandblogs",
    "petsandanimals",
    "scienceandtechnology",
    "sconosciuto",
    "sonstige",
    "sonstiges",
    "sports",
    "travelandevents",
    "unbekannt",
    "unclassifiable",
    "undefined",
    "unknown",
    "unknowngenre",
    "various",
];

/// The year an album shows from its songs': the one at least half of those that
/// name a year agree on, the later of two, else the latest of all, which is when
/// a collection can have come out at the earliest.
pub fn album_year<'a>(songs: impl IntoIterator<Item = &'a str>) -> Option<String> {
    let mut years: Vec<&str> = songs.into_iter().filter(|year| !year.is_empty()).collect();
    years.sort_unstable();
    let latest = *years.last()?;
    let agreed = years
        .chunk_by(|a, b| a == b)
        .filter(|same| same.len() * 2 >= years.len())
        .map(|same| same[0])
        .next_back();
    Some(agreed.unwrap_or(latest).to_string())
}

/// The genres an album shows from its songs': those at least half of the songs
/// that name one carry, the most common first, else the most common alone. The
/// spelling and, among equals, the order are those of the first song.
pub fn album_genre<'a>(songs: impl IntoIterator<Item = &'a str>) -> Option<String> {
    let texts: Vec<&str> = songs.into_iter().filter(|text| !text.is_empty()).collect();
    let first = *texts.first()?;
    if texts.iter().all(|text| *text == first) {
        return Some(first.to_string());
    }
    let mut votes: Vec<(String, &str, usize)> = Vec::new();
    for name in texts.iter().flat_map(|text| text.split(';')).map(str::trim) {
        let key = genres::key(name);
        match votes.iter_mut().find(|(known, _, _)| *known == key) {
            Some((_, _, count)) => *count += 1,
            None => votes.push((key, name, 1)),
        }
    }
    votes.sort_by_key(|(_, _, count)| std::cmp::Reverse(*count));
    let shared = votes.iter().filter(|(_, _, count)| count * 2 >= texts.len()).count();
    let names: Vec<&str> = votes.iter().take(shared.max(1)).map(|(_, name, _)| *name).collect();
    Some(names.join("; "))
}

/// The genres ID3 gives a number, Winamp's additions included.
const ID3_GENRES: [&str; 192] = [
    "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies",
    "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks",
    "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz-Funk", "Fusion", "Trance", "Classical", "Instrumental",
    "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise", "Alternative Rock", "Bass", "Soul", "Punk", "Space", "Meditative",
    "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic", "Darkwave", "Techno-Industrial", "Electronic", "Pop-Folk",
    "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta", "Top 40", "Christian Rap", "Pop/Funk", "Jungle",
    "Native American", "Cabaret", "New Wave", "Psychedelic", "Rave", "Show Tunes", "Trailer", "Lo-Fi", "Tribal", "Acid Punk",
    "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock", "Folk", "Folk-Rock", "National Folk", "Swing",
    "Fast Fusion", "Bebop", "Latin", "Revival", "Celtic", "Bluegrass", "Avant-Garde", "Gothic Rock", "Progressive Rock",
    "Psychedelic Rock", "Symphonic Rock", "Slow Rock", "Big Band", "Chorus", "Easy Listening", "Acoustic", "Humour", "Speech",
    "Chanson", "Opera", "Chamber Music", "Sonata", "Symphony", "Booty Bass", "Primus", "Porn Groove", "Satire", "Slow Jam",
    "Club", "Tango", "Samba", "Folklore", "Ballad", "Power Ballad", "Rhythmic Soul", "Freestyle", "Duet", "Punk Rock",
    "Drum Solo", "A Cappella", "Euro-House", "Dancehall", "Goa", "Drum & Bass", "Club-House", "Hardcore", "Terror", "Indie",
    "Britpop", "Afro-Punk", "Polsk Punk", "Beat", "Christian Gangsta Rap", "Heavy Metal", "Black Metal", "Crossover",
    "Contemporary Christian", "Christian Rock", "Merengue", "Salsa", "Thrash Metal", "Anime", "J-Pop", "Synth-Pop", "Abstract",
    "Art Rock", "Baroque", "Bhangra", "Big Beat", "Breakbeat", "Chillout", "Downtempo", "Dub", "EBM", "Eclectic", "Electro",
    "Electroclash", "Emo", "Experimental", "Garage", "Global", "IDM", "Illbient", "Industro-Goth", "Jam Band", "Krautrock",
    "Leftfield", "Lounge", "Math Rock", "New Romantic", "Nu-Breakz", "Post-Punk", "Post-Rock", "Psytrance", "Shoegaze",
    "Space Rock", "Trop Rock", "World Music", "Neoclassical", "Audiobook", "Audio Theatre", "Neue Deutsche Welle", "Podcast",
    "Indie Rock", "G-Funk", "Dubstep", "Garage Rock", "Psybient",
];

#[cfg(test)]
mod tests {
    use super::*;

    fn year(fields: &[(&str, &str)]) -> Option<String> {
        stated(fields.iter().copied()).year
    }

    fn genre(values: &[&str]) -> Option<String> {
        stated(values.iter().map(|value| ("GENRE", *value))).genre
    }

    #[test]
    fn d1_the_year_of_the_music_comes_before_that_of_a_reissue() {
        assert_eq!(year(&[("DATE", "2011-01-31"), ("ORIGINALDATE", "1973-03-01")]).as_deref(), Some("1973"));
        assert_eq!(year(&[("TDRC", "2011"), ("TDOR", "1973")]).as_deref(), Some("1973"));
        assert_eq!(year(&[("TYER", "2004"), ("TORY", "1994")]).as_deref(), Some("1994"));
        assert_eq!(year(&[("TYE", "1992"), ("TOR", "1981")]).as_deref(), Some("1981"));
        for name in ["originalyear", "Original Release Date", "ORIGINAL_YEAR", "origyear", "original-date"] {
            assert_eq!(year(&[("DATE", "2009"), (name, "1966")]).as_deref(), Some("1966"), "{name}");
        }
    }

    #[test]
    fn d2_every_format_names_its_date_in_its_own_way() {
        for name in ["DATE", "date", "TDRC", "TYER", "TYE", "YEAR", "RELEASEDATE", "Release Date", "TDRL"] {
            assert_eq!(year(&[(name, "1999")]).as_deref(), Some("1999"), "{name}");
        }
        assert_eq!(year(&[("TDRL", "2005"), ("YEAR", "2004"), ("DATE", "2003")]).as_deref(), Some("2003"));
        assert_eq!(year(&[("COPYRIGHT", "1999"), ("ENCODINGTIME", "2020")]), None);
        assert_eq!(year(&[("DATE", "1999-05-03T07:00:00Z")]).as_deref(), Some("1999"));
        assert_eq!(year(&[("DATE", " 1999 ")]).as_deref(), Some("1999"));
    }

    #[test]
    fn d3_a_date_that_is_none_leaves_the_word_to_the_next() {
        assert_eq!(year(&[("DATE", "20150612")]), None);
        assert_eq!(year(&[("DATE", "20150612"), ("YEAR", "1999")]).as_deref(), Some("1999"));
        assert_eq!(year(&[("ORIGINALDATE", "0000"), ("DATE", "1999")]).as_deref(), Some("1999"));
        assert_eq!(year(&[("DATE", ""), ("DATE", "unknown")]), None);
    }

    #[test]
    fn d4_genres_are_listed_once_and_joined_the_same_way() {
        assert_eq!(genre(&["Rock", "Pop"]).as_deref(), Some("Rock; Pop"));
        assert_eq!(genre(&["pop, rock"]).as_deref(), Some("pop; rock"));
        assert_eq!(genre(&["Rock\0Pop"]).as_deref(), Some("Rock; Pop"));
        assert_eq!(genre(&["Hip-Hop", "hip hop", "HipHop"]).as_deref(), Some("Hip-Hop"));
        assert_eq!(genre(&["R&B/Soul"]).as_deref(), Some("R&B/Soul"));
        assert_eq!(genre(&["Folk, World, & Country"]).as_deref(), Some("Folk; World; Country"));
        assert_eq!(stated([("tcon", "Dub"), ("TCO", "Ska"), ("genre", "Ska")]).genre.as_deref(), Some("Dub; Ska"));
        assert_eq!(genre(&[]), None);
        assert_eq!(genre(&["", " ; "]), None);
    }

    #[test]
    fn d5_a_number_becomes_the_genre_id3_gives_it() {
        assert_eq!(genre(&["(17)"]).as_deref(), Some("Rock"));
        assert_eq!(genre(&["17"]).as_deref(), Some("Rock"));
        assert_eq!(genre(&["(15)Rap"]).as_deref(), Some("Rap"));
        assert_eq!(genre(&["(7)hip-hop"]).as_deref(), Some("Hip-Hop"));
        assert_eq!(genre(&["(4)Eurodisco"]).as_deref(), Some("Disco; Eurodisco"));
        assert_eq!(genre(&["(51)(39)"]).as_deref(), Some("Techno-Industrial; Noise"));
        assert_eq!(genre(&["17", "13"]).as_deref(), Some("Rock; Pop"));
        assert_eq!(genre(&["(191)"]).as_deref(), Some("Psybient"));
        assert_eq!(genre(&["(192)", "255", "(1999)", "0080"]), None);
        assert_eq!(genre(&["(RX)", "(CR)"]), None);
        assert_eq!(genre(&["(RX)House"]).as_deref(), Some("House"));
        assert_eq!(genre(&["((Not) a number"]).as_deref(), Some("(Not) a number"));
        assert_eq!(genre(&["(Alternative)", "Electronic (IDM)"]).as_deref(), Some("(Alternative); Electronic (IDM)"));
        assert_eq!(genre(&["(", "()", "(17"]), None);
    }

    #[test]
    fn d6_words_that_stand_for_no_genre_are_not_one() {
        assert_eq!(genre(&["Music"]), None);
        assert_eq!(genre(&["(12)"]), None);
        assert_eq!(genre(&["People & Blogs", "Divers", "N/A", "Música"]), None);
        assert_eq!(genre(&["Music; Rock"]).as_deref(), Some("Rock"));
        assert_eq!(genre(&["World Music"]).as_deref(), Some("World Music"));
    }

    #[test]
    fn d7_a_list_of_keywords_is_cut_and_a_sentence_is_no_genre() {
        let keywords: Vec<String> = (1..=40).map(|number| format!("word {number}")).collect();
        let kept = genre(&[&keywords.join(", ")]).expect("genres");
        assert_eq!(kept.split("; ").count(), 10);
        assert!(kept.starts_with("word 1; word 2;"), "{kept}");
        assert_eq!(genre(&[&"long ".repeat(20), "Dub"]).as_deref(), Some("Dub"));
    }

    #[test]
    fn d8_an_album_shows_the_year_most_of_its_songs_name() {
        assert_eq!(album_year(["1999", "1999", "2001"]).as_deref(), Some("1999"));
        assert_eq!(album_year(["1999", "", "", ""]).as_deref(), Some("1999"));
        assert_eq!(album_year(["1999", "2001"]).as_deref(), Some("2001"));
        assert_eq!(album_year(["2001", "1999", "1999", "2001"]).as_deref(), Some("2001"));
        assert_eq!(album_year(["1971", "1985", "1973", "1980"]).as_deref(), Some("1985"));
        assert_eq!(album_year(["", ""]), None);
        assert_eq!(album_year([]), None);
    }

    #[test]
    fn d9_an_album_shows_the_genres_half_of_its_songs_share() {
        assert_eq!(album_genre(["Rock; Pop", "Rock; Pop", ""]).as_deref(), Some("Rock; Pop"));
        assert_eq!(album_genre(["Pop", "Rock; Pop", "Rock", "Rock"]).as_deref(), Some("Rock; Pop"));
        assert_eq!(album_genre(["hip hop", "Hip-Hop", "Jazz"]).as_deref(), Some("hip hop"));
        assert_eq!(album_genre(["Rock", "Pop", "Jazz", "Pop"]).as_deref(), Some("Pop"));
        assert_eq!(album_genre(["Rock", "Pop", "Jazz"]).as_deref(), Some("Rock"));
        assert_eq!(album_genre(["Rock", "Pop"]).as_deref(), Some("Rock; Pop"));
        assert_eq!(album_genre([""]), None);
    }

    #[test]
    fn d10_every_numbered_genre_is_a_name_of_its_own() {
        let keys: HashSet<String> = ID3_GENRES.iter().map(|name| genres::key(name)).collect();
        assert_eq!(keys.len(), ID3_GENRES.len());
        assert_eq!((ID3_GENRES[79], ID3_GENRES[125], ID3_GENRES[147]), ("Hard Rock", "Dancehall", "Synth-Pop"));
        assert!(PLACEHOLDERS.windows(2).all(|pair| pair[0] < pair[1]));
    }
}
