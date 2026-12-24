use crate::app::AppCore;
use flaccy_library::album_lookup::Sources;
use flaccy_library::catalog_match::Wanted;
use gtk::glib;
use std::rc::Rc;
use std::sync::Mutex;
use std::time::{Duration, Instant};

static LAST_LOOKUP: Mutex<Option<Instant>> = Mutex::new(None);
const MIN_INTERVAL: Duration = Duration::from_secs(6);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlatformLink {
    pub key: String,
    pub display_name: String,
    pub url: String,
}

/// What a song.link page resolves to, same shape as the Apple clients'
/// `SonglinkResult`: the universal URL plus every platform the page knows.
#[derive(Clone, Debug)]
pub struct SonglinkResult {
    pub page_url: String,
    pub links: Vec<PlatformLink>,
    pub title: String,
    pub artist: String,
}

/// Why a Songlink lookup produced nothing: the services could not be reached,
/// or they answered and know no release matching the song.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LookupError {
    Unreachable(String),
    NoMatch(String),
}

impl std::fmt::Display for LookupError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            LookupError::Unreachable(detail) | LookupError::NoMatch(detail) => f.write_str(detail),
        }
    }
}

/// Reads a failed request as a missing page (HTTP 404) or an unreachable
/// service (no answer, or any other status).
fn request_error(error: ureq::Error) -> LookupError {
    match error {
        ureq::Error::Status(404, _) => LookupError::NoMatch("HTTP 404".to_string()),
        other => LookupError::Unreachable(format!("{other}")),
    }
}

/// Display names and ordering shared with `SonglinkService.knownPlatforms`.
const KNOWN_PLATFORMS: &[(&str, &str)] = &[
    ("spotify", "Spotify"),
    ("appleMusic", "Apple Music"),
    ("youtubeMusic", "YouTube Music"),
    ("youtube", "YouTube"),
    ("tidal", "Tidal"),
    ("amazonMusic", "Amazon Music"),
    ("deezer", "Deezer"),
    ("soundcloud", "SoundCloud"),
    ("pandora", "Pandora"),
    ("napster", "Napster"),
    ("audiomack", "Audiomack"),
    ("anghami", "Anghami"),
    ("boomplay", "Boomplay"),
    ("itunes", "iTunes"),
    ("yandex", "Yandex Music"),
    ("spinrilla", "Spinrilla"),
    ("audius", "Audius"),
    ("line", "LINE Music"),
];

/// Resolves a track or album off the main thread and hands the result back on
/// it. The callback receives the `LookupError` when nothing could be found.
pub fn lookup(
    core: &Rc<AppCore>,
    title: String,
    artist: String,
    album: bool,
    on_done: impl FnOnce(&Rc<AppCore>, Result<SonglinkResult, LookupError>) + 'static,
) {
    let (tx, rx) = async_channel::bounded::<Result<SonglinkResult, LookupError>>(1);
    std::thread::Builder::new()
        .name("flaccy-songlink".into())
        .spawn(move || {
            let _ = tx.send_blocking(lookup_blocking(&title, &artist, album));
        })
        .ok();
    let weak = Rc::downgrade(core);
    glib::spawn_future_local(async move {
        let result = rx
            .recv()
            .await
            .unwrap_or(Err(LookupError::Unreachable("lookup cancelled".to_string())));
        let Some(core) = weak.upgrade() else { return };
        match &result {
            Ok(found) => crate::logger::info(
                "songlink",
                &format!("{} — {} platform links", found.page_url, found.links.len()),
            ),
            Err(error) => crate::logger::warn("songlink", &format!("lookup failed: {error}")),
        }
        on_done(&core, result);
    });
}

/// Copies the universal link to the clipboard once it resolves.
pub fn copy_link(core: &Rc<AppCore>, title: String, artist: String, album: bool) {
    core.toast("Finding links…");
    let wanted = title.clone();
    lookup(
        core,
        title,
        artist,
        album,
        move |core, result| match result {
            Ok(found) => {
                copy_to_clipboard(&found.page_url);
                core.toast("Link copied");
            }
            Err(error) => core.toast(&failure_message(&error, &wanted)),
        },
    );
}

/// The toast for a failed lookup, worded the same as the Apple clients.
pub fn failure_message(error: &LookupError, title: &str) -> String {
    match error {
        LookupError::Unreachable(_) => {
            "Couldn't reach flaccy.link. Check your connection and try again.".to_string()
        }
        LookupError::NoMatch(_) => format!("flaccy.link has no streaming links for “{title}”."),
    }
}

pub fn copy_to_clipboard(text: &str) {
    use gtk::prelude::*;
    if let Some(display) = gtk::gdk::Display::default() {
        display.clipboard().set_text(text);
    }
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(15))
        .user_agent("Mozilla/5.0 (compatible; Flaccy; +https://github.com/guitaripod/flaccy)")
        .build()
}

fn throttle() {
    let wait = {
        let Ok(mut guard) = LAST_LOOKUP.lock() else {
            return;
        };
        let wait = guard
            .map(|last| MIN_INTERVAL.saturating_sub(last.elapsed()))
            .unwrap_or(Duration::ZERO);
        *guard = Some(Instant::now() + wait);
        wait
    };
    if !wait.is_zero() {
        std::thread::sleep(wait);
    }
}

/// Odesli retired its public API (every call answers 401
/// `PUBLIC_API_ACCESS_DEPRECATED`), so the song.link page itself is the
/// source, exactly as in `SonglinkService.fetchSonglink`: an iTunes id maps
/// straight onto `song.link/i/<id>` / `album.link/i/<id>`, and the page embeds
/// its platform links as Next.js data. An unparseable page still yields the
/// universal link, which is valid on its own.
fn lookup_blocking(title: &str, artist: &str, album: bool) -> Result<SonglinkResult, LookupError> {
    let id = itunes_seed_id(title, artist, album)?;
    let page_url = page_url(id, album);
    throttle();
    let response = agent().get(&page_url).call().map_err(request_error)?;
    let html = response
        .into_string()
        .map_err(|e| LookupError::Unreachable(format!("{e}")))?;
    let parsed = parse_page(&html);
    Ok(SonglinkResult {
        page_url: flaccy_link_url(id, album),
        links: parsed.links,
        title: parsed.title.unwrap_or_else(|| title.to_string()),
        artist: parsed.artist.unwrap_or_else(|| artist.to_string()),
    })
}

fn page_url(id: u64, album: bool) -> String {
    if album {
        format!("https://album.link/i/{id}")
    } else {
        format!("https://song.link/i/{id}")
    }
}

/// The link Flaccy shares: its own page for the song or album
/// (`services/flaccy-link`), the same one the Apple clients share.
pub fn flaccy_link_url(id: u64, album: bool) -> String {
    if album {
        format!("https://flaccy.midgarcorp.cc/a/{id}")
    } else {
        format!("https://flaccy.midgarcorp.cc/s/{id}")
    }
}

#[derive(Default)]
struct ParsedPage {
    title: Option<String>,
    artist: Option<String>,
    links: Vec<PlatformLink>,
}

fn parse_page(html: &str) -> ParsedPage {
    const OPEN: &str = r#"<script id="__NEXT_DATA__" type="application/json">"#;
    let Some(start) = html.find(OPEN).map(|i| i + OPEN.len()) else {
        return ParsedPage::default();
    };
    let Some(end) = html[start..].find("</script>").map(|i| start + i) else {
        return ParsedPage::default();
    };
    let Ok(json) = serde_json::from_str::<serde_json::Value>(&html[start..end]) else {
        return ParsedPage::default();
    };
    let page_data = &json["props"]["pageProps"]["pageData"];
    let entity = &page_data["entityData"];
    let mut seen = std::collections::HashSet::new();
    let mut links = Vec::new();
    for section in page_data["sections"].as_array().into_iter().flatten() {
        for raw in section["links"].as_array().into_iter().flatten() {
            let (Some(platform), Some(url)) = (raw["platform"].as_str(), raw["url"].as_str())
            else {
                continue;
            };
            if !seen.insert(platform.to_string()) {
                continue;
            }
            links.push(PlatformLink {
                key: platform.to_string(),
                display_name: display_name(platform),
                url: url.to_string(),
            });
        }
    }
    links.sort_by_key(|link| platform_order(&link.key));
    ParsedPage {
        title: entity["title"].as_str().map(String::from),
        artist: entity["artistName"].as_str().map(String::from),
        links,
    }
}

fn platform_order(key: &str) -> usize {
    KNOWN_PLATFORMS
        .iter()
        .position(|(k, _)| *k == key)
        .unwrap_or(100)
}

fn display_name(key: &str) -> String {
    if let Some((_, name)) = KNOWN_PLATFORMS.iter().find(|(k, _)| *k == key) {
        return (*name).to_string();
    }
    let mut out = String::new();
    for (i, c) in key.chars().enumerate() {
        if i == 0 {
            out.extend(c.to_uppercase());
        } else if c.is_uppercase() {
            out.push(' ');
            out.push(c);
        } else {
            out.push(c);
        }
    }
    out
}

/// iTunes Search stands in for MusicKit as the seed. A link goes to other
/// people, so it is only ever the song or album asked for: `Wanted` decides,
/// as on the Apple clients. The title is asked alone last, because a long
/// credit can defeat iTunes' term matcher.
fn itunes_seed_id(title: &str, artist: &str, album: bool) -> Result<u64, LookupError> {
    let [entity, id_key, name_key] =
        if album { ["album", "collectionId", "collectionName"] } else { ["song", "trackId", "trackName"] };
    let no_match = || LookupError::NoMatch(format!("no iTunes match for {artist} — {title}"));
    let wanted = Wanted::new(title, artist).ok_or_else(no_match)?;
    let sources = Sources::new(crate::enrichment::USER_AGENT);
    for words in wanted.searches().into_iter().chain([wanted.plain_title()]) {
        let results = itunes_search(&words, entity)?;
        let found = sources
            .matching(&wanted, &results, |entry| Some((entry[name_key].as_str()?, entry["artistName"].as_str()?)))
            .map_err(|failure| LookupError::Unreachable(format!("MusicBrainz could not name the artist: {failure:?}")))?;
        if let Some(id) = found.and_then(|entry| entry[id_key].as_u64()) {
            return Ok(id);
        }
    }
    Err(no_match())
}

fn itunes_search(term: &str, entity: &str) -> Result<Vec<serde_json::Value>, LookupError> {
    let url = format!(
        "https://itunes.apple.com/search?term={}&entity={entity}&limit=25",
        url_encode(term)
    );
    let response = agent()
        .get(&url)
        .call()
        .map_err(|e| LookupError::Unreachable(format!("{e}")))?;
    let text = response
        .into_string()
        .map_err(|e| LookupError::Unreachable(format!("{e}")))?;
    let json: serde_json::Value = serde_json::from_str(&text)
        .map_err(|e| LookupError::Unreachable(format!("iTunes sent an unreadable answer: {e}")))?;
    Ok(json["results"].as_array().cloned().unwrap_or_default())
}

fn url_encode(input: &str) -> String {
    let mut result = String::new();
    for byte in input.as_bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                result.push(*byte as char)
            }
            _ => result.push_str(&format!("%{:02X}", byte)),
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    const PAGE: &str = r#"<html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"pageData":{"pageUrl":"https://song.link/i/1","entityData":{"title":"Song","artistName":"Band"},"sections":[{"links":[{"platform":"tidal","url":"https://t/1"},{"platform":"spotify","url":null},{"platform":"appleMusic","url":"https://a/1"}]},{"links":[{"platform":"tidal","url":"https://t/dup"},{"platform":"weirdShop","url":"https://w/1"}]}]}}}}</script></html>"#;

    #[test]
    fn parses_next_data_links_in_platform_order() {
        let parsed = parse_page(PAGE);
        assert_eq!(parsed.title.as_deref(), Some("Song"));
        assert_eq!(parsed.artist.as_deref(), Some("Band"));
        let keys: Vec<&str> = parsed.links.iter().map(|l| l.key.as_str()).collect();
        assert_eq!(keys, ["appleMusic", "tidal", "weirdShop"]);
        assert_eq!(parsed.links[1].url, "https://t/1");
        assert_eq!(parsed.links[2].display_name, "Weird Shop");
    }

    #[test]
    fn unparseable_page_is_empty_not_an_error() {
        let parsed = parse_page("<html></html>");
        assert!(parsed.links.is_empty());
        assert!(parsed.title.is_none());
    }

    #[test]
    fn page_urls_follow_the_itunes_id() {
        assert_eq!(page_url(389080531, false), "https://song.link/i/389080531");
        assert_eq!(page_url(389079814, true), "https://album.link/i/389079814");
    }

    #[test]
    fn shared_links_are_flaccy_pages() {
        assert_eq!(flaccy_link_url(389080531, false), "https://flaccy.midgarcorp.cc/s/389080531");
        assert_eq!(flaccy_link_url(389079814, true), "https://flaccy.midgarcorp.cc/a/389079814");
    }
}
