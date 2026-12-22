//! What an artist page knows from MusicBrainz, Wikipedia and Wikidata, kept in
//! the cache directory: the profile found through one of the artist's own
//! records (by name only without one), the opening of their English Wikipedia
//! article, and each member's portrait. A found profile lasts thirty days, a
//! miss seven and a failure an hour, as `flaccy_shared::artist::lookup` rules.
//! Mirrors the Apple clients' `ArtistProfileService` and `ArtistPortraitService`.
//!
//! Every call blocks on the network, so the page runs them off the main thread.

use crate::keys::normalize;
use crate::pacing::{Gate, MUSICBRAINZ};
use flaccy_shared::artist::lookup::{self, Outcome};
use flaccy_shared::artist::profile::ArtistProfile;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::io::Read;
use std::path::PathBuf;
use std::time::Duration;

const REQUEST_TIMEOUT: Duration = Duration::from_secs(12);
const GATE_PATIENCE: Duration = Duration::from_secs(30);
/// How many of an artist's records the lookup asks about before it searches by name.
const RECORD_ATTEMPTS: usize = 2;
const SEARCH_LIMIT: &str = "5";
const STORY_LANGUAGE: &str = "en";
const PORTRAIT_FOUND_SECONDS: i64 = 30 * 86_400;
const PORTRAIT_MISSING_SECONDS: i64 = 7 * 86_400;
const MAX_PORTRAIT_BYTES: u64 = 8 << 20;
const PORTRAIT_INDEX: &str = "portraits.json";

/// Where the answers are kept, under the user's cache directory.
pub fn cache_folder() -> PathBuf {
    dirs::cache_dir()
        .unwrap_or_else(std::env::temp_dir)
        .join("flaccy")
        .join("artist-profiles")
}

/// The opening of a Wikipedia article about an artist, and the Grokipedia
/// page about them when Grokipedia has one.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ArtistStory {
    pub text: String,
    pub language: String,
    pub url: String,
    #[serde(default)]
    pub grokipedia: Option<String>,
}

/// One answer about an artist and when it was asked for.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ProfileRecord {
    pub outcome: Outcome,
    pub fetched_unix: i64,
    pub profile: Option<ArtistProfile>,
    pub story: Option<ArtistStory>,
    /// Whether Grokipedia was asked about the story's artist, so a record
    /// kept from before Flaccy linked to Grokipedia asks again.
    #[serde(default)]
    pub grokipedia_checked: bool,
}

impl ProfileRecord {
    fn bare(outcome: Outcome, now_unix: i64) -> Self {
        Self {
            outcome,
            fetched_unix: now_unix,
            profile: None,
            story: None,
            grokipedia_checked: false,
        }
    }

    /// Whether the record answers today: fresh, and asked about Grokipedia
    /// wherever it holds a story.
    fn is_current(&self, now_unix: i64) -> bool {
        lookup::is_fresh(self.outcome, self.fetched_unix, now_unix) && (self.story.is_none() || self.grokipedia_checked)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
struct PortraitEntry {
    url: Option<String>,
    checked_unix: i64,
}

/// The services, each behind its own base address so a test can stand one in,
/// and the directory the answers are kept in.
pub struct Sources {
    agent: ureq::Agent,
    gate: Option<&'static Gate>,
    musicbrainz: String,
    wikidata: String,
    sparql: String,
    wikipedia: String,
    grokipedia: String,
    cache: PathBuf,
}

impl Sources {
    /// The public services, asked as `user_agent`, answers kept under the
    /// user's cache directory.
    pub fn new(user_agent: &str) -> Self {
        Self::at(
            user_agent,
            Some(&MUSICBRAINZ),
            [
                "https://musicbrainz.org",
                "https://www.wikidata.org",
                "https://query.wikidata.org",
                "https://en.wikipedia.org",
                "https://grokipedia.com",
            ],
            cache_folder(),
        )
    }

    /// Services at other addresses (MusicBrainz, Wikidata, its query service,
    /// Wikipedia, Grokipedia), for tests.
    pub fn at(user_agent: &str, gate: Option<&'static Gate>, bases: [&str; 5], cache: PathBuf) -> Self {
        let [musicbrainz, wikidata, sparql, wikipedia, grokipedia] = bases.map(|base| base.trim_end_matches('/').to_string());
        Self {
            agent: ureq::AgentBuilder::new()
                .timeout(REQUEST_TIMEOUT)
                .user_agent(user_agent)
                .build(),
            gate,
            musicbrainz,
            wikidata,
            sparql,
            wikipedia,
            grokipedia,
            cache,
        }
    }

    /// The answer kept for `artist` (or the MusicBrainz artist `mbid`), fresh
    /// or not, without asking anyone.
    pub fn stored(&self, artist: &str, mbid: Option<&str>) -> Option<ProfileRecord> {
        let text = std::fs::read_to_string(self.record_path(artist, mbid)).ok()?;
        serde_json::from_str(&text).ok()
    }

    /// The profile of `artist`, kept while it is fresh, else asked for and
    /// kept. `records` are titles of the artist's own records, the one with
    /// the most songs first.
    pub fn profile(&self, artist: &str, mbid: Option<&str>, records: &[String], now_unix: i64) -> ProfileRecord {
        if let Some(stored) = self.stored(artist, mbid) {
            if stored.is_current(now_unix) {
                return stored;
            }
        }
        let record = self.resolve(artist, mbid, records, now_unix);
        self.keep(&self.record_path(artist, mbid), &record);
        record
    }

    fn resolve(&self, artist: &str, mbid: Option<&str>, records: &[String], now_unix: i64) -> ProfileRecord {
        let mut failed = false;
        let mut found = mbid.filter(|id| !id.is_empty()).map(str::to_string);
        for record in records.iter().take(RECORD_ATTEMPTS) {
            if found.is_some() {
                break;
            }
            let query = lookup::release_group_query(artist, record);
            match self.musicbrainz_json("release-group/", &[("query", &query), ("limit", SEARCH_LIMIT)]) {
                Ok(text) => found = lookup::mbid_from_release_groups(&text, artist),
                Err(()) => failed = true,
            }
        }
        if found.is_none() {
            let query = lookup::artist_query(artist);
            match self.musicbrainz_json("artist/", &[("query", &query), ("limit", SEARCH_LIMIT)]) {
                Ok(text) => found = lookup::mbid_from_artist_search(&text, artist),
                Err(()) => failed = true,
            }
        }
        let Some(found) = found else {
            crate::logger::info(
                "artist",
                &format!("profile: MusicBrainz has no match for an artist (failed: {failed})"),
            );
            return ProfileRecord::bare(if failed { Outcome::Failed } else { Outcome::Missing }, now_unix);
        };
        let profile = match self.musicbrainz_json(&format!("artist/{found}"), &[("inc", "artist-rels+url-rels+genres")]) {
            Ok(text) => match ArtistProfile::decode(&text) {
                Some(profile) => profile,
                None => return ProfileRecord::bare(Outcome::Missing, now_unix),
            },
            Err(()) => return ProfileRecord::bare(Outcome::Failed, now_unix),
        };
        let story = self.story(&profile);
        ProfileRecord {
            outcome: Outcome::Found,
            fetched_unix: now_unix,
            profile: Some(profile),
            story,
            grokipedia_checked: true,
        }
    }

    /// The English Wikipedia article Wikidata links the artist to.
    fn story(&self, profile: &ArtistProfile) -> Option<ArtistStory> {
        let item = profile.wikidata.as_deref()?;
        let sitelinks = self
            .text(
                &format!("{}/w/api.php", self.wikidata),
                &[("action", "wbgetentities"), ("ids", item), ("props", "sitelinks"), ("format", "json")],
            )
            .ok()?;
        let (language, title) = lookup::wikipedia_article(&sitelinks, item, &[STORY_LANGUAGE])?;
        let page = self
            .text(
                &format!("{}/w/api.php", self.wikipedia),
                &[
                    ("action", "query"),
                    ("format", "json"),
                    ("formatversion", "2"),
                    ("prop", "extracts|info"),
                    ("inprop", "url"),
                    ("explaintext", "1"),
                    ("exsectionformat", "wiki"),
                    ("exintro", "1"),
                    ("redirects", "1"),
                    ("titles", &title),
                ],
            )
            .ok()?;
        let text = lookup::wikipedia_intro(&page)?;
        let url = serde_json::from_str::<serde_json::Value>(&page)
            .ok()
            .and_then(|value| value.pointer("/query/pages/0/fullurl")?.as_str().map(str::to_string))
            .unwrap_or_else(|| format!("{}/wiki/{}", self.wikipedia, title.replace(' ', "_")));
        let grokipedia = self.grokipedia_page(&title);
        Some(ArtistStory {
            text,
            language,
            url,
            grokipedia,
        })
    }

    /// The Grokipedia page filed under the English Wikipedia `title`, when a
    /// HEAD request answers 200; a missing page or an error leaves Wikipedia
    /// as the only link.
    fn grokipedia_page(&self, title: &str) -> Option<String> {
        let url = format!("{}{}", self.grokipedia, lookup::grokipedia_path(title)?);
        match self.agent.head(&url).call() {
            Ok(response) if response.status() == 200 => Some(url),
            _ => None,
        }
    }

    /// The Commons address of each member's photo Wikidata has, by MusicBrainz
    /// id. One query asks for every id not checked lately; a found photo is
    /// kept for thirty days and a missing one for seven.
    pub fn portraits(&self, mbids: &[String], now_unix: i64) -> HashMap<String, String> {
        let wanted: Vec<String> = mbids.iter().map(|id| id.to_lowercase()).collect();
        let path = self.cache.join(PORTRAIT_INDEX);
        let mut index: HashMap<String, PortraitEntry> = std::fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        let stale: Vec<&str> = wanted
            .iter()
            .filter(|id| !index.get(id.as_str()).is_some_and(|entry| portrait_is_fresh(entry, now_unix)))
            .map(String::as_str)
            .collect();
        if let Some(query) = lookup::portrait_query(&stale) {
            match self.text(&format!("{}/sparql", self.sparql), &[("format", "json"), ("query", &query)]) {
                Ok(text) => {
                    let found = lookup::portraits(&text);
                    crate::logger::info(
                        "artist",
                        &format!("member portraits: Wikidata has {} of {}", found.len(), stale.len()),
                    );
                    for id in &stale {
                        let entry = PortraitEntry {
                            url: found.get(*id).cloned(),
                            checked_unix: now_unix,
                        };
                        index.insert(id.to_string(), entry);
                    }
                    self.keep(&path, &index);
                }
                Err(()) => crate::logger::warn("artist", "member portraits: Wikidata did not answer"),
            }
        }
        wanted
            .into_iter()
            .filter_map(|id| {
                let url = index.get(&id)?.url.clone()?;
                Some((id, url))
            })
            .collect()
    }

    /// The bytes of a Wikimedia Commons file such as a member's portrait. Any
    /// other host is refused.
    pub fn commons_file(&self, url: &str) -> Option<Vec<u8>> {
        if !is_commons(url) {
            return None;
        }
        let response = self.agent.get(url).call().ok()?;
        let mut data = Vec::new();
        response
            .into_reader()
            .take(MAX_PORTRAIT_BYTES)
            .read_to_end(&mut data)
            .ok()?;
        (!data.is_empty()).then_some(data)
    }

    fn musicbrainz_json(&self, path: &str, query: &[(&str, &str)]) -> Result<String, ()> {
        if let Some(gate) = self.gate {
            gate.wait_turn(GATE_PATIENCE).map_err(|_| ())?;
        }
        let mut params = query.to_vec();
        params.push(("fmt", "json"));
        let url = format!("{}/ws/2/{path}", self.musicbrainz);
        let result = self.text(&url, &params);
        if result.is_err() {
            crate::logger::warn("artist", &format!("profile: MusicBrainz did not answer {path}"));
        }
        result
    }

    fn text(&self, url: &str, query: &[(&str, &str)]) -> Result<String, ()> {
        let mut request = self.agent.get(url);
        for (key, value) in query {
            request = request.query(key, value);
        }
        match request.call() {
            Ok(response) => response.into_string().map_err(|_| ()),
            Err(ureq::Error::Status(code @ (429 | 503), response)) => {
                if let Some(gate) = self.gate {
                    let asked = response
                        .header("Retry-After")
                        .and_then(|value| value.trim().parse::<u64>().ok())
                        .unwrap_or(5);
                    gate.throttled(Duration::from_secs(asked.clamp(1, 600)));
                }
                crate::logger::warn("artist", &format!("{url} answered {code}"));
                Err(())
            }
            Err(_) => Err(()),
        }
    }

    fn record_path(&self, artist: &str, mbid: Option<&str>) -> PathBuf {
        let key = match mbid.filter(|id| !id.is_empty()) {
            Some(id) => format!("mbid:{}", id.to_lowercase()),
            None => format!("name:{}", normalize(artist)),
        };
        let digest = hex::encode(Sha256::digest(key.as_bytes()));
        self.cache.join(format!("{digest}.json"))
    }

    fn keep<T: Serialize>(&self, path: &std::path::Path, value: &T) {
        let written = std::fs::create_dir_all(&self.cache).and_then(|()| {
            let text = serde_json::to_string(value).map_err(std::io::Error::other)?;
            let temporary = path.with_extension("json.part");
            std::fs::write(&temporary, text)?;
            std::fs::rename(&temporary, path)
        });
        if let Err(err) = written {
            crate::logger::warn("artist", &format!("artist profile could not be kept: {err}"));
        }
    }
}

fn portrait_is_fresh(entry: &PortraitEntry, now_unix: i64) -> bool {
    let lifetime = if entry.url.is_some() {
        PORTRAIT_FOUND_SECONDS
    } else {
        PORTRAIT_MISSING_SECONDS
    };
    now_unix >= entry.checked_unix && now_unix - entry.checked_unix < lifetime
}

/// Whether `url` is an https file on Wikimedia Commons or its upload host.
fn is_commons(url: &str) -> bool {
    let Some(rest) = url.strip_prefix("https://") else {
        return false;
    };
    let host = rest.split(['/', '?', '#']).next().unwrap_or("");
    matches!(host, "commons.wikimedia.org" | "upload.wikimedia.org")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Write};
    use std::sync::{Arc, Mutex};

    macro_rules! fixture {
        ($name:literal) => {
            include_str!(concat!(
                "../../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/MusicBrainz/",
                $name,
                ".json"
            ))
        };
    }

    const NOW: i64 = 1_800_000_000;

    /// A stand-in for every service: each request gets the next answer, and
    /// the request lines are recorded.
    fn stub(answers: Vec<(u16, String)>) -> (String, Arc<Mutex<Vec<String>>>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let seen = Arc::new(Mutex::new(Vec::new()));
        let log = seen.clone();
        std::thread::spawn(move || {
            for (status, body) in answers {
                let Ok((mut stream, _)) = listener.accept() else { return };
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut first = String::new();
                reader.read_line(&mut first).unwrap();
                log.lock().unwrap().push(first.trim().to_string());
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap() == 0 || line == "\r\n" {
                        break;
                    }
                }
                let reply = format!(
                    "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                stream.write_all(reply.as_bytes()).unwrap();
            }
        });
        (base, seen)
    }

    fn sources(base: &str, cache: &std::path::Path) -> Sources {
        Sources::at("flaccy-test", None, [base, base, base, base, base], cache.to_path_buf())
    }

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("flaccy-artist-profile-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        dir
    }

    fn intro_answer() -> String {
        serde_json::json!({
            "query": {"pages": [{
                "title": "Nirvana (band)",
                "fullurl": "https://en.wikipedia.org/wiki/Nirvana_(band)",
                "extract": "Nirvana was an American rock band formed in  Aberdeen, Washington, in 1987."
            }]}
        })
        .to_string()
    }

    #[test]
    fn a_record_finds_the_artist_and_the_answer_is_kept() {
        let cache = scratch("found");
        let (base, seen) = stub(vec![
            (200, fixture!("search-release-group-nevermind").to_string()),
            (200, fixture!("artist-nirvana").to_string()),
            (200, fixture!("wikidata-nirvana-sitelinks").to_string()),
            (200, intro_answer()),
            (200, String::new()),
        ]);
        let sources = sources(&base, &cache);
        let record = sources.profile("Nirvana", None, &["Nevermind".to_string()], NOW);
        assert_eq!(record.outcome, Outcome::Found);
        let profile = record.profile.as_ref().unwrap();
        assert_eq!(profile.name, "Nirvana");
        let story = record.story.as_ref().unwrap();
        assert_eq!(
            story.text,
            "Nirvana was an American rock band formed in Aberdeen, Washington, in 1987."
        );
        assert_eq!(story.url, "https://en.wikipedia.org/wiki/Nirvana_(band)");
        assert_eq!(story.grokipedia, Some(format!("{base}/page/Nirvana_(band)")));
        assert!(record.grokipedia_checked);
        let requests = seen.lock().unwrap().clone();
        assert_eq!(requests.len(), 5);
        assert!(requests[0].contains("/ws/2/release-group/?query="));
        assert!(requests[1].contains("inc=artist-rels%2Burl-rels%2Bgenres"));
        assert!(requests[2].contains("action=wbgetentities"));
        assert!(requests[3].contains("exintro=1"));
        assert_eq!(requests[4], "HEAD /page/Nirvana_(band) HTTP/1.1");

        let again = sources.profile("Nirvana", None, &["Nevermind".to_string()], NOW + 86_400);
        assert_eq!(again, record);
        assert_eq!(sources.stored("nirvana", None), Some(record));
        let _ = std::fs::remove_dir_all(&cache);
    }

    #[test]
    fn a_server_error_is_a_failure_kept_only_an_hour() {
        let cache = scratch("failed");
        let (base, _) = stub(vec![(500, String::new()), (500, String::new())]);
        let sources = sources(&base, &cache);
        let record = sources.profile("Nobody", None, &["Nothing".to_string()], NOW);
        assert_eq!(record.outcome, Outcome::Failed);
        assert!(lookup::is_fresh(record.outcome, record.fetched_unix, NOW + 60));
        assert!(!lookup::is_fresh(record.outcome, record.fetched_unix, NOW + 3_600));
        let _ = std::fs::remove_dir_all(&cache);
    }

    #[test]
    fn portraits_ask_once_for_the_ids_not_checked_lately() {
        let cache = scratch("portraits");
        let (base, seen) = stub(vec![(200, fixture!("wikidata-portraits").to_string())]);
        let sources = sources(&base, &cache);
        let krist = "ac05e29f-0561-4445-bb26-5562d2389531".to_string();
        let nobody = "00000000-0000-0000-0000-000000000000".to_string();
        let first = sources.portraits(&[krist.to_uppercase(), nobody.clone()], NOW);
        assert_eq!(
            first.get(&krist).map(String::as_str),
            Some("https://commons.wikimedia.org/wiki/Special:FilePath/Krist%20Novoselic%2015A.jpg?width=400")
        );
        assert!(!first.contains_key(&nobody));
        let second = sources.portraits(&[krist.clone(), nobody.clone()], NOW + 86_400);
        assert_eq!(second, first);
        assert_eq!(seen.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(&cache);
    }

    #[test]
    fn only_commons_files_are_fetched() {
        assert!(is_commons("https://commons.wikimedia.org/wiki/Special:FilePath/A.jpg?width=400"));
        assert!(is_commons("https://upload.wikimedia.org/wikipedia/commons/a/a1/A.jpg"));
        assert!(!is_commons("http://commons.wikimedia.org/wiki/A.jpg"));
        assert!(!is_commons("https://commons.wikimedia.org.evil.example/A.jpg"));
        assert!(!is_commons("https://example.com/?commons.wikimedia.org"));
    }
}
