use flaccy_shared::meaning::{
    confirms_song, plain_from_markdown, search_terms, song_title, story, title_matches, SongStory,
    SEARCH_LIMIT,
};
use std::time::Duration;

const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);
const SEARCH_PATH: &str = "/api/full-text-search";
const PREVIEW_PATH: &str = "/api/page-preview";

/// Why Grokipedia gave no answer, as opposed to answering that it has no
/// article about the song.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LookupFailure {
    Unreachable,
    TimedOut,
    Server(u16),
}

/// Grokipedia, or the stand-in `FLACCY_GROKIPEDIA_URL` names.
fn base() -> String {
    std::env::var("FLACCY_GROKIPEDIA_URL")
        .ok()
        .map(|url| url.trim().trim_end_matches('/').to_string())
        .filter(|url| !url.is_empty())
        .unwrap_or_else(|| "https://grokipedia.com".to_string())
}

fn user_agent() -> String {
    format!(
        "flaccy/{} (https://github.com/guitaripod/flaccy)",
        env!("CARGO_PKG_VERSION")
    )
}

/// The song's own article and the parts of it about its meaning, `None` when
/// Grokipedia has no article about the song.
pub fn lookup(title: &str, artist: &str) -> Result<Option<SongStory>, LookupFailure> {
    lookup_at(&base(), title, artist)
}

fn lookup_at(base: &str, title: &str, artist: &str) -> Result<Option<SongStory>, LookupFailure> {
    let agent = ureq::AgentBuilder::new().timeout(REQUEST_TIMEOUT).build();
    let mut candidates = search(&agent, base, &search_terms(title, artist))?;
    if !candidates.iter().any(|candidate| title_matches(&candidate.title, title)) {
        for candidate in search(&agent, base, &song_title(title))? {
            if !candidates.iter().any(|existing| existing.slug == candidate.slug) {
                candidates.push(candidate);
            }
        }
    }
    for candidate in candidates.iter().filter(|candidate| title_matches(&candidate.title, title)) {
        let preview = get_json(&agent, base, PREVIEW_PATH, &[("slug", &candidate.slug)])?;
        let Some(page) = preview
            .get("page")
            .filter(|_| preview.get("found").and_then(|found| found.as_bool()) == Some(true))
        else {
            continue;
        };
        let content = page.get("content").and_then(|value| value.as_str()).unwrap_or("");
        if content.trim().is_empty() {
            continue;
        }
        let resolved = page
            .get("title")
            .and_then(|value| value.as_str())
            .unwrap_or(&candidate.title);
        let url = format!("{base}/page/{}", candidate.slug);
        let Some(story) = story(resolved, &url, "en", &plain_from_markdown(content), true) else {
            continue;
        };
        if confirms_song(&story, artist) {
            return Ok(Some(story));
        }
    }
    Ok(None)
}

struct SearchCandidate {
    slug: String,
    title: String,
}

fn search(
    agent: &ureq::Agent,
    base: &str,
    query: &str,
) -> Result<Vec<SearchCandidate>, LookupFailure> {
    let limit = SEARCH_LIMIT.to_string();
    let response = get_json(
        agent,
        base,
        SEARCH_PATH,
        &[("query", query), ("limit", &limit), ("offset", "0")],
    )?;
    Ok(candidates_of(&response))
}

fn candidates_of(search: &serde_json::Value) -> Vec<SearchCandidate> {
    let results = search
        .get("results")
        .and_then(|value| value.as_array())
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    results
        .iter()
        .take(SEARCH_LIMIT)
        .filter_map(|result| {
            let title = result.get("title").and_then(|value| value.as_str())?;
            let slug = result
                .get("slug")
                .and_then(|value| value.as_str())
                .unwrap_or(title);
            Some(SearchCandidate {
                slug: slug.to_string(),
                title: title.to_string(),
            })
        })
        .collect()
}

fn get_json(
    agent: &ureq::Agent,
    base: &str,
    path: &str,
    params: &[(&str, &str)],
) -> Result<serde_json::Value, LookupFailure> {
    let mut request = agent.get(&format!("{base}{path}")).set("User-Agent", &user_agent());
    for (key, value) in params {
        request = request.query(key, value);
    }
    match request.call() {
        Ok(response) => response.into_json().map_err(|_| LookupFailure::Unreachable),
        Err(ureq::Error::Status(code, _)) => Err(LookupFailure::Server(code)),
        Err(ureq::Error::Transport(transport)) => {
            crate::logger::warn("meaning", &format!("Grokipedia request failed: {transport}"));
            if transport.to_string().to_lowercase().contains("timed out") {
                Err(LookupFailure::TimedOut)
            } else {
                Err(LookupFailure::Unreachable)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Write};

    fn stub(answers: Vec<String>) -> String {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        std::thread::spawn(move || {
            for (mut stream, body) in listener.incoming().flatten().zip(answers) {
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" {
                        break;
                    }
                }
                let reply = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                let _ = stream.write_all(reply.as_bytes());
            }
        });
        base
    }

    #[test]
    fn the_songs_grokipedia_article_is_found_and_read_into_a_story() {
        let search = serde_json::json!({ "results": [
            { "slug": "Nevermind", "title": "Nevermind", "snippet": "1991 studio album by Nirvana" },
            { "slug": "Breed_(song)", "title": "Breed (song)", "snippet": "\"Breed\" is a song by the American rock band Nirvana." }
        ]})
        .to_string();
        let preview = serde_json::json!({ "found": true, "page": {
            "slug": "Breed_(song)",
            "title": "Breed (song)",
            "content": "# Breed (song)\n\n\"Breed\" is a song by [Nirvana](/page/Nirvana).[](https://example.com)\n\n## Lyrics\n\nThe lyrics mock [conformity](/page/Conformity).\n"
        }})
        .to_string();
        let base = stub(vec![search, preview]);
        let story = lookup_at(&base, "Breed (Remastered)", "Nirvana")
            .expect("an answer")
            .expect("a story");
        assert_eq!(story.article, "Breed (song)");
        assert_eq!(story.url, format!("{base}/page/Breed_(song)"));
        assert_eq!(story.lead, "\"Breed\" is a song by Nirvana.");
        assert_eq!(story.sections[0].heading, "Lyrics");
        assert_eq!(story.sections[0].body, "The lyrics mock conformity.");
    }

    #[test]
    fn no_matching_article_is_an_answer_not_a_failure() {
        let search = serde_json::json!({ "results": [
            { "slug": "Half-Breed_(song)", "title": "Half-Breed (song)", "snippet": "song by Cher" }
        ]})
        .to_string();
        let base = stub(vec![search.clone(), search]);
        assert_eq!(lookup_at(&base, "Breed", "Nirvana"), Ok(None));
        let empty_answers = vec!["{\"results\": []}".to_string(), "{\"results\": []}".to_string()];
        let empty = stub(empty_answers);
        assert_eq!(lookup_at(&empty, "Breed", "Nirvana"), Ok(None));
    }

    #[test]
    fn a_title_match_that_is_not_the_song_is_ignored() {
        let search = serde_json::json!({ "results": [
            { "slug": "Breed_(song)", "title": "Breed (song)", "snippet": "a title" }
        ]})
        .to_string();
        let preview = serde_json::json!({ "found": true, "page": {
            "slug": "Breed_(song)",
            "title": "Breed (song)",
            "content": "# Breed (song)\n\nBreed is an album by Nirvana.\n"
        }})
        .to_string();
        let base = stub(vec![search, preview]);
        assert_eq!(lookup_at(&base, "Breed", "Nirvana"), Ok(None));
    }

    #[test]
    fn a_missing_preview_is_an_answer_not_a_failure() {
        let search = serde_json::json!({ "results": [
            { "slug": "Breed_(song)", "title": "Breed (song)", "snippet": "song by Nirvana" }
        ]})
        .to_string();
        let preview = serde_json::json!({ "found": false }).to_string();
        let base = stub(vec![search, preview]);
        assert_eq!(lookup_at(&base, "Breed", "Nirvana"), Ok(None));
    }

    #[test]
    fn a_closed_port_is_unreachable() {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        drop(listener);
        assert_eq!(lookup_at(&base, "Breed", "Nirvana"), Err(LookupFailure::Unreachable));
    }
}
