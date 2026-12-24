//! The steps that read the sources into the builder's state. Each picks up
//! where it stopped, so a run that is cut short loses nothing it was told.

use std::collections::{BTreeSet, HashMap, HashSet};
use std::path::Path;

use rusqlite::params;

use crate::apple::{self, Collection};
use crate::article;
use crate::http::Http;
use crate::mb::{self, MbAlbum};
use crate::near::{self, Neighbour};
use crate::state::{Known, Result, State};
use crate::wiki;

const DAY: i64 = 86_400;

pub fn now() -> i64 {
    chrono::Utc::now().timestamp()
}

pub fn say(words: &str) {
    println!("{} {words}", chrono::Local::now().format("%H:%M:%S"));
}

pub fn known(state: &mut State, http: &mut Http) -> Result<()> {
    let albums = wiki::known_albums(http, say)?;
    say(&format!("{} albums in all", albums.len()));
    state.replace_known(&albums)
}

pub fn dump(state: &mut State, tables: &Path) -> Result<()> {
    let known = state.known()?;
    let mut wanted: HashMap<String, Vec<u64>> = HashMap::new();
    known.iter().for_each(|album| wanted.entry(album.group.clone()).or_default().push(album.item));
    let albums = mb::albums(tables, &wanted, say)?;
    say(&format!("{} albums with everything MusicBrainz has on them", albums.len()));
    state.replace_mb(&albums)
}

/// The albums worth an article's reading, best known first: by how many
/// Wikipedias and how many editions they have, and every winner of a prize.
pub fn candidates(state: &State, most: usize) -> Result<Vec<(Known, MbAlbum)>> {
    let mut albums: HashMap<u64, MbAlbum> = state.mb()?.into_iter().collect();
    let won: HashSet<String> = winners(state)?.into_values().flatten().collect();
    let mut found: Vec<(Known, MbAlbum)> = state.known()?.into_iter().filter_map(|known| albums.remove(&known.item).map(|album| (known, album))).collect();
    found.sort_by(|a, b| standing(b).total_cmp(&standing(a)).then(a.0.item.cmp(&b.0.item)));
    let mut place = 0;
    found.retain(|(known, _)| {
        place += 1;
        place <= most || won.contains(&known.title)
    });
    Ok(found)
}

fn standing((known, album): &(Known, MbAlbum)) -> f64 {
    f64::from(known.links + 1).ln() + 0.6 * f64::from(album.editions + 1).ln()
}

pub fn articles(state: &mut State, http: &mut Http, most: usize, changed: bool) -> Result<()> {
    let candidates = candidates(state, most)?;
    let stored: HashMap<String, u64> = state.articles()?.into_iter().map(|(title, _, revision)| (title, revision)).collect();
    let mut wanted: Vec<(String, u64)> =
        candidates.iter().filter(|(known, _)| !stored.contains_key(&known.title)).map(|(known, _)| (known.title.clone(), known.item)).collect();
    say(&format!("{} articles wanted, {} of them not read yet", candidates.len(), wanted.len()));
    if changed {
        let kept: Vec<(String, u64)> = candidates.iter().filter(|(known, _)| stored.contains_key(&known.title)).map(|(known, _)| (known.title.clone(), known.item)).collect();
        for batch in kept.chunks(wiki::TITLES) {
            let titles: Vec<String> = batch.iter().map(|(title, _)| title.clone()).collect();
            let newest = wiki::revisions(http, &titles)?;
            wanted.extend(batch.iter().filter(|(title, _)| newest.get(title).is_some_and(|revision| stored.get(title) != Some(revision))).cloned());
        }
        say(&format!("{} to read with the ones that changed", wanted.len()));
    }
    read_articles(state, http, &wanted)
}

/// Reads and stores the articles under `wanted` titles, each with the item it
/// is about.
pub fn read_articles(state: &mut State, http: &mut Http, wanted: &[(String, u64)]) -> Result<()> {
    let mut read = 0;
    for (place, batch) in wanted.chunks(wiki::TITLES).enumerate() {
        let titles: Vec<String> = batch.iter().map(|(title, _)| title.clone()).collect();
        let pages = wiki::pages(http, &titles)?;
        let items: HashMap<&String, u64> = batch.iter().map(|(title, item)| (title, *item)).collect();
        let change = state.db.transaction().map_err(|e| e.to_string())?;
        for page in &pages {
            let item = if page.item > 0 { page.item } else { items.get(&page.asked).copied().unwrap_or(0) };
            change
                .execute(
                    "INSERT OR REPLACE INTO article VALUES (?1, ?2, ?3, ?4, ?5)",
                    params![page.asked, item, page.revision, now(), crate::state::packed(&page.text)],
                )
                .map_err(|e| e.to_string())?;
        }
        change.commit().map_err(|e| e.to_string())?;
        read += pages.len();
        if place % 40 == 39 {
            say(&format!("{read} articles read of {}", wanted.len()));
        }
    }
    say(&format!("{read} articles read"));
    Ok(())
}

pub fn prizes(state: &mut State, http: &mut Http) -> Result<()> {
    for prize in wiki::PRIZES {
        let titles = wiki::winners(http, prize)?;
        say(&format!("{}: {} pages", prize.title, titles.len()));
        if titles.is_empty() {
            continue;
        }
        let change = state.db.transaction().map_err(|e| e.to_string())?;
        change.execute("DELETE FROM prize WHERE prize = ?1", [prize.key]).map_err(|e| e.to_string())?;
        for title in &titles {
            change.execute("INSERT OR REPLACE INTO prize VALUES (?1, ?2)", params![prize.key, title]).map_err(|e| e.to_string())?;
        }
        change.commit().map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// Asks who is heard with the artists of the best-known albums, once every
/// sixty days for each.
pub fn near(state: &mut State, http: &mut Http, most: usize) -> Result<()> {
    let mut artists: Vec<String> = Vec::new();
    let mut seen = HashSet::new();
    for (_, album) in candidates(state, most)? {
        artists.extend(album.artists.into_iter().map(|artist| artist.id).filter(|id| seen.insert(id.clone())));
    }
    let fresh: HashSet<String> = {
        let mut read = state.db.prepare("SELECT mbid FROM near WHERE checked > ?1").map_err(|e| e.to_string())?;
        let rows = read.query_map([now() - 60 * DAY], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    artists.retain(|artist| !fresh.contains(artist));
    say(&format!("neighbours of {} artists to ask for", artists.len()));
    for (place, batch) in artists.chunks(near::ARTISTS).enumerate() {
        let found = near::neighbours(http, batch)?;
        let change = state.db.transaction().map_err(|e| e.to_string())?;
        for (artist, list) in &found {
            change
                .execute("INSERT OR REPLACE INTO near VALUES (?1, ?2, ?3)", params![artist, now(), serde_json::to_string(list).unwrap_or_default()])
                .map_err(|e| e.to_string())?;
        }
        change.commit().map_err(|e| e.to_string())?;
        if place % 40 == 39 {
            say(&format!("{} of {}", (place + 1) * near::ARTISTS, artists.len()));
        }
    }
    Ok(())
}

/// Asks what the articles are called on those artists of the best-known albums
/// who sign one with another name than MusicBrainz has, once every sixty days
/// for each.
pub fn pages_of_artists(state: &mut State, http: &mut Http, most: usize) -> Result<()> {
    let fresh: HashSet<String> = {
        let mut read = state.db.prepare("SELECT mbid FROM called WHERE checked > ?1").map_err(|e| e.to_string())?;
        let rows = read.query_map([now() - 60 * DAY], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    let signs_otherwise = |album: &MbAlbum| matches!(album.artists.as_slice(), [artist] if !album.credit.is_empty() && artist.name != album.credit);
    let artists: BTreeSet<String> = candidates(state, most)?.into_iter().filter(|(_, album)| signs_otherwise(album)).filter_map(|(_, album)| album.artists.into_iter().next()).map(|artist| artist.id).filter(|id| !fresh.contains(id)).collect();
    let artists: Vec<String> = artists.into_iter().collect();
    let mut found = 0;
    for batch in artists.chunks(wiki::ARTISTS) {
        let pages = wiki::artist_pages(http, batch)?;
        found += pages.len();
        let change = state.db.transaction().map_err(|e| e.to_string())?;
        for artist in batch {
            change
                .execute("INSERT OR REPLACE INTO called VALUES (?1, ?2, ?3)", params![artist, pages.get(artist).map_or("", String::as_str), now()])
                .map_err(|e| e.to_string())?;
        }
        change.commit().map_err(|e| e.to_string())?;
    }
    say(&format!("{found} of {} artists with several names have an article", artists.len()));
    Ok(())
}

/// What the article on each artist is called, for those it was asked for.
pub fn called(state: &State) -> Result<HashMap<String, String>> {
    let mut read = state.db.prepare("SELECT mbid, page FROM called WHERE page != ''").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get(0)?, row.get(1)?))).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

/// Finds each of the best-known albums in Apple's stores: by the ids
/// MusicBrainz has, then by barcode, then for up to `searches` of the rest by
/// name.
pub fn covers(state: &mut State, http: &mut Http, most: usize, searches: usize) -> Result<()> {
    let mut left = candidates(state, most)?;
    let mut have = with_covers(state)?;
    left.retain(|(known, _)| !have.contains(&format!("Q{}", known.item)));
    say(&format!("{} albums without a cover", left.len()));
    for country in ["us", "gb", "jp", "de"] {
        by_ids(state, http, &left, country)?;
        have = with_covers(state)?;
        left.retain(|(known, _)| !have.contains(&format!("Q{}", known.item)));
        say(&format!("{} left after ids in {country}", left.len()));
    }
    for country in ["us", "gb", "jp"] {
        by_barcodes(state, http, &left, country)?;
        have = with_covers(state)?;
        left.retain(|(known, _)| !have.contains(&format!("Q{}", known.item)));
        say(&format!("{} left after barcodes in {country}", left.len()));
    }
    by_names(state, http, &left, searches)
}

/// Who ListenBrainz hears with each artist it was asked about.
pub fn neighbours(state: &State) -> Result<HashMap<String, Vec<Neighbour>>> {
    let mut read = state.db.prepare("SELECT mbid, artists FROM near").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get::<_, String>(0)?, serde_json::from_str(&row.get::<_, String>(1)?).unwrap_or_default()))).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

/// Every cover that was found.
pub fn arts(state: &State) -> Result<Vec<String>> {
    let mut read = state.db.prepare("SELECT art FROM apple WHERE art != ''").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| row.get(0)).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

/// The colour of every cover that was looked at.
pub fn colours(state: &State) -> Result<HashMap<String, u32>> {
    let mut read = state.db.prepare("SELECT art, hex FROM colour").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get::<_, String>(0)?, u32::from_str_radix(&row.get::<_, String>(1)?, 16).unwrap_or(0)))).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

/// The pages filed under each prize.
pub fn winners(state: &State) -> Result<HashMap<String, Vec<String>>> {
    let mut read = state.db.prepare("SELECT prize, title FROM prize ORDER BY prize, title").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))).map_err(|e| e.to_string())?;
    let mut found: HashMap<String, Vec<String>> = HashMap::new();
    for row in rows {
        let (prize, title) = row.map_err(|e| e.to_string())?;
        found.entry(prize).or_default().push(title);
    }
    Ok(found)
}

/// The albums that have a cover, and those searched for in vain in the last
/// ninety days, which are not searched for again yet.
fn with_covers(state: &State) -> Result<HashSet<String>> {
    let mut read = state.db.prepare("SELECT id FROM apple WHERE art != '' OR checked > ?1").map_err(|e| e.to_string())?;
    let rows = read.query_map([now() - 90 * DAY], |row| row.get(0)).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

fn keep(state: &State, item: u64, found: Option<&Collection>) -> Result<()> {
    let (album, art) = found.map_or((0, ""), |found| (found.id, found.art.as_str()));
    state
        .db
        .execute("INSERT OR REPLACE INTO apple VALUES (?1, ?2, ?3, ?4)", params![format!("Q{item}"), album, art, now()])
        .map(|_| ())
        .map_err(|e| e.to_string())
}

fn by_ids(state: &State, http: &mut Http, albums: &[(Known, MbAlbum)], country: &str) -> Result<()> {
    let ids: Vec<u64> = albums.iter().flat_map(|(_, album)| album.apple.iter().copied().take(4)).collect();
    let mut found: HashMap<u64, Collection> = HashMap::new();
    for batch in ids.chunks(apple::LOOKUPS) {
        found.extend(apple::by_id(http, batch, country)?.into_iter().map(|one| (one.id, one)));
    }
    for (known, album) in albums {
        let mine: Vec<Collection> = album.apple.iter().filter_map(|id| found.get(id).cloned()).collect();
        if let Some(best) = apple::best(&mine, &album.title, &album.credit).or(mine.first()) {
            keep(state, known.item, Some(best))?;
        }
    }
    Ok(())
}

/// Barcodes are asked for many albums at once and the answers do not say which
/// barcode they belong to, so each answer goes to the album it agrees with.
fn by_barcodes(state: &State, http: &mut Http, albums: &[(Known, MbAlbum)], country: &str) -> Result<()> {
    let mut batch: Vec<&(Known, MbAlbum)> = Vec::new();
    let mut size = 0;
    let mut batches = Vec::new();
    for album in albums.iter().filter(|(_, album)| !album.barcodes.is_empty()) {
        let count = album.1.barcodes.len().min(6);
        if size + count > apple::LOOKUPS {
            batches.push(std::mem::take(&mut batch));
            size = 0;
        }
        size += count;
        batch.push(album);
    }
    batches.push(batch);
    let total = batches.len();
    for (place, batch) in batches.into_iter().filter(|batch| !batch.is_empty()).enumerate() {
        let barcodes: Vec<String> = batch.iter().flat_map(|(_, album)| album.barcodes.iter().take(6).cloned()).collect();
        let found = apple::by_barcode(http, &barcodes, country)?;
        for (known, album) in batch {
            if let Some(best) = apple::best(&found, &album.title, &album.credit) {
                keep(state, known.item, Some(best))?;
            }
        }
        if place % 50 == 49 {
            say(&format!("{} of {total} barcode lookups in {country}", place + 1));
        }
    }
    Ok(())
}

/// The titles and artists an album goes by: as its article words them, as
/// MusicBrainz credits it, and under its artists' own names, since a credit
/// can be "Kylie" or be drawn in letters nobody types.
fn names(state: &State, known: &Known, album: &MbAlbum) -> Result<Vec<(String, String)>> {
    let mut names = Vec::new();
    if let Some(article) = state.article(&known.title)?.as_deref().and_then(article::read) {
        names.push((article.title, article.artist));
    }
    names.push((album.title.clone(), album.credit.clone()));
    names.push((album.title.clone(), album.artists.iter().map(|artist| artist.name.as_str()).collect::<Vec<_>>().join(" & ")));
    names.retain(|(title, artist)| !title.is_empty() && !artist.is_empty());
    Ok(names)
}

fn by_names(state: &State, http: &mut Http, albums: &[(Known, MbAlbum)], most: usize) -> Result<()> {
    let mut found = 0;
    for (known, album) in albums.iter().take(most) {
        let names = names(state, known, album)?;
        let Some((title, artist)) = names.first() else { continue };
        let answers = apple::search(http, &format!("{artist} {title}"), "us")?;
        let best = names.iter().find_map(|(title, artist)| apple::best(&answers, title, artist));
        found += usize::from(best.is_some());
        keep(state, known.item, best)?;
    }
    if most > 0 {
        say(&format!("{found} of {} found by name", albums.len().min(most)));
    }
    Ok(())
}
