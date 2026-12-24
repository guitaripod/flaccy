//! Reads Wikidata, Wikipedia and Wikimedia's readership counts: which albums
//! have an article, the articles themselves, the year's release lists, who won
//! which prize, and what is being read.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::sync::LazyLock;

use flaccy_shared::discover::album::Family;
use regex::Regex;
use serde_json::Value;

use crate::article;
use crate::http::Http;
use crate::state::{Known, Result};
use crate::wikitext::{items, link_target, link_targets, plain_line, sections, tables, without_comments};

const WIKIPEDIA: &str = "https://en.wikipedia.org/w/api.php";
const SPARQL: &str = "https://query.wikidata.org/sparql";
const WIKIDATA: &str = "https://www.wikidata.org/w/api.php";
/// How many titles one request may name.
pub const TITLES: usize = 50;
/// How many artists one question to Wikidata names.
pub const ARTISTS: usize = 400;

/// Every album-like item Wikidata ties to both a MusicBrainz release group and
/// an English article, asked for in slices by how many Wikipedias have it so
/// each answer comes inside the service's minute.
pub fn known_albums(http: &mut Http, mut say: impl FnMut(&str)) -> Result<Vec<Known>> {
    const SLICES: &[&str] = &["?n = 1", "?n = 2", "?n = 3", "?n = 4", "?n = 5 || ?n = 6", "?n > 6 && ?n < 11", "?n > 10"];
    let mut found: BTreeMap<u64, Known> = BTreeMap::new();
    for slice in SLICES {
        let query = format!(
            "SELECT ?a ?rg ?n ?title WHERE {{ ?a wdt:P436 ?rg ; wikibase:sitelinks ?n . FILTER({slice}) ?art schema:about ?a ; schema:isPartOf <https://en.wikipedia.org/> ; schema:name ?title . }}"
        );
        let answer = http.post_form_text(SPARQL, &[("query", &query)], "text/tab-separated-values")?;
        let before = found.len();
        for album in answer.lines().skip(1).filter_map(known_row) {
            found.entry(album.item).or_insert(album);
        }
        if found.len() == before {
            return Err(format!("Wikidata listed no albums for {slice}"));
        }
        say(&format!("{} albums with {slice}", found.len() - before));
    }
    Ok(found.into_values().collect())
}

fn known_row(line: &str) -> Option<Known> {
    let mut cells = line.split('\t');
    let item = cells.next()?.trim_end_matches('>').rsplit('Q').next()?.parse().ok()?;
    let group = cells.next()?.trim_matches('"').to_lowercase();
    let links = cells.next()?.trim_matches('"').split('"').next()?.parse().ok()?;
    let title = literal(cells.next()?)?;
    (group.len() == 36).then_some(Known { item, group, links, title })
}

/// The English article on each of the artists with these MusicBrainz ids, by
/// the id. Those without one are left out.
pub fn artist_pages(http: &mut Http, ids: &[String]) -> Result<HashMap<String, String>> {
    let named: Vec<String> = ids.iter().map(|id| format!("\"{id}\"")).collect();
    let query = format!(
        "SELECT ?mbid ?name WHERE {{ VALUES ?mbid {{ {} }} ?artist wdt:P434 ?mbid . ?page schema:about ?artist ; schema:isPartOf <https://en.wikipedia.org/> ; schema:name ?name . }}",
        named.join(" ")
    );
    let answer = http.post_form_text(SPARQL, &[("query", &query)], "text/tab-separated-values")?;
    Ok(answer.lines().skip(1).filter_map(artist_row).collect())
}

fn artist_row(line: &str) -> Option<(String, String)> {
    let (id, page) = line.split_once('\t')?;
    Some((id.trim_matches('"').to_string(), literal(page)?))
}

/// The words of a value in quotes, `"In Rainbows"@en`, as the service writes it.
fn literal(cell: &str) -> Option<String> {
    let words = cell.strip_prefix('"')?;
    Some(words[..words.rfind('"')?].replace("\\\"", "\"").replace("\\\\", "\\"))
}

/// One article as Wikipedia answers it.
#[derive(Clone, Debug)]
pub struct Page {
    /// The title asked for, before any redirect.
    pub asked: String,
    pub item: u64,
    pub revision: u64,
    pub text: String,
}

/// The articles under up to `TITLES` titles, redirects followed.
pub fn pages(http: &mut Http, titles: &[String]) -> Result<Vec<Page>> {
    let joined = titles.join("|");
    let mut found: HashMap<String, Page> = HashMap::new();
    let mut next: BTreeMap<String, String> = BTreeMap::new();
    let mut names: HashMap<String, String> = HashMap::new();
    loop {
        let mut fields = vec![
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("redirects", "1"), ("maxlag", "5"),
            ("prop", "revisions|pageprops"), ("rvprop", "ids|content"), ("rvslots", "main"), ("ppprop", "wikibase_item"), ("titles", joined.as_str()),
        ];
        fields.extend(next.iter().map(|(key, value)| (key.as_str(), value.as_str())));
        let answer = asked(http, &fields)?;
        for step in ["normalized", "redirects"] {
            for change in answer["query"][step].as_array().into_iter().flatten() {
                if let (Some(from), Some(to)) = (change["from"].as_str(), change["to"].as_str()) {
                    names.insert(from.into(), to.into());
                }
            }
        }
        for page in answer["query"]["pages"].as_array().into_iter().flatten() {
            let Some(title) = page["title"].as_str() else { continue };
            let entry = found.entry(title.into()).or_insert_with(|| Page { asked: title.into(), item: 0, revision: 0, text: String::new() });
            if let Some(item) = page["pageprops"]["wikibase_item"].as_str().and_then(|item| item[1..].parse().ok()) {
                entry.item = item;
            }
            let revision = &page["revisions"][0];
            if let Some(text) = revision["slots"]["main"]["content"].as_str() {
                entry.text = text.into();
                entry.revision = revision["revid"].as_u64().unwrap_or(0);
            }
        }
        next = continued(&answer);
        if next.is_empty() {
            break;
        }
    }
    let mut out = Vec::new();
    for asked in titles {
        let mut title = asked;
        for _ in 0..3 {
            match names.get(title) {
                Some(to) => title = to,
                None => break,
            }
        }
        if let Some(page) = found.get(title).filter(|page| !page.text.is_empty()) {
            out.push(Page { asked: asked.clone(), ..page.clone() });
        }
    }
    Ok(out)
}

/// The newest revision of each title, to know which articles changed.
pub fn revisions(http: &mut Http, titles: &[String]) -> Result<HashMap<String, u64>> {
    let answer = asked(http, &[
        ("action", "query"), ("format", "json"), ("formatversion", "2"), ("maxlag", "5"), ("prop", "info"), ("titles", &titles.join("|")),
    ])?;
    Ok(answer["query"]["pages"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|page| Some((page["title"].as_str()?.to_string(), page["lastrevid"].as_u64()?)))
        .collect())
}

/// The readers of each title on each of the last sixty days, for the ones the
/// daily files were not looked through for.
pub fn readers(http: &mut Http, titles: &[String]) -> Result<HashMap<String, Vec<(String, u32)>>> {
    let joined = titles.join("|");
    let mut found: HashMap<String, Vec<(String, u32)>> = HashMap::new();
    let mut next: BTreeMap<String, String> = BTreeMap::new();
    loop {
        let mut fields = vec![
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("maxlag", "5"), ("prop", "pageviews"), ("pvipdays", "60"),
            ("titles", joined.as_str()),
        ];
        fields.extend(next.iter().map(|(key, value)| (key.as_str(), value.as_str())));
        let answer = asked(http, &fields)?;
        for page in answer["query"]["pages"].as_array().into_iter().flatten() {
            let (Some(title), Some(days)) = (page["title"].as_str(), page["pageviews"].as_object()) else { continue };
            found.insert(title.into(), days.iter().filter_map(|(day, count)| Some((day.clone(), count.as_u64()? as u32))).collect());
        }
        next = continued(&answer);
        if next.is_empty() {
            return Ok(found);
        }
    }
}

/// The articles in a category.
pub fn members(http: &mut Http, category: &str) -> Result<Vec<String>> {
    let mut found = Vec::new();
    let mut next: BTreeMap<String, String> = BTreeMap::new();
    loop {
        let title = format!("Category:{category}");
        let mut fields = vec![
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("maxlag", "5"), ("list", "categorymembers"), ("cmtype", "page"),
            ("cmnamespace", "0"), ("cmlimit", "500"), ("cmtitle", title.as_str()),
        ];
        fields.extend(next.iter().map(|(key, value)| (key.as_str(), value.as_str())));
        let answer = asked(http, &fields)?;
        found.extend(answer["query"]["categorymembers"].as_array().into_iter().flatten().filter_map(|page| page["title"].as_str().map(str::to_string)));
        next = continued(&answer);
        if next.is_empty() {
            return Ok(found);
        }
    }
}

/// The MusicBrainz artist each of the articles under `titles` is about, for
/// those that are about one, redirects followed.
pub fn artists(http: &mut Http, titles: &[String]) -> Result<HashMap<String, String>> {
    let answer = asked(http, &[
        ("action", "query"), ("format", "json"), ("formatversion", "2"), ("redirects", "1"), ("maxlag", "5"), ("prop", "pageprops"), ("ppprop", "wikibase_item"),
        ("titles", &titles.join("|")),
    ])?;
    let mut leads: HashMap<&str, &str> = HashMap::new();
    for step in ["normalized", "redirects"] {
        for change in answer["query"][step].as_array().into_iter().flatten() {
            leads.extend(change["from"].as_str().zip(change["to"].as_str()));
        }
    }
    let items: HashMap<&str, &str> =
        answer["query"]["pages"].as_array().into_iter().flatten().filter_map(|page| page["title"].as_str().zip(page["pageprops"]["wikibase_item"].as_str())).collect();
    let item = |title: &str| {
        let mut title = title;
        for _ in 0..3 {
            title = leads.get(title).copied().unwrap_or(title);
        }
        items.get(title).copied()
    };
    let mut asked_for: Vec<&str> = items.values().copied().collect();
    asked_for.sort_unstable();
    asked_for.dedup();
    if asked_for.is_empty() {
        return Ok(HashMap::new());
    }
    let answer = asked_of(http, WIKIDATA, &[("action", "wbgetentities"), ("format", "json"), ("props", "claims"), ("ids", &asked_for.join("|"))])?;
    let id = |item: &str| {
        let claims = answer["entities"][item]["claims"]["P434"].as_array()?;
        let best = claims.iter().find(|claim| claim["rank"] == "preferred").or(claims.first())?;
        best["mainsnak"]["datavalue"]["value"].as_str().map(str::to_string)
    };
    Ok(titles.iter().filter_map(|title| Some((title.clone(), id(item(title)?)?))).collect())
}

/// Asks Wikipedia, and again while its databases say they are behind. Wikidata
/// is read without asking for that: its lag counts how far the query service
/// trails the edits, which a reader adds nothing to.
fn asked(http: &mut Http, fields: &[(&str, &str)]) -> Result<Value> {
    asked_of(http, WIKIPEDIA, fields)
}

fn asked_of(http: &mut Http, wiki: &str, fields: &[(&str, &str)]) -> Result<Value> {
    for _ in 0..12 {
        let answer = http.post_form(wiki, fields)?;
        match answer["error"]["code"].as_str() {
            Some("maxlag") => std::thread::sleep(std::time::Duration::from_secs(5)),
            Some(code) => return Err(format!("Wikipedia refused: {code}")),
            None => return Ok(answer),
        }
    }
    Err("Wikipedia's databases stayed behind".into())
}

fn continued(answer: &Value) -> BTreeMap<String, String> {
    answer["continue"].as_object().into_iter().flatten().filter_map(|(key, value)| Some((key.clone(), value.as_str()?.to_string()))).collect()
}

/// One line of a year's list of albums.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Listed {
    /// "2026-08-14", or "2026-08" for a month alone.
    pub date: String,
    pub artist: String,
    /// The pages the names of those it is by lead to.
    pub artist_pages: Vec<String>,
    pub title: String,
    /// The album's own article, empty when it has none.
    pub page: String,
    pub genres: Vec<String>,
    pub label: String,
}

/// The pages that list the albums of a year.
pub fn list_pages(year: i32) -> Vec<String> {
    vec![
        format!("List of {year} albums (January\u{2013}June)"),
        format!("List of {year} albums (July\u{2013}December)"),
        format!("List of {year} albums"),
    ]
}

static RELEASE_DAY: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)^(january|february|march|april|may|june|july|august|september|october|november|december)\s*(\d{1,2})?$").unwrap());

/// The albums a year's list names, in the order it lists them.
pub fn listed(text: &str, year: i32) -> Vec<Listed> {
    let text = without_comments(text);
    let mut found = Vec::new();
    for section in sections(&text) {
        for table in tables(section.text) {
            let Some((head, names)) = heading_row(&table) else { continue };
            let column = |word: &str| names.iter().position(|name| name.contains(word));
            let (Some(artist), Some(album)) = (column("artist"), column("album").or_else(|| column("title"))) else { continue };
            let (date, genre, label) = (column("date"), column("genre"), column("label"));
            for row in table.iter().skip(head + 1) {
                let cell = |at: Option<usize>| at.and_then(|at| row.get(at)).map(String::as_str).unwrap_or_default();
                let title = plain_line(cell(Some(album)));
                let by = plain_line(cell(Some(artist)));
                if title.is_empty() || by.is_empty() || title == by && names.len() > 2 && plain_line(cell(genre)) == title {
                    continue;
                }
                found.push(Listed {
                    date: list_date(cell(date), &section.heading, year),
                    artist: by,
                    artist_pages: link_targets(cell(Some(artist))),
                    title,
                    page: link_target(cell(Some(album))).unwrap_or_default(),
                    genres: items(cell(genre)).into_iter().take(4).collect(),
                    label: items(cell(label)).into_iter().next().unwrap_or_default(),
                });
            }
        }
    }
    found
}

/// The row that names a table's columns, which a bar of the months may stand
/// above.
fn heading_row(table: &[Vec<String>]) -> Option<(usize, Vec<String>)> {
    table.iter().take(3).enumerate().find_map(|(place, row)| {
        let names: Vec<String> = row.iter().map(|cell| plain_line(cell).to_lowercase()).collect();
        names.iter().any(|name| name == "artist" || name == "artists" || name == "artist(s)").then_some((place, names))
    })
}

/// "January<br />9" in a row, or the month its section is about.
fn list_date(cell: &str, heading: &str, year: i32) -> String {
    const MONTHS: &[&str] = &["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"];
    let words = plain_line(cell);
    let month = |name: &str| MONTHS.iter().position(|known| *known == name.to_lowercase()).map(|at| at + 1);
    if let Some(found) = RELEASE_DAY.captures(words.trim()) {
        if let Some(number) = month(&found[1]) {
            return match found.get(2).and_then(|day| day.as_str().parse::<u32>().ok()) {
                Some(day) => format!("{year}-{number:02}-{day:02}"),
                None => format!("{year}-{number:02}"),
            };
        }
    }
    if let Some(date) = article::date(&words).filter(|date| date.starts_with(&year.to_string()) && date.len() > 4) {
        return date;
    }
    match heading.split_whitespace().find_map(month) {
        Some(number) => format!("{year}-{number:02}"),
        None => year.to_string(),
    }
}

/// A prize or a list of honour: its key, the name people know it by, the genre
/// family it is given in when it is given in one, and the categories Wikipedia
/// files its albums under.
pub struct Prize {
    pub key: &'static str,
    pub title: &'static str,
    pub family: Option<Family>,
    pub categories: &'static [&'static str],
}

const fn prize(key: &'static str, title: &'static str, family: Option<Family>, categories: &'static [&'static str]) -> Prize {
    Prize { key, title, family, categories }
}

pub const PRIZES: &[Prize] = &[
    prize("grammy", "Grammy Album of the Year", None, &["Grammy Award for Album of the Year"]),
    prize("mercury", "Mercury Prize", None, &["Mercury Prize\u{2013}winning albums"]),
    prize("registry", "National Recording Registry", None, &["United States National Recording Registry albums"]),
    prize("brit", "BRIT Album of the Year", None, &["Brit Award for British Album of the Year"]),
    prize("halloffame", "Grammy Hall of Fame", None, &["Grammy Hall of Fame Award recipients"]),
    prize("polaris", "Polaris Music Prize", None, &["Polaris Music Prize\u{2013}winning albums"]),
    prize("heritage", "Polaris Heritage Prize", None, &["Polaris Heritage Prize\u{2013}winning albums"]),
    prize("juno", "Juno Album of the Year", None, &["Juno Award for Album of the Year albums"]),
    prize("aria", "ARIA Awards", None, &["ARIA Award\u{2013}winning albums"]),
    prize("grammy-alternative", "Grammy Best Alternative Album", Some(Family::Alternative), &["Grammy Award for Best Alternative Music Album"]),
    prize("grammy-rock", "Grammy Best Rock Album", Some(Family::Rock), &["Grammy Award for Best Rock Album"]),
    prize("grammy-rap", "Grammy Best Rap Album", Some(Family::HipHop), &["Grammy Award for Best Rap Album"]),
    prize("grammy-pop", "Grammy Best Pop Vocal Album", Some(Family::Pop), &["Grammy Award for Best Pop Vocal Album"]),
    prize("grammy-rnb", "Grammy Best R&B Album", Some(Family::Soul), &["Grammy Award for Best R&B Album"]),
    prize("grammy-electronic", "Grammy Best Electronic Album", Some(Family::Electronic), &["Grammy Award for Best Dance/Electronica Album"]),
    prize("grammy-jazz", "Grammy Best Jazz Album", Some(Family::Jazz), &["Grammy Award for Best Jazz Instrumental Album", "Grammy Award for Best Jazz Vocal Album"]),
    prize("grammy-country", "Grammy Best Country Album", Some(Family::Country), &["Grammy Award for Best Country Album"]),
    prize("grammy-folk", "Grammy Best Folk Album", Some(Family::Folk), &["Grammy Award for Best Folk Album", "Grammy Award for Best Contemporary Folk Album", "Grammy Award for Best Americana Album"]),
    prize("grammy-blues", "Grammy Best Blues Album", Some(Family::Blues), &["Grammy Award for Best Contemporary Blues Album", "Grammy Award for Best Traditional Blues Album"]),
    prize("grammy-latin", "Grammy Best Latin Pop Album", Some(Family::Latin), &["Grammy Award for Best Latin Pop Album"]),
    prize("grammy-reggae", "Grammy Best Reggae Album", Some(Family::Reggae), &["Grammy Award for Best Reggae Album"]),
    prize("grammy-score", "Grammy Best Score Soundtrack", Some(Family::Soundtrack), &["Grammy Award for Best Score Soundtrack for Visual Media"]),
];

/// The articles filed under a prize, songs and other pages among them left for
/// the builder to drop.
pub fn winners(http: &mut Http, prize: &Prize) -> Result<HashSet<String>> {
    let mut titles = HashSet::new();
    for category in prize.categories {
        titles.extend(members(http, category)?);
    }
    Ok(titles)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Reads a list page kept as a file and says what is in it, for looking at
    /// a real one: `LIST_PAGE=path LIST_YEAR=2026 cargo test -- --ignored --nocapture a_real_list`.
    #[test]
    #[ignore = "reads the file LIST_PAGE names"]
    fn a_real_list() {
        let text = std::fs::read_to_string(std::env::var("LIST_PAGE").unwrap()).unwrap();
        let found = listed(&text, std::env::var("LIST_YEAR").unwrap().parse().unwrap());
        println!("{} albums, {} with an article, {} without a day", found.len(), found.iter().filter(|album| !album.page.is_empty()).count(), found.iter().filter(|album| album.date.len() < 10).count());
        for album in found.iter().step_by((found.len() / 40).max(1)) {
            println!("{} | {} {:?} | {} -> {} | {:?} | {}", album.date, album.artist, album.artist_pages, album.title, album.page, album.genres, album.label);
        }
    }

    #[test]
    fn a_wikidata_row() {
        let row = "<http://www.wikidata.org/entity/Q100320758>\t\"cebdd792-f8ac-4191-ab86-5574d9c99d62\"\t2\t\"House of \\\"Miracles\\\" (album)\"@en";
        assert_eq!(known_row(row), Some(Known { item: 100320758, group: "cebdd792-f8ac-4191-ab86-5574d9c99d62".into(), links: 2, title: "House of \"Miracles\" (album)".into() }));
        assert_eq!(known_row("junk"), None);
        let artist = "\"164f0d73-1234-4e2c-8743-d77bf2191051\"\t\"Ye (musician)\"@en";
        assert_eq!(artist_row(artist), Some(("164f0d73-1234-4e2c-8743-d77bf2191051".into(), "Ye (musician)".into())));
        assert_eq!(artist_row("junk"), None);
    }

    #[test]
    fn a_years_list_keeps_its_dates_over_rows() {
        let page = "== First quarter ==\n=== January ===\n{| class=\"wikitable\"\n|+ List of albums released in January\n| colspan=\"5\" |{{Monthbar|Jan=no}}\n|-\n! scope=\"col\" | Release date\n! Artist\n! Album\n! Genre\n! Label\n|-\n! scope=\"row\" rowspan=\"2\" style=\"text-align:center;\" | January<br />9\n| [[The Kid Laroi]]\n| ''[[Before I Forget (album)|Before I Forget]]''\n| {{hlist|[[Pop rap]]|[[Contemporary R&B|R&B]]}}\n| [[Columbia Records|Columbia]]\n|-\n| Jenny on Holiday\n| ''Quicksand Heart''\n| [[Pop music|Pop]]\n| [[Transgressive Records|Transgressive]]\n|}\n== Unscheduled ==\n{| class=\"wikitable\"\n! Artist !! Album !! Label\n|-\n| [[Someone]] || ''TBA Title'' || Warp\n|}\n";
        let found = listed(page, 2026);
        assert_eq!(found.len(), 3);
        assert_eq!(found[0], Listed { date: "2026-01-09".into(), artist: "The Kid Laroi".into(), artist_pages: vec!["The Kid Laroi".into()], title: "Before I Forget".into(), page: "Before I Forget (album)".into(), genres: vec!["Pop rap".into(), "R&B".into()], label: "Columbia".into() });
        assert_eq!((found[1].date.as_str(), found[1].page.as_str(), found[1].title.as_str()), ("2026-01-09", "", "Quicksand Heart"));
        assert_eq!(found[2].date, "2026");
    }
}
