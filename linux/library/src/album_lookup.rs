//! Looking up what an album's or an artist's files do not say, shared by the
//! Linux client and Flaccy Server: the release's year, genre and MusicBrainz
//! id, a front cover from the Cover Art Archive or Deezer, and an artist's
//! photo from Deezer. None of these sources needs a key. Requests to
//! MusicBrainz and Deezer wait their turn at the gates in [`crate::pacing`];
//! deciding which albums are due and storing the answers is the caller's.

use std::io::Read;
use std::time::Duration;

use flaccy_shared::enrichment_job::Failure;

use crate::lrclib::url_encode;
use crate::pacing::{Gate, DEEZER, MUSICBRAINZ};

/// How long one request may take before it counts as unanswered.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(15);

/// The most a downloaded picture may weigh; anything larger is cut off.
const MAX_PICTURE_BYTES: u64 = 20 * 1024 * 1024;

/// How long a lookup waits for a gate that is cooling down before it gives up
/// and reports the source as busy.
const GATE_PATIENCE: Duration = Duration::from_secs(30);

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

    /// The best MusicBrainz release for `album` by `artist`, `None` when it
    /// knows of none.
    pub fn musicbrainz_release(&self, artist: &str, album: &str) -> Result<Option<Release>, Failure> {
        let query = format!("release:{album} AND artist:{artist}");
        let url = format!("{}/ws/2/release/?query={}&limit=1&fmt=json", self.musicbrainz, url_encode(&query));
        let text = self.text(&url, Some(&MUSICBRAINZ))?;
        Ok(parse_musicbrainz_release(&text))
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

/// The first release of a MusicBrainz search answer: its ids, the year of its
/// date and its most-voted tag as the genre.
pub fn parse_musicbrainz_release(text: &str) -> Option<Release> {
    let json: serde_json::Value = serde_json::from_str(text).ok()?;
    let release = json["releases"].as_array()?.first()?;
    let id = release["id"].as_str()?.to_string();
    let release_group_id = release["release-group"]["id"].as_str().map(String::from);
    let year = release["date"]
        .as_str()
        .filter(|date| date.len() >= 4 && date[..4].chars().all(|c| c.is_ascii_digit()))
        .map(|date| date[..4].to_string());
    let genre = release["tags"].as_array().and_then(|tags| {
        tags.iter()
            .max_by_key(|tag| tag["count"].as_i64().unwrap_or(0))
            .and_then(|tag| tag["name"].as_str())
            .map(String::from)
    });
    Some(Release {
        id,
        release_group_id,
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
    fn a_musicbrainz_answer_gives_the_ids_the_year_and_the_most_voted_tag() {
        let text = r#"{"releases":[{"id":"r1","date":"1997-05-21","release-group":{"id":"g1"},
            "tags":[{"count":1,"name":"rock"},{"count":4,"name":"art rock"}]}]}"#;
        assert_eq!(
            parse_musicbrainz_release(text),
            Some(Release {
                id: "r1".into(),
                release_group_id: Some("g1".into()),
                year: Some("1997".into()),
                genre: Some("art rock".into()),
            })
        );
    }

    #[test]
    fn a_musicbrainz_answer_without_a_usable_date_or_release_gives_less() {
        let undated = r#"{"releases":[{"id":"r1","date":"????"}]}"#;
        assert_eq!(parse_musicbrainz_release(undated).unwrap().year, None);
        assert_eq!(parse_musicbrainz_release(r#"{"releases":[]}"#), None);
        assert_eq!(parse_musicbrainz_release("<html>portal</html>"), None);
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
