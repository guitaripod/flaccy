//! The music video routes: what a song's video has come to, and the video itself.

use std::time::Duration;

use axum::extract::{Path, State};
use axum::http::request::Parts;
use axum::response::Response;
use axum::Json;
use flaccy_library::music_video::VideoMatch;
use serde::{Deserialize, Serialize};

use super::extract::{Authed, Query};
use super::ApiError;
use crate::ids::{self, Entity};
use crate::state::AppState;
use crate::videos::{Song, Stage};

/// How long a call waits for news, well inside the time every call is given.
const PATIENCE: Duration = Duration::from_secs(20);

#[derive(Deserialize)]
pub struct VideoQuery {
    song: String,
    /// The revision the device already knows; the answer waits for a later one.
    have: Option<u64>,
    /// Set for the song that plays next: the work begins and the call returns at once.
    #[serde(default)]
    ahead: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoAnswer {
    status: &'static str,
    revision: u64,
    /// Whether nothing more will be said about this song.
    settled: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    video: Option<Video>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Video {
    id: String,
    title: String,
    channel: String,
    seconds: f64,
    segments: Vec<Segment>,
}

/// From `start` of the song on, the video is at `start + offset + rate * (time - start)`.
#[derive(Serialize)]
struct Segment {
    start: f64,
    offset: f64,
    rate: f64,
}

impl Video {
    fn of(found: VideoMatch) -> Self {
        let mut segments: Vec<Segment> = found
            .map
            .segments()
            .iter()
            .map(|segment| Segment { start: segment.start, offset: segment.offset + found.trim, rate: segment.rate })
            .collect();
        if segments.is_empty() {
            segments.push(Segment { start: 0.0, offset: found.offset + found.trim, rate: 1.0 });
        }
        Self { id: found.video_id, title: found.title, channel: found.channel, seconds: found.duration, segments }
    }
}

impl VideoAnswer {
    fn of((revision, stage): (u64, Stage)) -> Self {
        let settled = stage.is_final();
        let (status, reason, video) = match stage {
            Stage::Finding => ("finding", None, None),
            Stage::Ready { found, .. } => ("ready", None, Some(Video::of(found))),
            Stage::Missing(reason) => ("none", Some(reason), None),
            Stage::Failed(reason) => ("failed", Some(reason), None),
        };
        Self { status, revision, settled, reason, video }
    }
}

/// `GET /library/video?song=<id>`: what the song's video has come to, once there is something to say.
pub async fn video(State(state): State<AppState>, caller: Authed, Query(query): Query<VideoQuery>) -> Result<Json<VideoAnswer>, ApiError> {
    caller.active()?;
    require_enabled(&state)?;
    let song = find_song(&state, &query.song)?;
    let ask = state.0.videos.ask(song, query.ahead);
    let patience = if query.ahead { Duration::ZERO } else { PATIENCE };
    Ok(Json(VideoAnswer::of(ask.after(query.have, patience).await)))
}

/// `GET /library/videos/<video id>`: the video as H.264 in an MP4 without sound, with range support.
pub async fn file(State(state): State<AppState>, caller: Authed, Path(id): Path<String>, parts: Parts) -> Result<Response, ApiError> {
    caller.active()?;
    require_enabled(&state)?;
    let file = state.0.videos.file(&id).ok_or_else(|| {
        ApiError::not_found("This server does not hold that video.").hint("Ask GET /library/video about the song; that fetches it.")
    })?;
    Ok(crate::api::media::serve_file(&file, &parts, None).await)
}

fn require_enabled(state: &AppState) -> Result<(), ApiError> {
    if state.0.videos.enabled() {
        return Ok(());
    }
    Err(ApiError::not_found("This server has no music videos.").hint("Set music_videos = true in its configuration file, with yt-dlp and ffmpeg installed."))
}

fn find_song(state: &AppState, id: &str) -> Result<Song, ApiError> {
    let catalog = state.catalog();
    let song = match ids::parse(id) {
        Some(Entity::Song(row_id)) => catalog.song(row_id),
        _ => None,
    };
    song.map(|song| Song {
        title: song.row.title.clone(),
        artist: song.row.artist.clone(),
        seconds: song.row.duration,
        file: song.row.abs_path(state.music_root()),
    })
    .ok_or_else(|| super::library_routes::unknown_song(id))
}
