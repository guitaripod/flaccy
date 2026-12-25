//! Asking to join, over HTTP: a device asks, waits for the answer, and a person allows it from a device they already use
//! (PROTOCOL.md section 3.5).

use std::time::Duration;

use axum::extract::{Path, Query, State};
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

use super::extract::{bearer_token, Authed, JsonBody, Source};
use super::ApiError;
use crate::security::{AskError, Principal, Progress, WaitingRequest};
use crate::state::AppState;

/// What `hello` lists while devices may ask to join.
pub const FEATURE: &str = "requests";
const LONGEST_WAIT: Duration = Duration::from_secs(25);
/// How often a waiting call looks again by itself: an answer from the command line is written by another process.
const RECHECK: Duration = Duration::from_secs(1);

/// The body of `POST /devices/requests`.
#[derive(Deserialize)]
pub struct JoinRequest {
    name: String,
    #[serde(default)]
    platform: String,
}

/// The query of `GET /devices/requests/{id}`.
#[derive(Deserialize)]
pub struct WaitQuery {
    #[serde(default)]
    wait: u64,
}

pub(super) fn waiting_json(request: &WaitingRequest) -> Value {
    json!({
        "id": request.id,
        "name": request.name,
        "platform": request.platform,
        "code": request.code,
        "createdAtMs": request.created_at,
        "expiresAtMs": request.expires_at,
    })
}

/// `POST /devices/requests`: takes a device's question and answers with the code to show and the secret to wait with.
pub async fn ask(
    State(state): State<AppState>,
    Source(source): Source,
    JsonBody(request): JsonBody<JoinRequest>,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    let asked = match state.0.security.ask_to_join(source, &request.name, &request.platform).await {
        Ok(asked) => asked,
        Err(AskError::Busy { retry_after }) => {
            return Err(ApiError::rate_limited(AskError::Busy { retry_after }.to_string(), retry_after.as_secs())
                .hint("Wait for the time in Retry-After, or join with a code from `flaccy-server enroll --user <name>`."))
        }
        Err(AskError::Storage(error)) => return Err(error.into()),
    };
    state.0.live.requests_changed();
    let body = json!({
        "request": asked.id,
        "secret": asked.secret,
        "code": asked.code,
        "expiresAtMs": asked.expires_at,
        "serverTimeMs": state.0.sync.now_ms(),
    });
    Ok((StatusCode::CREATED, Json(body)))
}

fn unknown_request() -> ApiError {
    ApiError::not_found("No request waits here under that id and secret.").hint("Ask again with POST /devices/requests.")
}

/// `GET /devices/requests/{id}`: what became of the request, for the device that made it. With `wait` it holds the answer
/// back for up to that many seconds while nobody has decided.
pub async fn progress(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(query): Query<WaitQuery>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let secret = bearer_token(&headers).ok_or_else(unknown_request)?;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(query.wait).min(LONGEST_WAIT);
    let mut changes = state.0.live.request_changes();
    let mut has_waited = false;
    loop {
        changes.mark_unchanged();
        let progress = state.0.security.request_progress(&id, secret).await?.ok_or_else(unknown_request)?;
        let now = tokio::time::Instant::now();
        if progress != Progress::Waiting || now >= deadline {
            if has_waited && progress != Progress::Waiting {
                state.0.live.requests_changed();
            }
            return progress_body(&state, progress).await;
        }
        has_waited = true;
        tokio::select! {
            _ = changes.changed() => {}
            () = tokio::time::sleep_until(deadline.min(now + RECHECK)) => {}
        }
    }
}

async fn progress_body(state: &AppState, progress: Progress) -> Result<Json<Value>, ApiError> {
    let mut body = json!({ "serverTimeMs": state.0.sync.now_ms() });
    body["status"] = json!(match &progress {
        Progress::Waiting => "waiting",
        Progress::Allowed { .. } => "allowed",
        Progress::Denied => "denied",
        Progress::Expired => "expired",
    });
    if let Progress::Allowed { device, user } = progress {
        let user = state.0.security.get_user(&user).await?.ok_or_else(|| ApiError::internal(&"an allowed user vanished"))?;
        body["device"] = json!(device.as_str());
        body["user"] = super::identity::user_json(&user);
        body["incarnation"] = json!(state.0.sync.incarnation());
        body["reach"] = reach_json(state).await;
    }
    Ok(Json(body))
}

/// Every address the new device may keep, as an enrollment link would tell it; `null` when the server knows none.
async fn reach_json(state: &AppState) -> Value {
    let state = state.clone();
    let reach = tokio::task::spawn_blocking(move || state.0.addresses.device_reach(&state.0.config)).await.ok().flatten();
    reach.map_or(Value::Null, |reach| json!({ "url": reach.url, "alternates": reach.alternates, "pin": reach.pin }))
}

/// `DELETE /devices/requests/{id}`: the asking device takes its question back.
pub async fn withdraw(
    State(state): State<AppState>,
    Path(id): Path<String>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let secret = bearer_token(&headers).ok_or_else(unknown_request)?;
    let withdrawn = state.0.security.withdraw_request(&id, secret).await?;
    if withdrawn {
        state.0.live.requests_changed();
    }
    Ok(Json(json!({ "withdrawn": withdrawn, "serverTimeMs": state.0.sync.now_ms() })))
}

/// `GET /devices/requests`: the devices that wait to be let in, for a device that may answer them.
pub async fn list(State(state): State<AppState>, caller: Authed) -> Result<Json<Value>, ApiError> {
    answering(&caller)?;
    let waiting = state.0.security.waiting_requests().await?;
    Ok(Json(json!({
        "requests": waiting.iter().map(waiting_json).collect::<Vec<_>>(),
        "serverTimeMs": state.0.sync.now_ms(),
    })))
}

/// `POST /devices/requests/{id}/allow`: lets the device in as one of the caller's own.
pub async fn allow(state: State<AppState>, caller: Authed, id: Path<String>) -> Result<Json<Value>, ApiError> {
    answer(state, caller, id, true).await
}

/// `POST /devices/requests/{id}/deny`: turns the device away.
pub async fn deny(state: State<AppState>, caller: Authed, id: Path<String>) -> Result<Json<Value>, ApiError> {
    answer(state, caller, id, false).await
}

/// The caller when it may let a device in: a device of an admin or a member. An API key is no device.
fn answering(caller: &Authed) -> Result<&Principal, ApiError> {
    let principal = caller.writer()?;
    if principal.device.is_none() {
        return Err(ApiError::forbidden("Only a device that joined this server can let another one in."));
    }
    Ok(principal)
}

async fn answer(
    State(state): State<AppState>,
    caller: Authed,
    Path(id): Path<String>,
    allow: bool,
) -> Result<Json<Value>, ApiError> {
    let principal = answering(&caller)?;
    let answered = state.0.security.acting_as(&principal.user).answer_request(&id, &principal.user, allow).await?;
    if answered.is_none() {
        return Err(ApiError::new(
            StatusCode::GONE,
            "request_gone",
            "That device no longer waits: it was answered already, took its question back, or waited ten minutes.",
        )
        .hint("Ask again on the device that wants to join."));
    }
    state.0.live.requests_changed();
    Ok(Json(json!({ "allowed": allow, "serverTimeMs": state.0.sync.now_ms() })))
}
