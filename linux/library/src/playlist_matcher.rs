//! Finds the songs of a playlist another player wrote in this library, where
//! they lie elsewhere, may be in another format and may be spelled another way.
//!
//! A song is looked for by its place first: a file of the same name below the
//! same folder. Then by its name: the artist and title that its label gives, in
//! either order because iTunes writes the title first, or that its file and
//! folders give. Last by its file name or title alone, where nothing says it is
//! another's. A song none of them settles is left out and reported, because a
//! wrong song in somebody's playlist is worse than a gap they are told of.
//!
//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Playlists/PlaylistMatcher.swift`;
//! both halves replay `Fixtures/playlist-file-golden.json`.

use std::cmp::Reverse;
use std::collections::HashMap;

use flaccy_shared::playlist_file::{decoded, without_extension, Entry};
use flaccy_shared::smart_playlist;
use icu_normalizer::ComposingNormalizerBorrowed;

use crate::catalog_match::{is_same_artist, is_somebody, Agreement, ArtistMatch, Shelf, TitleMatch};

#[derive(Clone, Copy, Debug, Default)]
pub struct Song<'a> {
    /// The file's path below the library folder, or `None` for a song that has
    /// none, as on a server.
    pub path: Option<&'a str>,
    pub title: &'a str,
    pub artist: &'a str,
    pub album: &'a str,
    pub seconds: f64,
}

/// Two rips or masters of a recording are this many seconds apart at most. A
/// live version or an edit seldom is.
const SAME_RECORDING: i64 = 10;
/// What two players may make of one file's length.
const SAME_FILE: i64 = 3;

#[derive(Debug)]
pub struct PlaylistMatcher<'a> {
    songs: Vec<Song<'a>>,
    places: Vec<Option<Place>>,
    artists: Vec<String>,
    by_stem: HashMap<String, Vec<usize>>,
    by_title: HashMap<String, Vec<usize>>,
    /// Made for the first song whose artist and title are not in the library
    /// letter for letter.
    shelf: Option<Shelf<'a>>,
}

/// A title and the artist it may be by.
type Credit = (String, String);

impl<'a> PlaylistMatcher<'a> {
    pub fn new(songs: Vec<Song<'a>>) -> Self {
        let places: Vec<Option<Place>> = songs.iter().map(|song| song.path.and_then(Place::new)).collect();
        let mut by_stem: HashMap<String, Vec<usize>> = HashMap::new();
        let mut by_title: HashMap<String, Vec<usize>> = HashMap::new();
        for (index, song) in songs.iter().enumerate() {
            if let Some(place) = &places[index] {
                by_stem.entry(place.stem.clone()).or_default().push(index);
            }
            by_title.entry(fold(song.title)).or_default().push(index);
        }
        let artists = songs.iter().map(|song| fold(song.artist)).collect();
        Self { songs, places, artists, by_stem, by_title, shelf: None }
    }

    /// For each of `entries`, the index of its song in the list this was made
    /// with, or `None` for one the library lacks.
    pub fn songs(&mut self, entries: &[Entry]) -> Vec<Option<usize>> {
        entries.iter().map(|entry| self.song(entry)).collect()
    }

    fn song(&mut self, entry: &Entry) -> Option<usize> {
        let readings = Place::readings(&entry.path);
        let place = readings.last();
        readings
            .iter()
            .find_map(|place| self.song_at(place, entry))
            .or_else(|| self.song_named_by(entry, place))
            .or_else(|| self.song_alone(entry, place))
    }

    /// The song whose file has the same name, in any format, below the same
    /// folder. One folder in common is only enough when neither the label nor the
    /// length speaks against it: every band has a "Greatest Hits" with a
    /// "01.mp3", and two songs that fit one of those as well are no answer.
    fn song_at(&self, place: &Place, entry: &Entry) -> Option<usize> {
        let mut best = None;
        let mut is_tied = false;
        for &index in self.by_stem.get(&place.stem).into_iter().flatten() {
            let Some(own) = &self.places[index] else { continue };
            let shared = place.shared_folders(own);
            if shared == 0 || (shared == 1 && !self.is_plausible(index, entry)) {
                continue;
            }
            let rank = (Reverse(shared), own.name != place.name, self.gap(entry, index).unwrap_or(i64::MAX));
            match best {
                Some((kept, song)) if rank >= kept => is_tied |= rank == kept && !self.is_same_song(index, song),
                _ => {
                    best = Some((rank, index));
                    is_tied = false;
                }
            }
        }
        best.filter(|_| !is_tied).map(|(_, index)| index)
    }

    fn is_same_song(&self, index: usize, other: usize) -> bool {
        let (song, other) = (&self.songs[index], &self.songs[other]);
        fold(song.title) == fold(other.title) && is_same_artist(song.artist, other.artist)
    }

    /// The song by the artist and title the label gives or, when it gives none
    /// the library has, by the ones its file and folders do. A file name that
    /// leaves out the performance the label names is no help: it may be any of
    /// several.
    fn song_named_by(&mut self, entry: &Entry, place: Option<&Place>) -> Option<usize> {
        let labelled = entry.label.as_deref().map(credits).unwrap_or_default();
        self.song_credited_as(&labelled, entry, place).or_else(|| {
            let said = entry.label.as_deref().map(performances).unwrap_or_default();
            let mut filed = place.map(Place::credits).unwrap_or_default();
            filed.retain(|(title, _)| said.is_empty() || performances(title) == said);
            self.song_credited_as(&filed, entry, place)
        })
    }

    /// The song that fits any of `credits` best: one on the album the path names,
    /// then one as long as the list says, then the one spelled most alike. A song
    /// spelled the same is looked for first and only passed over for its length.
    fn song_credited_as(&mut self, credits: &[Credit], entry: &Entry, place: Option<&Place>) -> Option<usize> {
        for credit in credits {
            let songs = self.songs_spelled_as(credit).into_iter();
            if let Some((fit, index)) = songs.map(|index| (self.fit(index, entry, place), index)).min() {
                if fit.0 == Album::Named || fit.1 != Length::Another {
                    return Some(index);
                }
            }
        }
        let mut best = None;
        for (title, artist) in credits {
            let performance = performances(title);
            let songs = &self.songs;
            let shelf = self.shelf.get_or_insert_with(|| Shelf::new(songs.iter().map(|song| (song.title, song.artist))));
            for (index, agreement) in shelf.songs(title, artist) {
                let gap = self.gap(entry, index);
                if !is_meant(agreement, gap) || performances(self.songs[index].title) != performance {
                    continue;
                }
                let rank = (self.fit(index, entry, place), Reverse(agreement), gap.unwrap_or(i64::MAX), index);
                if best.is_none_or(|kept| rank < kept) {
                    best = Some(rank);
                }
            }
        }
        best.map(|(.., index)| index)
    }

    /// The songs whose artist and title are those of the credit, capitals and
    /// accents aside. The name that stands in for a missing one is nobody's.
    fn songs_spelled_as(&self, (title, artist): &Credit) -> Vec<usize> {
        let artist = fold(artist);
        if artist.is_empty() || artist.starts_with("unknown") {
            return Vec::new();
        }
        let titled = self.by_title.get(&fold(title)).into_iter().flatten();
        titled.copied().filter(|&index| self.artists[index] == artist).collect()
    }

    /// How well the song at `index` fits what the list says beside its name, the
    /// best the lowest.
    fn fit(&self, index: usize, entry: &Entry, place: Option<&Place>) -> (Album, Length) {
        let is_on_album = place.is_some_and(|place| place.names_album(self.songs[index].album));
        let length = match self.gap(entry, index) {
            Some(0..=SAME_FILE) => Length::Same,
            None | Some(0..=SAME_RECORDING) => Length::Near,
            _ => Length::Another,
        };
        (if is_on_album { Album::Named } else { Album::Unnamed }, length)
    }

    /// The song with this file name where one of the two lies in no folder, or
    /// with this title at this length where nobody says whose it is. Two songs
    /// that fit as well are no answer.
    fn song_alone(&self, entry: &Entry, place: Option<&Place>) -> Option<usize> {
        if let [namesake] = place.map(|place| self.loose(place, entry)).unwrap_or_default()[..] {
            return Some(namesake);
        }
        let titles = match &entry.label {
            Some(label) => unclaimed_titles(label),
            None => place.map(Place::titles).unwrap_or_default(),
        };
        for title in titles {
            let alike: Vec<(i64, usize)> = self
                .by_title
                .get(&fold(&title))
                .into_iter()
                .flatten()
                .filter_map(|&index| Some((self.gap(entry, index).filter(|gap| *gap <= SAME_FILE)?, index)))
                .collect();
            let Some(&(_, first)) = alike.first() else { continue };
            let is_one = alike.iter().all(|&(_, index)| is_same_artist(self.songs[index].artist, self.songs[first].artist));
            return alike.into_iter().min().filter(|_| is_one).map(|(_, index)| index);
        }
        None
    }

    /// The songs with the name `place` ends in, where the list or the library
    /// says nothing of folders. When the library keeps the file loose, or its name
    /// is only a number, it has to carry its title in its name or be as long, since
    /// "01.mp3" may be anybody's.
    fn loose(&self, place: &Place, entry: &Entry) -> Vec<usize> {
        let is_bare = place.folders.is_empty();
        let is_worded = place.stem.contains(char::is_alphabetic);
        let is_loose = |index: usize, own: &Place| {
            let title = fold(self.songs[index].title);
            let is_named = title.chars().nth(1).is_some() && place.stem.contains(&title);
            let is_as_long = self.gap(entry, index).is_some_and(|gap| gap <= SAME_FILE);
            (is_bare && is_worded) || ((is_bare || own.folders.is_empty()) && (is_named || is_as_long))
        };
        let alike: Vec<(usize, &Place)> = self
            .by_stem
            .get(&place.stem)
            .into_iter()
            .flatten()
            .filter_map(|&index| Some((index, self.places[index].as_ref()?)))
            .filter(|&(index, own)| self.is_plausible(index, entry) && is_loose(index, own))
            .collect();
        let has_same = alike.iter().any(|(_, own)| own.name == place.name);
        alike.into_iter().filter(|(_, own)| !has_same || own.name == place.name).map(|(index, _)| index).collect()
    }

    /// Whether nothing the list says speaks against the song at `index`. The same
    /// length speaks for it, whatever its label is. Short of that the label must
    /// not give it to somebody else and, where a length is missing, must name it.
    fn is_plausible(&self, index: usize, entry: &Entry) -> bool {
        let label = entry.label.as_deref();
        match self.gap(entry, index) {
            Some(0..=SAME_FILE) => true,
            Some(gap) => gap <= SAME_RECORDING && !label.is_some_and(|label| self.is_anothers(index, label)),
            None => label.is_none_or(|label| {
                fold(label).contains(&fold(self.songs[index].title)) && !self.is_anothers(index, label)
            }),
        }
    }

    /// Whether `label` says that somebody else plays the title of the song at
    /// `index`.
    fn is_anothers(&self, index: usize, label: &str) -> bool {
        let own = &self.songs[index];
        let title = fold(own.title);
        let mut credits = credits(label);
        credits.retain(|(named, _)| fold(named) == title);
        let is_another = |artist: &str| is_somebody(artist) && !is_same_artist(artist, own.artist);
        is_somebody(own.artist) && !credits.is_empty() && credits.iter().all(|(_, artist)| is_another(artist))
    }

    /// How many seconds the list and the library are apart on the length of the
    /// song at `index`, where both know it.
    fn gap(&self, entry: &Entry, index: usize) -> Option<i64> {
        let seconds = self.songs[index].seconds;
        let listed = entry.seconds.filter(|_| (1.0..1e9).contains(&seconds))?;
        Some((listed - seconds.round() as i64).abs())
    }
}

/// `text` as names are compared here: folded, and before that written with whole
/// letters, since a Mac writes the "й" of a file's name as two.
fn fold(text: &str) -> String {
    smart_playlist::fold(&ComposingNormalizerBorrowed::new_nfc().normalize(text))
}

/// Whether the path names the album a song is on.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Album {
    Named,
    Unnamed,
}

/// Whether a song is as long as the list says, may be, or is not.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Length {
    Same,
    Near,
    Another,
}

/// Whether a song that agrees this well is the one meant. The same title by the
/// same artist is. One that is spelled another way has to be as long, and one
/// that only shares the start of its title is never taken without knowing how
/// long it is.
fn is_meant(agreement: Agreement, gap: Option<i64>) -> bool {
    if agreement == (Agreement { title: TitleMatch::Written, artist: ArtistMatch::Same }) {
        return true;
    }
    gap.map_or(agreement.title >= TitleMatch::Bare, |gap| gap <= SAME_RECORDING)
}

/// The words of `title` that say it is another performance than the one on the
/// record, sorted: "Live and Let Die (Live)" has two. Songs that differ in them
/// are two recordings, whatever their length.
fn performances(title: &str) -> Vec<&'static str> {
    let folded = fold(title);
    let words = folded.split(|c: char| !c.is_alphanumeric());
    let mut found: Vec<&'static str> = words
        .filter_map(|word| {
            Some(match word {
                "live" => "live",
                "demo" | "demos" => "demo",
                "acoustic" | "unplugged" => "acoustic",
                "instrumental" | "karaoke" => "instrumental",
                "rehearsal" => "rehearsal",
                "cover" => "cover",
                "remix" | "remixed" | "remixes" | "mix" => "mix",
                "reprise" => "reprise",
                "piano" => "piano",
                "orchestral" => "orchestra",
                "acapella" | "cappella" => "voices",
                _ => return None,
            })
        })
        .collect();
    found.sort_unstable();
    found
}

/// The titles `label` gives without an artist: all of it when no dash parts it,
/// or what stands beside the words for a missing one, as in "Unknown Artist -
/// Prelude".
fn unclaimed_titles(label: &str) -> Vec<String> {
    let credits = credits(label);
    if credits.is_empty() {
        return vec![label.to_owned()];
    }
    credits.into_iter().filter(|(_, artist)| !is_somebody(artist)).map(|(title, _)| title).collect()
}

/// The titles and artists `text` may give, the likeliest first: "Artist - Title"
/// parted at every dash, and then the other way round. A part that is only a
/// number says where the song stood on its album, unless too little is left
/// without it: "Pumpkin Parade - 1979" is a song.
fn credits(text: &str) -> Vec<Credit> {
    let written = parts(text);
    let is_number = |part: &&String| part.bytes().all(|byte| byte.is_ascii_digit() || byte == b'-' || byte == b'.');
    let worded: Vec<String> = written.iter().filter(|part| !is_number(part)).cloned().collect();
    let parts = if worded.len() > 1 { &worded } else { &written };
    if parts.len() < 2 {
        return Vec::new();
    }
    let mut credits: Vec<Credit> =
        (1..parts.len().min(5)).map(|at| (parts[at..].join(" - "), parts[..at].join(" - "))).collect();
    if let [first, _, .., last] = &written[..] {
        credits.push((last.clone(), first.clone()));
    }
    let reversed: Vec<Credit> = credits.iter().map(|(title, artist)| (artist.clone(), title.clone())).collect();
    credits.extend(reversed);
    credits
}

/// `text` parted at the dashes that stand between two spaces.
fn parts(text: &str) -> Vec<String> {
    let text: Vec<char> = text.chars().collect();
    let mut parts = vec![String::new()];
    let mut at = 0;
    while at < text.len() {
        if let [' ', '-' | '\u{2013}' | '\u{2014}', ' ', ..] = text[at..] {
            parts.push(String::new());
            at += 3;
        } else {
            parts.last_mut().expect("starts with one part").push(text[at]);
            at += 1;
        }
    }
    parts.iter().map(|part| part.trim().to_owned()).filter(|part| !part.is_empty()).collect()
}

/// Where a file lies, spelled the same for every computer: its folders from the
/// top down and its name, folded as search folds text, with `\` read as `/`.
#[derive(Debug)]
struct Place {
    folders: Vec<String>,
    name: String,
    /// The name without its extension.
    stem: String,
}

impl Place {
    fn new(path: &str) -> Option<Self> {
        let mut folders: Vec<String> = Vec::new();
        for part in path.split(['/', '\\']).filter(|part| !part.is_empty()) {
            match part {
                "." => {}
                ".." => drop(folders.pop()),
                folder => folders.push(fold(folder)),
            }
        }
        let name = folders.pop().filter(|name| !name.is_empty())?;
        let stem = fold(without_extension(&name));
        Some(Self { folders, name, stem })
    }

    /// The path as it is written, then as the address it may be: "01%20Intro.flac".
    fn readings(path: &str) -> Vec<Self> {
        [Some(path.to_owned()), decoded(path)].into_iter().flatten().filter_map(|path| Self::new(&path)).collect()
    }

    /// How many folders above the file are the same, counted from the file up.
    /// One that only numbers a disc counts for nothing by itself, since every set
    /// has a "CD1".
    fn shared_folders(&self, other: &Self) -> usize {
        self.folders
            .iter()
            .rev()
            .zip(other.folders.iter().rev())
            .take_while(|(mine, theirs)| mine == theirs)
            .filter(|(folder, _)| !is_disc(folder))
            .count()
    }

    /// Whether one of the two folders above the file carries the name of `album`.
    fn names_album(&self, album: &str) -> bool {
        let album = fold(album);
        !album.is_empty() && self.folders.iter().rev().take(2).any(|folder| folder.contains(&album))
    }

    /// The titles the file's name may give: without the number in front of it,
    /// then with it, since "7 Rings" is one.
    fn titles(&self) -> Vec<String> {
        let spaced = if self.stem.contains(' ') { self.stem.clone() } else { self.stem.replace('_', " ") };
        match without_track_number(&spaced) {
            bare if bare == spaced => vec![spaced],
            bare => vec![bare.to_owned(), spaced],
        }
    }

    /// The titles and artists the path may give: its name may hold both, and the
    /// artist is often one of the two folders above it, alone or in front of the
    /// album.
    fn credits(&self) -> Vec<Credit> {
        let above: Vec<&String> = self.folders.iter().filter(|folder| !is_disc(folder)).collect();
        let artists: Vec<String> = above[above.len().saturating_sub(2)..]
            .iter()
            .flat_map(|folder| {
                let parts = parts(folder);
                let first = (parts.len() > 1).then(|| parts[0].clone());
                std::iter::once(folder.to_string()).chain(first)
            })
            .collect();
        self.titles()
            .iter()
            .flat_map(|title| {
                credits(title).into_iter().chain(artists.iter().map(|artist| (title.clone(), artist.clone())))
            })
            .collect()
    }
}

fn is_disc(folder: &str) -> bool {
    let letters: String = folder.chars().filter(|c| c.is_ascii_lowercase() || c.is_ascii_digit()).collect();
    let word = letters.trim_end_matches(|c: char| c.is_ascii_digit());
    ["cd", "disc", "disk"].contains(&word) && (1..=2).contains(&(letters.len() - word.len()))
}

/// `name` without the number a file is sorted by: "03 ", "03. ", "03 - " or
/// "1-03 ".
fn without_track_number(name: &str) -> &str {
    let digits = |text: &str| text.bytes().take_while(u8::is_ascii_digit).count();
    let mut at = digits(name);
    if !(1..=3).contains(&at) {
        return name;
    }
    if let Some(second) = name[at..].strip_prefix(['-', '.']).map(digits).filter(|second| *second > 0) {
        at += 1 + second;
    }
    let rest = name[at..].trim_start_matches([' ', '.', '-', '_']);
    if rest.is_empty() || rest.len() == name.len() - at {
        name
    } else {
        rest
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn golden() -> Value {
        serde_json::from_str(include_str!(
            "../../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/playlist-file-golden.json"
        ))
        .unwrap()
    }

    fn library(golden: &Value) -> Vec<Song<'_>> {
        let songs = golden["library"].as_array().unwrap().iter();
        songs
            .map(|song| Song {
                path: song[0].as_str(),
                title: song[1].as_str().unwrap(),
                artist: song[2].as_str().unwrap(),
                album: song[3].as_str().unwrap(),
                seconds: song[4].as_f64().unwrap(),
            })
            .collect()
    }

    #[test]
    fn every_song_is_found_where_the_library_keeps_it() {
        let golden = golden();
        let mut matcher = PlaylistMatcher::new(library(&golden));
        let searches = golden["searches"].as_array().unwrap();
        assert!(searches.len() > 15);
        for search in searches {
            let entries: Vec<Entry> = search["entries"]
                .as_array()
                .unwrap()
                .iter()
                .map(|entry| Entry {
                    path: entry[0].as_str().unwrap().to_owned(),
                    label: entry[1].as_str().map(str::to_owned),
                    seconds: entry[2].as_i64(),
                })
                .collect();
            let expected: Vec<Option<usize>> =
                search["songs"].as_array().unwrap().iter().map(|song| song.as_u64().map(|song| song as usize)).collect();
            assert_eq!(matcher.songs(&entries), expected, "{}", search["about"]);
        }
    }

    #[test]
    fn a_long_list_is_matched_against_a_large_library_quickly() {
        let names: Vec<[String; 4]> = (0..30_000)
            .map(|index| {
                let (artist, album) = (format!("Artist {}", index % 1_500), format!("Album {}", index % 3_000));
                let title = format!("Song {index}");
                [format!("{artist}/{album}/{} - {title}.flac", index % 12 + 1), title, artist, album]
            })
            .collect();
        let songs: Vec<Song> = names
            .iter()
            .enumerate()
            .map(|(index, [path, title, artist, album])| Song {
                path: Some(path),
                title,
                artist,
                album,
                seconds: f64::from(120 + index as u32 % 240),
            })
            .collect();
        let entries: Vec<Entry> = (0..3_000)
            .map(|index| {
                let song = &songs[index * 7];
                let path = match index % 3 {
                    0 => format!("D:\\Music\\{}", song.path.unwrap()),
                    _ => format!("https://music.example/{index}"),
                };
                match index % 3 {
                    2 => Entry { path, label: Some(format!("{} - Missing {index}", song.artist)), seconds: None },
                    _ => Entry {
                        path,
                        label: Some(format!("{} - {}", song.artist, song.title)),
                        seconds: Some(song.seconds as i64),
                    },
                }
            })
            .collect();
        let start = std::time::Instant::now();
        let found = PlaylistMatcher::new(songs).songs(&entries);
        let took = start.elapsed();
        assert_eq!(found.iter().flatten().count(), 2_000);
        assert!(took.as_secs() < 20, "took {took:?}");
    }
}
