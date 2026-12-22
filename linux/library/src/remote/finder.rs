//! Looks for the music server a person means by the address they typed: at the
//! address itself, then wherever `server_address::alternatives` says it may be
//! instead. Every place is asked at once and nobody is signed in, so no name,
//! password or key reaches a machine before it has shown that it is a music
//! server. Mirrors `App/Network/MusicServerFinder.swift`.

use flaccy_shared::remote::subsonic_response::Root;
use flaccy_shared::remote::{server_address, subsonic_request};
use std::io::Read;
use std::sync::mpsc;
use std::time::Duration;

const PATIENCE: Duration = Duration::from_secs(5);
const MAX_ANSWER_BYTES: u64 = 256 * 1024;
/// How a port that expects encryption turns away a request without it.
const BAD_REQUEST: u16 = 400;

/// The server found, by the address requests go to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Found {
    Subsonic(String),
    /// A Jellyfin server Subsonic apps can't play yet, because it lacks the
    /// plugin that speaks their language.
    Jellyfin(String),
    /// Something else that answers there, such as a router's page.
    Website(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Answer {
    Subsonic,
    Jellyfin,
    Website,
    Silence,
}

/// The first place, in the order worth looking, that is a Subsonic server;
/// without one, the first that is a Jellyfin, then the first that is anything at
/// all. `None` when nothing answers within a few seconds.
pub fn find(address: &str) -> Option<Found> {
    let mut places = vec![server_address::normalize(address)?];
    places.extend(server_address::alternatives(address));
    let agent = ureq::AgentBuilder::new().timeout(PATIENCE).user_agent("flaccy").build();
    let (sender, receiver) = mpsc::channel();
    for (rank, place) in places.iter().cloned().enumerate() {
        let (agent, sender) = (agent.clone(), sender.clone());
        std::thread::Builder::new()
            .name("flaccy-server-finder".into())
            .spawn(move || sender.send((rank, answer_at(&agent, &place))))
            .ok()?;
    }
    drop(sender);
    let mut answers: Vec<Option<Answer>> = vec![None; places.len()];
    for (rank, answer) in receiver {
        answers[rank] = Some(answer);
        if let Some(first) = answers.iter().take_while(|answer| answer.is_some()).position(|answer| *answer == Some(Answer::Subsonic)) {
            return Some(Found::Subsonic(places.swap_remove(first)));
        }
    }
    let mut first = |wanted: Answer| answers.iter().position(|answer| *answer == Some(wanted)).map(|rank| places.swap_remove(rank));
    first(Answer::Jellyfin).map(Found::Jellyfin).or_else(|| first(Answer::Website).map(Found::Website))
}

fn answer_at(agent: &ureq::Agent, place: &str) -> Answer {
    let Some((status, greeting)) = fetch(agent, &subsonic_request::unsigned_url(place, "ping")) else {
        return Answer::Silence;
    };
    if serde_json::from_str::<Root>(&greeting).is_ok() {
        return Answer::Subsonic;
    }
    let info = fetch(agent, &format!("{place}/System/Info/Public")).and_then(|(_, info)| serde_json::from_str::<serde_json::Value>(&info).ok());
    match info.as_ref().and_then(|info| info["ProductName"].as_str()) {
        Some(product) if product.to_lowercase().contains("jellyfin") => Answer::Jellyfin,
        _ if status == BAD_REQUEST => Answer::Silence,
        _ => Answer::Website,
    }
}

/// The status and body of whatever answers at `url`; `None` when nothing does.
fn fetch(agent: &ureq::Agent, url: &str) -> Option<(u16, String)> {
    let response = match agent.get(url).call() {
        Ok(response) | Err(ureq::Error::Status(_, response)) => response,
        Err(ureq::Error::Transport(_)) => return None,
    };
    let status = response.status();
    let mut body = Vec::new();
    response.into_reader().take(MAX_ANSWER_BYTES).read_to_end(&mut body).ok()?;
    Some((status, String::from_utf8_lossy(&body).into_owned()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::remote::testing::FixtureServer;

    fn bare(fixture: &FixtureServer) -> String {
        fixture.address().replace("http://", "")
    }

    #[test]
    fn an_address_that_is_right_is_found_as_typed() {
        let fixture = FixtureServer::start();
        assert_eq!(find(&fixture.address()), Some(Found::Subsonic(fixture.address())));
    }

    #[test]
    fn a_page_copied_from_the_browser_leads_to_the_server_above_it() {
        let fixture = FixtureServer::start();
        let page = format!("{}/app/#/album/recentlyAdded", bare(&fixture));
        assert_eq!(find(&page), Some(Found::Subsonic(fixture.address())));
    }

    #[test]
    fn a_jellyfin_without_its_plugin_is_named_for_what_it_is() {
        let fixture = FixtureServer::start();
        fixture.act_as_jellyfin();
        let page = format!("{}/web/index.html#/home", fixture.address());
        assert_eq!(find(&page), Some(Found::Jellyfin(fixture.address())));
    }

    #[test]
    fn any_other_page_is_named_where_it_answers() {
        let fixture = FixtureServer::start();
        fixture.act_as_website();
        assert_eq!(find(&fixture.address()), Some(Found::Website(fixture.address())));
        assert_eq!(find(&bare(&fixture)), Some(Found::Website(fixture.address())));
    }

    #[test]
    fn a_port_that_only_speaks_encrypted_and_a_silent_address_are_nothing() {
        let fixture = FixtureServer::start();
        fixture.expect_encryption();
        assert_eq!(find(&bare(&fixture)), None);
        assert_eq!(find("http://127.0.0.1:1"), None);
        assert_eq!(find("ftp://nas"), None);
    }

    #[test]
    fn the_search_signs_nobody_in() {
        let fixture = FixtureServer::start();
        fixture.act_as_website();
        find(&bare(&fixture));
        let asked = fixture.requests();
        assert!(asked.iter().any(|target| target == "/rest/ping?v=1.16.1&c=flaccy&f=json"), "{asked:?}");
        assert!(asked.iter().all(|target| !["u=", "t=", "s=", "p=", "apiKey="].iter().any(|name| target.contains(&format!("&{name}")) || target.contains(&format!("?{name}")))), "{asked:?}");
    }
}
