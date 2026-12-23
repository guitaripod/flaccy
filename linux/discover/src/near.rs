//! Reads ListenBrainz's open data set of which artists are played in the same
//! sessions.

use std::collections::HashMap;

use serde_json::json;

use crate::http::Http;
use crate::state::Result;

const ADDRESS: &str = "https://labs.api.listenbrainz.org/similar-artists/json";
/// ListenBrainz's own recommended settings: artists heard within one session,
/// over the whole history, by enough different listeners.
const ALGORITHM: &str = "session_based_days_7500_session_300_contribution_5_threshold_10_limit_100_filter_True_skip_30";
/// How many artists one request asks about.
pub const ARTISTS: usize = 25;
/// How many neighbours of an artist are kept.
const NEIGHBOURS: usize = 100;

/// An artist heard with another one, and how strongly.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Neighbour(pub String, pub u32);

/// Who is heard with each of `artists`, the closest first. An artist nobody is
/// heard with is there with an empty list. ListenBrainz answers with a row for
/// each place an artist is from, so the same neighbour can come several times.
pub fn neighbours(http: &mut Http, artists: &[String]) -> Result<HashMap<String, Vec<Neighbour>>> {
    let answer = http.post_json(ADDRESS, &json!([{ "artist_mbids": artists, "algorithm": ALGORITHM }]))?;
    let rows = answer.as_array().ok_or("ListenBrainz sent no list")?;
    let mut found: HashMap<String, HashMap<String, u32>> = artists.iter().map(|artist| (artist.clone(), HashMap::new())).collect();
    for row in rows {
        let (Some(of), Some(near), Some(score)) = (row["reference_mbid"].as_str(), row["artist_mbid"].as_str(), row["score"].as_u64()) else { continue };
        if of == near {
            continue;
        }
        if let Some(list) = found.get_mut(of) {
            let known = list.entry(near.into()).or_default();
            *known = (*known).max(score as u32);
        }
    }
    Ok(found.into_iter().map(|(artist, list)| (artist, closest(list))).collect())
}

fn closest(list: HashMap<String, u32>) -> Vec<Neighbour> {
    let mut list: Vec<Neighbour> = list.into_iter().map(|(id, score)| Neighbour(id, score)).collect();
    list.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    list.truncate(NEIGHBOURS);
    list
}
