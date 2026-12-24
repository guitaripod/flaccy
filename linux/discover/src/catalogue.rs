//! Puts the catalogue together: which albums are in it, how well known each
//! is, whose they are, who is heard with whom and which prizes they won.

use std::cmp::Reverse;
use std::collections::{BTreeMap, HashMap, HashSet};

use flaccy_library::discover::KEYS;
use flaccy_library::keys::normalize;
use flaccy_shared::discover::album::{Album, Artist, Genre, Prize};
use flaccy_shared::discover::catalog::Catalog;

use crate::genres;
use crate::near::Neighbour;
use crate::readers::Readers;
use crate::state::{Result, State};
use crate::whole::Whole;
use crate::wiki::PRIZES;

/// How many of those heard with an artist the catalogue names.
const NEAR: usize = 24;
/// How many genres an album is filed under.
const GENRES: usize = 4;
/// How many other names an artist keeps.
const OTHER_NAMES: usize = 6;

/// How many of a film's readers count as readers of its soundtrack, when both
/// share an article.
const OF_ANOTHERS: f64 = 0.01;

/// How many people know an album: how many languages wrote about it, how many
/// editions it had and how many read about it on a usual day.
pub fn fame(album: &Whole, readers: &Readers) -> f64 {
    let (links, usual) = (f64::from(album.links), readers.usual(&album.page));
    let (links, usual) = if album.is_a_part { (0.0, OF_ANOTHERS * usual) } else { (links, usual) };
    0.5 * (links + 1.0).ln() + 0.35 * f64::from(album.details.editions + 1).ln() + 0.6 * (usual + 1.0).ln()
}

/// The albums the catalogue holds, the best known first: up to `most`, by
/// their own fame and a part of their artist's, so a known artist's record is
/// whole, and every winner of a prize.
pub fn chosen(albums: Vec<Whole>, readers: &Readers, winners: &HashSet<String>, most: usize) -> Vec<(Whole, f64)> {
    let mut found: Vec<(Whole, f64)> = albums.into_iter().map(|album| (fame(&album, readers), album)).map(|(fame, album)| (album, fame)).collect();
    let mut best: HashMap<String, f64> = HashMap::new();
    for (album, fame) in &found {
        for artist in &album.artists {
            let known = best.entry(artist.id.clone()).or_default();
            *known = known.max(*fame);
        }
    }
    let worth = |(album, fame): &(Whole, f64)| {
        let artist = album.artists.iter().filter_map(|artist| best.get(&artist.id)).copied().fold(0.0, f64::max);
        let is_whole = !album.art.is_empty() && !album.date.is_empty();
        fame + 0.35 * artist + if winners.contains(&album.page) { 100.0 } else { 0.0 } - if is_whole { 0.0 } else { 0.8 }
    };
    found.sort_by(|a, b| worth(b).total_cmp(&worth(a)).then(a.0.item.cmp(&b.0.item)));
    found.truncate(most);
    found.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.item.cmp(&b.0.item)));
    found
}

/// The catalogue of `albums`, the best known first, dated `date`.
pub fn built(state: &State, albums: &[(Whole, f64)], date: &str) -> Result<Catalog> {
    let mut catalog = Catalog { date: date.into(), ..Catalog::default() };
    let filed = filed(albums.iter().map(|(album, _)| album), &mut catalog.genres);
    let artists = artists(state, albums, &mut catalog.artists)?;
    let colours = crate::gather::colours(state)?;
    for (place, ((album, _), genres)) in albums.iter().zip(filed).enumerate() {
        let popularity = 100 - (100 * place / albums.len()) as u32;
        let mine: Vec<usize> = album.artists.iter().filter_map(|artist| artists.get(&artist.id)).copied().collect();
        catalog.albums.push(row(album, mine, &catalog.artists, genres, popularity, &colours));
    }
    let usual = usual_genres(&catalog);
    for album in catalog.albums.iter_mut().filter(|album| album.genres.is_empty()) {
        album.genres = album.artists.first().and_then(|artist| usual.get(artist)).cloned().unwrap_or_default();
    }
    catalog.prizes = prizes(state, albums)?;
    Ok(catalog)
}

/// The genres an artist's records are filed under at least every other time,
/// two at most, by the artist's place: they stand in on a record whose article
/// names none, which editors leave open until a critic has said it.
pub fn usual_genres(catalog: &Catalog) -> HashMap<usize, Vec<usize>> {
    let mut filed: HashMap<usize, (usize, BTreeMap<usize, usize>)> = HashMap::new();
    for album in catalog.albums.iter().filter(|album| !album.genres.is_empty()) {
        let Some(artist) = album.artists.first() else { continue };
        let (records, times) = filed.entry(*artist).or_default();
        *records += 1;
        album.genres.iter().for_each(|genre| *times.entry(*genre).or_default() += 1);
    }
    let usual = |(artist, (records, times)): (usize, (usize, BTreeMap<usize, usize>))| {
        let mut found: Vec<(usize, usize)> = times.into_iter().filter(|(_, count)| count * 2 >= records).collect();
        found.sort_by_key(|(genre, count)| (Reverse(*count), *genre));
        (artist, found.into_iter().take(2).map(|(genre, _)| genre).collect())
    };
    filed.into_iter().filter(|(_, (records, _))| *records > 1).map(usual).collect()
}

/// An album's line of the catalogue.
pub fn row(album: &Whole, artists: Vec<usize>, names: &[Artist], genres: Vec<usize>, popularity: u32, colours: &HashMap<String, u32>) -> Album {
    let critics = album.details.critics.as_ref();
    let is_in_other_letters = !is_latin(&album.credit) || album.artists.iter().any(|artist| !is_latin(&artist.name));
    let is_renamed = is_in_other_letters && artists.iter().any(|artist| is_latin(&names[*artist].name));
    let credit = if is_renamed { artists.iter().map(|artist| names[*artist].name.as_str()).collect::<Vec<_>>().join(" & ") } else { album.credit.clone() };
    Album {
        id: format!("Q{}", album.item),
        title: album.title.clone(),
        also: album.also.clone(),
        credit,
        artists,
        date: album.date.clone(),
        kind: album.kind,
        genres,
        score: critics.map_or(0, |critics| critics.score),
        reviews: critics.map_or(0, |critics| critics.count),
        popularity,
        songs: album.songs,
        apple: album.apple,
        art: album.art.clone(),
        colour: colours.get(&album.art).copied().unwrap_or(0),
    }
}

/// The genres of each album, by place in `list`, which holds the ones enough
/// albums share, the most common first.
pub fn filed<'a>(albums: impl Iterator<Item = &'a Whole> + Clone, list: &mut Vec<Genre>) -> Vec<Vec<usize>> {
    let mut common: HashMap<String, usize> = HashMap::new();
    for album in albums.clone() {
        let mine: HashSet<String> = album.genres.iter().filter_map(|raw| genres::named(raw)).collect();
        mine.into_iter().for_each(|name| *common.entry(name).or_default() += 1);
    }
    let mut names: Vec<(&String, &usize)> = common.iter().filter(|(_, count)| **count >= genres::FEWEST).collect();
    names.sort_by(|a, b| b.1.cmp(a.1).then(a.0.cmp(b.0)));
    list.extend(names.iter().map(|(name, _)| Genre { name: (*name).clone(), family: genres::family(name) }));
    let places: HashMap<&str, usize> = list.iter().enumerate().map(|(place, genre)| (genre.name.as_str(), place)).collect();
    albums.map(|album| genres::chosen(&album.genres, &common, GENRES).iter().filter_map(|name| places.get(name.as_str()).copied()).collect()).collect()
}

/// Everyone the albums are by, the best known first, each with those they are
/// heard with, and where each stands by their MusicBrainz id.
fn artists(state: &State, albums: &[(Whole, f64)], list: &mut Vec<Artist>) -> Result<HashMap<String, usize>> {
    let (latin, signed, pages) = (latin_names(albums), signatures(albums), crate::gather::called(state)?);
    let mut places: HashMap<String, usize> = HashMap::new();
    for artist in albums.iter().flat_map(|(album, _)| &album.artists).filter(|artist| !is_a_stand_in(&artist.name)) {
        if places.contains_key(&artist.id) {
            continue;
        }
        places.insert(artist.id.clone(), list.len());
        let id = artist.id.as_str();
        let (name, also) = naming(&artist.name, latin.get(id).map(String::as_str), pages.get(id).map(String::as_str), signed.get(id).map_or(&[], Vec::as_slice));
        list.push(Artist { id: artist.id.clone(), name, also, near: Vec::new() });
    }
    let heard = together(&crate::gather::neighbours(state)?, &places);
    for (artist, near) in list.iter_mut().zip(heard) {
        artist.near = near;
    }
    Ok(places)
}

/// Whether MusicBrainz has a name only to stand where no artist does, as
/// "[Disney]".
fn is_a_stand_in(name: &str) -> bool {
    name.starts_with('[')
}

/// The names each artist signs the albums with that are theirs alone, the most
/// used first.
fn signatures(albums: &[(Whole, f64)]) -> HashMap<&str, Vec<&str>> {
    let mut times: HashMap<&str, BTreeMap<&str, usize>> = HashMap::new();
    for (album, _) in albums.iter().filter(|(album, _)| !album.credit.is_empty()) {
        if let [artist] = album.artists.as_slice() {
            *times.entry(&artist.id).or_default().entry(&album.credit).or_default() += 1;
        }
    }
    times.into_iter().map(|(id, names)| (id, most_used(names))).collect()
}

fn most_used(names: BTreeMap<&str, usize>) -> Vec<&str> {
    let mut names: Vec<(&str, usize)> = names.into_iter().collect();
    names.sort_by_key(|(_, times)| Reverse(*times));
    names.into_iter().map(|(name, _)| name).collect()
}

/// What the catalogue calls an artist and what else they are called. It is the
/// name of the article on them where they sign albums with it, spelled as most
/// of those are: whoever has "The College Dropout" looks for Kanye West and
/// not for Ye, while The Chicks have the name they took. Else it is
/// MusicBrainz's.
fn naming(name: &str, latin: Option<&str>, page: Option<&str>, signed: &[&str]) -> (String, Vec<String>) {
    let key = KEYS.artist;
    let page = page.map(|page| page.split(" (").next().unwrap_or(page));
    let usual = page.map(key).and_then(|page| signed.iter().find(|name| key(name) == page)).copied();
    let mut names: Vec<String> = Vec::new();
    for name in latin.or(usual).into_iter().chain([name]).chain(signed.iter().copied()).chain(page) {
        if !names.iter().any(|known| key(known) == key(name)) {
            names.push(name.replace('\u{2010}', "-"));
        }
    }
    let also = names.split_off(1).into_iter().take(OTHER_NAMES).collect();
    (names.remove(0), also)
}

/// What English calls the artists whose own name is in other letters, as most
/// of their articles have it.
fn latin_names(albums: &[(Whole, f64)]) -> HashMap<String, String> {
    let mut votes: HashMap<&str, BTreeMap<&str, usize>> = HashMap::new();
    for (album, _) in albums {
        if let [artist] = album.artists.as_slice() {
            if !is_latin(&artist.name) && is_latin(&album.credited) {
                *votes.entry(&artist.id).or_default().entry(&album.credited).or_default() += 1;
            }
        }
    }
    votes.into_iter().filter_map(|(id, names)| Some((id.to_string(), names.into_iter().max_by_key(|(_, count)| *count)?.0.to_string()))).collect()
}

/// Whether a name has a letter English readers read.
pub fn is_latin(name: &str) -> bool {
    normalize(name).chars().any(|c| c.is_ascii_alphabetic())
}

/// Who is heard with each artist. ListenBrainz cuts its lists short, the more
/// so the better known the artist, so a pair counts for both when either
/// names the other; and since everybody hears the famous, how often a pair is
/// heard is weighed against how much the other is heard at all.
fn together(near: &HashMap<String, Vec<Neighbour>>, places: &HashMap<String, usize>) -> Vec<Vec<(usize, u32)>> {
    let mut pairs: Vec<HashMap<usize, u32>> = vec![HashMap::new(); places.len()];
    for (id, list) in near {
        let Some(one) = places.get(id) else { continue };
        for Neighbour(other, heard) in list {
            let Some(other) = places.get(other) else { continue };
            for (a, b) in [(one, other), (other, one)] {
                let known = pairs[*a].entry(*b).or_default();
                *known = (*known).max(*heard);
            }
        }
    }
    let total: Vec<f64> = pairs.iter().map(|list| list.values().map(|heard| f64::from(*heard)).sum()).collect();
    pairs
        .iter()
        .map(|list| {
            let mut close: Vec<(usize, f64)> = list.iter().map(|(other, heard)| (*other, f64::from(*heard) / total[*other].sqrt())).collect();
            close.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.cmp(&b.0)));
            close.truncate(NEAR);
            let best = close.first().map_or(1.0, |(_, how)| *how);
            close.into_iter().map(|(other, how)| (other, (99.0 * how / best).round().max(1.0) as u32)).collect()
        })
        .collect()
}

/// The pages that won a prize.
pub fn winners(state: &State) -> Result<HashSet<String>> {
    Ok(crate::gather::winners(state)?.into_values().flatten().collect())
}

/// Every prize with its albums in the catalogue, the newest first.
fn prizes(state: &State, albums: &[(Whole, f64)]) -> Result<Vec<Prize>> {
    let places: HashMap<&str, usize> = albums.iter().enumerate().map(|(place, (album, _))| (album.page.as_str(), place)).collect();
    let mut won = crate::gather::winners(state)?;
    let mut found = Vec::new();
    for prize in PRIZES {
        let mut mine: Vec<usize> = won.remove(prize.key).unwrap_or_default().iter().filter_map(|title| places.get(title.as_str()).copied()).collect();
        mine.sort_by(|a, b| albums[*b].0.date.cmp(&albums[*a].0.date).then(a.cmp(b)));
        mine.dedup();
        if mine.len() >= 4 {
            found.push(Prize { key: prize.key.into(), title: prize.title.into(), family: prize.family, albums: mine });
        }
    }
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pair_counts_for_both_and_the_famous_count_for_less() {
        let places: HashMap<String, usize> = ["small", "kin", "famous", "crowd"].iter().enumerate().map(|(place, id)| (id.to_string(), place)).collect();
        let near = HashMap::from([
            ("small".to_string(), vec![Neighbour("famous".into(), 120), Neighbour("kin".into(), 100), Neighbour("stranger".into(), 999)]),
            ("crowd".to_string(), vec![Neighbour("famous".into(), 9_000)]),
        ]);
        let found = together(&near, &places);
        assert_eq!(found[0].iter().map(|(other, _)| *other).collect::<Vec<_>>(), [1, 2]);
        assert_eq!(found[1], [(0, 99)]);
        assert_eq!(found[2].len(), 2);
    }

    #[test]
    fn what_an_artist_mostly_makes_stands_in_for_a_genre_nobody_named() {
        let record = |artist: usize, genres: &[usize]| Album { artists: vec![artist], genres: genres.to_vec(), ..Album::default() };
        let catalog = Catalog {
            albums: vec![record(0, &[4, 1]), record(0, &[4]), record(0, &[2, 4, 1]), record(0, &[]), record(1, &[3]), record(1, &[])],
            ..Catalog::default()
        };
        let usual = usual_genres(&catalog);
        assert_eq!(usual[&0], [4, 1]);
        assert!(!usual.contains_key(&1));
    }

    #[test]
    fn an_artist_goes_by_the_name_of_their_article_where_they_sign_with_it() {
        let told = |name: &str, page: Option<&str>, signed: &[&str]| {
            let (name, also) = naming(name, None, page, signed);
            (name, also.join(", "))
        };
        assert_eq!(told("Ye", Some("Kanye West"), &["Kanye West", "Ye"]), ("Kanye West".into(), "Ye".into()));
        assert_eq!(told("JA\u{178}-Z", Some("Jay-Z"), &["Jay-Z", "JAY-Z"]), ("Jay-Z".into(), "".into()));
        assert_eq!(told("The Chicks", Some("The Chicks"), &["Dixie Chicks", "The Chicks"]), ("The Chicks".into(), "Dixie Chicks".into()));
        assert_eq!(told("2Pac", Some("Tupac Shakur"), &["2Pac", "Tupac"]), ("2Pac".into(), "Tupac, Tupac Shakur".into()));
        assert_eq!(told("Too $hort", Some("Too Short"), &["Too $hort", "Too Short"]), ("Too $hort".into(), "".into()));
        assert_eq!(told("Radiohead", None, &[]), ("Radiohead".into(), "".into()));
        assert_eq!(naming("\u{690e}\u{540d}\u{6797}\u{6a8e}", Some("Ringo Sheena"), None, &["\u{690e}\u{540d}\u{6797}\u{6a8e}"]), ("Ringo Sheena".into(), vec!["\u{690e}\u{540d}\u{6797}\u{6a8e}".into()]));
    }

    #[test]
    fn a_name_in_other_letters_is_told() {
        assert!(is_latin("Björk"));
        assert!(is_latin("Μ-Ziq"));
        assert!(!is_latin("椎名林檎"));
        assert!(!is_latin("!!!"));
    }
}
