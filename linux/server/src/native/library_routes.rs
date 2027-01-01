//! The library routes: what the server looked up for every device, the lyrics
//! of one song and how far the lookups have got.

use axum::extract::State;
use axum::Json;
use serde::Deserialize;

use super::extract::{Authed, Query};
use super::ApiError;
use crate::ids::{self, Entity};
use crate::lookups::{self, LyricsAnswer, Snapshot};
use crate::state::AppState;

#[derive(Deserialize)]
pub struct LyricsQuery {
    song: String,
}

/// `GET /library/lyrics?song=<id>`: the lyrics of one song, looked up now when
/// the server has not done so yet.
pub async fn lyrics(
    State(state): State<AppState>,
    caller: Authed,
    Query(query): Query<LyricsQuery>,
) -> Result<Json<LyricsAnswer>, ApiError> {
    caller.active()?;
    let Some(Entity::Song(row_id)) = ids::parse(&query.song) else {
        return Err(unknown_song(&query.song));
    };
    let worker = state.clone();
    let answer = tokio::task::spawn_blocking(move || lookups::lyrics_for(&worker, row_id))
        .await
        .map_err(|err| ApiError::internal(&err))?;
    answer.map(Json).ok_or_else(|| unknown_song(&query.song))
}

/// `GET /library/lookups`: how many covers, photos and lyrics the server has
/// found, and how many it still has to look up.
pub async fn lookups(State(state): State<AppState>, caller: Authed) -> Result<Json<Snapshot>, ApiError> {
    caller.active()?;
    Ok(Json(state.0.lookups.snapshot()))
}

pub(super) fn unknown_song(id: &str) -> ApiError {
    ApiError::not_found(format!("The library holds no song with the id '{id}'."))
        .hint("Use a song id from getAlbum or search3; a rescan may have removed the song.")
}
