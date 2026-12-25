use super::engine::PullRequest;
use super::listens::{ListensPage, ListensRequest};
use crate::remote::pinned_tls::{caused_by_key_change, PinnedTls};
use flaccy_shared::remote::local_network::is_local_host;
use flaccy_shared::remote::server_address;
use flaccy_server_core::wire::{Hello, PullResponse, PushRequest, PushResponse};
use serde::Deserialize;
use serde_json::{json, Value};
use std::fmt;
use std::time::Duration;

const API_PREFIX: &str = "/flaccy/v1";
const PROTOCOL: &str = "1";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(8);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
const PROBE_TIMEOUT: Duration = Duration::from_secs(5);

/// Why a call to the server did not return its answer.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ApiError {
    /// The server could not be reached or the connection broke.
    Offline(String),
    /// `401`: the token is not valid. For an enrollment, the code was wrong, used or expired.
    Unauthorized,
    /// `409 incarnation_changed` with the server's current incarnation.
    IncarnationChanged(String),
    /// `409 cookie_ahead`, with the incarnation when the server named it.
    CookieAhead(Option<String>),
    /// `409 instance_conflict`.
    InstanceConflict,
    /// `409 mutation_gap`; `have` is the last id the server applied.
    MutationGap {
        /// The last mutation id the server applied for this instance.
        have: i64,
    },
    /// `503 clock_behind`.
    ClockBehind,
    /// `507 insufficient_storage`: the server's disk is full, which only the person who runs it can fix.
    InsufficientStorage,
    /// `429`, with the seconds to wait when the server said.
    RateLimited(Option<u64>),
    /// Another `5xx`.
    Server(u16),
    /// Any other refusal, with the status and the error code the server gave.
    Refused {
        /// The HTTP status.
        status: u16,
        /// The `error.code` of the body, if any.
        code: String,
    },
    /// The answer was not the JSON the protocol describes.
    Malformed(String),
    /// The server's TLS key is not the pinned one.
    KeyChanged,
}

impl fmt::Display for ApiError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ApiError::Offline(cause) => write!(formatter, "Can't reach the server ({cause}). Check that this computer is on the server's network or that Tailscale is on; Flaccy retries by itself."),
            ApiError::KeyChanged => write!(formatter, "The server answered with a different key than when this computer was added, so nothing was sent. If it was reinstalled or moved, disconnect it and add it again with a new code."),
            ApiError::Unauthorized => write!(formatter, "The server did not accept this device. Add the server again with a new link."),
            ApiError::IncarnationChanged(_) | ApiError::CookieAhead(_) => write!(formatter, "The server's data was replaced."),
            ApiError::InstanceConflict => write!(formatter, "The server met a different history for this device."),
            ApiError::MutationGap { have } => write!(formatter, "The server is missing changes after {have}."),
            ApiError::ClockBehind => write!(formatter, "The server's clock is behind. Fix its date and time; changes wait until then."),
            ApiError::InsufficientStorage => write!(formatter, "The server is out of disk space. Free some up; Flaccy retries by itself."),
            ApiError::RateLimited(_) => write!(formatter, "The server asked Flaccy to slow down."),
            ApiError::Server(status) => write!(formatter, "The server failed with status {status}."),
            ApiError::Refused { status, code } => write!(formatter, "The server refused the request ({status} {code})."),
            ApiError::Malformed(cause) => write!(formatter, "The server sent something Flaccy cannot read ({cause})."),
        }
    }
}

impl std::error::Error for ApiError {}

impl ApiError {
    /// True for failures worth retrying after a pause.
    pub fn is_transient(&self) -> bool {
        matches!(
            self,
            ApiError::Offline(_) | ApiError::Server(_) | ApiError::RateLimited(_)
        )
    }
}

/// What `POST /devices` returned.
#[derive(Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EnrollReply {
    /// This device's id.
    pub device: String,
    /// The device token. Secret: keep it in the [`super::TokenStore`] only.
    pub token: String,
    /// The user the device belongs to.
    pub user: EnrolledUser,
    /// The server's clock in milliseconds.
    pub server_time_ms: i64,
    /// The server incarnation.
    pub incarnation: String,
}

impl fmt::Debug for EnrollReply {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("EnrollReply")
            .field("device", &self.device)
            .field("token", &"***")
            .field("user", &self.user)
            .finish()
    }
}

/// The user block of an enrollment reply.
#[derive(Clone, Debug, Deserialize)]
pub struct EnrolledUser {
    /// The user id.
    pub id: String,
}

/// One device the server knows, as `GET /devices` lists it.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DeviceInfo {
    /// The device id.
    pub id: String,
    /// The name the device gave itself.
    pub name: String,
    /// `ios`, `macos`, `linux` or another platform word.
    #[serde(default)]
    pub platform: String,
    /// When the server last heard from it, in Unix milliseconds.
    #[serde(default)]
    pub last_seen_at: Option<i64>,
    /// True for the device that asked.
    #[serde(default)]
    pub current: bool,
    /// Set once the device was removed; a removed device is not listed to the person.
    #[serde(default)]
    pub revoked_at: Option<i64>,
}

/// A device that asks to join this person's server, as the live channel tells their other devices of it.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
pub struct WaitingDevice {
    /// The id of its question.
    pub id: String,
    /// The name it gave itself.
    pub name: String,
    /// The four digits it shows on its own screen.
    pub code: String,
}

#[derive(Deserialize)]
struct DeviceList {
    devices: Vec<DeviceInfo>,
}

impl DeviceList {
    fn listed(self) -> Vec<DeviceInfo> {
        self.devices
            .into_iter()
            .filter(|device| device.revoked_at.is_none())
            .collect()
    }
}

/// The blocking HTTP client for one server.
#[derive(Clone)]
pub struct Transport {
    base: String,
    token: Option<String>,
    agent: ureq::Agent,
    connect: Duration,
    total: Duration,
    tls: Option<PinnedTls>,
}

impl fmt::Debug for Transport {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("Transport")
            .field("base", &self.base)
            .field("token", &self.token.as_ref().map(|_| "***"))
            .finish()
    }
}

impl Transport {
    /// A client for the server at `base_url`, with no token.
    pub fn new(base_url: &str) -> Self {
        Self::with_timeouts(base_url, CONNECT_TIMEOUT, REQUEST_TIMEOUT)
    }

    /// A client that gives up after five seconds, for the calls a person waits on: the first look at a server and enrollment.
    pub fn probing(base_url: &str) -> Self {
        Self::with_timeouts(base_url, PROBE_TIMEOUT, PROBE_TIMEOUT)
    }

    fn with_timeouts(base_url: &str, connect: Duration, total: Duration) -> Self {
        Transport {
            base: base_url.trim_end_matches('/').to_owned(),
            token: None,
            agent: Self::agent(connect, total, None),
            connect,
            total,
            tls: None,
        }
    }

    fn agent(connect: Duration, total: Duration, tls: Option<&PinnedTls>) -> ureq::Agent {
        let mut builder = ureq::AgentBuilder::new().timeout_connect(connect).timeout(total);
        if let Some(tls) = tls {
            builder = builder.tls_config(tls.config());
        }
        builder.build()
    }

    /// The same client trusting the server's key by `pin` when its address is `https`; a client for an `http`
    /// address, or without a pin, is unchanged.
    pub fn pinned(self, pin: Option<&str>) -> Self {
        match pin {
            Some(pin) if self.is_https() => self.trusting(PinnedTls::pinned(pin)),
            _ => self,
        }
    }

    /// The same client trusting the first key an `https` server on the local network shows, for an address typed by
    /// hand; [`seen_pin`](Self::seen_pin) then tells which key that was. Any other `https` address keeps the system's
    /// certificate authorities, as `ServerKeyTrust.forAddress` decides on iPhone and Mac.
    pub fn first_contact(self) -> Self {
        if self.is_https() && self.is_on_local_network() {
            self.trusting(PinnedTls::first_contact())
        } else {
            self
        }
    }

    fn is_on_local_network(&self) -> bool {
        server_address::host(&self.base).is_some_and(is_local_host)
    }

    /// The pin of the key the server showed, once a pinned or first-contact client has connected.
    pub fn seen_pin(&self) -> Option<String> {
        self.tls.as_ref().and_then(PinnedTls::seen_pin)
    }

    /// The TLS this client trusts the server with, for the live channel to use the same.
    pub fn tls(&self) -> Option<&PinnedTls> {
        self.tls.as_ref()
    }

    fn trusting(mut self, tls: PinnedTls) -> Self {
        self.agent = Self::agent(self.connect, self.total, Some(&tls));
        self.tls = Some(tls);
        self
    }

    fn is_https(&self) -> bool {
        self.base.starts_with("https://")
    }

    /// The same client signed in with `token`.
    pub fn with_token(mut self, token: Option<String>) -> Self {
        self.token = token;
        self
    }

    /// `GET /hello`.
    pub fn hello(&self) -> Result<Hello, ApiError> {
        decode(self.request("GET", "/hello", None).call())
    }

    /// `POST /devices`: exchanges a single-use code for a device token.
    pub fn enroll(&self, code: &str, name: &str, instance: &str) -> Result<EnrollReply, ApiError> {
        let body =
            json!({ "enroll": code, "name": name, "platform": "linux", "instance": instance });
        decode(self.request("POST", "/devices", None).send_json(body))
    }

    /// `POST /devices` with the key the server's own data folder holds, for Flaccy on the server's computer.
    pub fn enroll_local(&self, key: &str, name: &str, instance: &str) -> Result<EnrollReply, ApiError> {
        let body = json!({ "localKey": key, "name": name, "platform": "linux", "instance": instance });
        decode(self.request("POST", "/devices", None).send_json(body))
    }

    /// `GET /devices`: the devices of the signed-in user.
    pub fn devices(&self) -> Result<Vec<DeviceInfo>, ApiError> {
        decode::<DeviceList>(self.request("GET", "/devices", None).call()).map(DeviceList::listed)
    }

    /// `PATCH /devices/{id}`: renames a device of the signed-in user.
    pub fn rename_device(&self, id: &str, name: &str) -> Result<(), ApiError> {
        let path = format!("/devices/{}", crate::remote::encode_segment(id));
        decode::<Value>(
            self.request("PATCH", &path, None)
                .send_json(json!({ "name": name })),
        )
        .map(|_| ())
    }

    /// `DELETE /devices/{id}`: revokes a device, which stops its token at once.
    pub fn remove_device(&self, id: &str) -> Result<(), ApiError> {
        let path = format!("/devices/{}", crate::remote::encode_segment(id));
        decode::<Value>(self.request("DELETE", &path, None).call()).map(|_| ())
    }

    /// `POST /devices/requests/{id}/allow` or `/deny`: lets a device that asks to join in, or turns it away.
    pub fn answer_waiting(&self, id: &str, allow: bool) -> Result<(), ApiError> {
        let answer = if allow { "allow" } else { "deny" };
        let path = format!("/devices/requests/{}/{answer}", crate::remote::encode_segment(id));
        decode::<Value>(self.request("POST", &path, None).call()).map(|_| ())
    }

    /// `POST /sync/push`.
    pub fn push(
        &self,
        request: &PushRequest,
        incarnation: Option<&str>,
    ) -> Result<PushResponse, ApiError> {
        let body = serde_json::to_value(request)
            .map_err(|error| ApiError::Malformed(error.to_string()))?;
        decode(
            self.request("POST", "/sync/push", incarnation)
                .send_json(body),
        )
    }

    /// `PUT /blobs/{sha256}`: stores an image under the hash of its bytes.
    pub fn put_blob(&self, hash: &str, mime: &str, bytes: &[u8]) -> Result<(), ApiError> {
        let call = self
            .request("PUT", &format!("/blobs/{hash}"), None)
            .set("Content-Type", mime)
            .send_bytes(bytes);
        decode::<Value>(call).map(|_| ())
    }

    /// `GET /blobs/{sha256}`: the image stored under that hash.
    pub fn blob(&self, hash: &str) -> Result<Vec<u8>, ApiError> {
        match self.request("GET", &format!("/blobs/{hash}"), None).set("Accept", "image/*").call() {
            Ok(response) => read_body(response),
            Err(error) => decode::<Value>(Err(error)).map(|_| Vec::new()),
        }
    }

    /// `GET /sync/pull`.
    pub fn pull(&self, request: &PullRequest) -> Result<PullResponse, ApiError> {
        let call = self
            .request("GET", "/sync/pull", request.incarnation.as_deref())
            .query("since", &request.since.to_string())
            .query("limit", &request.limit.to_string())
            .query("instance", &request.instance)
            .call();
        decode(call)
    }

    /// `GET /listens`, as one gzip JSON page.
    pub fn listens(
        &self,
        request: &ListensRequest,
        incarnation: Option<&str>,
    ) -> Result<ListensPage, ApiError> {
        let mut call = self
            .request("GET", "/listens", incarnation)
            .query("limit", &request.limit.to_string());
        if let Some(before) = request.before {
            call = call.query("before", &before.to_string());
        }
        if let Some(after) = request.after {
            call = call.query("after", &after.to_string());
        }
        decode(call.call())
    }

    fn request(&self, method: &str, path: &str, incarnation: Option<&str>) -> ureq::Request {
        let mut request = self
            .agent
            .request(method, &format!("{}{API_PREFIX}{path}", self.base))
            .set("Flaccy-Protocol", PROTOCOL)
            .set("Accept", "application/json");
        if let Some(incarnation) = incarnation {
            request = request.set("Flaccy-Incarnation", incarnation);
        }
        if let Some(token) = &self.token {
            request = request.set("Authorization", &format!("Bearer {token}"));
        }
        request
    }
}

fn decode<T: serde::de::DeserializeOwned>(
    outcome: Result<ureq::Response, ureq::Error>,
) -> Result<T, ApiError> {
    match outcome {
        Ok(response) => parse_body(&read_body(response)?),
        Err(ureq::Error::Status(status, response)) => Err(classify(status, response)),
        Err(ureq::Error::Transport(transport)) if caused_by_key_change(&transport) => Err(ApiError::KeyChanged),
        Err(ureq::Error::Transport(transport)) => {
            Err(ApiError::Offline(transport.kind().to_string()))
        }
    }
}

/// Reads a whole body. A body that ends before it should, because the connection was cut or fewer bytes came than `Content-Length` promised, is a network failure to retry, not a document to judge.
fn read_body(response: ureq::Response) -> Result<Vec<u8>, ApiError> {
    use std::io::Read;
    let promised = response
        .header("Content-Length")
        .filter(|_| response.header("Content-Encoding").is_none())
        .and_then(|value| value.parse::<usize>().ok());
    let mut bytes = Vec::new();
    response
        .into_reader()
        .read_to_end(&mut bytes)
        .map_err(|error| {
            ApiError::Offline(format!("the response was cut off ({})", error.kind()))
        })?;
    match promised {
        Some(promised) if bytes.len() < promised => Err(ApiError::Offline(format!(
            "the response was cut off after {} of {promised} bytes",
            bytes.len()
        ))),
        _ => Ok(bytes),
    }
}

fn parse_body<T: serde::de::DeserializeOwned>(bytes: &[u8]) -> Result<T, ApiError> {
    if bytes.is_empty() {
        return serde_json::from_slice(b"null")
            .map_err(|_| ApiError::Offline("the response was empty".into()));
    }
    serde_json::from_slice(bytes).map_err(|error| {
        if error.is_eof() {
            ApiError::Offline("the response ended early".into())
        } else {
            ApiError::Malformed(error.to_string())
        }
    })
}

fn classify(status: u16, response: ureq::Response) -> ApiError {
    let retry_after = response
        .header("Retry-After")
        .and_then(|value| value.parse().ok());
    let body: Value = match read_body(response) {
        Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or(Value::Null),
        Err(cut) => return cut,
    };
    let error = &body["error"];
    let code = error["code"].as_str().unwrap_or_default().to_owned();
    let incarnation = error["incarnation"]
        .as_str()
        .or(body["incarnation"].as_str())
        .map(str::to_owned);
    let have = error["have"]
        .as_i64()
        .or(body["have"].as_i64())
        .unwrap_or(0);
    match (status, code.as_str()) {
        (401, _) => ApiError::Unauthorized,
        (409, "incarnation_changed") => {
            ApiError::IncarnationChanged(incarnation.unwrap_or_default())
        }
        (409, "cookie_ahead") => ApiError::CookieAhead(incarnation),
        (409, "instance_conflict") => ApiError::InstanceConflict,
        (409, "mutation_gap") => ApiError::MutationGap { have },
        (503, "clock_behind") => ApiError::ClockBehind,
        (507, _) => ApiError::InsufficientStorage,
        (429, _) => ApiError::RateLimited(retry_after),
        (500..=599, _) => ApiError::Server(status),
        _ => ApiError::Refused { status, code },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn first_contact_trusts_a_shown_key_only_on_the_local_network() {
        assert!(Transport::probing("https://arch.local:4545").first_contact().tls().is_some());
        assert!(Transport::probing("https://192.168.1.5:4545").first_contact().tls().is_some());
        assert!(Transport::probing("https://[fd12::5]:4545").first_contact().tls().is_some());
        assert!(Transport::probing("https://music.example.com").first_contact().tls().is_none());
        assert!(Transport::probing("https://100.64.0.1:4545").first_contact().tls().is_none());
        assert!(Transport::probing("http://arch.local:4545").first_contact().tls().is_none());
    }

    fn answer(status: u16, body: &str) -> ApiError {
        let response = ureq::Response::new(status, "status", body).expect("a response");
        classify(status, response)
    }

    #[test]
    fn a_body_that_ends_early_is_a_network_failure_and_a_syntax_error_is_not() {
        let cut = parse_body::<Value>(br#"{"results":[{"id":1"#).unwrap_err();
        assert!(cut.is_transient(), "{cut:?}");
        let garbled = parse_body::<Value>(br#"{"results":}"#).unwrap_err();
        assert!(matches!(garbled, ApiError::Malformed(_)));
        assert_eq!(parse_body::<Value>(b"").unwrap(), Value::Null);
        assert!(parse_body::<Hello>(b"").unwrap_err().is_transient());
    }

    #[test]
    fn a_full_server_disk_is_its_own_error_and_not_worth_retrying_at_once() {
        let error = answer(507, r#"{"error":{"code":"insufficient_storage"}}"#);
        assert_eq!(error, ApiError::InsufficientStorage);
        assert!(!error.is_transient());
        assert!(error.to_string().contains("disk space"));
    }

    #[test]
    fn a_removed_device_is_not_in_the_list_the_person_sees() {
        let list: DeviceList = serde_json::from_str(
            r#"{"devices":[{"id":"a","name":"Desk","platform":"linux","lastSeenAt":5,"revokedAt":null,"current":true},
                           {"id":"b","name":"Old","platform":"linux","revokedAt":9}]}"#,
        )
        .expect("a list");
        let names: Vec<String> = list
            .listed()
            .into_iter()
            .map(|device| device.name)
            .collect();
        assert_eq!(names, vec!["Desk".to_string()]);
    }

    #[test]
    fn other_server_failures_stay_transient_and_a_clock_behind_stays_a_blocker() {
        assert_eq!(answer(502, ""), ApiError::Server(502));
        assert!(answer(502, "").is_transient());
        assert_eq!(
            answer(503, r#"{"error":{"code":"clock_behind"}}"#),
            ApiError::ClockBehind
        );
    }
}
