//! Finding a song's lyrics, shared by the Linux client and Flaccy Server: the
//! lyrics a listener keeps beside the audio (an `.lrc` sidecar or a tag), then
//! LRCLIB, asked a few ways because its exact match is strict. Every request
//! waits its turn at a [`Gate`], so a client or a server scanning a whole
//! library stays inside the pace LRCLIB asks for. Storing what was found is
//! the caller's, in the `lyrics` table through [`crate::db::Db::save_lyrics`].

use std::path::Path;
use std::time::Duration;

use flaccy_shared::lyrics::{
    best_candidate, clean_title, lead_artist, parse_lrc, parse_lyricsfile, tries_next_question,
    Candidate, Document, LyricsFailure, Wanted,
};

use crate::db::LyricsRow;
use crate::pacing::Gate;

/// The generation of the lyrics pipeline that stores rows. Rows saved before
/// line ends and word timing existed hold content that a second look at the
/// server can improve, so they are asked for once more.
pub const REVISION: i64 = 2;

/// How long a remembered miss stands before LRCLIB is asked again — the
/// corpus is community-contributed and grows.
pub const MISS_TTL_DAYS: f64 = 30.0;

/// A miss is stored already this many days old, at most, so a library fetched
/// in one afternoon does not come due for a second pass all at once.
pub const MISS_JITTER_DAYS: f64 = 7.5;

/// A lyrics answer can be a minute of the server's patience; past this the
/// request is given up on.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);
/// The pause before the one retry of a request the server turned away, when it
/// does not say how long to wait, and the bounds on what it may ask for.
const DEFAULT_RETRY_WAIT: f64 = 0.8;
const SHORTEST_RETRY_WAIT: f64 = 0.3;
const LONGEST_RETRY_WAIT: f64 = 3.0;
/// The longest duration, in seconds, LRCLIB's exact-match endpoint accepts;
/// past it the whole question is refused with a 400.
const LONGEST_DURATION: f64 = 3600.0;

/// The song a lookup is for, as the library shows it.
#[derive(Clone, Copy, Debug)]
pub struct SongQuery<'a> {
    pub title: &'a str,
    pub artist: &'a str,
    pub album: &'a str,
    pub duration: f64,
}

/// What LRCLIB, or a file beside the song, holds for it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Fetched {
    pub synced: Option<String>,
    pub plain: Option<String>,
    pub lyricsfile: Option<String>,
    pub instrumental: bool,
}

/// The outcome of asking LRCLIB about one song. A miss is worth remembering;
/// a failure is not, so a flaky network never leaves a song without lyrics
/// for a month.
#[derive(Clone, Debug)]
pub enum Remote {
    Found(Fetched),
    Missing,
    Failed(LyricsFailure),
}

/// One answer to one request.
#[derive(Debug)]
pub enum Reply {
    Body(String),
    NotFound,
    Failed(LyricsFailure),
}

/// One question put to LRCLIB on the way to a song's lyrics.
#[derive(Debug, PartialEq, Eq)]
pub enum Question<'a> {
    Exact {
        title: &'a str,
        artist: &'a str,
        album: Option<&'a str>,
    },
    Search {
        title: &'a str,
        artist: &'a str,
    },
}

/// The duration to send with an exact question, in whole seconds, or `None`
/// when the song's duration is unknown or longer than LRCLIB accepts: the
/// question is then asked without one, which LRCLIB answers as well.
fn duration_param(duration: f64) -> Option<i64> {
    let seconds = duration.round();
    (seconds >= 1.0 && seconds <= LONGEST_DURATION).then_some(seconds as i64)
}

/// Where LRCLIB is. `FLACCY_LRCLIB_URL` names a stand-in for drills that need
/// the server to misbehave: a 503 for a minute, a 429 with a long `Retry-After`.
pub fn lrclib_base() -> String {
    std::env::var("FLACCY_LRCLIB_URL")
        .ok()
        .map(|url| url.trim().trim_end_matches('/').to_string())
        .filter(|url| !url.is_empty())
        .unwrap_or_else(|| "https://lrclib.net".to_string())
}

/// A client of LRCLIB that identifies itself as `user_agent` and paces its
/// requests through `gate`.
pub struct Lrclib {
    agent: ureq::Agent,
    user_agent: String,
    base: String,
    gate: &'static Gate,
}

impl Lrclib {
    pub fn new(user_agent: impl Into<String>, gate: &'static Gate) -> Self {
        Self {
            agent: ureq::AgentBuilder::new().timeout(REQUEST_TIMEOUT).build(),
            user_agent: user_agent.into(),
            base: lrclib_base(),
            gate,
        }
    }

    /// lrclib's exact-match endpoint is strict about the album name and about
    /// the title as tagged, which are the commonest causes of a false 404. So:
    /// try the full signature, then drop the album, then the title and artist
    /// with edition decoration and featuring credits removed, then the fuzzy
    /// search endpoint, ranking its results here (the endpoint itself is
    /// duration-blind).
    pub fn lookup(&self, song: &SongQuery) -> Remote {
        lookup_through(song, &mut |question| match question {
            Question::Exact { title, artist, album } => self.get_exact(title, artist, *album, song.duration),
            Question::Search { title, artist } => self.search_fallback(song, title, artist),
        })
    }

    fn get_exact(&self, title: &str, artist: &str, album: Option<&str>, duration: f64) -> Remote {
        let mut url = format!(
            "{}/api/get?track_name={}&artist_name={}",
            self.base,
            url_encode(title),
            url_encode(artist)
        );
        if let Some(album) = album {
            url.push_str(&format!("&album_name={}", url_encode(album)));
        }
        if let Some(seconds) = duration_param(duration) {
            url.push_str(&format!("&duration={seconds}"));
        }
        match request_through(self.gate, &self.agent, &self.user_agent, &url) {
            Reply::Body(body) => parse_record(&body).unwrap_or(Remote::Missing),
            Reply::NotFound => Remote::Missing,
            Reply::Failed(failure) => Remote::Failed(failure),
        }
    }

    fn search_fallback(&self, song: &SongQuery, title: &str, artist: &str) -> Remote {
        let url = format!(
            "{}/api/search?track_name={}&artist_name={}",
            self.base,
            url_encode(title),
            url_encode(artist)
        );
        let body = match request_through(self.gate, &self.agent, &self.user_agent, &url) {
            Reply::Body(body) => body,
            Reply::NotFound => return Remote::Missing,
            Reply::Failed(failure) => return Remote::Failed(failure),
        };
        best_search_result(song, title, artist, &body)
    }
}

/// The search result that best matches the song, ranked by
/// `flaccy_shared::lyrics::best_candidate`.
fn best_search_result(song: &SongQuery, title: &str, artist: &str, body: &str) -> Remote {
    let Ok(records) = serde_json::from_str::<Vec<serde_json::Value>>(body) else {
        return Remote::Missing;
    };
    let titles: Vec<String> = records
        .iter()
        .map(|record| clean_title(record["trackName"].as_str().unwrap_or_default()))
        .collect();
    let artists: Vec<String> = records
        .iter()
        .map(|record| lead_artist(record["artistName"].as_str().unwrap_or_default()))
        .collect();
    let candidates: Vec<Candidate> = records
        .iter()
        .enumerate()
        .map(|(index, record)| Candidate {
            title: &titles[index],
            artist: &artists[index],
            album: record["albumName"].as_str().unwrap_or_default(),
            duration: record["duration"].as_f64().unwrap_or(0.0),
            has_synced: is_filled(record["syncedLyrics"].as_str()),
            has_word_sync: record["hasWordSync"].as_bool().unwrap_or(false),
        })
        .collect();
    let wanted = Wanted {
        title,
        artist,
        album: song.album,
        duration: song.duration,
    };
    match best_candidate(&wanted, &candidates) {
        Some((index, score)) => {
            crate::logger::info(
                "lyrics",
                &format!("lrclib search matched {} — {} (score {score:.2})", song.title, song.artist),
            );
            record_from_value(&records[index]).unwrap_or(Remote::Missing)
        }
        None => Remote::Missing,
    }
}

/// Asks the questions in order until one is answered with lyrics. A question
/// lrclib answered "busy" does not end the lookup, because lrclib is still
/// working on it and the plainer ones after it are often answered at once; if
/// none of the others finds the song either, the lookup failed rather than
/// came up empty, since the busy question might have found it. Any other
/// failure ends the lookup, as the server is not answering at all.
pub fn lookup_through(song: &SongQuery, ask: &mut dyn FnMut(&Question) -> Remote) -> Remote {
    let title = clean_title(song.title);
    let artist = lead_artist(song.artist);

    let mut questions: Vec<Question> = Vec::new();
    if !song.album.trim().is_empty() {
        questions.push(Question::Exact {
            title: song.title,
            artist: song.artist,
            album: Some(song.album),
        });
    }
    questions.push(Question::Exact {
        title: song.title,
        artist: song.artist,
        album: None,
    });
    if title != song.title || artist != song.artist {
        questions.push(Question::Exact {
            title: &title,
            artist: &artist,
            album: None,
        });
    }
    questions.push(Question::Search {
        title: &title,
        artist: &artist,
    });

    let mut busy = None;
    for question in &questions {
        match ask(question) {
            Remote::Found(fetched) => return Remote::Found(fetched),
            Remote::Missing => {}
            Remote::Failed(failure) if tries_next_question(failure) => busy = Some(failure),
            Remote::Failed(failure) => return Remote::Failed(failure),
        }
    }
    match busy {
        Some(failure) => Remote::Failed(failure),
        None => Remote::Missing,
    }
}

/// One GET, retried once when the server is overloaded or throttling, waiting
/// as long as it asks within reason. A 404 is an answer, not a failure. Every
/// attempt waits its turn at `gate`, and a 429 starts the gate's cooldown for
/// the full time the server asked, so a request that would break that promise
/// is not sent.
pub fn request_through(gate: &Gate, agent: &ureq::Agent, user_agent: &str, url: &str) -> Reply {
    let mut last_failure = LyricsFailure::Unreachable;
    for attempt in 0..2 {
        if gate.wait_turn(Duration::from_secs_f64(LONGEST_RETRY_WAIT)).is_err() {
            return Reply::Failed(LyricsFailure::Busy);
        }
        match agent.get(url).set("User-Agent", user_agent).call() {
            Ok(response) => {
                return response
                    .into_string()
                    .map(Reply::Body)
                    .unwrap_or(Reply::Failed(LyricsFailure::Unreachable));
            }
            Err(ureq::Error::Status(404, _)) => return Reply::NotFound,
            Err(ureq::Error::Status(code, response)) if code == 429 || code >= 500 => {
                let asked = response
                    .header("Retry-After")
                    .and_then(|value| value.trim().parse::<f64>().ok())
                    .unwrap_or(DEFAULT_RETRY_WAIT)
                    .max(SHORTEST_RETRY_WAIT);
                last_failure = LyricsFailure::from_status(code);
                if code == 429 {
                    gate.throttled(Duration::from_secs_f64(asked));
                }
                if attempt == 1 {
                    break;
                }
                if code != 429 {
                    std::thread::sleep(Duration::from_secs_f64(asked.min(LONGEST_RETRY_WAIT)));
                }
            }
            Err(err) => {
                crate::logger::warn("lyrics", &format!("lrclib request failed: {err}"));
                return Reply::Failed(failure_of(&err));
            }
        }
    }
    Reply::Failed(last_failure)
}

/// What a transport or status error from lrclib means to the listener.
fn failure_of(err: &ureq::Error) -> LyricsFailure {
    match err {
        ureq::Error::Status(code, _) => LyricsFailure::from_status(*code),
        ureq::Error::Transport(transport) => {
            let timed_out = std::error::Error::source(transport)
                .and_then(|source| source.downcast_ref::<std::io::Error>())
                .is_some_and(|io| matches!(io.kind(), std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock));
            if timed_out {
                LyricsFailure::TimedOut
            } else {
                LyricsFailure::Unreachable
            }
        }
    }
}

fn parse_record(body: &str) -> Option<Remote> {
    let value = serde_json::from_str::<serde_json::Value>(body).ok()?;
    record_from_value(&value)
}

fn record_from_value(value: &serde_json::Value) -> Option<Remote> {
    let text = |key: &str| value[key].as_str().filter(|text| !text.trim().is_empty()).map(str::to_string);
    let fetched = Fetched {
        synced: text("syncedLyrics"),
        plain: text("plainLyrics"),
        lyricsfile: text("lyricsfile"),
        instrumental: value["instrumental"].as_bool().unwrap_or(false),
    };
    if fetched.synced.is_none() && fetched.plain.is_none() && !fetched.instrumental {
        return Some(Remote::Missing);
    }
    Some(Remote::Found(fetched))
}

/// Builds the document a stored or fetched answer describes. A Lyricsfile wins
/// when it reads cleanly and holds synchronized lines; otherwise the LRC text
/// does.
pub fn document_from(synced: Option<&str>, plain: Option<&str>, lyricsfile: Option<&str>, instrumental: bool) -> Document {
    if instrumental {
        return Document {
            instrumental: true,
            ..Document::default()
        };
    }
    let from_file = lyricsfile.and_then(parse_lyricsfile).filter(Document::has_synced);
    let mut document = match (from_file, synced) {
        (Some(document), _) => document,
        (None, Some(synced)) => parse_lrc(synced),
        (None, None) => Document::default(),
    };
    if document.plain.is_none() {
        document.plain = plain.filter(|text| !text.trim().is_empty()).map(str::to_string);
    }
    document
}

/// Whether a stored row holds lyrics, or knows the song has none to sing.
pub fn has_content(row: &LyricsRow) -> bool {
    row.instrumental
        || is_filled(row.synced.as_deref())
        || is_filled(row.plain.as_deref())
        || is_filled(row.lyricsfile.as_deref())
}

/// Whether `text` holds anything but white space.
pub fn is_filled(text: Option<&str>) -> bool {
    text.is_some_and(|text| !text.trim().is_empty())
}

/// A row is served as it stands unless it is a miss old enough to ask again
/// about, or holds content from before the current pipeline revision.
pub fn is_current(row: &LyricsRow) -> bool {
    if has_content(row) {
        row.revision >= REVISION
    } else {
        row.age_days <= MISS_TTL_DAYS
    }
}

/// Lyrics a listener keeps with the song: synchronized text keeps its stamps
/// (word tags and all), anything else is plain.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LocalLyrics {
    pub synced_raw: Option<String>,
    pub plain: Option<String>,
}

/// Lyrics the user curated themselves, in the order other players look: an
/// `.lrc`/`.elrc` sidecar next to the audio, then the file's own tags. Never
/// written back — the library is the user's.
pub fn read_local(path: &Path) -> Option<LocalLyrics> {
    for extension in ["lrc", "elrc"] {
        let sidecar = path.with_extension(extension);
        if let Ok(text) = std::fs::read_to_string(&sidecar) {
            if !text.trim().is_empty() {
                crate::logger::info("lyrics", &format!("using sidecar {}", sidecar.display()));
                return Some(classify_local(&text));
            }
        }
    }
    read_tagged_lyrics(path).map(|text| classify_local(&text))
}

/// Text with timestamps is synchronized lyrics; anything else is plain.
pub fn classify_local(text: &str) -> LocalLyrics {
    if parse_lrc(text).has_synced() {
        LocalLyrics {
            synced_raw: Some(text.to_string()),
            plain: None,
        }
    } else {
        LocalLyrics {
            synced_raw: None,
            plain: Some(text.to_string()),
        }
    }
}

fn read_tagged_lyrics(path: &Path) -> Option<String> {
    use lofty::file::TaggedFileExt;
    use lofty::prelude::{Accessor, ItemKey};
    use lofty::probe::Probe;

    let tagged = Probe::open(path).ok()?.read().ok()?;
    let tags: Vec<_> = tagged.primary_tag().into_iter().chain(tagged.tags().iter()).collect();
    for tag in tags {
        for key in [
            ItemKey::Lyrics,
            ItemKey::Unknown("SYNCEDLYRICS".to_string()),
            ItemKey::Unknown("UNSYNCEDLYRICS".to_string()),
            ItemKey::Unknown("LYRICS".to_string()),
        ] {
            if let Some(text) = tag.get_string(&key).filter(|text| !text.trim().is_empty()) {
                return Some(text.to_string());
            }
        }
        if let Some(text) = tag.comment().filter(|text| text.contains("[00:")) {
            return Some(text.to_string());
        }
    }
    None
}

/// Percent-encodes everything but the unreserved characters of RFC 3986.
pub fn url_encode(input: &str) -> String {
    let mut result = String::new();
    for byte in input.as_bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => result.push(*byte as char),
            _ => result.push_str(&format!("%{byte:02X}")),
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    const LYRICSFILE: &str = "version: '1.0'\nmetadata:\n  title: t\n  artist: a\nlines:\n- text: Hello\n  start_ms: 1000\n  end_ms: 3000\n  words:\n  - text: 'Hel'\n    start_ms: 1000\n    end_ms: 2000\n  - text: lo\n    start_ms: 2000\n    end_ms: 3000\n";

    fn row(synced: Option<&str>, lyricsfile: Option<&str>, revision: i64) -> LyricsRow {
        LyricsRow {
            synced: synced.map(str::to_string),
            plain: None,
            lyricsfile: lyricsfile.map(str::to_string),
            instrumental: false,
            offset_ms: 0,
            revision,
            age_days: 0.0,
        }
    }

    fn song(title: &str) -> SongQuery<'_> {
        SongQuery {
            title,
            artist: "Artist",
            album: "Album",
            duration: 100.0,
        }
    }

    #[test]
    fn a_duration_is_sent_only_within_what_lrclib_accepts() {
        assert_eq!(duration_param(0.0), None);
        assert_eq!(duration_param(0.4), None);
        assert_eq!(duration_param(f64::NAN), None);
        assert_eq!(duration_param(214.6), Some(215));
        assert_eq!(duration_param(3600.0), Some(3600));
        assert_eq!(duration_param(3604.0), None);
    }

    #[test]
    fn a_readable_lyricsfile_beats_the_lrc_text() {
        let document = document_from(Some("[00:05.00]other"), None, Some(LYRICSFILE), false);
        assert!(document.has_word_sync());
        assert_eq!(document.lines.last().unwrap().text, "Hello");
    }

    #[test]
    fn an_unreadable_lyricsfile_falls_back_to_the_lrc_text() {
        let document = document_from(Some("[00:05.00]other"), None, Some("not: [yaml"), false);
        assert!(!document.has_word_sync());
        assert_eq!(document.lines.last().unwrap().text, "other");
    }

    #[test]
    fn plain_lyrics_ride_along_with_synced_ones() {
        let document = document_from(Some("[00:05.00]x"), Some("x\ny"), None, false);
        assert_eq!(document.plain.as_deref(), Some("x\ny"));
    }

    #[test]
    fn instrumental_wins_over_everything() {
        let document = document_from(Some("[00:05.00]x"), Some("x"), Some(LYRICSFILE), true);
        assert!(document.instrumental);
        assert!(document.lines.is_empty());
    }

    #[test]
    fn content_from_an_older_revision_is_asked_for_again() {
        assert!(!is_current(&row(Some("[00:01.00]x"), None, 0)));
        assert!(is_current(&row(Some("[00:01.00]x"), None, REVISION)));
    }

    #[test]
    fn a_miss_stands_for_thirty_days_whatever_its_revision() {
        let mut miss = row(None, None, 0);
        miss.age_days = 10.0;
        assert!(is_current(&miss));
        miss.age_days = 31.0;
        assert!(!is_current(&miss));
    }

    #[test]
    fn a_local_file_with_stamps_stays_synchronized_with_its_word_tags() {
        let local = classify_local("[00:05.00]<00:05.00>Hi <00:05.50>there");
        let document = document_from(local.synced_raw.as_deref(), None, None, false);
        assert!(document.has_word_sync());
        let unsynced = classify_local("just words\nno stamps");
        assert!(unsynced.synced_raw.is_none());
        assert_eq!(unsynced.plain.as_deref(), Some("just words\nno stamps"));
    }

    #[test]
    fn a_sidecar_beside_the_song_is_read_before_anything_else() {
        let dir = std::env::temp_dir().join(format!("flaccy-lrclib-sidecar-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("song.lrc"), "[00:05.00]Hello there").unwrap();
        let local = read_local(&dir.join("song.flac")).unwrap();
        assert_eq!(local.synced_raw.as_deref(), Some("[00:05.00]Hello there"));
        assert!(read_local(&dir.join("other.flac")).is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn fetched() -> Fetched {
        Fetched {
            synced: Some("[00:01.00]words".to_string()),
            plain: None,
            lyricsfile: None,
            instrumental: false,
        }
    }

    fn scripted(answers: Vec<fn() -> Remote>) -> (Remote, usize) {
        let mut asked = 0;
        let remote = lookup_through(&song("Song"), &mut |_| {
            let answer = answers.get(asked).map_or(Remote::Missing, |answer| answer());
            asked += 1;
            answer
        });
        (remote, asked)
    }

    #[test]
    fn a_busy_answer_lets_the_plainer_question_find_the_song() {
        let (remote, asked) = scripted(vec![|| Remote::Failed(LyricsFailure::Server(503)), || Remote::Found(fetched())]);
        assert!(matches!(remote, Remote::Found(_)));
        assert_eq!(asked, 2);
    }

    #[test]
    fn questions_that_were_all_busy_make_the_lookup_a_failure_not_a_miss() {
        let (remote, asked) = scripted(vec![
            || Remote::Failed(LyricsFailure::Server(503)),
            || Remote::Missing,
            || Remote::Missing,
        ]);
        assert!(matches!(remote, Remote::Failed(LyricsFailure::Server(503))));
        assert_eq!(asked, 3);
    }

    #[test]
    fn a_lookup_where_every_question_was_answered_empty_is_a_miss() {
        let (remote, asked) = scripted(vec![]);
        assert!(matches!(remote, Remote::Missing));
        assert_eq!(asked, 3);
    }

    #[test]
    fn a_server_that_is_not_answering_ends_the_lookup_at_once() {
        for failure in [
            LyricsFailure::Unreachable,
            LyricsFailure::TimedOut,
            LyricsFailure::Busy,
            LyricsFailure::Server(502),
            LyricsFailure::Rejected(403),
        ] {
            let mut asked = 0;
            let remote = lookup_through(&song("Song"), &mut |_| {
                asked += 1;
                Remote::Failed(failure)
            });
            assert!(matches!(remote, Remote::Failed(got) if got == failure));
            assert_eq!(asked, 1, "{failure:?}");
        }
    }

    #[test]
    fn a_decorated_title_adds_a_question_with_the_edition_removed() {
        let mut asked = Vec::new();
        let remote = lookup_through(&song("Song (Remastered 2011)"), &mut |question| {
            asked.push(format!("{question:?}"));
            Remote::Missing
        });
        assert!(matches!(remote, Remote::Missing));
        assert_eq!(asked.len(), 4);
        assert!(asked[2].contains("title: \"Song\""), "{asked:?}");
    }

    #[test]
    fn a_search_answer_picks_the_closest_song_and_ignores_a_stranger() {
        let body = r#"[
            {"trackName":"Other Song","artistName":"Somebody","albumName":"X","duration":300,"plainLyrics":"no"},
            {"trackName":"Song","artistName":"Artist","albumName":"Album","duration":101,"syncedLyrics":"[00:01.00]yes"}
        ]"#;
        let remote = best_search_result(&song("Song"), "Song", "Artist", body);
        assert!(matches!(remote, Remote::Found(found) if found.synced.as_deref() == Some("[00:01.00]yes")));
        let strangers = r#"[{"trackName":"Nothing Alike","artistName":"Nobody","duration":20,"plainLyrics":"no"}]"#;
        assert!(matches!(best_search_result(&song("Song"), "Song", "Artist", strangers), Remote::Missing));
    }

    #[test]
    fn an_answer_with_no_words_and_no_instrumental_flag_is_a_miss() {
        assert!(matches!(parse_record(r#"{"syncedLyrics":"  ","plainLyrics":null}"#), Some(Remote::Missing)));
        assert!(matches!(parse_record(r#"{"instrumental":true}"#), Some(Remote::Found(found)) if found.instrumental));
    }

    fn stub(answer: &'static str) -> (String, std::sync::Arc<std::sync::atomic::AtomicUsize>) {
        use std::io::{BufRead, BufReader, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/api/get", listener.local_addr().unwrap());
        let hits = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let counted = std::sync::Arc::clone(&hits);
        std::thread::spawn(move || {
            for mut stream in listener.incoming().flatten() {
                counted.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" {
                        break;
                    }
                }
                let _ = stream.write_all(answer.as_bytes());
            }
        });
        (url, hits)
    }

    fn agent() -> ureq::Agent {
        ureq::AgentBuilder::new().timeout(Duration::from_secs(5)).build()
    }

    #[test]
    fn a_429_starts_a_cooldown_for_the_whole_time_asked_and_is_not_retried_inside_it() {
        let (url, hits) = stub("HTTP/1.1 429 Slow\r\nRetry-After: 60\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        let gate = Gate::new(Duration::from_millis(1));
        let reply = request_through(&gate, &agent(), "test", &url);
        assert!(matches!(reply, Reply::Failed(LyricsFailure::Busy)));
        assert_eq!(hits.load(std::sync::atomic::Ordering::SeqCst), 1);
        assert!(gate.cooldown_left() >= Duration::from_secs(59));
    }

    #[test]
    fn nothing_is_sent_while_a_cooldown_is_running() {
        let (url, hits) = stub("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}");
        let gate = Gate::new(Duration::from_millis(1));
        gate.throttled(Duration::from_secs(60));
        let reply = request_through(&gate, &agent(), "test", &url);
        assert!(matches!(reply, Reply::Failed(LyricsFailure::Busy)));
        assert_eq!(hits.load(std::sync::atomic::Ordering::SeqCst), 0);
    }

    #[test]
    fn an_answer_and_a_not_found_pass_through_the_gate() {
        let gate = Gate::new(Duration::from_millis(1));
        let (found, _) = stub("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}");
        assert!(matches!(request_through(&gate, &agent(), "test", &found), Reply::Body(body) if body == "{}"));
        let (missing, _) = stub("HTTP/1.1 404 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        assert!(matches!(request_through(&gate, &agent(), "test", &missing), Reply::NotFound));
    }
}
