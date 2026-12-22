//! Looking up what an album's or an artist's files do not say, shared by the
//! Linux client and Flaccy Server: the release's year, genre and MusicBrainz
//! id, a front cover from the Cover Art Archive or Deezer, and an artist's
//! photo from Deezer. None of these sources needs a key. Every request waits
//! its turn at its service's gate in [`crate::pacing`], which asks again when
//! the service is too busy; whether an answer is the album or artist asked about
//! is [`crate::catalog_match`]'s to say; deciding which albums are due and
//! storing the answers is the caller's.

use std::collections::{HashMap, HashSet};
use std::io::Read;
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

use flaccy_shared::artist::lookup::{artist_query, release_group_query};
use flaccy_shared::enrichment_job::{Attempt, Failure};
use serde_json::Value;

use crate::artist_names::act;
use crate::catalog_match::{is_same_artist, is_somebody, Wanted};
use crate::lrclib::url_encode;
use crate::pacing::{Gate, Service, COVER_ART_ARCHIVE, DEEZER, MUSICBRAINZ, OPEN, PICTURES};

/// How long one request may take before it counts as unanswered.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(15);

/// The most a downloaded picture may weigh; anything larger is cut off.
const MAX_PICTURE_BYTES: u64 = 20 * 1024 * 1024;

/// MusicBrainz's list of genres (`/ws/2/genre/all?fmt=txt`), one a line. Its
/// tags are free text ("1979", "title on cover", an artist's name); only those
/// on this list are genres, the same rule MusicBrainz's own `inc=genres`
/// applies. The Apple clients bundle the same file.
const GENRE_LIST: &str = include_str!("../../data/musicbrainz-genres.txt");

/// How many answers a search weighs before giving up on a match. The first is
/// often a neighbour: a remix, a second volume, another band's record.
const SEARCH_LIMIT: usize = 10;

/// How many artists' other names are remembered at once.
const MAX_NAMED_ARTISTS: usize = 500;

/// Whether `tag` is one of MusicBrainz's genres. Tags are lowercase there, so
/// the comparison is exact.
pub fn is_musicbrainz_genre(tag: &str) -> bool {
    static GENRES: OnceLock<HashSet<&'static str>> = OnceLock::new();
    GENRES
        .get_or_init(|| GENRE_LIST.lines().map(str::trim).filter(|line| !line.is_empty()).collect())
        .contains(tag)
}

/// The release MusicBrainz matched for an album.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Release {
    pub id: String,
    pub release_group_id: Option<String>,
    pub year: Option<String>,
    pub genre: Option<String>,
    /// Every name the artists it is credited to go by, in every script.
    pub artist_names: Vec<String>,
}

/// An album or artist as Deezer lists it, with a picture of it.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Pictured {
    name: String,
    artist: String,
    picture: String,
}

/// One of the sources: where it is and how it is asked.
struct Source {
    address: String,
    service: Service,
}

impl Source {
    fn new(address: &str, gate: &'static Gate) -> Self {
        Self { address: address.trim_end_matches('/').to_string(), service: Service::new(gate) }
    }
}

/// The sources, each behind its own base address so a test can stand one in.
pub struct Sources {
    agent: ureq::Agent,
    musicbrainz: Source,
    cover_art_archive: Source,
    deezer: Source,
    /// The servers of the pictures Last.fm and Deezer give the addresses of.
    pictures: Source,
    /// What MusicBrainz said an artist is also called, since the albums of one
    /// artist are looked up one after another.
    named: Mutex<HashMap<String, Vec<String>>>,
}

impl Sources {
    /// The public sources, asked as `user_agent`. MusicBrainz refuses clients
    /// that do not name themselves and a way to reach their maker.
    pub fn new(user_agent: &str) -> Self {
        Self::of(
            user_agent,
            Source::new("https://musicbrainz.org", &MUSICBRAINZ),
            Source::new("https://coverartarchive.org", &COVER_ART_ARCHIVE),
            Source::new("https://api.deezer.com", &DEEZER),
            Source::new("", &PICTURES),
        )
    }

    /// Stand-ins for the services at other addresses, asked without a pause, for
    /// tests.
    pub fn at(user_agent: &str, musicbrainz: &str, cover_art_archive: &str, deezer: &str) -> Self {
        let source = |address| Source::new(address, &OPEN);
        Self::of(user_agent, source(musicbrainz), source(cover_art_archive), source(deezer), source(""))
    }

    fn of(user_agent: &str, musicbrainz: Source, cover_art_archive: Source, deezer: Source, pictures: Source) -> Self {
        let agent = ureq::AgentBuilder::new().timeout(REQUEST_TIMEOUT).user_agent(user_agent).build();
        Self { agent, musicbrainz, cover_art_archive, deezer, pictures, named: Mutex::default() }
    }

    /// The MusicBrainz release group that is `album` by `artist`, `None` when
    /// it knows of none. A release group is the album across all its pressings,
    /// so its year is the first release's, not a reissue's.
    pub fn musicbrainz_release(&self, artist: &str, album: &str) -> Result<Option<Release>, Failure> {
        let Some(wanted) = Wanted::new(album, artist) else { return Ok(None) };
        let answer = self.musicbrainz("release-group", &release_group_query(act(artist), album))?;
        Ok(parse_musicbrainz_release_group(&answer, &wanted))
    }

    /// Every name MusicBrainz has for `artist`, in every script and from every
    /// year; none when it does not know them.
    pub fn artist_names(&self, artist: &str) -> Result<Vec<String>, Failure> {
        let act = act(artist);
        if let Some(names) = self.named.lock().ok().and_then(|named| named.get(act).cloned()) {
            return Ok(names);
        }
        let names = parse_artist_names(&self.musicbrainz("artist", &artist_query(act))?, act);
        if let Ok(mut named) = self.named.lock() {
            if named.len() >= MAX_NAMED_ARTISTS {
                named.clear();
            }
            named.insert(act.to_string(), names.clone());
        }
        Ok(names)
    }

    /// The answer among `found` that is `wanted`, read by `reads` as its title
    /// and its credit. When one has the title under another name, MusicBrainz is
    /// asked what else the artist is called before that is somebody else's.
    pub fn matching<'a, T>(
        &self,
        wanted: &Wanted,
        found: &'a [T],
        reads: impl Fn(&'a T) -> Option<(&'a str, &'a str)>,
    ) -> Result<Option<&'a T>, Failure> {
        if let Some(best) = wanted.best(found, &reads) {
            return Ok(Some(best));
        }
        if wanted.is_known_by_other_names() || !wanted.is_titled_as_one_of(found.iter().filter_map(&reads).map(|(title, _)| title)) {
            return Ok(None);
        }
        Ok(wanted.known_as(&self.artist_names(wanted.artist())?).best(found, &reads))
    }

    /// What MusicBrainz's search of `entity` finds.
    fn musicbrainz(&self, entity: &str, query: &str) -> Result<Value, Failure> {
        self.json(&self.musicbrainz, &format!("/ws/2/{entity}/?query={}&limit={SEARCH_LIMIT}&fmt=json", url_encode(query)))
    }

    /// The front cover of `release` from the Cover Art Archive, the one chosen
    /// for its group before its own.
    pub fn release_cover(&self, release: &Release, attempt: &mut Attempt) -> Option<Vec<u8>> {
        let group = release.release_group_id.as_deref().map(|group| ("release-group", group));
        let mut kept = group.into_iter().chain([("release", release.id.as_str())]);
        kept.find_map(|(entity, mbid)| attempt.hear(self.cover_art_archive(entity, mbid).map(Some)))
    }

    /// The Cover Art Archive's front cover of a MusicBrainz `release` or
    /// `release-group`, downsized to 500 pixels.
    fn cover_art_archive(&self, entity: &str, mbid: &str) -> Result<Vec<u8>, Failure> {
        self.picture(&self.cover_art_archive, &format!("/{entity}/{mbid}/front-500"))
    }

    /// Deezer's cover for `album` by `artist`, who also goes by `names`: a broad
    /// catalog fallback for releases MusicBrainz and the Cover Art Archive do
    /// not have. Deezer is asked in plain words, because its `artist:"…"
    /// album:"…"` search misses records it has.
    pub fn deezer_album_cover(&self, artist: &str, album: &str, names: &[String]) -> Result<Option<Vec<u8>>, Failure> {
        let Some(wanted) = Wanted::new(album, artist).map(|wanted| wanted.known_as(names)) else { return Ok(None) };
        for words in wanted.searches() {
            let found = self.deezer("album", &words)?;
            if let Some(album) = self.matching(&wanted, &found, |album| Some((&album.name, &album.artist)))? {
                return self.download(&album.picture).map(Some);
            }
        }
        Ok(None)
    }

    /// The address of Deezer's photo of `artist`, a real portrait unlike
    /// Last.fm's placeholder. Deezer's first answer is taken when it has the
    /// artist's name; under another name it may still be them ("أم كلثوم" is
    /// "Umm Kulthum") or may be their neighbour, so MusicBrainz is asked what
    /// else they are called.
    pub fn deezer_artist_image(&self, artist: &str) -> Result<Option<String>, Failure> {
        let name = act(artist);
        if !is_somebody(name) {
            return Ok(None);
        }
        let mut found = self.deezer("artist", name)?;
        let is_them = |names: &[String], other: &Pictured| names.iter().any(|name| is_same_artist(name, &other.name));
        let mut names = vec![name.to_string()];
        match found.first() {
            None => return Ok(None),
            Some(first) if is_them(&names, first) => return Ok(Some(found.swap_remove(0).picture)),
            Some(_) => names.extend(self.artist_names(name)?),
        }
        Ok(found.into_iter().find(|other| is_them(&names, other)).map(|other| other.picture))
    }

    /// Deezer's albums or artists for `words`, those with a picture.
    fn deezer(&self, entity: &str, words: &str) -> Result<Vec<Pictured>, Failure> {
        let answer = self.json(&self.deezer, &format!("/search/{entity}?q={}&limit={SEARCH_LIMIT}", url_encode(words)))?;
        Ok(parse_deezer(&answer))
    }

    /// The picture at `url`.
    pub fn download(&self, url: &str) -> Result<Vec<u8>, Failure> {
        self.picture(&self.pictures, url)
    }

    /// The picture `source` has at `path`, cut off after [`MAX_PICTURE_BYTES`];
    /// an empty answer is a miss.
    fn picture(&self, source: &Source, path: &str) -> Result<Vec<u8>, Failure> {
        let url = format!("{}{path}", source.address);
        source.service.ask(|| self.agent.get(&url).call(), |response| {
            let mut data = Vec::new();
            let read = response.into_reader().take(MAX_PICTURE_BYTES).read_to_end(&mut data);
            read.map_err(|_| Failure::Transport)?;
            if data.is_empty() { Err(Failure::NotFound) } else { Ok(data) }
        })
    }

    /// The JSON `source` has at `path`. A body that is none is a login page or a
    /// broken answer, not a miss. Names are asked for in English: Deezer
    /// translates "Various Artists" and some artists' names to the language it
    /// takes the listener for.
    fn json(&self, source: &Source, path: &str) -> Result<Value, Failure> {
        let url = format!("{}{path}", source.address);
        source.service.ask(|| self.agent.get(&url).set("Accept-Language", "en").call(), |response| {
            let text = response.into_string().map_err(|_| Failure::Transport)?;
            let answer = serde_json::from_str(&text).map_err(|_| Failure::Transport)?;
            deezer_refusal(&answer).map_or(Ok(answer), Err)
        })
    }
}

/// What the error in an answer that looks well says, which is how Deezer turns a
/// question away: 4 is one request too many and 700 a busy service, and any other
/// is about the question.
fn deezer_refusal(answer: &Value) -> Option<Failure> {
    let error = answer["error"].as_object()?;
    let is_busy = matches!(error.get("code").and_then(Value::as_i64), None | Some(4 | 700));
    Some(if is_busy { Failure::RateLimited } else { Failure::NotFound })
}

/// The release group of a MusicBrainz search answer that is `wanted`: the one
/// that agrees best, then the best scored, then the one with the most releases
/// (the album itself rather than a stray single of the same name). Its year is
/// its first release's, its genre the most-voted of its tags that is a genre,
/// and its id the release whose cover is asked for after the group's.
pub fn parse_musicbrainz_release_group(answer: &Value, wanted: &Wanted) -> Option<Release> {
    let groups = answer["release-groups"].as_array()?;
    let (_, group, artist_names) = groups
        .iter()
        .enumerate()
        .filter_map(|(index, group)| {
            let credits = credits(&group["artist-credit"]);
            let agreement = wanted.agreement(group["title"].as_str()?, credits.iter().map(String::as_str))?;
            group["releases"][0]["id"].as_str()?;
            let score = group["score"].as_i64().unwrap_or(0);
            let releases = group["releases"].as_array().map_or(0, Vec::len);
            Some(((agreement, score, releases, std::cmp::Reverse(index)), group, credits))
        })
        .max_by_key(|(rank, _, _)| *rank)?;
    let year = group["first-release-date"]
        .as_str()
        .and_then(|date| date.get(..4))
        .filter(|year| year.bytes().all(|byte| byte.is_ascii_digit()))
        .map(String::from);
    let genre = group["tags"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|tag| Some((tag["name"].as_str()?, tag["count"].as_i64().unwrap_or(0))))
        .filter(|(name, count)| *count > 0 && is_musicbrainz_genre(name))
        .fold(None, |best: Option<(&str, i64)>, tag| match best {
            Some(kept) if kept.1 >= tag.1 => Some(kept),
            _ => Some(tag),
        })
        .map(|(name, _)| name.to_string());
    Some(Release {
        id: group["releases"][0]["id"].as_str()?.to_string(),
        release_group_id: group["id"].as_str().map(String::from),
        year,
        genre,
        artist_names,
    })
}

/// Every way a MusicBrainz artist credit can be read: whole, as it is printed on
/// the record, then each of its artists by every name they have.
fn credits(credit: &Value) -> Vec<String> {
    let credited = credit.as_array().map(Vec::as_slice).unwrap_or_default();
    let printed = |part: &Value| [&part["name"], &part["joinphrase"]].map(|text| text.as_str().unwrap_or_default().to_string());
    let mut names = vec![credited.iter().flat_map(printed).collect::<String>()];
    for part in credited {
        names.extend(part["name"].as_str().map(String::from));
        names.extend(names_of(&part["artist"]));
    }
    names.retain(|name| !name.is_empty());
    names
}

/// Every name of one MusicBrainz artist: their own, the one they are sorted
/// under, said in order, and each alias.
fn names_of(artist: &Value) -> Vec<String> {
    let aliases = artist["aliases"].as_array().into_iter().flatten().filter_map(|alias| alias["name"].as_str());
    let own = artist["name"].as_str().into_iter().map(String::from);
    own.chain(artist["sort-name"].as_str().map(said_in_order)).chain(aliases.map(String::from)).collect()
}

/// "Utada, Hikaru" as it is said.
fn said_in_order(sort_name: &str) -> String {
    match sort_name.split_once(", ") {
        Some((last, first)) if !first.contains(", ") => format!("{first} {last}"),
        _ => sort_name.to_string(),
    }
}

/// Every name of the first artist in a MusicBrainz search answer who goes by
/// `artist`, none when nobody there does.
fn parse_artist_names(answer: &Value, artist: &str) -> Vec<String> {
    let found = answer["artists"].as_array().into_iter().flatten().map(names_of);
    found.into_iter().find(|names| names.iter().any(|name| is_same_artist(name, artist))).unwrap_or_default()
}

/// The albums or artists of a Deezer search answer that have a picture, at its
/// largest. Deezer answers one it has no picture of with a blank placeholder
/// whose address has an empty hash, which is no picture at all.
fn parse_deezer(answer: &Value) -> Vec<Pictured> {
    let pictured = |found: &Value| {
        let picture = ["cover_xl", "cover_big", "picture_xl", "picture_big"]
            .iter()
            .find_map(|size| found[size].as_str())
            .filter(|url| !url.is_empty() && !url.contains("/cover//") && !url.contains("/artist//"))?;
        Some(Pictured {
            name: found["title"].as_str().or_else(|| found["name"].as_str())?.to_string(),
            artist: found["artist"]["name"].as_str().unwrap_or_default().to_string(),
            picture: picture.to_string(),
        })
    };
    answer["data"].as_array().into_iter().flatten().filter_map(pictured).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Write};
    use std::sync::Arc;

    fn json(text: &str) -> Value {
        serde_json::from_str(text).unwrap()
    }

    fn release(text: &str, artist: &str, album: &str) -> Option<Release> {
        parse_musicbrainz_release_group(&json(text), &Wanted::new(album, artist).unwrap())
    }

    /// One release group as MusicBrainz writes it, credited to `artist`.
    fn group(id: &str, title: &str, artist: &str, rest: &str) -> String {
        format!(r#"{{"id":"{id}","title":"{title}","artist-credit":[{{"name":"{artist}","artist":{{"name":"{artist}"}}}}],{rest}}}"#)
    }

    fn groups(groups: &[String]) -> String {
        format!(r#"{{"release-groups":[{}]}}"#, groups.join(","))
    }

    #[test]
    fn a_release_group_gives_its_first_year_and_its_most_voted_genre() {
        let text = groups(&[group("g1", "The Wall", "Pink Floyd", r#""score":100,"first-release-date":"1979-11-30",
            "releases":[{"id":"r1"},{"id":"r2"}],
            "tags":[{"count":21,"name":"rock"},{"count":23,"name":"progressive rock"},{"count":40,"name":"1979"},
                    {"count":30,"name":"should be public domain"},{"count":23,"name":"art rock"}]"#)]);
        assert_eq!(
            release(&text, "Pink Floyd", "The Wall"),
            Some(Release {
                id: "r1".into(),
                release_group_id: Some("g1".into()),
                year: Some("1979".into()),
                genre: Some("progressive rock".into()),
                artist_names: vec!["Pink Floyd".into(), "Pink Floyd".into(), "Pink Floyd".into()],
            })
        );
    }

    #[test]
    fn tags_that_are_not_genres_give_no_genre() {
        let text = groups(&[group("g1", "Sexy People", "Arianna", r#""score":100,"releases":[{"id":"r1"}],
            "tags":[{"count":2,"name":"pitbull"},{"count":1,"name":"title on cover"},{"count":0,"name":"pop"}]"#)]);
        let release = release(&text, "Arianna", "Sexy People").unwrap();
        assert_eq!(release.genre, None);
        assert_eq!(release.year, None);
    }

    #[test]
    fn the_group_that_agrees_wins_and_a_different_record_is_no_match() {
        let text = groups(&[
            group("stray", "The Wall", "Pink Floyd", r#""score":100,"first-release-date":"2023","releases":[{"id":"s1"}]"#),
            group("album", "The Wall", "Pink Floyd", r#""score":100,"first-release-date":"1979","releases":[{"id":"a1"},{"id":"a2"}]"#),
            group("other", "The Wall Sessions", "Pink Floyd", r#""score":100,"releases":[{"id":"o1"},{"id":"o2"},{"id":"o3"}]"#),
            group("theirs", "The Wall", "Night Owls", r#""score":100,"releases":[{"id":"t1"},{"id":"t2"},{"id":"t3"},{"id":"t4"}]"#),
        ]);
        let found = |artist: &str, album: &str| release(&text, artist, album).and_then(|found| found.release_group_id);
        assert_eq!(found("Pink Floyd", "The Wall").as_deref(), Some("album"));
        assert_eq!(found("Night Owls", "The Wall").as_deref(), Some("theirs"));
        assert_eq!(found("Local Band", "The Wall"), None);
        assert_eq!(found("Pink Floyd", "The Interview"), None);
        for (title, album) in [
            ("Hybrid Theory (20th anniversary edition)", "Hybrid Theory (20th Anniversary Edition)"),
            ("Sexy People (The Fiat Song)", "Sexy People"),
            ("Messin’ Around", "Messin' Around"),
            ("Bangarang", "Bangarang EP"),
        ] {
            let one = groups(&[group("g", title, "Pitbull", r#""score":100,"releases":[{"id":"r"}]"#)]);
            assert!(release(&one, "Pitbull", album).is_some(), "{album}");
        }
        let green = groups(&[group("g", "Weezer (Green Album)", "Weezer", r#""score":100,"releases":[{"id":"r"}]"#)]);
        assert_eq!(release(&green, "Weezer", "Weezer (Blue Album)"), None);
    }

    #[test]
    fn a_release_is_found_under_every_name_of_its_artist_and_hands_them_on() {
        let text = r#"{"release-groups":[{"id":"g","title":"First Love","score":100,"releases":[{"id":"r"}],
            "artist-credit":[{"name":"宇多田ヒカル","joinphrase":"","artist":{"name":"宇多田ヒカル","sort-name":"Utada, Hikaru",
            "aliases":[{"name":"Utada"},{"name":"宇多田光"}]}}]}]}"#;
        for artist in ["宇多田ヒカル", "Hikaru Utada", "utada", "宇多田光"] {
            let names = release(text, artist, "First Love").unwrap().artist_names;
            assert!(["Hikaru Utada", "宇多田光"].iter().all(|name| names.iter().any(|n| n == name)), "{names:?}");
        }
        assert_eq!(release(text, "Mika Nakashima", "First Love"), None);
        let joint = r#"{"release-groups":[{"id":"g","title":"Watch the Throne","score":100,"releases":[{"id":"r"}],
            "artist-credit":[{"name":"JAY‐Z","joinphrase":" & ","artist":{"name":"JAY‐Z"}},{"name":"Kanye West","artist":{"name":"Ye"}}]}]}"#;
        assert_eq!(release(joint, "Jay-Z & Kanye West", "Watch the Throne").unwrap().artist_names[0], "JAY‐Z & Kanye West");
        assert!(release(joint, "Kanye West", "Watch the Throne").is_some());
    }

    #[test]
    fn a_search_answer_without_a_usable_group_gives_nothing() {
        assert_eq!(release(r#"{"release-groups":[]}"#, "Y", "X"), None);
        assert_eq!(release(r#"{"error":"busy"}"#, "Y", "X"), None);
        assert_eq!(release(&groups(&[group("g", "X", "Y", r#""score":100"#)]), "Y", "X"), None);
        assert_eq!(release(r#"{"release-groups":[{"id":"g","title":"X","releases":[{"id":"r"}]}]}"#, "Y", "X"), None);
        let undated = groups(&[group("g", "X", "Y", r#""first-release-date":"????","releases":[{"id":"r"}]"#)]);
        assert_eq!(release(&undated, "Y", "X").unwrap().year, None);
    }

    #[test]
    fn the_genre_list_holds_genres_and_not_tag_noise() {
        assert!(is_musicbrainz_genre("progressive rock"));
        assert!(is_musicbrainz_genre("hip hop"));
        assert!(!is_musicbrainz_genre("pitbull"));
        assert!(!is_musicbrainz_genre("title on cover"));
        assert!(!is_musicbrainz_genre("1979"));
    }

    #[test]
    fn deezer_answers_give_the_largest_picture_and_never_the_placeholder() {
        let found = parse_deezer(&json(
            r#"{"data":[{"title":"No Cover","artist":{"name":"A"},"cover_xl":null},
                {"title":"Blank","artist":{"name":"A"},"cover_xl":"https://cdn/images/cover//1000x1000.jpg"},
                {"title":"Big","artist":{"name":"A"},"cover_big":"https://cdn/images/cover/b/500x500.jpg"},
                {"title":"Largest","artist":{"name":"A"},"cover_big":"https://cdn/b.jpg","cover_xl":"https://cdn/xl.jpg"},
                {"name":"Somebody","picture_xl":"https://cdn/images/artist//1000x1000.jpg"},
                {"name":"Artist","picture_xl":"https://cdn/images/artist/a/1000x1000.jpg"}]}"#,
        ));
        let names: Vec<(&str, &str)> = found.iter().map(|found| (found.name.as_str(), found.picture.as_str())).collect();
        assert_eq!(
            names,
            [
                ("Big", "https://cdn/images/cover/b/500x500.jpg"),
                ("Largest", "https://cdn/xl.jpg"),
                ("Artist", "https://cdn/images/artist/a/1000x1000.jpg"),
            ]
        );
        assert!(parse_deezer(&json(r#"{"data":[]}"#)).is_empty());
    }

    /// A stand-in for every service: `answer` replies to the path asked for,
    /// unescaped, and each path is recorded.
    fn stand_in(answer: impl Fn(&str, &str) -> (u16, String) + Send + 'static) -> (Sources, Arc<Mutex<Vec<String>>>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let asked = Arc::new(Mutex::new(Vec::new()));
        let log = asked.clone();
        let home = base.clone();
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(mut stream) = stream else { return };
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut first = String::new();
                reader.read_line(&mut first).unwrap();
                let mut language = String::new();
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap() == 0 || line == "\r\n" {
                        break;
                    }
                    if line.to_lowercase().starts_with("accept-language") {
                        language = line.trim().to_string();
                    }
                }
                let path = unescaped(first.split(' ').nth(1).unwrap());
                if path.contains("/search/") {
                    assert_eq!(language.to_lowercase(), "accept-language: en");
                }
                let (status, body) = answer(&home, &path);
                log.lock().unwrap().push(path);
                let reply = format!("HTTP/1.1 {status} X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len());
                stream.write_all(reply.as_bytes()).unwrap();
            }
        });
        (Sources::at("flaccy-test", &base, &base, &base), asked)
    }

    fn unescaped(path: &str) -> String {
        let mut bytes = Vec::new();
        let mut rest = path.as_bytes();
        while let [first, tail @ ..] = rest {
            rest = tail;
            match (first, tail) {
                (b'%', [high, low, after @ ..]) => {
                    let digits = [*high, *low];
                    bytes.push(u8::from_str_radix(std::str::from_utf8(&digits).unwrap(), 16).unwrap());
                    rest = after;
                }
                _ => bytes.push(*first),
            }
        }
        String::from_utf8(bytes).unwrap()
    }

    fn deezer_album(home: &str, title: &str, artist: &str) -> String {
        format!(r#"{{"title":"{title}","artist":{{"name":"{artist}"}},"cover_xl":"{home}/cover/{title} by {artist}"}}"#).replace("by ", "by%20").replace("/cover/", "/cover/#")
    }

    fn deezer_artist(name: &str, picture: &str) -> String {
        format!(r#"{{"name":"{name}","picture_xl":"https://cdn/images/artist/{picture}/1000x1000.jpg"}}"#)
    }

    fn data(rows: &[String]) -> (u16, String) {
        (200, format!(r#"{{"data":[{}]}}"#, rows.join(",")))
    }

    fn artists(names: &[&str]) -> (u16, String) {
        let aliases: Vec<String> = names[1..].iter().map(|name| format!(r#"{{"name":"{name}"}}"#)).collect();
        (200, format!(r#"{{"artists":[{{"name":"{}","aliases":[{}]}}]}}"#, names[0], aliases.join(",")))
    }

    #[test]
    fn a_cover_is_only_ever_the_albums_own() {
        let (sources, asked) = stand_in(|home, path| match path {
            path if path.starts_with("/search/album") => data(&[
                deezer_album(home, "Greatest Hits II", "Queen"),
                deezer_album(home, "Greatest Hits", "Queen"),
            ]),
            path if path.starts_with("/ws/2/artist") => artists(&["Somebody Else"]),
            path => (200, path.to_string()),
        });
        assert!(sources.deezer_album_cover("Queen", "Greatest Hits", &[]).unwrap().is_some());
        assert_eq!(sources.deezer_album_cover("The Band", "Greatest Hits", &[]), Ok(None));
        assert_eq!(sources.deezer_album_cover("Unknown Artist", "Greatest Hits", &[]), Ok(None));
        let asked = asked.lock().unwrap().clone();
        let searched: Vec<&String> = asked.iter().filter(|path| path.contains("/search/") || path.contains("/ws/2/")).collect();
        assert_eq!(
            searched,
            [
                "/search/album?q=Queen Greatest Hits&limit=10",
                "/search/album?q=The Band Greatest Hits&limit=10",
                "/ws/2/artist/?query=\"The Band\"&limit=10&fmt=json",
            ]
        );
    }

    #[test]
    fn an_album_not_found_as_tagged_is_searched_by_its_plain_title() {
        let (sources, asked) = stand_in(|home, path| match path {
            path if path.contains("[FLAC]") => data(&[]),
            path if path.starts_with("/search/album") => data(&[deezer_album(home, "The Wall", "Pink Floyd")]),
            path => (200, path.to_string()),
        });
        assert!(sources.deezer_album_cover("Pink Floyd", "The Wall (1979) [FLAC]", &[]).unwrap().is_some());
        let asked = asked.lock().unwrap().clone();
        assert_eq!(asked[0], "/search/album?q=Pink Floyd The Wall (1979) [FLAC]&limit=10");
        assert_eq!(asked[1], "/search/album?q=Pink Floyd The Wall&limit=10");
    }

    #[test]
    fn an_album_under_its_artists_other_name_is_theirs_and_the_names_are_asked_for_once() {
        let (sources, asked) = stand_in(|home, path| match path {
            path if path.starts_with("/search/album") => data(&[
                deezer_album(home, "First Love", "Hikaru Utada"),
                deezer_album(home, "Distance", "Hikaru Utada"),
            ]),
            path if path.starts_with("/ws/2/artist") => artists(&["宇多田ヒカル", "Hikaru Utada"]),
            path => (200, path.to_string()),
        });
        assert!(sources.deezer_album_cover("宇多田ヒカル", "First Love", &[]).unwrap().is_some());
        assert!(sources.deezer_album_cover("宇多田ヒカル", "Distance", &[]).unwrap().is_some());
        assert!(sources.deezer_album_cover("ヒカル", "Distance", &["Hikaru Utada".to_string()]).unwrap().is_some());
        assert_eq!(asked.lock().unwrap().iter().filter(|path| path.starts_with("/ws/2/")).count(), 1);
    }

    #[test]
    fn a_portrait_is_the_artists_own() {
        let (sources, asked) = stand_in(|_, path| match path {
            path if path.starts_with("/search/artist?q=أم كلثوم") => {
                data(&[deezer_artist("Fairuz", "f"), deezer_artist("Umm Kulthum", "u")])
            }
            path if path.starts_with("/search/artist?q=米津玄師") => {
                data(&[deezer_artist("米津玄師", ""), deezer_artist("Kenshi Yonezu", "k")])
            }
            path if path.starts_with("/search/artist?q=The Four Neighbours") => data(&[deezer_artist("4 Non Blondes", "n")]),
            path if path.starts_with("/search/artist?q=Pitbull") => data(&[deezer_artist("Pitbull", "p")]),
            path if path.starts_with("/search/artist") => data(&[]),
            path if path.contains("أم كلثوم") => artists(&["أم كلثوم", "Oum Kalthoum", "Umm Kulthum"]),
            path if path.contains("米津玄師") => artists(&["米津玄師", "Kenshi Yonezu"]),
            path if path.starts_with("/ws/2/artist") => artists(&["Good Neighbours"]),
            path => (200, path.to_string()),
        });
        let picture = |name: &str| sources.deezer_artist_image(name).unwrap().map(|url| url.split('/').nth(5).unwrap().to_string());
        assert_eq!(picture("أم كلثوم").as_deref(), Some("u"));
        assert_eq!(picture("米津玄師").as_deref(), Some("k"));
        assert_eq!(picture("The Four Neighbours"), None);
        assert_eq!(picture("Pitbull feat. Ke$ha").as_deref(), Some("p"));
        assert_eq!(picture("Midnight Owls"), None);
        let before = asked.lock().unwrap().len();
        for name in ["Various Artists", "V.A.", "Unknown Artist", ""] {
            assert_eq!(picture(name), None);
        }
        assert_eq!(asked.lock().unwrap().len(), before);
        assert!(!asked.lock().unwrap().iter().any(|path| path.starts_with("/ws/2/") && path.contains("Pitbull")));
    }

    #[test]
    fn a_refusal_or_a_login_page_is_never_a_miss() {
        let (quota, _) = stand_in(|_, _| (200, r#"{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}"#.into()));
        assert_eq!(quota.deezer_album_cover("Queen", "Jazz", &[]), Err(Failure::RateLimited));
        assert_eq!(quota.deezer_artist_image("Queen"), Err(Failure::RateLimited));
        let (puzzled, _) = stand_in(|_, _| (200, r#"{"error":{"type":"InvalidQueryException","message":"query","code":600}}"#.into()));
        assert_eq!(puzzled.deezer_album_cover("Queen", "Jazz", &[]), Err(Failure::NotFound));
        let (portal, _) = stand_in(|_, _| (200, "<html>Sign in to the hotel's Wi-Fi</html>".into()));
        assert_eq!(portal.deezer_album_cover("Queen", "Jazz", &[]), Err(Failure::Transport));
        assert_eq!(portal.musicbrainz_release("Queen", "Jazz"), Err(Failure::Transport));
        let (busy, _) = stand_in(|home, path| match path {
            path if path.starts_with("/search/album") => data(&[deezer_album(home, "Jazz", "Somebody")]),
            path if path.starts_with("/search/artist") => data(&[deezer_artist("Somebody", "s")]),
            _ => (503, String::new()),
        });
        assert_eq!(busy.deezer_album_cover("Queen", "Jazz", &[]), Err(Failure::RateLimited));
        assert_eq!(busy.deezer_artist_image("Queen"), Err(Failure::RateLimited));
        let (gone, _) = stand_in(|_, _| (404, String::new()));
        assert_eq!(gone.cover_art_archive("release", "r"), Err(Failure::NotFound));
    }

    #[test]
    fn a_question_too_many_is_put_again() {
        let left = Arc::new(Mutex::new(1));
        let (sources, asked) = stand_in(move |home, path| match path {
            path if path.starts_with("/search/album") => {
                let mut left = left.lock().unwrap();
                if *left > 0 {
                    *left -= 1;
                    return (200, r#"{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}"#.into());
                }
                data(&[deezer_album(home, "Jazz", "Queen")])
            }
            path => (200, path.to_string()),
        });
        assert!(sources.deezer_album_cover("Queen", "Jazz", &[]).unwrap().is_some());
        assert_eq!(asked.lock().unwrap().iter().filter(|path| path.starts_with("/search/")).count(), 2);
    }

    #[test]
    fn a_broken_archive_is_left_alone_after_three_covers_and_nobody_else_is() {
        let (sources, asked) = stand_in(|home, path| match path {
            path if path.starts_with("/release") => (500, String::new()),
            path if path.starts_with("/search/album") => data(&[deezer_album(home, "Jazz", "Queen")]),
            path => (200, path.to_string()),
        });
        let release = Release { id: "r".into(), release_group_id: Some("g".into()), ..Release::default() };
        for _ in 0..4 {
            let mut attempt = Attempt::default();
            assert_eq!(sources.release_cover(&release, &mut attempt), None);
            assert_eq!(attempt.verdict(flaccy_shared::enrichment_job::Fields::NONE, flaccy_shared::enrichment_job::Scope::Album), Some(Failure::RateLimited));
            assert!(sources.deezer_album_cover("Queen", "Jazz", &[]).unwrap().is_some());
        }
        let asked = asked.lock().unwrap().iter().filter(|path| path.starts_with("/release")).cloned().collect::<Vec<_>>();
        assert_eq!(asked, ["/release-group/g/front-500", "/release/r/front-500", "/release-group/g/front-500"]);
    }

    #[test]
    fn a_first_release_without_a_year_gives_none() {
        for (date, year) in [("1979-11-30", Some("1979")), ("1979", Some("1979")), ("197", None), ("199\u{e9}", None), ("????-01", None), ("", None)] {
            let text = groups(&[group("g1", "The Wall", "Pink Floyd", &format!(r#""score":100,"first-release-date":"{date}","releases":[{{"id":"r1"}}]"#))]);
            assert_eq!(release(&text, "Pink Floyd", "The Wall").unwrap().year.as_deref(), year, "{date}");
        }
    }

    #[test]
    fn musicbrainz_is_left_alone_once_it_stays_busy_and_covers_keep_coming() {
        let (sources, asked) = stand_in(|home, path| match path {
            path if path.starts_with("/search/album") => data(&[deezer_album(home, "Jazz", "Queen")]),
            path if path.starts_with("/ws/2/") => (503, String::new()),
            path => (200, path.to_string()),
        });
        for _ in 0..6 {
            assert_eq!(sources.musicbrainz_release("Queen", "Jazz"), Err(Failure::RateLimited));
            assert!(sources.deezer_album_cover("Queen", "Jazz", &[]).unwrap().is_some());
        }
        let questions = asked.lock().unwrap().iter().filter(|path| path.starts_with("/ws/2/")).count();
        assert_eq!(questions, 15);
    }
}
