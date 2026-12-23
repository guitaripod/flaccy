//! Reads where an album charted, how it was certified and the lists and prizes
//! it is on.

use std::collections::BTreeMap;

use flaccy_shared::discover::details::{Certification, Honour, Peak};

use super::story::shortened;
use super::YEAR;
use crate::places;
use crate::wikitext::{plain_line, tables, templates, Section};

const MOST_HONOURS: usize = 24;

/// The best place in each country's main chart, the biggest markets first.
pub fn charts(text: &str, sections: &[Section]) -> Vec<Peak> {
    let mut best: BTreeMap<&'static str, u32> = BTreeMap::new();
    let mut add = |country: Option<&'static str>, place: &str| {
        let place = plain_line(place).chars().take_while(char::is_ascii_digit).collect::<String>().parse::<u32>().unwrap_or(0);
        if let (Some(country), 1..=200) = (country, place) {
            best.entry(country).and_modify(|known| *known = place.min(*known)).or_insert(place);
        }
    };
    for chart in templates(text, |name| name == "album chart" || name == "albumchart") {
        let mut values = chart.numbered();
        if let (Some(region), Some(place)) = (values.next(), values.next()) {
            add(places::of_chart_template(region), place);
        }
    }
    for section in sections.iter().filter(|section| section.heading.to_lowercase().contains("chart")) {
        for table in tables(section.text) {
            let Some(header) = table.first() else { continue };
            let header: Vec<String> = header.iter().map(|cell| plain_line(cell).to_lowercase()).collect();
            let Some(peak) = header.iter().position(|name| name.contains("peak")) else { continue };
            for row in table.iter().skip(1) {
                if let (Some(name), Some(place)) = (row.first(), row.get(peak)) {
                    add(places::of_chart_name(&plain_line(name)), place);
                }
            }
        }
    }
    let mut peaks: Vec<Peak> = best.into_iter().map(|(country, place)| Peak { country: country.into(), place }).collect();
    peaks.sort_by_key(|peak| (places::market_rank(&peak.country), peak.place));
    peaks.truncate(24);
    peaks
}

/// The highest certification in each country, the biggest markets first.
pub fn certifications(text: &str) -> Vec<Certification> {
    let weight = |award: &str, times: u32| match award {
        "silver" => 1,
        "gold" => 2,
        "platinum" => 10 * times,
        _ => 1_000 * times,
    };
    let mut best: BTreeMap<&'static str, Certification> = BTreeMap::new();
    for entry in templates(text, |name| name == "certification table entry") {
        if entry.get("type").is_some_and(|kind| !kind.to_lowercase().contains("album") && !kind.to_lowercase().contains("ep")) {
            continue;
        }
        let Some(country) = entry.get("region").map(plain_line).as_deref().and_then(places::of_name) else { continue };
        let award = entry.get("award").map(|award| plain_line(award).to_lowercase()).unwrap_or_default();
        let Some(award) = ["diamond", "platinum", "gold", "silver"].into_iter().find(|known| award.contains(known)) else { continue };
        let times = entry.get("number").and_then(|number| number.trim().parse().ok()).unwrap_or(1).clamp(1, 99);
        let certification = Certification { country: country.into(), award: award.into(), times };
        match best.get(country) {
            Some(known) if weight(&known.award, known.times) >= weight(award, times) => {}
            _ => {
                best.insert(country, certification);
            }
        }
    }
    let mut found: Vec<Certification> = best.into_values().collect();
    found.sort_by_key(|entry| places::market_rank(&entry.country));
    found.truncate(20);
    found
}

/// The lists it is on, best place first, and the prizes it won, which lead.
pub fn honours(sections: &[Section]) -> Vec<Honour> {
    const HEADINGS: &[&str] = &["accolade", "ranking", "year-end", "decade", "all-time", "recognition", "award", "list", "nominations", "legacy", "reception", "retrospective"];
    let mut prizes: Vec<Honour> = Vec::new();
    let mut listed: Vec<Honour> = Vec::new();
    for section in sections.iter().filter(|section| HEADINGS.iter().any(|word| section.heading.to_lowercase().contains(word))) {
        for table in tables(section.text) {
            let Some(header) = table.first() else { continue };
            let names: Vec<String> = header.iter().map(|cell| plain_line(cell).to_lowercase()).collect();
            let column = |words: &[&str]| names.iter().position(|name| words.iter().any(|word| name.contains(word)));
            let by = column(&["publication", "publisher", "critic", "source", "organization", "organisation", "award", "ceremony", "outlet"]);
            let what = column(&["list", "accolade", "category", "title", "work"]);
            let year = column(&["year", "date"]);
            let place = column(&["rank", "position", "place"]);
            let result = column(&["result"]);
            let (Some(by), Some(what)) = (by, what) else { continue };
            if by == what || (place.is_none() && result.is_none()) {
                continue;
            }
            for row in table.iter().skip(1) {
                let cell = |at: Option<usize>| at.and_then(|at| row.get(at)).map(|cell| plain_line(cell)).unwrap_or_default();
                let honour = Honour {
                    by: shortened(&cell(Some(by)), 60),
                    what: shortened(cell(Some(what)).trim_matches('"'), 110),
                    year: YEAR.find(&cell(year)).map(|year| year.as_str().to_string()).unwrap_or_default(),
                    place: place_number(&cell(place)),
                };
                if honour.by.is_empty() || honour.what.is_empty() {
                    continue;
                }
                let won = result.is_some_and(|at| row.get(at).is_some_and(|cell| cell.to_lowercase().contains("won")));
                if won {
                    prizes.push(Honour { place: 0, ..honour });
                } else if result.is_none() && honour.place > 0 {
                    listed.push(honour);
                }
            }
        }
    }
    listed.sort_by_key(|honour| honour.place);
    prizes.extend(listed);
    let mut seen = std::collections::HashSet::new();
    prizes.retain(|honour| seen.insert((honour.by.clone(), honour.what.clone())));
    prizes.truncate(MOST_HONOURS);
    prizes
}

fn place_number(text: &str) -> u32 {
    text.trim_start_matches(['#', ' ']).chars().take_while(char::is_ascii_digit).collect::<String>().parse().unwrap_or(0)
}
