//! How an artist page finds the MusicBrainz artist it is about and the
//! Wikipedia article that tells their story. A name alone is ambiguous (three
//! bands are called Nirvana), so the page first asks for one of the artist's
//! own records and takes the artist MusicBrainz credits it to; only without a
//! record does it search by name. Mirrors FlaccyCore `ArtistProfileLookup`.

use crate::genres::key as fold;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// The lowest score a release group must have for its credit to name the artist.
pub const MINIMUM_RELEASE_GROUP_SCORE: i64 = 80;
pub const FOUND_LIFETIME_SECONDS: i64 = 30 * 86_400;
pub const MISSING_LIFETIME_SECONDS: i64 = 7 * 86_400;
pub const FAILED_LIFETIME_SECONDS: i64 = 3_600;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Outcome {
    Found,
    Missing,
    Failed,
}

/// Whether a stored answer is still good at `now_unix`.
pub fn is_fresh(outcome: Outcome, fetched_unix: i64, now_unix: i64) -> bool {
    let lifetime = match outcome {
        Outcome::Found => FOUND_LIFETIME_SECONDS,
        Outcome::Missing => MISSING_LIFETIME_SECONDS,
        Outcome::Failed => FAILED_LIFETIME_SECONDS,
    };
    now_unix >= fetched_unix && now_unix - fetched_unix < lifetime
}

/// The time to file a found answer under when the services did not answer now:
/// it stands, and counts as fresh for as long as a failure does.
pub fn found_until_an_hour_from(now_unix: i64) -> i64 {
    now_unix - FOUND_LIFETIME_SECONDS + FAILED_LIFETIME_SECONDS
}

/// The query for MusicBrainz's release-group search: the record's title by the
/// artist, each searched as text. Lowercased, because a capital "NOT" or "OR" is
/// an operator there: "WE ARE NOT YOUR KIND" would leave out every title with
/// "your" in it.
pub fn release_group_query(artist: &str, album: &str) -> String {
    format!(
        "releasegroup:({}) AND artist:({})",
        lucene_escaped(&album.to_lowercase()),
        lucene_escaped(&artist.to_lowercase())
    )
}

/// The query for MusicBrainz's artist search: the name as one phrase, wherever
/// an artist carries it. Asked for in the `artist` field alone it misses who
/// goes by another name there: "Kanye West" finds a tribute band and not Ye,
/// "Jay Chou" nobody.
pub fn artist_query(name: &str) -> String {
    format!("\"{}\"", name.replace('\\', "\\\\").replace('"', "\\\""))
}

/// The artist a release-group search answer credits under `artist`'s name or
/// one they are also known by.
pub fn mbid_from_release_groups(text: &str, artist: &str) -> Option<String> {
    let answer: ReleaseGroupAnswer = serde_json::from_str(text).ok()?;
    let wanted = fold(artist);
    if wanted.is_empty() {
        return None;
    }
    for group in answer.release_groups.unwrap_or_default() {
        if group.score.unwrap_or(0) < MINIMUM_RELEASE_GROUP_SCORE {
            continue;
        }
        for credit in group.artist_credit.unwrap_or_default() {
            let Some(found) = credit.artist.filter(|found| !found.id.is_empty()) else {
                continue;
            };
            if found.goes_by(&wanted) || credit.name.is_some_and(|name| fold(&name) == wanted) {
                return Some(found.id);
            }
        }
    }
    None
}

/// The best-scoring artist of a name search whose name or alias is `artist`'s.
/// The best score of all may be somebody else's: "Hikaru Utada" finds her son
/// before her, since her own name is written in Japanese there.
pub fn mbid_from_artist_search(text: &str, artist: &str) -> Option<String> {
    let answer: ArtistSearchAnswer = serde_json::from_str(text).ok()?;
    let wanted = fold(artist);
    if wanted.is_empty() {
        return None;
    }
    let mut best: Option<Candidate> = None;
    for candidate in answer.artists.unwrap_or_default() {
        let is_better = best.as_ref().is_none_or(|best| candidate.score > best.score);
        if is_better && !candidate.artist.id.is_empty() && candidate.artist.goes_by(&wanted) {
            best = Some(candidate);
        }
    }
    best.map(|candidate| candidate.artist.id)
}

/// The Wikipedia article Wikidata links for `item`, in the first of
/// `languages` that has one, as `(language, title)`.
pub fn wikipedia_article(text: &str, item: &str, languages: &[&str]) -> Option<(String, String)> {
    let answer: SitelinksAnswer = serde_json::from_str(text).ok()?;
    let links = answer.entities?.remove(item)?.sitelinks?;
    languages.iter().find_map(|language| {
        links
            .get(&format!("{}wiki", language.replace('-', "_")))
            .filter(|link| !link.title.is_empty())
            .map(|link| (language.to_string(), link.title.clone()))
    })
}

/// The path Grokipedia files an English Wikipedia title under:
/// "Guns N' Roses" at `/page/Guns_N'_Roses`. A slash and a plus are escaped,
/// so "AC/DC" stays one path segment and a plus is never read as a space.
pub fn grokipedia_path(title: &str) -> Option<String> {
    let title = title.trim();
    if title.is_empty() {
        return None;
    }
    let mut path = String::from("/page/");
    for byte in title.replace(' ', "_").bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~!$&'()*,;=:@".contains(&byte) {
            path.push(byte as char);
        } else {
            path.push_str(&format!("%{byte:02X}"));
        }
    }
    Some(path)
}

/// The paths Grokipedia may have an English Wikipedia title under, the
/// likeliest first: the title as it is, or in small letters with its hyphens
/// as underscores, where it keeps most titles with a colon ("Dune: Part Two"
/// at `/page/dune:_part_two`).
pub fn grokipedia_paths(title: &str) -> Vec<String> {
    let mut paths: Vec<String> = [title.to_string(), title.to_lowercase().replace('-', "_")]
        .iter()
        .filter_map(|title| grokipedia_path(title))
        .collect();
    paths.dedup();
    paths
}

/// The opening of a Wikipedia article from an `extracts` query
/// (`exintro`, `explaintext`, `formatversion=2`), in paragraphs.
pub fn wikipedia_intro(text: &str) -> Option<String> {
    let answer: ExtractAnswer = serde_json::from_str(text).ok()?;
    let page = answer.query?.pages?.into_iter().next()?;
    if page.missing == Some(true) {
        return None;
    }
    cleaned_intro(&page.extract?)
}

fn is_filler(c: char) -> bool {
    c.is_whitespace() || matches!(c, ',' | ';' | ':' | '–' | '-')
}

/// Drops the empty brackets plain text leaves where pronunciations were, and
/// the punctuation they leave at the front of a bracket.
pub fn cleaned_intro(extract: &str) -> Option<String> {
    let paragraphs: Vec<String> = extract
        .split('\n')
        .map(|line| clean_line(line).trim().to_string())
        .filter(|line| !line.is_empty())
        .collect();
    let joined = paragraphs.join("\n\n");
    (!joined.is_empty()).then_some(joined)
}

fn clean_line(line: &str) -> String {
    let chars: Vec<char> = line.chars().collect();
    let mut out: Vec<char> = Vec::with_capacity(chars.len());
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == '(' {
            let mut end = index + 1;
            while end < chars.len() && is_filler(chars[end]) {
                end += 1;
            }
            if end < chars.len() && chars[end] == ')' {
                while out.last().is_some_and(|c| c.is_whitespace()) {
                    out.pop();
                }
                index = end + 1;
                continue;
            }
            out.push('(');
            index = end;
            continue;
        }
        let collapses = is_space(chars[index]) && out.last().is_some_and(|c| is_space(*c));
        if !collapses {
            out.push(
                if is_space(chars[index]) && index + 1 < chars.len() && is_space(chars[index + 1]) {
                    ' '
                } else {
                    chars[index]
                },
            );
        }
        index += 1;
    }
    out.into_iter().collect()
}

/// A space, tab or no-break space: a run of these left by stripped markup collapses into one space.
fn is_space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\u{00A0}')
}

/// The width a member's portrait is fetched at from Wikimedia Commons.
pub const PORTRAIT_WIDTH: u32 = 400;

/// The Wikidata query for the photo (P18) of each artist whose MusicBrainz
/// id (P434) is listed. Ids that are not MusicBrainz ids are left out, so
/// nothing but an id ever reaches the query.
pub fn portrait_query(mbids: &[&str]) -> Option<String> {
    let mut valid: Vec<String> = mbids
        .iter()
        .map(|id| id.to_lowercase())
        .filter(|id| is_mbid(id))
        .collect();
    valid.sort();
    valid.dedup();
    if valid.is_empty() {
        return None;
    }
    let values: Vec<String> = valid.iter().map(|id| format!("\"{id}\"")).collect();
    Some(format!(
        "SELECT ?mbid ?image WHERE {{ VALUES ?mbid {{ {} }} ?item wdt:P434 ?mbid . ?item wdt:P18 ?image . }}",
        values.join(" ")
    ))
}

/// Each artist's first photo from a Wikidata query answer, as an https
/// Commons address at `PORTRAIT_WIDTH`.
pub fn portraits(text: &str) -> HashMap<String, String> {
    let mut portraits = HashMap::new();
    let Ok(answer) = serde_json::from_str::<SparqlAnswer>(text) else {
        return portraits;
    };
    for binding in answer
        .results
        .and_then(|results| results.bindings)
        .unwrap_or_default()
    {
        let (Some(mbid), Some(image)) = (binding.mbid, binding.image) else {
            continue;
        };
        let mbid = mbid.value.to_lowercase();
        if portraits.contains_key(&mbid) {
            continue;
        }
        if let Some(url) = commons_url(&image.value) {
            portraits.insert(mbid, url);
        }
    }
    portraits
}

fn commons_url(image: &str) -> Option<String> {
    const PREFIX: &str = "commons.wikimedia.org/wiki/Special:FilePath/";
    if !image.starts_with("http") {
        return None;
    }
    let start = image.find(PREFIX)? + PREFIX.len();
    let file = &image[start..];
    if file.is_empty() || file.contains('?') || file.contains('#') {
        return None;
    }
    Some(format!("https://{PREFIX}{file}?width={PORTRAIT_WIDTH}"))
}

fn is_mbid(text: &str) -> bool {
    let lengths: Vec<usize> = text.split('-').map(str::len).collect();
    lengths == [8, 4, 4, 4, 12] && text.chars().all(|c| c == '-' || c.is_ascii_hexdigit())
}

#[derive(Deserialize)]
struct SparqlAnswer {
    results: Option<SparqlResults>,
}

#[derive(Deserialize)]
struct SparqlResults {
    bindings: Option<Vec<SparqlBinding>>,
}

#[derive(Deserialize)]
struct SparqlBinding {
    mbid: Option<SparqlValue>,
    image: Option<SparqlValue>,
}

#[derive(Deserialize)]
struct SparqlValue {
    value: String,
}

fn lucene_escaped(text: &str) -> String {
    let mut escaped = String::with_capacity(text.len());
    for c in text.chars() {
        if matches!(
            c,
            '+' | '-'
                | '&'
                | '|'
                | '!'
                | '('
                | ')'
                | '{'
                | '}'
                | '['
                | ']'
                | '^'
                | '"'
                | '~'
                | '*'
                | '?'
                | ':'
                | '\\'
                | '/'
        ) {
            escaped.push('\\');
        }
        escaped.push(c);
    }
    escaped
}

#[derive(Deserialize)]
struct ReleaseGroupAnswer {
    #[serde(rename = "release-groups")]
    release_groups: Option<Vec<ReleaseGroup>>,
}

#[derive(Deserialize)]
struct ReleaseGroup {
    score: Option<i64>,
    #[serde(rename = "artist-credit")]
    artist_credit: Option<Vec<Credit>>,
}

#[derive(Deserialize)]
struct Credit {
    name: Option<String>,
    artist: Option<Named>,
}

#[derive(Deserialize)]
struct Named {
    id: String,
    name: String,
    aliases: Option<Vec<Alias>>,
}

impl Named {
    /// Whether this artist is called `wanted`, a folded name, or also known by it.
    fn goes_by(&self, wanted: &str) -> bool {
        fold(&self.name) == wanted || self.aliases.iter().flatten().any(|alias| fold(&alias.name) == wanted)
    }
}

#[derive(Deserialize)]
struct ArtistSearchAnswer {
    artists: Option<Vec<Candidate>>,
}

#[derive(Deserialize)]
struct Candidate {
    #[serde(flatten)]
    artist: Named,
    score: Option<i64>,
}

#[derive(Deserialize)]
struct Alias {
    name: String,
}

#[derive(Deserialize)]
struct SitelinksAnswer {
    entities: Option<HashMap<String, Entity>>,
}

#[derive(Deserialize)]
struct Entity {
    sitelinks: Option<HashMap<String, Link>>,
}

#[derive(Deserialize)]
struct Link {
    title: String,
}

#[derive(Deserialize)]
struct ExtractAnswer {
    query: Option<Query>,
}

#[derive(Deserialize)]
struct Query {
    pages: Option<Vec<Page>>,
}

#[derive(Deserialize)]
struct Page {
    extract: Option<String>,
    missing: Option<bool>,
}

#[cfg(test)]
mod tests {
    use super::*;

    macro_rules! fixture {
        ($name:literal) => {
            include_str!(concat!(
                "../../../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/MusicBrainz/",
                $name,
                ".json"
            ))
        };
    }

    const NIRVANA: &str = "5b11f4ce-a62d-471e-81fc-a69a8278c7da";

    #[test]
    fn d1_a_record_names_the_artist_a_name_search_needs_an_exact_name() {
        let groups = fixture!("search-release-group-nevermind");
        assert_eq!(
            mbid_from_release_groups(groups, "nirvana").as_deref(),
            Some(NIRVANA)
        );
        assert_eq!(mbid_from_release_groups(groups, "Foo Fighters"), None);
        let search = fixture!("search-artist-nirvana");
        assert_eq!(
            mbid_from_artist_search(search, "Nirvana").as_deref(),
            Some(NIRVANA)
        );
        assert_eq!(mbid_from_artist_search(search, "Approaching"), None);
        assert_eq!(
            mbid_from_artist_search(r#"{"error":"busy"}"#, "Nirvana"),
            None
        );
    }

    #[test]
    fn d1b_an_artist_is_found_by_a_name_they_are_also_known_by() {
        let groups = r#"{"release-groups":[{"score":100,"artist-credit":[{"name":"宇多田ヒカル","artist":
            {"id":"utada","name":"宇多田ヒカル","aliases":[{"name":"Hikaru Utada"},{"name":"Utada"}]}}]}]}"#;
        assert_eq!(mbid_from_release_groups(groups, "Hikaru Utada").as_deref(), Some("utada"));
        assert_eq!(mbid_from_release_groups(groups, "Ringo Sheena"), None);
        let search = r#"{"artists":[{"id":"son","name":"[Hikaru Utada’s son]","score":100},
            {"id":"utada","name":"宇多田ヒカル","score":74,"aliases":[{"name":"Hikaru Utada"}]},
            {"id":"tribute","name":"Hikaru Utada","score":40}]}"#;
        assert_eq!(mbid_from_artist_search(search, "Hikaru Utada").as_deref(), Some("utada"));
        assert_eq!(mbid_from_artist_search(search, "Hikaru"), None);
    }

    #[test]
    fn grokipedia_page_from_the_english_title() {
        assert_eq!(grokipedia_path("Nirvana (band)").as_deref(), Some("/page/Nirvana_(band)"));
        assert_eq!(grokipedia_path("Guns N' Roses").as_deref(), Some("/page/Guns_N'_Roses"));
        assert_eq!(grokipedia_path("Björk").as_deref(), Some("/page/Bj%C3%B6rk"));
    }

    #[test]
    fn grokipedia_page_keeps_one_segment() {
        assert_eq!(grokipedia_path("AC/DC").as_deref(), Some("/page/AC%2FDC"));
        assert_eq!(
            grokipedia_path("Florence + the Machine").as_deref(),
            Some("/page/Florence_%2B_the_Machine")
        );
        assert_eq!(grokipedia_path("  "), None);
    }

    #[test]
    fn a_title_is_also_looked_for_in_small_letters() {
        assert_eq!(grokipedia_paths("Spider-Man: No Way Home"), ["/page/Spider-Man:_No_Way_Home", "/page/spider_man:_no_way_home"]);
        assert_eq!(grokipedia_paths("1989"), ["/page/1989"]);
        assert!(grokipedia_paths(" ").is_empty());
    }

    #[test]
    fn d2_wikipedia_in_the_persons_language_then_english() {
        let sitelinks = fixture!("wikidata-nirvana-sitelinks");
        assert_eq!(
            wikipedia_article(sitelinks, "Q11649", &["fi", "en"]),
            Some(("fi".to_string(), "Nirvana (yhtye)".to_string()))
        );
        assert_eq!(
            wikipedia_article(sitelinks, "Q11649", &["xx", "en"]),
            Some(("en".to_string(), "Nirvana (band)".to_string()))
        );
        assert_eq!(wikipedia_article(sitelinks, "Q1", &["en"]), None);
        let intro = wikipedia_intro(fixture!("wikipedia-fi-nirvana-intro")).unwrap();
        assert!(intro
            .starts_with("Nirvana oli vuosina 1987–1994 toiminut yhdysvaltalainen rock-yhtye."));
        assert_eq!(
            cleaned_intro("Björk ( ; born 1965) is a singer ().\n\n\nShe sings.").as_deref(),
            Some("Björk (born 1965) is a singer.\n\nShe sings.")
        );
        assert_eq!(
            cleaned_intro("is a British  musician, \u{00A0} composer").as_deref(),
            Some("is a British musician, composer")
        );
    }

    #[test]
    fn d4_member_portraits_come_from_wikidata_by_musicbrainz_id() {
        let portraits = portraits(fixture!("wikidata-portraits"));
        assert_eq!(portraits.len(), 9);
        assert_eq!(
            portraits.get("ac05e29f-0561-4445-bb26-5562d2389531").map(String::as_str),
            Some("https://commons.wikimedia.org/wiki/Special:FilePath/Krist%20Novoselic%2015A.jpg?width=400")
        );
        assert_eq!(
            portraits.get("2bc0d70f-d569-4158-ace7-001566b16d9f").map(String::as_str),
            Some("https://commons.wikimedia.org/wiki/Special:FilePath/Alex%20Scally%20Coachella%202010.jpg?width=400")
        );
        assert!(!portraits.contains_key("a4ccb5a7-2ab7-4e9a-a4a4-d82d7bbd4c3b"));
        assert_eq!(
            portrait_query(&[
                "2BC0D70F-D569-4158-ACE7-001566B16D9F",
                "\" } DROP",
                "a06e38d2-2510-4729-b731-56e83fb9dfcc",
                "2bc0d70f-d569-4158-ace7-001566b16d9f",
            ])
            .as_deref(),
            Some("SELECT ?mbid ?image WHERE { VALUES ?mbid { \"2bc0d70f-d569-4158-ace7-001566b16d9f\" \"a06e38d2-2510-4729-b731-56e83fb9dfcc\" } ?item wdt:P434 ?mbid . ?item wdt:P18 ?image . }")
        );
        assert_eq!(portrait_query(&["Nirvana"]), None);
        assert!(super::portraits("{}").is_empty());
    }

    #[test]
    fn d3_queries_escape_search_syntax_and_answers_age_by_outcome() {
        assert_eq!(
            release_group_query("AC/DC", "Back in Black (Live)"),
            r"releasegroup:(back in black \(live\)) AND artist:(ac\/dc)"
        );
        assert_eq!(release_group_query("x", "a/\u{301}b"), "releasegroup:(a\\/\u{301}b) AND artist:(x)");
        assert_eq!(artist_query("The \"Band\""), r#""The \"Band\"""#);
        let start = 1_000_000;
        assert!(is_fresh(Outcome::Found, start, start + 29 * 86_400));
        assert!(!is_fresh(Outcome::Found, start, start + 31 * 86_400));
        assert!(!is_fresh(Outcome::Missing, start, start + 8 * 86_400));
        assert!(!is_fresh(Outcome::Failed, start, start + 3_601));
        assert!(!is_fresh(Outcome::Found, start, start - 1));
    }
}
