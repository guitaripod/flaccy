//! How the library's Genres page groups albums. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Library/Genres.swift`: a genre is the
//! album genre the album page shows, folded so «Hip-Hop», «hip hop» and
//! «HipHop» are one shelf, split only on `;`, `,` and NUL (never `/`, which
//! belongs to names like «R&B/Soul»), and cleaned of the non-genre tags
//! crowd-sourced metadata attaches to releases. Untagged albums get no bucket,
//! as in Apple Music.

use std::collections::{HashMap, HashSet};

use crate::smart_playlist::fold;

/// One genre and the albums filed under it, as indices into the list handed to `group`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Group {
    pub key: String,
    pub name: String,
    pub members: Vec<usize>,
}

/// The albums handed to `group`: the album genre tag and the album's artists.
#[derive(Clone, Debug, Default)]
pub struct Album {
    pub tag: Option<String>,
    pub artists: Vec<String>,
}

/// Tags that describe the release or the listener rather than its music, as
/// keys; seen in real Last.fm album tags.
const NOT_GENRES: &[&str] = &[
    "albumsiown",
    "animatedcoverart",
    "awesome",
    "cd",
    "censoredalbumcover",
    "checkscans",
    "datatrack",
    "deluxe",
    "deluxeedition",
    "downloadcode",
    "explicit",
    "favorite",
    "favorites",
    "favourite",
    "favourites",
    "hires",
    "isrc",
    "limitededition",
    "love",
    "manoncover",
    "noisrc",
    "owned",
    "remaster",
    "remastered",
    "seenlive",
    "titleoncover",
    "vinyl",
    "womanoncover",
];

const ACRONYMS: &[(&str, &str)] = &[
    ("dnb", "DnB"),
    ("ebm", "EBM"),
    ("edm", "EDM"),
    ("idm", "IDM"),
    ("randb", "R&B"),
    ("uk", "UK"),
    ("vgm", "VGM"),
];

const MINOR_WORDS: &[&str] = &["and", "de", "el", "in", "la", "n", "of", "on", "the", "y"];

/// The identity two genre spellings share: folded like smart-playlist text,
/// with «&» and the «n» of «Rock 'n' Roll» read as «and», «RnB» as «R&B», and
/// everything but letters and digits dropped. The name a genre is shown by has
/// the key of the genre, so whoever asks for that name finds it.
pub fn key(name: &str) -> String {
    let folded = fold(name).replace('&', " and ");
    let words: Vec<&str> =
        folded.split(|c: char| !(c.is_alphabetic() || c.is_numeric())).filter(|word| !word.is_empty()).collect();
    let is_between = |index: usize| index > 0 && index + 1 < words.len();
    words
        .iter()
        .enumerate()
        .map(|(index, word)| match *word {
            "n" if is_between(index) => "and",
            "rnb" => "randb",
            word => word,
        })
        .collect()
}

/// The genres one album tag names, trimmed, junk dropped, each key once, in tag order.
pub fn names(tag: Option<&str>, artists: &[String]) -> Vec<String> {
    let Some(tag) = tag else {
        return Vec::new();
    };
    let artist_keys: HashSet<String> = artists.iter().map(|a| key(a)).collect();
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for name in pieces(tag) {
        let piece_key = key(name);
        if !is_genre(name, &piece_key, &artist_keys) || !seen.insert(piece_key) {
            continue;
        }
        out.push(name.to_string());
    }
    out
}

/// What stands between a tag's separators, trimmed. Discogs writes one of its
/// genres «Folk, World, & Country», so a later piece loses the word that joined
/// it to the ones before.
pub(crate) fn pieces(tag: &str) -> impl Iterator<Item = &str> {
    tag.split([';', ',', '\0']).enumerate().map(|(index, piece)| {
        let piece = piece.trim();
        let joined = ["& ", "and "].iter().find_map(|word| piece.strip_prefix(word));
        joined.filter(|_| index > 0).map_or(piece, str::trim_start)
    })
}

/// The name a genre shows: its most common spelling, ties going to a spelling
/// with capitals and then to the smallest in byte order; an all-lowercase
/// name, as Last.fm stores tags, is title-cased.
pub fn display_name(spellings: &[String]) -> String {
    let mut counts: HashMap<&str, usize> = HashMap::new();
    for spelling in spellings {
        *counts.entry(spelling.as_str()).or_default() += 1;
    }
    let mut ranked: Vec<(&str, usize)> = counts.into_iter().collect();
    ranked.sort_by(|lhs, rhs| {
        rhs.1
            .cmp(&lhs.1)
            .then_with(|| has_capital(rhs.0).cmp(&has_capital(lhs.0)))
            .then_with(|| lhs.0.as_bytes().cmp(rhs.0.as_bytes()))
    });
    let best = ranked.first().map(|(s, _)| *s).unwrap_or("");
    if has_capital(best) {
        best.to_string()
    } else {
        title_cased(best)
    }
}

/// Every genre in the library with the albums filed under it, ordered by key
/// and then name so both platforms list them alike; an album with several
/// genres sits on each shelf.
pub fn group(albums: &[Album]) -> Vec<Group> {
    let mut spellings: HashMap<String, Vec<String>> = HashMap::new();
    let mut members: HashMap<String, Vec<usize>> = HashMap::new();
    for (index, album) in albums.iter().enumerate() {
        for name in names(album.tag.as_deref(), &album.artists) {
            let group_key = key(&name);
            spellings.entry(group_key.clone()).or_default().push(name);
            members.entry(group_key).or_default().push(index);
        }
    }
    let mut groups: Vec<Group> = members
        .into_iter()
        .map(|(group_key, members)| Group {
            name: display_name(spellings.get(&group_key).map(Vec::as_slice).unwrap_or(&[])),
            key: group_key,
            members,
        })
        .collect();
    groups.sort_by(|lhs, rhs| {
        lhs.key
            .as_bytes()
            .cmp(rhs.key.as_bytes())
            .then_with(|| lhs.name.as_bytes().cmp(rhs.name.as_bytes()))
    });
    groups
}

fn is_genre(name: &str, key: &str, artist_keys: &HashSet<String>) -> bool {
    if key.is_empty() || NOT_GENRES.contains(&key) || artist_keys.contains(key) {
        return false;
    }
    let folded = fold(name);
    if folded.starts_with("private/") {
        return false;
    }
    !key.chars().all(|c| c.is_ascii_digit()) && !starts_with_catalog_number(&folded)
}

/// A tag that opens with a run of five or more digits, such as
/// «40993955 apply ac», is a catalog or barcode number, never a genre.
fn starts_with_catalog_number(folded: &str) -> bool {
    let first = folded.split(' ').next().unwrap_or("");
    first.chars().count() >= 5 && first.chars().all(|c| c.is_ascii_digit())
}

fn has_capital(text: &str) -> bool {
    text.chars().any(char::is_uppercase)
}

/// Title case word by word, words split on spaces and hyphens: acronyms in
/// capitals, short joining words lowercase unless they open the name.
fn title_cased(text: &str) -> String {
    let mut out = String::new();
    let mut word = String::new();
    let mut is_first = true;
    for c in text.chars() {
        if c == ' ' || c == '-' {
            if !word.is_empty() {
                out.push_str(&cased_word(&word, is_first));
                is_first = false;
                word.clear();
            }
            out.push(c);
        } else {
            word.push(c);
        }
    }
    if !word.is_empty() {
        out.push_str(&cased_word(&word, is_first));
    }
    out
}

fn cased_word(word: &str, is_first: bool) -> String {
    let word_key = key(word);
    if let Some((_, acronym)) = ACRONYMS.iter().find(|(k, _)| *k == word_key) {
        return acronym.to_string();
    }
    if !is_first && MINOR_WORDS.contains(&word_key.as_str()) {
        return word.to_string();
    }
    let mut chars = word.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().chain(chars).collect(),
        None => String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn s(items: &[&str]) -> Vec<String> {
        items.iter().map(|item| item.to_string()).collect()
    }

    fn album(tag: Option<&str>, artist: &str) -> Album {
        Album {
            tag: tag.map(str::to_string),
            artists: s(&[artist]),
        }
    }

    #[test]
    fn g1_spellings_of_one_genre_share_a_key() {
        assert_eq!(key("Hip-Hop"), "hiphop");
        assert_eq!(key("hip hop"), "hiphop");
        assert_eq!(key(" HipHop "), "hiphop");
        assert_eq!(key("Música Electrónica"), "musicaelectronica");
        assert_eq!(key("R&B"), "randb");
        assert_eq!(key("Rhythm & Blues"), "rhythmandblues");
        assert_eq!(key("Mu\u{301}sica"), "musica");
        for spelling in ["R&B", "RnB", "R'n'B", "R \u{2019}n\u{2019} B", "r.n.b.", "R and B"] {
            assert_eq!(key(spelling), "randb", "{spelling}");
        }
        assert_eq!(key("Contemporary RnB/Soul"), key("contemporary r&b/soul"));
        for spelling in ["Rock & Roll", "Rock 'n' Roll", "Rock n Roll", "rock and roll", "Rock'n'Roll"] {
            assert_eq!(key(spelling), "rockandroll", "{spelling}");
        }
        assert_eq!(key("Drum'n'Bass"), "drumandbass");
        assert_eq!((key("N"), key("N'Sync"), key("Pop N")), ("n".into(), "nsync".into(), "popn".into()));
    }

    #[test]
    fn g2_tags_split_on_semicolon_comma_and_nul_but_never_slash() {
        let found = names(
            Some("electro house; electronic dance music,progressive house\0trance"),
            &[],
        );
        assert_eq!(
            found,
            s(&["electro house", "electronic dance music", "progressive house", "trance"])
        );
        assert_eq!(names(Some("R&B/Soul"), &[]), s(&["R&B/Soul"]));
        assert_eq!(names(Some("Hip-Hop/Rap"), &[]), s(&["Hip-Hop/Rap"]));
        assert_eq!(names(Some("Folk, World, & Country"), &[]), s(&["Folk", "World", "Country"]));
        assert_eq!(names(Some("Rock; and Roll; Android"), &[]), s(&["Rock", "Roll", "Android"]));
        assert_eq!(names(Some("& Country"), &[]), s(&["& Country"]));
    }

    #[test]
    fn g3_junk_tags_artist_names_years_and_private_tags_are_dropped() {
        let tag = "no isrc; Title On Cover; censored album cover; hi-res; 2004; private/0994201a-77; ozzy osbourne; heavy metal";
        assert_eq!(names(Some(tag), &s(&["Ozzy Osbourne"])), s(&["heavy metal"]));
        assert!(names(Some("Pitbull"), &s(&["Pitbull", "Ne-Yo"])).is_empty());
        assert!(names(None, &[]).is_empty());
        assert!(names(Some(" ; , "), &[]).is_empty());
        assert_eq!(
            names(Some("40993955 apply ac; animated cover art; check scans; 2step; 808 state"), &[]),
            s(&["2step", "808 state"])
        );
    }

    #[test]
    fn g4_one_tag_names_each_genre_once() {
        assert_eq!(names(Some("Hip Hop; hip-hop; Rap"), &[]), s(&["Hip Hop", "Rap"]));
    }

    #[test]
    fn g5_display_name_prefers_the_common_spelling_then_capitals() {
        assert_eq!(display_name(&s(&["hip hop", "hip hop", "Hip-Hop"])), "Hip Hop");
        assert_eq!(display_name(&s(&["hip hop", "Hip-Hop"])), "Hip-Hop");
        assert_eq!(display_name(&s(&["Hip-Hop", "Hip Hop"])), "Hip Hop");
        assert_eq!(display_name(&s(&["Soundtrack"])), "Soundtrack");
    }

    #[test]
    fn g6_lowercase_tags_are_title_cased() {
        assert_eq!(display_name(&s(&["electro house"])), "Electro House");
        assert_eq!(display_name(&s(&["g-funk"])), "G-Funk");
        assert_eq!(display_name(&s(&["drum and bass"])), "Drum and Bass");
        assert_eq!(display_name(&s(&["the and of"])), "The and of");
        assert_eq!(display_name(&s(&["vgm"])), "VGM");
        assert_eq!(display_name(&s(&["uk garage"])), "UK Garage");
        assert_eq!(display_name(&s(&["r&b"])), "R&B");
        assert_eq!(display_name(&s(&["80s"])), "80s");
        assert_eq!(display_name(&s(&["électro"])), "Électro");
        assert_eq!(display_name(&s(&["j-pop"])), "J-Pop");
    }

    #[test]
    fn g7_group_files_each_album_under_every_genre_it_names() {
        let albums = vec![
            album(Some("Hip-Hop"), "A"),
            album(None, "B"),
            album(Some("hip hop; jazz"), "C"),
            album(Some("hip hop"), "D"),
            album(Some("isrc"), "E"),
            album(Some("Électro"), "F"),
            album(Some("electro"), "G"),
        ];
        let groups = group(&albums);
        let keys: Vec<&str> = groups.iter().map(|g| g.key.as_str()).collect();
        let names: Vec<&str> = groups.iter().map(|g| g.name.as_str()).collect();
        let members: Vec<Vec<usize>> = groups.iter().map(|g| g.members.clone()).collect();
        assert_eq!(keys, ["electro", "hiphop", "jazz"]);
        assert_eq!(names, ["Électro", "Hip Hop", "Jazz"]);
        assert_eq!(members, vec![vec![5, 6], vec![0, 2, 3], vec![2]]);
    }

    #[test]
    fn g9_the_name_a_genre_shows_leads_back_to_it() {
        let tags = ["rnb", "r&b; contemporary rnb", "dnb; uk garage", "rock n roll", "80s; j-pop", "Électro", "folk, world, & country"];
        let albums: Vec<Album> = tags.iter().map(|tag| album(Some(tag), "A")).collect();
        let groups = group(&albums);
        for shown in &groups {
            assert_eq!(names(Some(&shown.name), &[]).iter().map(|name| key(name)).collect::<Vec<_>>(), [shown.key.as_str()]);
        }
        let rhythm = groups.iter().find(|group| group.name == "R&B").expect("one shelf");
        assert_eq!(rhythm.members, [0, 1]);
        assert_eq!(groups.iter().filter(|group| group.name.contains("R&B")).count(), 2);
    }

    #[test]
    fn g8_empty_library_has_no_genres() {
        assert!(group(&[]).is_empty());
        assert!(group(&[Album::default()]).is_empty());
    }
}
