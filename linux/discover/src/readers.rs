//! Reads how many people read each album's and each artist's article a day,
//! from the files Wikimedia puts out every morning (CC0): one line for every
//! page of every project, in the projects' order, so reading stops where the
//! English Wikipedia does.

use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::io::{BufRead, BufReader};

use bzip2::read::MultiBzDecoder;
use flaccy_shared::discover::dates;
use rusqlite::params;

use crate::gather::say;
use crate::http::Http;
use crate::state::{Result, State};
use crate::wiki;

/// How many of the latest days are read whole.
const DAYS: i64 = 14;
/// How many weeks before those give one day each, to know what is usual.
const WEEKS: i64 = 6;
/// How many days of readers are kept.
const KEPT: i64 = 70;
const PROJECT: &[u8] = b"en.wikipedia ";
/// A page nobody counted counts as one read this often a week, so a page of
/// no readers does not lead for having got some.
const USUAL: f64 = 150.0;

/// How many people read a page in the last seven days and in a usual week.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Week {
    pub now: f64,
    pub usual: f64,
}

/// What the ranking is by: how many read it, more the more that is above what
/// is usual for it.
pub fn worth(week: Week) -> f64 {
    week.now * (1.0 + week.now / week.usual.max(USUAL)).log2()
}

/// The days there are to have, by how many days since 1970: the last fourteen
/// that ended before `today`, and one of each of the six weeks before.
pub fn wanted(today: i64) -> Vec<i64> {
    (1..=DAYS).map(|back| today - back).chain((1..=WEEKS).map(|week| today - DAYS - 7 * week)).collect()
}

fn address(day: i64) -> String {
    let date = chrono::DateTime::from_timestamp(day * 86_400, 0).unwrap_or_default();
    format!("https://dumps.wikimedia.org/other/pageview_complete/{}/pageviews-{}-user.bz2", date.format("%Y/%Y-%m"), date.format("%Y%m%d"))
}

/// Reads the days that are not stored yet, for every album Wikidata knows and
/// every page in `also`. A day that is not out yet is left for tomorrow.
pub fn read(state: &mut State, today: i64, also: &HashSet<String>) -> Result<()> {
    let stored: HashSet<i64> = {
        let mut read = state.db.prepare("SELECT day FROM seen_day").map_err(|e| e.to_string())?;
        let rows = read.query_map([], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    let days: Vec<i64> = wanted(today).into_iter().filter(|day| !stored.contains(day)).collect();
    say(&format!("{} days of readers to read", days.len()));
    let mut pages: HashSet<Vec<u8>> = state.known()?.into_iter().map(|album| spelled(&album.title)).collect();
    pages.extend(also.iter().map(|page| spelled(page)));
    for pair in days.chunks(2) {
        let read: Vec<(i64, Result<HashMap<String, u32>>)> = std::thread::scope(|scope| {
            let running: Vec<_> = pair.iter().map(|day| (*day, scope.spawn(|| day_of(*day, &pages)))).collect();
            running.into_iter().map(|(day, one)| (day, one.join().unwrap_or_else(|_| Err("reading stopped".into())))).collect()
        });
        for (day, counts) in read {
            match counts {
                Ok(counts) => {
                    say(&format!("{}: {} pages, {} readers", address(day).rsplit('/').next().unwrap_or_default(), counts.len(), counts.values().map(|n| u64::from(*n)).sum::<u64>()));
                    keep(state, day, &counts)?;
                }
                Err(trouble) if day >= today - 2 => say(&format!("yesterday is not out yet: {trouble}")),
                Err(trouble) => return Err(trouble),
            }
        }
    }
    state.db.execute("DELETE FROM seen WHERE day < ?1", [today - KEPT]).map_err(|e| e.to_string())?;
    state.db.execute("DELETE FROM seen_day WHERE day < ?1", [today - KEPT]).map(|_| ()).map_err(|e| e.to_string())
}

/// Asks Wikipedia itself for the days of pages that were not looked for when
/// the files of those days were read, once for each.
pub fn fill_in(state: &mut State, http: &mut Http, pages: &[String]) -> Result<()> {
    let known: HashSet<String> = state.known()?.into_iter().map(|album| album.title).collect();
    let filled: HashSet<String> = {
        let mut read = state.db.prepare("SELECT page FROM filled_in").map_err(|e| e.to_string())?;
        let rows = read.query_map([], |row| row.get(0)).map_err(|e| e.to_string())?;
        rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())?
    };
    let wanted: Vec<String> = pages.iter().filter(|page| !known.contains(*page) && !filled.contains(*page)).cloned().collect();
    say(&format!("{} pages to ask the readers of", wanted.len()));
    for batch in wanted.chunks(wiki::TITLES) {
        let found = wiki::readers(http, batch)?;
        let change = state.db.transaction().map_err(|e| e.to_string())?;
        for page in batch {
            for (date, readers) in found.get(page).into_iter().flatten() {
                let Some(day) = dates::days(date) else { continue };
                change
                    .execute("INSERT OR IGNORE INTO seen SELECT ?1, ?2, ?3 WHERE EXISTS (SELECT 1 FROM seen_day WHERE day = ?1)", params![day, page, readers])
                    .map_err(|e| e.to_string())?;
            }
            change.execute("INSERT OR REPLACE INTO filled_in VALUES (?1)", [page]).map_err(|e| e.to_string())?;
        }
        change.commit().map_err(|e| e.to_string())?;
    }
    Ok(())
}

fn spelled(page: &str) -> Vec<u8> {
    page.replace(' ', "_").into_bytes()
}

fn keep(state: &mut State, day: i64, counts: &HashMap<String, u32>) -> Result<()> {
    let change = state.db.transaction().map_err(|e| e.to_string())?;
    {
        let mut insert = change.prepare("INSERT OR REPLACE INTO seen VALUES (?1, ?2, ?3)").map_err(|e| e.to_string())?;
        for (page, readers) in counts {
            insert.execute(params![day, page, readers]).map_err(|e| e.to_string())?;
        }
        change.execute("INSERT OR REPLACE INTO seen_day VALUES (?1)", [day]).map_err(|e| e.to_string())?;
    }
    change.commit().map_err(|e| e.to_string())
}

fn day_of(day: i64, pages: &HashSet<Vec<u8>>) -> Result<HashMap<String, u32>> {
    let file = Http::new().open(&address(day))?;
    let counts = counted(BufReader::with_capacity(1 << 20, MultiBzDecoder::new(BufReader::with_capacity(1 << 20, file))), pages)?;
    if counts.is_empty() { Err(format!("nobody read anything on day {day}")) } else { Ok(counts) }
}

/// Adds up the lines of the pages asked for: "en.wikipedia Nevermind 143294
/// desktop 511 A32B27…", one for each way of reading.
fn counted(mut lines: impl BufRead, pages: &HashSet<Vec<u8>>) -> Result<HashMap<String, u32>> {
    let mut counts: HashMap<String, u32> = HashMap::new();
    let mut line = Vec::with_capacity(512);
    let mut is_there = false;
    loop {
        line.clear();
        if lines.read_until(b'\n', &mut line).map_err(|e| e.to_string())? == 0 {
            return Ok(counts);
        }
        let Some(rest) = line.strip_prefix(PROJECT) else {
            if is_there {
                return Ok(counts);
            }
            continue;
        };
        is_there = true;
        let mut fields = rest.split(|byte| *byte == b' ');
        let Some(page) = fields.next().map(unquoted).filter(|page| pages.contains(page.as_ref())) else { continue };
        let Some(readers) = fields.nth(2).and_then(|count| std::str::from_utf8(count).ok()?.parse::<u32>().ok()) else { continue };
        *counts.entry(String::from_utf8_lossy(&page).replace('_', " ")).or_default() += readers;
    }
}

/// A page's name as Wikipedia has it. The files put one with quotation marks in
/// it between two more, each of its own behind a stroke: `"\"Heroes\"_(album)"`.
fn unquoted(page: &[u8]) -> Cow<'_, [u8]> {
    let Some(inside) = page.strip_prefix(b"\"").and_then(|page| page.strip_suffix(b"\"")) else { return Cow::Borrowed(page) };
    let mut plain = Vec::with_capacity(inside.len());
    let mut bytes = inside.iter();
    while let Some(byte) = bytes.next() {
        plain.push(if *byte == b'\\' { *bytes.next().unwrap_or(byte) } else { *byte });
    }
    Cow::Owned(plain)
}

/// Every counted page with the readers of each stored day, the newest first.
pub struct Readers {
    pages: HashMap<String, Vec<(i64, u32)>>,
    /// The days that are stored, the newest first.
    days: Vec<i64>,
}

impl Readers {
    pub fn stored(state: &State) -> Result<Self> {
        let list = |sql: &str| -> rusqlite::Result<Vec<(i64, String, u32)>> { state.db.prepare(sql)?.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?.collect() };
        let mut days: Vec<i64> = list("SELECT day, '', 0 FROM seen_day").unwrap_or_default().into_iter().map(|(day, _, _)| day).collect();
        days.sort_unstable_by(|a, b| b.cmp(a));
        let mut pages: HashMap<String, Vec<(i64, u32)>> = HashMap::new();
        for (day, page, readers) in list("SELECT day, page, readers FROM seen ORDER BY day DESC").unwrap_or_default() {
            pages.entry(page).or_default().push((day, readers));
        }
        Ok(Self { pages, days })
    }

    /// The day the newest stored numbers are of.
    pub fn latest(&self) -> Option<i64> {
        self.days.first().copied()
    }

    /// How a page was read in the seven days that end with `last`.
    pub fn week(&self, page: &str, last: i64) -> Week {
        let Some(read) = self.pages.get(page) else { return Week::default() };
        let on = |day: i64| read.iter().find(|(read, _)| *read == day).map_or(0, |(_, readers)| *readers);
        let now = (last - 6..=last).map(on).map(f64::from).sum();
        Week { now, usual: 7.0 * middle(self.days.iter().filter(|day| **day < last - 6).map(|day| on(*day)).collect()) }
    }

    /// The readers of a usual day, by the middle one of the days since the
    /// page was first read.
    pub fn usual(&self, page: &str) -> f64 {
        let Some(read) = self.pages.get(page) else { return 0.0 };
        let first = read.last().map_or(0, |(day, _)| *day);
        middle(self.days.iter().filter(|day| **day >= first).map(|day| read.iter().find(|(read, _)| read == day).map_or(0, |(_, readers)| *readers)).collect())
    }
}

fn middle(mut counts: Vec<u32>) -> f64 {
    counts.sort_unstable();
    counts.get(counts.len() / 2).copied().map_or(0.0, f64::from)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_day_is_added_up_over_every_way_of_reading_and_ends_with_the_project() {
        let file = "de.wikipedia Nevermind 1 desktop 900 A1\nen.wikipedia Nevermind 143294 mobile-web 716 A43\nen.wikipedia Nevermind 143294 mobile-app 36 A5\nen.wikipedia Other 2 desktop 9 A1\nen.wikipedia SOS_(SZA_album) null mobile-app 3 A1\nen.wikiquote Nevermind 1 desktop 7 A1\n";
        let pages = HashSet::from([spelled("Nevermind"), spelled("SOS (SZA album)")]);
        assert_eq!(counted(file.as_bytes(), &pages).unwrap(), HashMap::from([("Nevermind".to_string(), 752), ("SOS (SZA album)".to_string(), 3)]));
    }

    #[test]
    fn a_page_with_quotation_marks_in_its_name_is_counted_under_it() {
        let file = r#"en.wikipedia "\"Heroes\"_(album)" 1261557 desktop 184 A3
en.wikipedia "\"Heroes\"_(album)" 1261557 mobile-web 215 A14
en.wikipedia "Music_from_\"The_Elder\"" 7 desktop 9 A1
en.wikipedia "Heroes" 8 desktop 3 A1
"#;
        let pages = HashSet::from([spelled("\"Heroes\" (album)"), spelled("Music from \"The Elder\"")]);
        assert_eq!(counted(file.as_bytes(), &pages).unwrap(), HashMap::from([("\"Heroes\" (album)".to_string(), 399), ("Music from \"The Elder\"".to_string(), 9)]));
    }

    #[test]
    fn two_whole_weeks_and_a_day_of_each_of_six_more() {
        let days = wanted(100);
        assert_eq!((days.len(), days[0], days[13], days[14], days[19]), (20, 99, 86, 79, 44));
        assert_eq!(address(20_809), "https://dumps.wikimedia.org/other/pageview_complete/2026/2026-12/pageviews-20261222-user.bz2");
    }

    #[test]
    fn a_week_is_held_against_what_is_usual() {
        let days: Vec<i64> = (86..100).rev().collect();
        let steady = days.iter().map(|day| (*day, 100)).collect();
        let new = (97..100).rev().map(|day| (day, 700)).collect();
        let readers = Readers { pages: HashMap::from([("Steady".into(), steady), ("New".into(), new)]), days };
        assert_eq!(readers.week("Steady", 99), Week { now: 700.0, usual: 700.0 });
        assert_eq!(readers.week("New", 99), Week { now: 2_100.0, usual: 0.0 });
        assert_eq!((readers.usual("Steady"), readers.usual("New"), readers.usual("Nobody")), (100.0, 700.0, 0.0));
        assert_eq!(worth(readers.week("Steady", 99)), 700.0);
        assert!(worth(readers.week("New", 99)) > 8_000.0);
    }
}
