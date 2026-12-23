//! Says what the readers made of what is stored: how much of it has critics,
//! songs, people and the rest, and which genres nobody has a place for.

use std::collections::HashMap;

use crate::gather::candidates;
use crate::genres;
use crate::state::{Result, State};
use crate::whole::{self, Source, Whole};

pub fn stored(state: &State, most: usize) -> Result<Vec<Whole>> {
    let read: std::collections::HashSet<String> = state.articles()?.into_iter().map(|(title, _, _)| title).collect();
    let sources = candidates(state, most)?
        .into_iter()
        .filter(|(known, _)| read.contains(&known.title))
        .map(|(known, album)| Source { item: known.item, page: known.title, links: known.links, mb: Some(album) })
        .collect();
    whole::read(state, sources)
}

/// The article of everyone the stored albums and the ones that are news are by.
pub fn artist_pages(state: &State) -> Result<std::collections::HashSet<String>> {
    let mut pages: std::collections::HashSet<String> = stored(state, usize::MAX)?.into_iter().map(|album| album.artist_page).collect();
    for album in crate::news::stored(state)? {
        pages.extend(album.artist_pages);
        pages.insert(album.page);
    }
    pages.remove("");
    Ok(pages)
}

pub fn report(state: &State, most: usize) -> Result<()> {
    let albums = stored(state, most)?;
    let share = |name: &str, has: &dyn Fn(&Whole) -> bool| {
        let count = albums.iter().filter(|album| has(album)).count();
        println!("{name:<16} {count:>6} {:>5.1} %", 100.0 * count as f64 / albums.len().max(1) as f64);
    };
    share("albums", &|_| true);
    share("cover", &|a| !a.art.is_empty());
    share("artist id", &|a| !a.artists.is_empty());
    share("full date", &|a| a.date.len() == 10);
    share("critics", &|a| a.details.critics.is_some());
    share("metacritic", &|a| a.details.critics.as_ref().is_some_and(|c| c.metacritic.is_some()));
    share("their count", &|a| a.details.critics.as_ref().is_some_and(|c| c.metacritic.is_some() && c.count as usize != c.reviews.iter().filter(|r| r.score.is_some()).count().max(4)));
    share("review links", &|a| a.details.critics.as_ref().is_some_and(|c| c.reviews.iter().any(|r| !r.url.is_empty())));
    share("songs", &|a| !a.details.tracks.is_empty());
    share("writers", &|a| a.details.tracks.iter().any(|s| !s.writers.is_empty()));
    share("people", &|a| !a.details.people.is_empty());
    share("charts", &|a| !a.details.charts.is_empty());
    share("certified", &|a| !a.details.certifications.is_empty());
    share("honours", &|a| !a.details.honours.is_empty());
    share("about", &|a| !a.details.about.is_empty());
    share("story", &|a| !a.details.story.is_empty());
    share("genres", &|a| !a.genres.is_empty());
    let mut kinds: HashMap<String, usize> = HashMap::new();
    let mut names: HashMap<String, usize> = HashMap::new();
    let mut families: HashMap<String, usize> = HashMap::new();
    for album in &albums {
        *kinds.entry(format!("{:?}", album.kind)).or_default() += 1;
        let mine: std::collections::HashSet<String> = album.genres.iter().filter_map(|raw| genres::named(raw)).collect();
        let filed: std::collections::HashSet<String> = mine.iter().filter_map(|name| genres::family(name)).map(|family| format!("{family:?}")).collect();
        mine.into_iter().for_each(|name| *names.entry(name).or_default() += 1);
        if filed.is_empty() {
            *families.entry("(none)".into()).or_default() += 1;
        }
        filed.into_iter().for_each(|family| *families.entry(family).or_default() += 1);
    }
    println!("\nkinds: {}", ranked(&kinds, 20));
    println!("\nfamilies: {}", ranked(&families, 30));
    let common: HashMap<String, usize> = names.iter().filter(|(_, count)| **count >= genres::FEWEST).map(|(name, count)| (name.clone(), *count)).collect();
    println!("\n{} genres, {} of them on {} albums or more: {}", names.len(), common.len(), genres::FEWEST, ranked(&common, 90));
    let lost: HashMap<String, usize> = names.into_iter().filter(|(name, _)| genres::family(name).is_none()).collect();
    println!("\nno family for: {}", ranked(&lost, 150));
    Ok(())
}

fn ranked(counts: &HashMap<String, usize>, most: usize) -> String {
    let mut list: Vec<(&String, &usize)> = counts.iter().collect();
    list.sort_by(|a, b| b.1.cmp(a.1).then(a.0.cmp(b.0)));
    list.into_iter().take(most).map(|(name, count)| format!("{name} {count}")).collect::<Vec<_>>().join(", ")
}
