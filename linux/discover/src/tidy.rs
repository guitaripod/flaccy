//! Keeps the state from growing for ever. What the catalogue, the news and the
//! charts of today are made from stays, however old it is; the rest goes once
//! nothing has read it again for over a year.

use std::collections::HashSet;

use rusqlite::params;

use crate::gather::{candidates, now, say};
use crate::state::{Result, State};
use crate::{charts, news};

/// How long what nothing uses is kept, in days: an album leaves the news after
/// five months and may come back as one of the best known.
const UNUSED: i64 = 400;
const DAY: i64 = 86_400;
/// How many of the best-known albums count as used, as the other steps read them.
const KNOWN: usize = 46_000;

/// What today's files are made from.
#[derive(Default)]
struct Used {
    pages: HashSet<String>,
    albums: HashSet<String>,
    artists: HashSet<String>,
    artist_pages: HashSet<String>,
}

pub fn run(state: &mut State, today: &str) -> Result<()> {
    let used = used(state, today)?;
    let old = now() - UNUSED * DAY;
    let gone = [
        ("articles", forget(state, "article", "title", Some(old), &used.pages)?),
        ("covers", forget(state, "apple", "id", Some(old), &used.albums)?),
        ("artists' neighbours", forget(state, "near", "mbid", Some(old), &used.artists)?),
        ("artists' pages", forget(state, "artist", "page", Some(old), &used.artist_pages)?),
        ("colours", forget(state, "colour", "art", None, &arts(state)?)?),
        ("counts of readers", forget(state, "filled_in", "page", None, &used.pages)?),
    ];
    say(&gone.map(|(what, count)| format!("{count} {what}")).join(", "));
    shrink(state)
}

fn used(state: &State, today: &str) -> Result<Used> {
    let mut used = Used::default();
    for (known, album) in candidates(state, KNOWN)? {
        used.pages.insert(known.title);
        used.albums.insert(format!("Q{}", known.item));
        used.artists.extend(album.artists.into_iter().map(|artist| artist.id));
    }
    for album in news::stored(state)? {
        used.pages.insert(album.page);
        used.artist_pages.extend(album.artist_pages);
    }
    used.albums.extend(news::wholes(state, today)?.into_iter().map(|(id, _)| id));
    Ok(used)
}

/// The covers whose colours are still asked for.
fn arts(state: &State) -> Result<HashSet<String>> {
    Ok(crate::gather::arts(state)?.into_iter().chain(charts::covers(state)?).collect())
}

/// Deletes the rows of `table` whose `key` is not `used`, only the ones last
/// looked at before `old` when there is a day to go by.
fn forget(state: &mut State, table: &str, key: &str, old: Option<i64>, used: &HashSet<String>) -> Result<usize> {
    let limit = if old.is_some() { "WHERE checked < ?1" } else { "WHERE ?1 IS NULL" };
    let kept: Vec<String> = {
        let mut read = state.db.prepare(&format!("SELECT {key} FROM {table} {limit}")).map_err(|e| e.to_string())?;
        let rows = read.query_map(params![old], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    let unused: Vec<String> = kept.into_iter().filter(|key| !used.contains(key)).collect();
    let change = state.db.transaction().map_err(|e| e.to_string())?;
    for one in &unused {
        change.execute(&format!("DELETE FROM {table} WHERE {key} = ?1"), [one]).map_err(|e| e.to_string())?;
    }
    change.commit().map_err(|e| e.to_string())?;
    Ok(unused.len())
}

/// Gives the disk back what was let go of, once that is a quarter of the file.
fn shrink(state: &State) -> Result<()> {
    let count = |what: &str| state.db.query_row(&format!("PRAGMA {what}"), [], |row| row.get::<_, i64>(0)).map_err(|e| e.to_string());
    if 4 * count("freelist_count")? > count("page_count")? {
        state.db.execute_batch("VACUUM").map_err(|e| e.to_string())?;
        say("made the file smaller");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_nothing_uses_goes_after_a_year_and_what_is_used_stays() {
        let mut state = State::open(std::path::Path::new(":memory:")).unwrap();
        let days = |ago: i64| now() - ago * DAY;
        for (id, checked) in [("Q1", days(900)), ("Q2", days(900)), ("Q3", days(10))] {
            state.db.execute("INSERT INTO apple VALUES (?1, 1, ?1, ?2)", params![id, checked]).unwrap();
            state.db.execute("INSERT INTO colour VALUES (?1, 'ffffff')", [id]).unwrap();
        }
        let used = HashSet::from(["Q1".to_string()]);
        assert_eq!(forget(&mut state, "apple", "id", Some(days(UNUSED)), &used).unwrap(), 1);
        let left = arts(&state).unwrap();
        assert_eq!(left, HashSet::from(["Q1".to_string(), "Q3".to_string()]));
        assert_eq!(forget(&mut state, "colour", "art", None, &left).unwrap(), 1);
    }
}
