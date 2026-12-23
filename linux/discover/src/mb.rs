//! Reads MusicBrainz's core data dump (CC0) as its tables come out of the
//! archive: which release groups the wanted ones are, who they are by, when
//! they came out, what is on them, and the store pages of their releases.
//!
//! Each table is one file of tab-separated rows as PostgreSQL's COPY writes
//! them, read once from front to back. Columns are counted from zero in the
//! order of MusicBrainz's `CreateTables.sql`.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::Path;

use flaccy_shared::discover::details::{Song, StorePage};
use serde::{Deserialize, Serialize};

use crate::stores;

/// An album as MusicBrainz has it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct MbAlbum {
    pub group: String,
    pub title: String,
    pub credit: String,
    pub artists: Vec<MbArtist>,
    pub date: String,
    /// "ep", or "album".
    pub primary: String,
    /// "live", "compilation", "soundtrack" and the like.
    pub secondary: Vec<String>,
    pub editions: u32,
    pub barcodes: Vec<String>,
    /// The album's ids in Apple's stores.
    pub apple: Vec<u64>,
    pub stores: Vec<StorePage>,
    pub label: String,
    pub songs: Vec<Song>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MbArtist {
    pub id: String,
    pub name: String,
}

const VARIOUS_ARTISTS: &str = "89ad4ac3-39f7-470e-963a-56509c546377";
const NO_LABEL: &str = "157afde4-4bf5-4039-8ad2-5a15acc85176";
/// The most songs an album's page lists.
const MOST_SONGS: u32 = 120;

/// One row of a table.
pub struct Row<'a> {
    fields: Vec<&'a [u8]>,
}

impl Row<'_> {
    fn number(&self, column: usize) -> Option<u32> {
        let field = self.fields.get(column)?;
        if field.is_empty() || !field.iter().all(u8::is_ascii_digit) {
            return None;
        }
        field.iter().try_fold(0u32, |n, digit| n.checked_mul(10)?.checked_add(u32::from(digit - b'0')))
    }

    fn text(&self, column: usize) -> String {
        self.fields.get(column).filter(|field| **field != b"\\N").map(|field| unescaped(field)).unwrap_or_default()
    }

    fn raw(&self, column: usize) -> &[u8] {
        self.fields.get(column).copied().filter(|field| *field != b"\\N").unwrap_or_default()
    }
}

fn unescaped(field: &[u8]) -> String {
    let text = String::from_utf8_lossy(field);
    if !text.contains('\\') {
        return text.into_owned();
    }
    let mut out = String::with_capacity(text.len());
    let mut characters = text.chars();
    while let Some(c) = characters.next() {
        match c {
            '\\' => match characters.next() {
                Some('t' | 'n' | 'r') => out.push(' '),
                Some(other) => out.push(other),
                None => {}
            },
            c => out.push(c),
        }
    }
    out
}

/// Calls `visit` with every row of a table.
fn each(folder: &Path, table: &str, mut visit: impl FnMut(&Row)) -> Result<(), String> {
    let path = folder.join(table);
    let file = File::open(&path).map_err(|error| format!("{}: {error}", path.display()))?;
    let mut reader = BufReader::with_capacity(1 << 22, file);
    let mut line = Vec::with_capacity(1 << 10);
    loop {
        line.clear();
        if reader.read_until(b'\n', &mut line).map_err(|error| format!("{table}: {error}"))? == 0 {
            return Ok(());
        }
        let end = line.len() - usize::from(line.last() == Some(&b'\n'));
        visit(&Row { fields: line[..end].split(|byte| *byte == b'\t').collect() });
    }
}

#[derive(Default)]
struct Group {
    gid: String,
    title: String,
    credit: u32,
    primary: u32,
    secondary: Vec<u32>,
    releases: Vec<u32>,
    items: Vec<u64>,
    discogs: Option<String>,
}

#[derive(Default, Clone)]
struct Release {
    official: bool,
    barcode: String,
    date: (u32, u32, u32),
    label: u32,
    media: Vec<Medium>,
    urls: Vec<u32>,
}

#[derive(Default, Clone)]
struct Medium {
    id: u32,
    place: u32,
    format: u32,
    songs: u32,
}

/// Reads the dump for every wanted release group, by its MusicBrainz id to the
/// Wikidata items that name it. Singles and broadcasts among them are dropped.
pub fn albums(folder: &Path, wanted: &HashMap<String, Vec<u64>>, mut say: impl FnMut(&str)) -> Result<Vec<(u64, MbAlbum)>, String> {
    let mut merged: HashMap<u32, Vec<u64>> = HashMap::new();
    each(folder, "release_group_gid_redirect", |row| {
        if let (Some(items), Some(id)) = (wanted.get(std::str::from_utf8(row.raw(0)).unwrap_or_default()), row.number(1)) {
            merged.entry(id).or_default().extend(items);
        }
    })?;
    let mut groups: HashMap<u32, Group> = HashMap::new();
    each(folder, "release_group", |row| {
        let Some(id) = row.number(0) else { return };
        let gid = std::str::from_utf8(row.raw(1)).unwrap_or_default();
        let mut items = wanted.get(gid).cloned().unwrap_or_default();
        items.extend(merged.get(&id).into_iter().flatten());
        let primary = row.number(4).unwrap_or(0);
        if items.is_empty() || !matches!(primary, 1 | 3) {
            return;
        }
        groups.insert(id, Group { gid: gid.into(), title: row.text(2), credit: row.number(3).unwrap_or(0), primary, items, ..Group::default() });
    })?;
    say(&format!("{} albums among the wanted release groups", groups.len()));
    each(folder, "release_group_secondary_type_join", |row| {
        if let (Some(group), Some(kind)) = (row.number(0).and_then(|id| groups.get_mut(&id)), row.number(1)) {
            group.secondary.push(kind);
        }
    })?;

    let mut releases = releases(folder, &mut groups)?;
    say(&format!("{} releases of them", releases.len()));
    let labels = labels(folder, &mut releases)?;
    media(folder, &mut releases)?;
    let chosen: HashMap<u32, u32> = groups.iter().filter_map(|(id, group)| Some((*id, representative(group, &releases)?))).collect();
    let songs = songs(folder, &chosen, &releases)?;
    say(&format!("track lists of {} releases", songs.len()));
    let addresses = addresses(folder, &mut groups, &mut releases)?;
    say(&format!("{} store pages", addresses.len()));
    let credits = credits(folder, &groups)?;

    let mut out = Vec::new();
    for (id, group) in &groups {
        let album = assembled(group, chosen.get(id).and_then(|release| songs.get(release)), &releases, &labels, &addresses, &credits);
        out.extend(group.items.iter().map(|item| (*item, album.clone())));
    }
    out.sort_by_key(|(item, _)| *item);
    Ok(out)
}

fn releases(folder: &Path, groups: &mut HashMap<u32, Group>) -> Result<HashMap<u32, Release>, String> {
    let mut releases: HashMap<u32, Release> = HashMap::new();
    each(folder, "release", |row| {
        let (Some(id), Some(group)) = (row.number(0), row.number(4)) else { return };
        let Some(owner) = groups.get_mut(&group) else { return };
        let status = row.number(5).unwrap_or(1);
        if !matches!(status, 1 | 2) {
            return;
        }
        owner.releases.push(id);
        releases.insert(id, Release { official: status == 1, barcode: row.text(9), ..Release::default() });
    })?;
    for (table, first) in [("release_country", 2), ("release_unknown_country", 1)] {
        each(folder, table, |row| {
            let Some(release) = row.number(0).and_then(|id| releases.get_mut(&id)) else { return };
            let date = (row.number(first).unwrap_or(0), row.number(first + 1).unwrap_or(0), row.number(first + 2).unwrap_or(0));
            if date.0 > 0 && (release.date.0 == 0 || comparable(date) < comparable(release.date)) {
                release.date = date;
            }
        })?;
    }
    Ok(releases)
}

/// A date for comparing, a missing month or day counted as the last, so a full
/// date in the same year comes before a bare year.
fn comparable((year, month, day): (u32, u32, u32)) -> (u32, u32, u32) {
    (year, if month == 0 { 13 } else { month }, if day == 0 { 32 } else { day })
}

fn labels(folder: &Path, releases: &mut HashMap<u32, Release>) -> Result<HashMap<u32, String>, String> {
    let mut used = HashSet::new();
    each(folder, "release_label", |row| {
        if let (Some(release), Some(label)) = (row.number(1).and_then(|id| releases.get_mut(&id)), row.number(2)) {
            if release.label == 0 {
                release.label = label;
                used.insert(label);
            }
        }
    })?;
    let mut names = HashMap::new();
    each(folder, "label", |row| {
        if let Some(id) = row.number(0).filter(|id| used.contains(id)) {
            if row.raw(1) != NO_LABEL.as_bytes() {
                names.insert(id, row.text(2));
            }
        }
    })?;
    Ok(names)
}

fn media(folder: &Path, releases: &mut HashMap<u32, Release>) -> Result<(), String> {
    each(folder, "medium", |row| {
        let Some(release) = row.number(1).and_then(|id| releases.get_mut(&id)) else { return };
        let Some(id) = row.number(0) else { return };
        release.media.push(Medium { id, place: row.number(2).unwrap_or(1), format: row.number(3).unwrap_or(0), songs: row.number(7).unwrap_or(0) });
    })?;
    releases.values_mut().for_each(|release| release.media.sort_by_key(|medium| medium.place));
    Ok(())
}

/// The release whose track list stands for the album: of the official ones of
/// its first two years with the number of songs most of them have, the
/// earliest, so an anniversary's extra discs never stand for it. A release
/// with a film or a disc of data in it, by MusicBrainz's `medium_format` ids,
/// is left out.
fn representative(group: &Group, releases: &HashMap<u32, Release>) -> Option<u32> {
    const VIDEO: &[u32] = &[2, 5, 17, 19, 20, 21, 22, 23, 24, 28, 41, 43, 59, 60, 66, 69, 71, 72, 79, 80, 92, 93, 94, 130, 131, 166, 167, 169, 171, 209];
    let mut candidates: Vec<(u32, u32, &Release)> = group
        .releases
        .iter()
        .filter_map(|id| releases.get(id).map(|release| (*id, release)))
        .filter(|(_, release)| !release.media.is_empty() && !release.media.iter().any(|medium| VIDEO.contains(&medium.format)))
        .map(|(id, release)| (id, release.media.iter().map(|medium| medium.songs).sum(), release))
        .filter(|(_, songs, _)| *songs > 0)
        .collect();
    if candidates.iter().any(|(_, _, release)| release.official) {
        candidates.retain(|(_, _, release)| release.official);
    }
    if let Some(first) = candidates.iter().map(|(_, _, release)| release.date.0).filter(|year| *year > 0).min() {
        candidates.retain(|(_, _, release)| (first..=first + 1).contains(&release.date.0));
    }
    let mut tally: BTreeMap<u32, usize> = BTreeMap::new();
    candidates.iter().for_each(|(_, songs, _)| *tally.entry(*songs).or_default() += 1);
    let most = tally.values().copied().max()?;
    let usual = *tally.iter().find(|(_, count)| **count == most)?.0;
    candidates
        .into_iter()
        .filter(|(_, songs, _)| *songs == usual)
        .min_by_key(|(id, _, release)| (release.date.0 == 0, comparable(release.date), release.media.len(), *id))
        .map(|(id, _, _)| id)
}

/// The songs of each chosen release, numbered by disc when it has several.
fn songs(folder: &Path, chosen: &HashMap<u32, u32>, releases: &HashMap<u32, Release>) -> Result<HashMap<u32, Vec<Song>>, String> {
    let mut places: HashMap<u32, (u32, u32)> = HashMap::new();
    for release in chosen.values() {
        let media = &releases[release].media;
        for medium in media {
            places.insert(medium.id, (*release, if media.len() > 1 { medium.place } else { 0 }));
        }
    }
    let mut songs: HashMap<u32, Vec<Song>> = HashMap::new();
    each(folder, "track", |row| {
        let Some((release, disc)) = row.number(3).and_then(|medium| places.get(&medium)) else { return };
        let number = row.number(4).unwrap_or(0);
        if number == 0 || number > MOST_SONGS || row.raw(11) == b"t" {
            return;
        }
        let seconds = row.number(8).map_or(0, |ms| (ms + 500) / 1000);
        songs.entry(*release).or_default().push(Song { disc: *disc, number, title: row.text(6), seconds, ..Song::default() });
    })?;
    songs.values_mut().for_each(|songs| {
        songs.sort_by_key(|song| (song.disc, song.number));
        songs.truncate(MOST_SONGS as usize);
    });
    Ok(songs)
}

/// The addresses the releases and the groups are linked to, by url id.
fn addresses(folder: &Path, groups: &mut HashMap<u32, Group>, releases: &mut HashMap<u32, Release>) -> Result<HashMap<u32, String>, String> {
    let mut used: HashSet<u32> = HashSet::new();
    each(folder, "l_release_url", |row| {
        if let (Some(release), Some(url)) = (row.number(2).and_then(|id| releases.get_mut(&id)), row.number(3)) {
            release.urls.push(url);
            used.insert(url);
        }
    })?;
    let mut masters: HashMap<u32, Vec<u32>> = HashMap::new();
    each(folder, "l_release_group_url", |row| {
        if let (Some(group), Some(url)) = (row.number(2).filter(|id| groups.contains_key(id)), row.number(3)) {
            masters.entry(url).or_default().push(group);
        }
    })?;
    let mut addresses = HashMap::new();
    each(folder, "url", |row| {
        let Some(id) = row.number(0) else { return };
        if let Some(owners) = masters.get(&id) {
            let url = row.text(2);
            if url.contains("discogs.com/master/") {
                for owner in owners {
                    if let Some(group) = groups.get_mut(owner) {
                        group.discogs = Some(url.clone());
                    }
                }
            }
        }
        if used.contains(&id) {
            let url = row.text(2);
            if stores::apple_album(&url).is_some() || stores::of(&url).is_some() {
                addresses.insert(id, url);
            }
        }
    })?;
    Ok(addresses)
}

struct Credits {
    text: HashMap<u32, String>,
    artists: HashMap<u32, Vec<MbArtist>>,
}

fn credits(folder: &Path, groups: &HashMap<u32, Group>) -> Result<Credits, String> {
    let used: HashSet<u32> = groups.values().map(|group| group.credit).collect();
    let mut text: HashMap<u32, String> = HashMap::new();
    each(folder, "artist_credit", |row| {
        if let Some(id) = row.number(0).filter(|id| used.contains(id)) {
            text.insert(id, row.text(1));
        }
    })?;
    let mut parts: HashMap<u32, Vec<(u32, u32)>> = HashMap::new();
    let mut people: HashMap<u32, MbArtist> = HashMap::new();
    each(folder, "artist_credit_name", |row| {
        if let (Some(credit), Some(artist)) = (row.number(0).filter(|id| used.contains(id)), row.number(2)) {
            parts.entry(credit).or_default().push((row.number(1).unwrap_or(0), artist));
            people.entry(artist).or_default();
        }
    })?;
    each(folder, "artist", |row| {
        if let Some(artist) = row.number(0).and_then(|id| people.get_mut(&id)) {
            *artist = MbArtist { id: row.text(1), name: row.text(2) };
        }
    })?;
    let artists = parts
        .into_iter()
        .map(|(credit, mut list)| {
            list.sort_unstable();
            (credit, list.into_iter().filter_map(|(_, id)| people.get(&id).cloned()).filter(|artist| artist.id != VARIOUS_ARTISTS).collect())
        })
        .collect();
    Ok(Credits { text, artists })
}

fn assembled(
    group: &Group,
    songs: Option<&Vec<Song>>,
    releases: &HashMap<u32, Release>,
    labels: &HashMap<u32, String>,
    addresses: &HashMap<u32, String>,
    credits: &Credits,
) -> MbAlbum {
    let mut mine: Vec<&Release> = group.releases.iter().filter_map(|id| releases.get(id)).collect();
    mine.sort_by_key(|release| (!release.official, release.date.0 == 0, comparable(release.date)));
    let first = mine.iter().find(|release| release.date.0 > 0);
    let mut album = MbAlbum {
        group: group.gid.clone(),
        title: group.title.clone(),
        credit: credits.text.get(&group.credit).cloned().unwrap_or_default(),
        artists: credits.artists.get(&group.credit).cloned().unwrap_or_default(),
        date: first.map(|release| dashed(release.date)).unwrap_or_default(),
        primary: if group.primary == 3 { "ep".into() } else { "album".into() },
        secondary: group.secondary.iter().filter_map(|kind| secondary_name(*kind)).map(str::to_string).collect(),
        editions: mine.iter().filter(|release| release.official).count() as u32,
        label: mine.iter().find_map(|release| labels.get(&release.label)).cloned().unwrap_or_default(),
        songs: songs.cloned().unwrap_or_default(),
        ..MbAlbum::default()
    };
    for release in &mine {
        if (8..=14).contains(&release.barcode.len()) && release.barcode.bytes().all(|b| b.is_ascii_digit()) && !album.barcodes.contains(&release.barcode) {
            album.barcodes.push(release.barcode.clone());
        }
        for url in release.urls.iter().filter_map(|id| addresses.get(id)) {
            if let Some(id) = stores::apple_album(url) {
                if !album.apple.contains(&id) {
                    album.apple.push(id);
                }
            } else if let Some(store) = stores::of(url) {
                if !album.stores.iter().any(|known| known.store == store) {
                    album.stores.push(StorePage { store: store.into(), url: stores::tidy(url) });
                }
            }
        }
    }
    album.barcodes.truncate(12);
    album.apple.truncate(8);
    if let Some(master) = &group.discogs {
        album.stores.push(StorePage { store: "discogs".into(), url: master.clone() });
    }
    album
}

fn dashed((year, month, day): (u32, u32, u32)) -> String {
    match (month, day) {
        (0, _) => year.to_string(),
        (month, 0) => format!("{year}-{month:02}"),
        (month, day) => format!("{year}-{month:02}-{day:02}"),
    }
}

fn secondary_name(kind: u32) -> Option<&'static str> {
    Some(match kind {
        1 => "compilation",
        2 => "soundtrack",
        3 => "spoken",
        4 => "interview",
        5 => "audiobook",
        6 => "live",
        7 => "remix",
        8 => "djmix",
        9 => "mixtape",
        10 => "demo",
        11 => "drama",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(folder: &Path, table: &str, rows: &[&str]) {
        std::fs::write(folder.join(table), rows.iter().map(|row| row.replace(' ', "\t").replace('~', " ") + "\n").collect::<String>()).unwrap();
    }

    #[test]
    fn a_dump_gives_an_album_its_first_date_its_usual_songs_and_its_stores() {
        let folder = std::env::temp_dir().join(format!("flaccy-discover-mb-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        write(&folder, "release_group_gid_redirect", &["old-gid 1 x"]);
        write(&folder, "release_group", &["1 gid-1 In~Rainbows 7 1 \\N 0 x", "2 gid-2 A~Single 7 2 \\N 0 x", "3 gid-3 Other 7 1 \\N 0 x"]);
        write(&folder, "release_group_secondary_type_join", &["1 6 x"]);
        write(&folder, "release", &[
            "10 r In~Rainbows 7 1 1 1 1 1 634904032463 \\N 0 0 x",
            "11 r In~Rainbows 7 1 1 1 1 1 \\N \\N 0 0 x",
            "12 r In~Rainbows~Disc 7 1 1 1 1 1 1 \\N 0 0 x",
            "13 r Bootleg 7 1 3 1 1 1 2 \\N 0 0 x",
        ]);
        write(&folder, "release_country", &["10 1 2007 12 31", "12 1 2007 \\N \\N"]);
        write(&folder, "release_unknown_country", &["11 2007 10 10"]);
        write(&folder, "release_label", &["1 10 5 x x"]);
        write(&folder, "label", &["5 label-gid XL~Recordings"]);
        write(&folder, "medium", &["100 10 1 1 \\N 0 x 2 g", "101 11 1 12 \\N 0 x 2 g", "102 12 1 1 \\N 0 x 1 g", "103 12 2 1 \\N 0 x 1 g"]);
        write(&folder, "track", &[
            "1 g 1 101 2 2 Bodysnatchers 7 242000 0 x f",
            "2 g 1 101 1 1 15~Step 7 237499 0 x f",
            "3 g 1 100 1 1 Wrong 7 1000 0 x f",
        ]);
        write(&folder, "l_release_url", &["1 1 10 900 0 x 0 \\N \\N", "2 1 11 901 0 x 0 \\N \\N", "3 1 11 902 0 x 0 \\N \\N"]);
        write(&folder, "l_release_group_url", &["1 1 1 903 0 x 0 \\N \\N"]);
        write(&folder, "url", &[
            "900 g https://www.qobuz.com/us-en/album/in-rainbows-radiohead/0634904032432 0 x",
            "901 g https://radiohead.bandcamp.com/album/in-rainbows 0 x",
            "902 g https://music.apple.com/us/album/1109714933 0 x",
            "903 g https://www.discogs.com/master/21501 0 x",
        ]);
        write(&folder, "artist_credit", &["7 Radiohead 1 9 x 0 g"]);
        write(&folder, "artist_credit_name", &["7 0 70 Radiohead ~"]);
        write(&folder, "artist", &["70 artist-gid Radiohead Radiohead"]);
        let wanted = HashMap::from([("old-gid".to_string(), vec![42]), ("gid-2".to_string(), vec![43])]);
        let found = albums(&folder, &wanted, |_| {}).unwrap();
        std::fs::remove_dir_all(&folder).unwrap();
        assert_eq!(found.len(), 1);
        let (item, album) = &found[0];
        assert_eq!((*item, album.group.as_str(), album.credit.as_str(), album.date.as_str()), (42, "gid-1", "Radiohead", "2007-10-10"));
        assert_eq!((album.editions, album.label.as_str(), album.secondary.as_slice()), (3, "XL Recordings", &["live".to_string()][..]));
        assert_eq!(album.songs.iter().map(|song| (song.disc, song.number, song.title.as_str(), song.seconds)).collect::<Vec<_>>(), [(0, 1, "15 Step", 237), (0, 2, "Bodysnatchers", 242)]);
        assert_eq!(album.apple, [1109714933]);
        assert_eq!(album.stores.iter().map(|page| page.store.as_str()).collect::<Vec<_>>(), ["bandcamp", "qobuz", "discogs"]);
        assert_eq!(album.barcodes, ["634904032463"]);
    }

    #[test]
    fn copy_escapes_are_read_back() {
        assert_eq!(unescaped(br"AC\\DC\tLive"), r"AC\DC Live");
    }
}
