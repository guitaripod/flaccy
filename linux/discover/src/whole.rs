//! Everything the builder knows of each album, put together from its article,
//! MusicBrainz and Apple's stores.

use std::collections::HashMap;

use flaccy_library::discover::KEYS;
use flaccy_shared::discover::album::Kind;
use flaccy_shared::discover::details::{AlbumDetails, Song};
use rusqlite::params_from_iter;

use crate::article::{self, Article};
use crate::mb::{MbAlbum, MbArtist};
use crate::state::{unpacked, Result, State};

/// How many other names an album keeps, and how long one may be.
const OTHER_NAMES: usize = 4;
const LONGEST_NAME: usize = 80;

/// One album with all there is on it.
#[derive(Clone, Debug, Default)]
pub struct Whole {
    pub item: u64,
    /// The title of its English article.
    pub page: String,
    pub title: String,
    /// What else it is called, by MusicBrainz and in its article.
    pub also: Vec<String>,
    pub credit: String,
    /// Who the article says it is by.
    pub credited: String,
    pub artists: Vec<MbArtist>,
    /// The article its artist's name leads to.
    pub artist_page: String,
    pub date: String,
    pub kind: Kind,
    /// Genre names as the article words them.
    pub genres: Vec<String>,
    pub songs: u32,
    /// How many Wikipedias have an article on it.
    pub links: u32,
    /// Whether its article is about something else and has a section on it.
    pub is_a_part: bool,
    pub apple: u64,
    pub art: String,
    pub details: AlbumDetails,
}

/// An album whose article is stored, before the article is read.
pub struct Source {
    pub item: u64,
    pub page: String,
    pub links: u32,
    pub mb: Option<MbAlbum>,
}

/// Reads the articles of `sources` on every core.
pub fn read(state: &State, sources: Vec<Source>) -> Result<Vec<Whole>> {
    let covers = covers(state)?;
    let mut found = Vec::with_capacity(sources.len());
    for batch in sources.chunks(4_000) {
        let texts = texts(state, batch)?;
        let cores = std::thread::available_parallelism().map_or(4, |n| n.get());
        let size = batch.len().div_ceil(cores).max(1);
        let read: Vec<Whole> = std::thread::scope(|scope| {
            let parts: Vec<_> = batch
                .chunks(size)
                .map(|part| {
                    let (texts, covers) = (&texts, &covers);
                    scope.spawn(move || part.iter().filter_map(|source| one(source, texts.get(&source.page)?, covers)).collect::<Vec<_>>())
                })
                .collect();
            parts.into_iter().flat_map(|part| part.join().expect("reading an article")).collect()
        });
        found.extend(read);
    }
    Ok(found)
}

fn texts(state: &State, batch: &[Source]) -> Result<HashMap<String, Vec<u8>>> {
    let mut texts = HashMap::new();
    for titles in batch.chunks(500) {
        let marks = vec!["?"; titles.len()].join(",");
        let mut read = state.db.prepare(&format!("SELECT title, text FROM article WHERE title IN ({marks})")).map_err(|e| e.to_string())?;
        let rows = read.query_map(params_from_iter(titles.iter().map(|source| &source.page)), |row| Ok((row.get(0)?, row.get(1)?))).map_err(|e| e.to_string())?;
        for row in rows {
            let (title, text) = row.map_err(|e| e.to_string())?;
            texts.insert(title, text);
        }
    }
    Ok(texts)
}

/// Each album's id in Apple's stores and its cover, by the album's own id.
fn covers(state: &State) -> Result<HashMap<String, (u64, String)>> {
    let mut read = state.db.prepare("SELECT id, album, art FROM apple WHERE art != ''").map_err(|e| e.to_string())?;
    let rows = read.query_map([], |row| Ok((row.get(0)?, (row.get(1)?, row.get(2)?)))).map_err(|e| e.to_string())?;
    rows.collect::<rusqlite::Result<_>>().map_err(|e| e.to_string())
}

fn one(source: &Source, text: &[u8], covers: &HashMap<String, (u64, String)>) -> Option<Whole> {
    let article = article::read(&unpacked(text))?;
    let (apple, art) = covers.get(&format!("Q{}", source.item)).cloned().unwrap_or_default();
    Some(put_together(source, article, apple, art))
}

fn put_together(source: &Source, article: Article, apple: u64, art: String) -> Whole {
    let mb = source.mb.clone().unwrap_or_default();
    let tracks = songs(&mb.songs, &article.tracks);
    let kind = kind(&article.kind, &mb);
    let seconds = if article.seconds > 0 { article.seconds } else { tracks.iter().map(|song| song.seconds).sum() };
    let title = title(&source.page, &article, &mb);
    Whole {
        item: source.item,
        page: source.page.clone(),
        also: also(&title, std::iter::once(&mb.title).chain(&article.names)),
        title,
        credited: article.artist.clone(),
        credit: if mb.credit.is_empty() { article.artist.clone() } else { mb.credit.replace('\u{2010}', "-") },
        artists: mb.artists,
        artist_page: article.artist_page,
        date: date(&article.released, &mb.date),
        kind,
        songs: tracks.len() as u32,
        links: source.links,
        is_a_part: article.is_a_part,
        apple,
        art,
        details: AlbumDetails {
            wikidata: if article.is_a_part { String::new() } else { format!("Q{}", source.item) },
            article: source.page.clone(),
            critics: article.critics,
            tracks,
            people: article.people,
            charts: article.charts,
            certifications: article.certifications,
            honours: article.honours,
            about: article.about,
            story: article.story,
            labels: if article.labels.is_empty() { Some(mb.label).filter(|label| !label.is_empty()).into_iter().collect() } else { article.labels },
            producers: article.producers,
            studios: article.studios,
            recorded: article.recorded,
            seconds,
            editions: mb.editions,
            stores: mb.stores,
        },
        genres: article.genres,
    }
}

/// The name the article gives the album, else MusicBrainz's, else its page's
/// without what tells it from other pages. An album without a title goes by
/// the name everybody uses, which MusicBrainz has in square brackets.
fn title(page: &str, article: &Article, mb: &MbAlbum) -> String {
    let is_untitled = |title: &str| title.trim_matches(['(', ')', '[', ']']).eq_ignore_ascii_case("untitled");
    let usual = Some(bare(&mb.title)).filter(|usual| *usual != mb.title && !is_untitled(usual) && (article.title.is_empty() || is_untitled(&article.title)));
    let title = usual.into_iter().chain([article.title.as_str(), bare(&mb.title)]).find(|title| !title.is_empty());
    title.unwrap_or_else(|| page.split(" (").next().unwrap_or(page)).replace('\u{2010}', "-")
}

/// What MusicBrainz calls something that has no name of its own, "[Led
/// Zeppelin IV]", without the brackets that say so.
fn bare(title: &str) -> &str {
    title.strip_prefix('[').and_then(|title| title.strip_suffix(']')).unwrap_or(title)
}

/// Those of `names` that are neither the title nor each other written another
/// way.
fn also<'a>(title: &str, names: impl Iterator<Item = &'a String>) -> Vec<String> {
    let key = |name: &str| (KEYS.title)(name).base;
    let mut told = vec![key(title)];
    let mut also = Vec::new();
    for name in names.map(|name| bare(name).replace('\u{2010}', "-")) {
        let key = key(&name);
        if name.is_empty() || name.chars().count() > LONGEST_NAME || told.contains(&key) {
            continue;
        }
        told.push(key);
        also.push(name);
    }
    also.truncate(OTHER_NAMES);
    also
}

/// The article's date where the two differ by more than how far they go: it is
/// looked after, and MusicBrainz's first date is that of the first edition
/// somebody entered.
fn date(article: &str, mb: &str) -> String {
    if article.is_empty() {
        return mb.into();
    }
    if mb.len() > article.len() && mb.starts_with(article) {
        return mb.into();
    }
    article.into()
}

fn kind(article: &str, mb: &MbAlbum) -> Kind {
    let has = |word: &str| article.contains(word);
    let also = |word: &str| mb.secondary.iter().any(|kind| kind == word);
    if has("soundtrack") || has("cast") || has("score") || has("film") && !has("studio") {
        Kind::Soundtrack
    } else if has("live") {
        Kind::Live
    } else if has("compilation") || has("greatest") || has("box") {
        Kind::Compilation
    } else if has("remix") {
        Kind::Remix
    } else if has("mixtape") {
        Kind::Mixtape
    } else if has("ep") || has("extended") || has("mini") {
        Kind::Ep
    } else if has("studio") {
        Kind::Album
    } else if also("soundtrack") {
        Kind::Soundtrack
    } else if also("live") {
        Kind::Live
    } else if also("compilation") {
        Kind::Compilation
    } else if also("remix") || also("djmix") {
        Kind::Remix
    } else if also("mixtape") {
        Kind::Mixtape
    } else if mb.primary == "ep" {
        Kind::Ep
    } else {
        Kind::Album
    }
}

/// MusicBrainz's list of the songs with the writers and guests the article
/// names, or the article's own where MusicBrainz has none.
fn songs(mb: &[Song], article: &[Song]) -> Vec<Song> {
    if mb.is_empty() {
        return article.to_vec();
    }
    let key = |title: &str| flaccy_library::keys::normalize(title.split(" (").next().unwrap_or(title));
    let mut by_title: HashMap<String, &Song> = HashMap::new();
    article.iter().for_each(|song| {
        by_title.entry(key(&song.title)).or_insert(song);
    });
    mb.iter()
        .map(|song| {
            let mut song = song.clone();
            if let Some(known) = by_title.get(&key(&song.title)) {
                song.writers = known.writers.clone();
                song.credit = known.credit.clone();
                if song.seconds == 0 {
                    song.seconds = known.seconds;
                }
            }
            song.title = song.title.replace('\u{2010}', "-");
            song
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_articles_date_wins_unless_the_other_only_goes_further() {
        assert_eq!(date("2007-10", "2007-10-10"), "2007-10-10");
        assert_eq!(date("2007-10-10", "2007-12-31"), "2007-10-10");
        assert_eq!(date("1967", "1987-03-02"), "1967");
        assert_eq!(date("", "1987-03-02"), "1987-03-02");
    }

    #[test]
    fn the_articles_word_for_what_it_is_comes_first() {
        let mb = |primary: &str, secondary: &[&str]| MbAlbum { primary: primary.into(), secondary: secondary.iter().map(|s| s.to_string()).collect(), ..MbAlbum::default() };
        assert_eq!(kind("studio", &mb("album", &["soundtrack"])), Kind::Album);
        assert_eq!(kind("", &mb("album", &["live"])), Kind::Live);
        assert_eq!(kind("", &mb("ep", &[])), Kind::Ep);
        assert_eq!(kind("greatest", &mb("album", &[])), Kind::Compilation);
        assert_eq!(kind("mixtape", &mb("album", &[])), Kind::Mixtape);
        assert_eq!(kind("", &mb("album", &[])), Kind::Album);
    }

    #[test]
    fn another_name_is_kept_and_another_way_to_write_it_is_not() {
        let others = |title: &str, names: &[&str]| also(title, names.iter().map(|name| name.to_string()).collect::<Vec<_>>().iter());
        assert_eq!(others("Shouso Strip", &["勝訴ストリップ", "Shouso Strip"]), ["勝訴ストリップ"]);
        assert_eq!(others("The Beatles", &["The Beatles", "The Beatles", "The White Album", "White Album"]), ["The White Album"]);
        assert_eq!(others("Nevermind", &["Nevermind (Deluxe)", ""]), Vec::<String>::new());
    }

    #[test]
    fn an_album_without_a_title_goes_by_the_name_everybody_uses() {
        let named = |article: &str, mb: &str| title("A page (album)", &Article { title: article.into(), ..Article::default() }, &MbAlbum { title: mb.into(), ..MbAlbum::default() });
        assert_eq!(named("Untitled", "[Led Zeppelin IV]"), "Led Zeppelin IV");
        assert_eq!(named("(Untitled)", "[untitled]"), "(Untitled)");
        assert_eq!(named("Untitled", "Untitled"), "Untitled");
        assert_eq!(named("", "[Rammstein]"), "Rammstein");
        assert_eq!(named("", ""), "A page");
    }

    #[test]
    fn songs_take_their_writers_from_the_article() {
        let song = |title: &str, seconds, writers: &[&str]| Song { number: 1, title: title.into(), seconds, writers: writers.iter().map(|w| w.to_string()).collect(), ..Song::default() };
        let found = songs(&[song("Nude", 255, &[]), song("Unknown", 9, &[])], &[song("Nude (live)", 250, &["Radiohead"])]);
        assert_eq!((found[0].seconds, found[0].writers.as_slice(), found[1].writers.len()), (255, &["Radiohead".to_string()][..], 0));
        assert_eq!(songs(&[], &[song("Nude", 250, &["Radiohead"])])[0].seconds, 250);
    }
}
