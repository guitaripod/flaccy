//! Looking up what an album's or an artist's files do not say, shared by the
//! Linux client and Flaccy Server: the release's year, genre and MusicBrainz
//! id, a front cover from the Cover Art Archive or Deezer, and an artist's
//! photo from Deezer. None of these sources needs a key. Requests to
//! MusicBrainz and Deezer wait their turn at the gates in [`crate::pacing`];
//! deciding which albums are due and storing the answers is the caller's.

use std::collections::HashSet;
use std::io::Read;
use std::sync::OnceLock;
use std::time::Duration;

use flaccy_shared::enrichment_job::Failure;
use flaccy_shared::lyrics::clean_title;

use crate::lrclib::url_encode;
use crate::pacing::{Gate, DEEZER, MUSICBRAINZ};

/// How long one request may take before it counts as unanswered.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(15);

/// The most a downloaded picture may weigh; anything larger is cut off.
const MAX_PICTURE_BYTES: u64 = 20 * 1024 * 1024;

/// How long a lookup waits for a gate that is cooling down before it gives up
/// and reports the source as busy.
const GATE_PATIENCE: Duration = Duration::from_secs(30);

/// MusicBrainz's list of genres (`/ws/2/genre/all?fmt=txt`), one a line. Its
/// tags are free text ("1979", "title on cover", an artist's name); only those
/// on this list are genres, the same rule MusicBrainz's own `inc=genres`
/// applies. The Apple clients bundle the same file.
const GENRE_LIST: &str = include_str!("../../data/musicbrainz-genres.txt");

/// How many release groups a search weighs before giving up on a match.
const SEARCH_LIMIT: usize = 5;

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
}

/// The sources, each behind its own base address so a test can stand one in.
pub struct Sources {
    agent: ureq::Agent,
    musicbrainz: String,
    cover_art_archive: String,
    deezer: String,
}

impl Sources {
    /// The public sources, asked as `user_agent`. MusicBrainz refuses clients
    /// that do not name themselves and a way to reach their maker.
    pub fn new(user_agent: &str) -> Self {
        Self::at(
            user_agent,
            "https://musicbrainz.org",
            "https://coverartarchive.org",
            "https://api.deezer.com",
        )
    }

    /// Sources at other addresses, for tests and drills.
    pub fn at(user_agent: &str, musicbrainz: &str, cover_art_archive: &str, deezer: &str) -> Self {
        Self {
            agent: ureq::AgentBuilder::new().timeout(REQUEST_TIMEOUT).user_agent(user_agent).build(),
            musicbrainz: musicbrainz.trim_end_matches('/').to_string(),
            cover_art_archive: cover_art_archive.trim_end_matches('/').to_string(),
            deezer: deezer.trim_end_matches('/').to_string(),
        }
    }

    /// The MusicBrainz release group that is `album` by `artist`, `None` when
    /// it knows of none whose title agrees. A release group is the album
    /// across all its pressings, so its year is the first release's, not a
    /// reissue's.
    pub fn musicbrainz_release(&self, artist: &str, album: &str) -> Result<Option<Release>, Failure> {
        let query = format!("releasegroup:({}) AND artist:({})", lucene_escaped(album), lucene_escaped(artist));
        let url = format!(
            "{}/ws/2/release-group/?query={}&limit={SEARCH_LIMIT}&fmt=json",
            self.musicbrainz,
            url_encode(&query)
        );
        let text = self.text(&url, Some(&MUSICBRAINZ))?;
        Ok(parse_musicbrainz_release_group(&text, album))
    }

    /// The Cover Art Archive's front cover of a MusicBrainz `release` or
    /// `release-group`, downsized to 500 pixels.
    pub fn cover_art_archive(&self, entity: &str, mbid: &str) -> Result<Vec<u8>, Failure> {
        self.download(&format!("{}/{entity}/{mbid}/front-500", self.cover_art_archive))
    }

    /// Deezer's cover for `album` by `artist`, a broad catalog fallback for
    /// releases MusicBrainz and the Cover Art Archive do not have.
    pub fn deezer_album_cover(&self, artist: &str, album: &str) -> Result<Option<Vec<u8>>, Failure> {
        let query = format!("artist:\"{artist}\" album:\"{album}\"");
        let url = format!("{}/search/album?q={}&limit=1", self.deezer, url_encode(&query));
        let text = self.text(&url, Some(&DEEZER))?;
        match parse_deezer_album_cover(&text) {
            Some(cover) => self.download(&cover).map(Some),
            None => Ok(None),
        }
    }

    /// The address of Deezer's photo of `artist`, a real portrait unlike
    /// Last.fm's placeholder.
    pub fn deezer_artist_image(&self, artist: &str) -> Result<Option<String>, Failure> {
        let url = format!("{}/search/artist?q={}&limit=1", self.deezer, url_encode(artist));
        let text = self.text(&url, Some(&DEEZER))?;
        Ok(parse_deezer_artist_image(&text))
    }

    /// The bytes at `url`, at most [`MAX_PICTURE_BYTES`]; an empty answer is a
    /// miss.
    pub fn download(&self, url: &str) -> Result<Vec<u8>, Failure> {
        let response = self.agent.get(url).call().map_err(|err| classify(&err))?;
        let mut data = Vec::new();
        response
            .into_reader()
            .take(MAX_PICTURE_BYTES)
            .read_to_end(&mut data)
            .map_err(|_| Failure::Transport)?;
        if data.is_empty() {
            Err(Failure::NotFound)
        } else {
            Ok(data)
        }
    }

    fn text(&self, url: &str, gate: Option<&Gate>) -> Result<String, Failure> {
        if let Some(gate) = gate {
            gate.wait_turn(GATE_PATIENCE).map_err(|_| Failure::RateLimited)?;
        }
        match self.agent.get(url).call() {
            Ok(response) => response.into_string().map_err(|_| Failure::Transport),
            Err(err) => {
                if let (Some(gate), ureq::Error::Status(429 | 503, response)) = (gate, &err) {
                    let asked = response
                        .header("Retry-After")
                        .and_then(|value| value.trim().parse::<u64>().ok())
                        .unwrap_or(5);
                    gate.throttled(Duration::from_secs(asked.clamp(1, 600)));
                }
                Err(classify(&err))
            }
        }
    }
}

/// A source that answered with an HTTP status told us something; a socket that
/// never opened, or a captive portal handing back HTML, told us nothing. Only
/// the first kind may ever push an entity toward its terminal state.
pub fn classify(error: &ureq::Error) -> Failure {
    match error {
        ureq::Error::Status(429, _) => Failure::RateLimited,
        ureq::Error::Status(400 | 404 | 410, _) => Failure::NotFound,
        ureq::Error::Status(_, _) => Failure::Transport,
        ureq::Error::Transport(_) => Failure::Transport,
    }
}

/// `text` with Lucene's operators escaped, so a title such as "Star Wars: The
/// Old Republic" or "M.I.A.M.I." is searched as words, not as a field name or
/// a wildcard.
fn lucene_escaped(text: &str) -> String {
    let mut escaped = String::with_capacity(text.len());
    for character in text.chars() {
        if "+-&|!(){}[]^\"~*?:\\/".contains(character) {
            escaped.push('\\');
        }
        escaped.push(character);
    }
    escaped
}

/// How well a release group's title agrees with the album's: `2` when they
/// match once edition decoration is removed ("Hybrid Theory (20th Anniversary
/// Edition)"), `1` when they match once every bracket is removed ("Sexy
/// People (The Fiat Song)"), `None` when they are different records ("The
/// Interview" is not "The Interview Sessions").
fn title_agreement(album: &str, candidate: &str) -> Option<u8> {
    let cleaned = comparable(&clean_title(album));
    if !cleaned.is_empty() && cleaned == comparable(&clean_title(candidate)) {
        return Some(2);
    }
    let bare = comparable(&without_brackets(album));
    (!bare.is_empty() && bare == comparable(&without_brackets(candidate))).then_some(1)
}

/// Letters and digits alone, lowercased, without a trailing "EP" or "Single",
/// so punctuation, apostrophes and spacing never decide a match.
fn comparable(title: &str) -> String {
    let lowered = title.to_lowercase();
    let words: Vec<&str> = lowered.split(|c: char| !c.is_alphanumeric()).filter(|word| !word.is_empty()).collect();
    let kept = match words.split_last() {
        Some((last, rest)) if !rest.is_empty() && matches!(*last, "ep" | "single") => rest,
        _ => &words[..],
    };
    kept.concat()
}

fn without_brackets(title: &str) -> String {
    let mut depth = 0usize;
    let mut kept = String::with_capacity(title.len());
    for character in title.chars() {
        match character {
            '(' | '[' | '{' => depth += 1,
            ')' | ']' | '}' => depth = depth.saturating_sub(1),
            _ if depth == 0 => kept.push(character),
            _ => {}
        }
    }
    kept
}

/// The release group of a MusicBrainz search answer that is `album`: the one
/// whose title agrees best, then the best scored, then the one with the most
/// releases (the album itself rather than a stray single of the same name).
/// Its year is its first release's, its genre the most-voted of its tags that
/// is a genre, and its id the release whose cover is asked for after the
/// group's.
pub fn parse_musicbrainz_release_group(text: &str, album: &str) -> Option<Release> {
    let json: serde_json::Value = serde_json::from_str(text).ok()?;
    let groups = json["release-groups"].as_array()?;
    let (_, group) = groups
        .iter()
        .enumerate()
        .filter_map(|(index, group)| {
            let agreement = title_agreement(album, group["title"].as_str()?)?;
            group["releases"][0]["id"].as_str()?;
            let score = group["score"].as_i64().unwrap_or(0);
            let releases = group["releases"].as_array().map_or(0, Vec::len);
            Some(((agreement, score, releases, std::cmp::Reverse(index)), group))
        })
        .max_by_key(|(rank, _)| *rank)?;
    let year = group["first-release-date"]
        .as_str()
        .filter(|date| date.len() >= 4 && date[..4].chars().all(|c| c.is_ascii_digit()))
        .map(|date| date[..4].to_string());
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
    })
}

/// The largest cover address of the first album in a Deezer search answer.
pub fn parse_deezer_album_cover(text: &str) -> Option<String> {
    let json: serde_json::Value = serde_json::from_str(text).ok()?;
    json["data"][0]["cover_xl"]
        .as_str()
        .or_else(|| json["data"][0]["cover_big"].as_str())
        .filter(|url| !url.is_empty())
        .map(String::from)
}

/// The largest photo address of the first artist in a Deezer search answer.
/// Deezer answers an artist it has no photo of with a blank placeholder whose
/// address has an empty hash, which is no photo at all.
pub fn parse_deezer_artist_image(text: &str) -> Option<String> {
    let json: serde_json::Value = serde_json::from_str(text).ok()?;
    json["data"][0]["picture_xl"]
        .as_str()
        .or_else(|| json["data"][0]["picture_big"].as_str())
        .filter(|url| !url.is_empty() && !url.contains("/artist//"))
        .map(String::from)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_release_group_gives_its_first_year_and_its_most_voted_genre() {
        let text = r#"{"release-groups":[{"id":"g1","title":"The Wall","score":100,"first-release-date":"1979-11-30",
            "releases":[{"id":"r1"},{"id":"r2"}],
            "tags":[{"count":21,"name":"rock"},{"count":23,"name":"progressive rock"},{"count":40,"name":"1979"},
                    {"count":30,"name":"should be public domain"},{"count":23,"name":"art rock"}]}]}"#;
        assert_eq!(
            parse_musicbrainz_release_group(text, "The Wall"),
            Some(Release {
                id: "r1".into(),
                release_group_id: Some("g1".into()),
                year: Some("1979".into()),
                genre: Some("progressive rock".into()),
            })
        );
    }

    #[test]
    fn tags_that_are_not_genres_give_no_genre() {
        let text = r#"{"release-groups":[{"id":"g1","title":"Sexy People","score":100,"releases":[{"id":"r1"}],
            "tags":[{"count":2,"name":"pitbull"},{"count":1,"name":"title on cover"},{"count":0,"name":"pop"}]}]}"#;
        let release = parse_musicbrainz_release_group(text, "Sexy People").unwrap();
        assert_eq!(release.genre, None);
        assert_eq!(release.year, None);
    }

    #[test]
    fn the_group_whose_title_agrees_wins_and_a_different_record_is_no_match() {
        let text = r#"{"release-groups":[
            {"id":"stray","title":"The Wall","score":100,"first-release-date":"2023","releases":[{"id":"s1"}]},
            {"id":"album","title":"The Wall","score":100,"first-release-date":"1979","releases":[{"id":"a1"},{"id":"a2"}]},
            {"id":"other","title":"The Wall Sessions","score":100,"first-release-date":"2009","releases":[{"id":"o1"},{"id":"o2"},{"id":"o3"}]}]}"#;
        assert_eq!(parse_musicbrainz_release_group(text, "The Wall").unwrap().release_group_id.as_deref(), Some("album"));
        assert_eq!(parse_musicbrainz_release_group(text, "The Interview"), None);
        let decorated = r#"{"release-groups":[{"id":"g","title":"Hybrid Theory (20th anniversary edition)","score":100,"releases":[{"id":"r"}]}]}"#;
        assert!(parse_musicbrainz_release_group(decorated, "Hybrid Theory (20th Anniversary Edition)").is_some());
        let fiat = r#"{"release-groups":[{"id":"g","title":"Sexy People (The Fiat Song)","score":100,"releases":[{"id":"r"}]}]}"#;
        assert!(parse_musicbrainz_release_group(fiat, "Sexy People (Originally Performed by Arianna)").is_some());
        let curly = r#"{"release-groups":[{"id":"g","title":"Messin’ Around","score":100,"releases":[{"id":"r"}]}]}"#;
        assert!(parse_musicbrainz_release_group(curly, "Messin' Around").is_some());
        let ep = r#"{"release-groups":[{"id":"g","title":"Bangarang","score":100,"releases":[{"id":"r"}]}]}"#;
        assert!(parse_musicbrainz_release_group(ep, "Bangarang EP").is_some());
    }

    #[test]
    fn a_search_answer_without_a_usable_group_gives_nothing() {
        assert_eq!(parse_musicbrainz_release_group(r#"{"release-groups":[]}"#, "X"), None);
        assert_eq!(parse_musicbrainz_release_group(r#"{"release-groups":[{"id":"g","title":"X"}]}"#, "X"), None);
        assert_eq!(parse_musicbrainz_release_group("<html>portal</html>", "X"), None);
        let undated = r#"{"release-groups":[{"id":"g","title":"X","first-release-date":"????","releases":[{"id":"r"}]}]}"#;
        assert_eq!(parse_musicbrainz_release_group(undated, "X").unwrap().year, None);
    }

    #[test]
    fn lucene_operators_in_a_title_are_searched_as_text() {
        assert_eq!(lucene_escaped("Star Wars: The Old Republic"), "Star Wars\\: The Old Republic");
        assert_eq!(lucene_escaped("AC/DC (Live) [1992]"), "AC\\/DC \\(Live\\) \\[1992\\]");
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
        let album = r#"{"data":[{"cover_big":"https://c/big.jpg","cover_xl":"https://c/xl.jpg"}]}"#;
        assert_eq!(parse_deezer_album_cover(album).as_deref(), Some("https://c/xl.jpg"));
        assert_eq!(parse_deezer_album_cover(r#"{"data":[]}"#), None);
        let artist = r#"{"data":[{"picture_xl":"https://e-cdns-images.dzcdn.net/images/artist/abc/1000x1000.jpg"}]}"#;
        assert!(parse_deezer_artist_image(artist).is_some());
        let blank = r#"{"data":[{"picture_xl":"https://e-cdns-images.dzcdn.net/images/artist//1000x1000-000000-80-0-0.jpg"}]}"#;
        assert_eq!(parse_deezer_artist_image(blank), None);
    }

    #[test]
    fn a_status_is_an_answer_and_a_dead_socket_is_not() {
        let dead = ureq::get("http://127.0.0.1:9").timeout(Duration::from_millis(200)).call().unwrap_err();
        assert_eq!(classify(&dead), Failure::Transport);
    }
}
