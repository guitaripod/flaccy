//! What came out lately and what is announced: the year's lists, the articles
//! they lead to and who the albums are by.

use std::collections::{HashMap, HashSet};

use flaccy_library::keys::normalize;
use flaccy_shared::discover::dates;
use flaccy_shared::discover::details::{shard, AlbumDetails};
use rusqlite::params;

use crate::apple;
use crate::gather::{now, read_articles, say};
use crate::http::Http;
use crate::mb::MbArtist;
use crate::readers;
use crate::state::{Known, Result, State};
use crate::whole::{self, Source, Whole};
use crate::wiki::{self, Listed};

/// How long an album is news, in days.
const NEWS: i64 = 150;
const DAY: i64 = 86_400;

/// Reads the lists of the years around `today` and what they lead to.
pub fn read(state: &mut State, http: &mut Http, today: &str) -> Result<()> {
    let mut listed = Vec::new();
    for year in years(today) {
        let text: String = wiki::pages(http, &wiki::list_pages(year))?.into_iter().map(|page| page.text + "\n").collect();
        let found = wiki::listed(&text, year);
        say(&format!("{} albums listed for {year}", found.len()));
        if found.is_empty() && today.starts_with(&year.to_string()) && &today[5..] > "01-07" {
            return Err(format!("no albums are listed for {year}"));
        }
        listed.extend(found);
    }
    listed.retain(|album| is_news(&album.date, today));
    let mut seen = HashSet::new();
    listed.retain(|album| seen.insert(name(album)));
    say(&format!("{} of them are news", listed.len()));
    state.set_note("listed", &serde_json::to_string(&listed).map_err(|e| e.to_string())?)?;
    let mut pages: Vec<String> = listed.iter().map(|album| album.page.clone()).filter(|page| !page.is_empty()).collect();
    pages.sort_unstable();
    pages.dedup();
    read_changed(state, http, &pages)?;
    read_artists(state, http, &listed)?;
    readers::fill_in(state, http, &pages)
}

/// The years whose lists hold news: the ones it reaches back and ahead into.
fn years(today: &str) -> Vec<i32> {
    let year: i32 = today.get(..4).and_then(|year| year.parse().ok()).unwrap_or(0);
    let mut years = vec![year, year + 1];
    if &today[5..] < "06-01" {
        years.insert(0, year - 1);
    }
    years
}

/// Whether an album dated `date` came out lately or is to come. One with a
/// month alone counts by the first day of it, and one with a year alone is
/// only a promise.
fn is_news(date: &str, today: &str) -> bool {
    let date = if date.len() == 7 { format!("{date}-01") } else { date.to_string() };
    dates::ahead(&date, today).is_some_and(|ahead| ahead >= -NEWS)
}

fn name(album: &Listed) -> String {
    format!("{}|{}", normalize(&album.artist), normalize(&album.title))
}

/// The albums that are news, as the last reading of the lists left them.
pub fn stored(state: &State) -> Result<Vec<Listed>> {
    state.note("listed")?.map_or(Ok(Vec::new()), |text| serde_json::from_str(&text).map_err(|e| e.to_string()))
}

fn read_changed(state: &mut State, http: &mut Http, pages: &[String]) -> Result<()> {
    let items: HashMap<String, u64> = state.known()?.into_iter().map(|known| (known.title, known.item)).collect();
    let read: HashMap<String, (u64, u64)> = state.articles()?.into_iter().map(|(title, item, revision)| (title, (item, revision))).collect();
    let mut wanted = Vec::new();
    for batch in pages.chunks(wiki::TITLES) {
        let newest = wiki::revisions(http, batch)?;
        for page in batch {
            let has_changed = read.get(page).is_none_or(|(item, revision)| *item == 0 || newest.get(page).is_some_and(|newest| newest != revision));
            if has_changed && newest.contains_key(page) {
                wanted.push((page.clone(), items.get(page).copied().unwrap_or(0)));
            }
        }
    }
    say(&format!("{} of {} articles are new or changed", wanted.len(), pages.len()));
    read_articles(state, http, &wanted)
}

fn read_artists(state: &mut State, http: &mut Http, listed: &[Listed]) -> Result<()> {
    let known: HashSet<String> = {
        let mut read = state.db.prepare("SELECT page FROM artist WHERE mbid != '' OR checked > ?1").map_err(|e| e.to_string())?;
        let rows = read.query_map([now() - 14 * DAY], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    let mut wanted: Vec<String> = listed.iter().flat_map(|album| album.artist_pages.iter().cloned()).filter(|page| !known.contains(page)).collect();
    wanted.sort_unstable();
    wanted.dedup();
    let mut found = 0;
    for batch in wanted.chunks(wiki::TITLES) {
        let ids = wiki::artists(http, batch)?;
        found += ids.len();
        for page in batch {
            state
                .db
                .execute("INSERT OR REPLACE INTO artist VALUES (?1, ?2, ?3)", params![page, ids.get(page).map_or("", String::as_str), now()])
                .map_err(|e| e.to_string())?;
        }
    }
    say(&format!("{found} of {} artists have a MusicBrainz id", wanted.len()));
    Ok(())
}

/// Everything the builder knows of the albums that are news, each with the id
/// it goes by: its Wikidata item's, or one made of its name while it has none.
pub fn wholes(state: &State, today: &str) -> Result<Vec<(String, Whole)>> {
    let listed: Vec<Listed> = stored(state)?.into_iter().filter(|album| is_news(&album.date, today)).collect();
    let known: HashMap<String, Known> = state.known()?.into_iter().map(|known| (known.title.clone(), known)).collect();
    let items: HashMap<String, u64> = state.articles()?.into_iter().map(|(title, item, _)| (title, item)).collect();
    let wanted: HashSet<u64> = listed.iter().filter_map(|album| known.get(&album.page).map(|known| known.item)).collect();
    let mut mb: HashMap<u64, crate::mb::MbAlbum> = state.mb()?.into_iter().filter(|(item, _)| wanted.contains(item)).collect();
    let sources = listed
        .iter()
        .filter_map(|album| {
            let item = *items.get(&album.page)?;
            let links = known.get(&album.page).map_or(1, |known| known.links);
            Some(Source { item, page: album.page.clone(), links, mb: mb.remove(&item) })
        })
        .collect();
    let mut read: HashMap<String, Whole> = whole::read(state, sources)?.into_iter().map(|album| (album.page.clone(), album)).collect();
    let artists = artists(state)?;
    let covers = named_covers(state)?;
    let mut ids = HashSet::new();
    let mut found = Vec::new();
    for listed in &listed {
        let mut album = read.remove(&listed.page).unwrap_or_default();
        complete(&mut album, listed, &artists);
        let id = if album.item > 0 { format!("Q{}", album.item) } else { made(listed) };
        if album.art.is_empty() {
            if let Some((apple, art)) = covers.get(&id) {
                (album.apple, album.art) = (*apple, art.clone());
            }
        }
        if ids.insert(id.clone()) {
            found.push((id, album));
        }
    }
    Ok(found)
}

/// What the list says of an album fills in what its article does not, which
/// is everything when it has none.
fn complete(album: &mut Whole, listed: &Listed, artists: &HashMap<String, String>) {
    if album.title.is_empty() {
        album.title = listed.title.clone();
        album.details = AlbumDetails { labels: Some(&listed.label).filter(|label| !label.is_empty()).into_iter().cloned().collect(), ..AlbumDetails::default() };
    }
    if album.credit.is_empty() {
        album.credit = listed.artist.clone();
    }
    if album.date.len() < listed.date.len() || album.date.is_empty() {
        album.date = listed.date.clone();
    }
    if album.genres.is_empty() {
        album.genres = listed.genres.clone();
    }
    if album.artists.is_empty() {
        let mut seen = HashSet::new();
        album.artists = listed
            .artist_pages
            .iter()
            .filter_map(|page| artists.get(page).map(|id| MbArtist { id: id.clone(), name: page.split(" (").next().unwrap_or(page).to_string() }))
            .filter(|artist| seen.insert(artist.id.clone()))
            .collect();
    }
}

/// The id of an album without an item.
fn made(album: &Listed) -> String {
    let name = name(album);
    let hash = name.bytes().fold(0xcbf2_9ce4_8422_2325u64, |hash, byte| (hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3));
    format!("x{hash:016x}{}", shard(&name))
}

fn artists(state: &State) -> Result<HashMap<String, String>> {
    let mut read = state.db.prepare("SELECT page, mbid FROM artist WHERE mbid != ''").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get(0)?, row.get(1)?))).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

fn named_covers(state: &State) -> Result<HashMap<String, (u64, String)>> {
    let mut read = state.db.prepare("SELECT id, album, art FROM apple WHERE art != ''").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get(0)?, (row.get(1)?, row.get(2)?)))).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

/// Looks by name for the covers of the albums that are news, the ones not
/// found again after four days, since one that is announced turns up in the
/// stores later.
pub fn covers(state: &mut State, http: &mut Http, today: &str) -> Result<()> {
    let checked: HashSet<String> = {
        let mut read = state.db.prepare("SELECT id FROM apple WHERE art != '' OR checked > ?1").map_err(|e| e.to_string())?;
        let rows = read.query_map([now() - 4 * DAY], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    let wanted: Vec<(String, Whole)> = wholes(state, today)?.into_iter().filter(|(id, album)| album.art.is_empty() && !checked.contains(id)).collect();
    say(&format!("{} new albums without a cover", wanted.len()));
    let mut found = 0;
    for (place, (id, album)) in wanted.iter().enumerate() {
        let answers = apple::search(http, &format!("{} {}", album.credit, album.title), "us")?;
        let best = apple::best(&answers, &album.title, &album.credit);
        found += usize::from(best.is_some());
        let (apple, art) = best.map_or((0, ""), |best| (best.id, best.art.as_str()));
        state.db.execute("INSERT OR REPLACE INTO apple VALUES (?1, ?2, ?3, ?4)", params![id, apple, art, now()]).map_err(|e| e.to_string())?;
        if place % 50 == 49 {
            say(&format!("{found} of {} found", place + 1));
        }
    }
    say(&format!("{found} of {} covers found", wanted.len()));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn news_reaches_back_five_months_and_ahead_for_good() {
        assert!(is_news("2026-12-24", "2026-12-23"));
        assert!(is_news("2026-08", "2026-12-23"));
        assert!(!is_news("2026-06-26", "2026-12-23"));
        assert!(!is_news("2027", "2026-12-23"));
        assert_eq!((years("2026-12-23"), years("2027-02-01")), (vec![2026, 2027], vec![2026, 2027, 2028]));
    }

    #[test]
    fn the_list_fills_in_what_an_article_leaves_out() {
        let listed = Listed { date: "2026-08-14".into(), artist: "Raye and Someone".into(), artist_pages: vec!["Raye (singer)".into(), "Nobody known".into()], title: "Together".into(), genres: vec!["Pop".into()], label: "Own".into(), page: String::new() };
        let artists = HashMap::from([("Raye (singer)".to_string(), "mbid".to_string())]);
        let mut album = Whole::default();
        complete(&mut album, &listed, &artists);
        assert_eq!((album.title.as_str(), album.credit.as_str(), album.date.as_str(), album.details.labels.len()), ("Together", "Raye and Someone", "2026-08-14", 1));
        assert_eq!(album.artists, [MbArtist { id: "mbid".into(), name: "Raye".into() }]);
        let mut known = Whole { title: "Together!".into(), date: "2026-08".into(), credit: "Raye".into(), ..Whole::default() };
        complete(&mut known, &listed, &artists);
        assert_eq!((known.title.as_str(), known.credit.as_str(), known.date.as_str()), ("Together!", "Raye", "2026-08-14"));
        assert_eq!(made(&listed), made(&Listed { artist: "RAYE and Someone".into(), title: "Together!".into(), ..Listed::default() }));
    }
}
