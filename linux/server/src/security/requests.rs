//! Asking to join: a device with no camera and no keyboard, such as an Apple TV, asks the server for access, shows a short
//! code, and becomes a device the moment a person allows it on one they already use.
//!
//! The secret the asking device receives is a device token from birth. Nothing accepts it until somebody allows the request,
//! which is when the device it belongs to is created; an answer lost on the way is read again with the same secret.

use std::fmt;
use std::net::IpAddr;
use std::time::Duration;

use rusqlite::{Connection, OptionalExtension, Row, Transaction};

use super::devices::{known_platform, NewDevice};
use super::keys::{hash_secret, hashes_match, new_device_token, random_bytes, random_uuid};
use super::{clean_name, DeviceId, SecurityError, Stamp, Store, UserId};

/// How long a request waits for an answer.
pub const REQUEST_TTL: Duration = Duration::from_secs(10 * 60);
/// Requests that may wait at once, so nobody can bury a person under questions.
pub const MAX_WAITING: i64 = 10;
/// Requests one address may make within [`REQUEST_TTL`], answered and withdrawn ones included.
pub const MAX_PER_SOURCE: i64 = 12;
const KEPT_AFTER_EXPIRY: Duration = Duration::from_secs(24 * 60 * 60);
const CODES: u16 = 10_000;
const ALLOWED: &str = "allowed";
const DENIED: &str = "denied";
const WITHDRAWN: &str = "withdrawn";
const REPLACED: &str = "replaced";

/// Why a request was not taken.
#[derive(Debug)]
pub enum AskError {
    /// Too many requests wait, or came from this address, recently.
    Busy { retry_after: Duration },
    /// The name is unusable or the database failed.
    Storage(SecurityError),
}

impl fmt::Display for AskError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            AskError::Busy { .. } => write!(formatter, "Too many devices asked to join in the last ten minutes."),
            AskError::Storage(source) => write!(formatter, "{source}"),
        }
    }
}

impl std::error::Error for AskError {}

impl From<SecurityError> for AskError {
    fn from(source: SecurityError) -> Self {
        AskError::Storage(source)
    }
}

/// A request just made: what the asking device keeps.
#[derive(Debug)]
pub struct Asked {
    /// The request's id.
    pub id: String,
    /// Reads the answer, and is the device's token once it is allowed. Shown once; only its hash is kept.
    pub secret: String,
    /// The four digits both sides show, so a person allows the device in front of them.
    pub code: String,
    /// When the request stops waiting, in Unix milliseconds.
    pub expires_at: i64,
}

/// A request that waits for an answer, as the person's devices and the command line list it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WaitingRequest {
    /// The request's id.
    pub id: String,
    /// What the asking device calls itself.
    pub name: String,
    /// One of [`super::devices::PLATFORMS`].
    pub platform: String,
    /// The four digits the asking device shows.
    pub code: String,
    /// When it was made, in Unix milliseconds.
    pub created_at: i64,
    /// When it stops waiting, in Unix milliseconds.
    pub expires_at: i64,
}

/// What became of a request.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Progress {
    /// Nobody has answered yet.
    Waiting,
    /// Allowed: the secret is now the token of `device`, which belongs to `user`.
    Allowed { device: DeviceId, user: UserId },
    /// Somebody said no.
    Denied,
    /// Ten minutes passed without an answer, or the same device asked anew.
    Expired,
}

fn waiting_from_row(row: &Row<'_>) -> rusqlite::Result<WaitingRequest> {
    Ok(WaitingRequest {
        id: row.get(0)?,
        name: row.get(1)?,
        platform: row.get(2)?,
        code: row.get(3)?,
        created_at: row.get(4)?,
        expires_at: row.get(5)?,
    })
}

fn read_waiting(connection: &Connection, now: i64) -> Result<Vec<WaitingRequest>, SecurityError> {
    let mut statement = connection.prepare(
        "SELECT id, name, platform, code, created_at, expires_at FROM access_requests
         WHERE answer IS NULL AND expires_at > ?1 ORDER BY created_at, rowid",
    )?;
    let waiting = statement.query_map([now], waiting_from_row)?.collect::<Result<Vec<_>, _>>()?;
    Ok(waiting)
}

/// How long a new request from `source` has to wait for room, or `None` when there is some.
fn wait_for_room(transaction: &Transaction<'_>, source: &str, now: i64) -> Result<Option<Duration>, SecurityError> {
    let ttl = REQUEST_TTL.as_millis() as i64;
    let (waiting, first_to_expire): (i64, Option<i64>) = transaction.query_row(
        "SELECT COUNT(*), MIN(expires_at) FROM access_requests WHERE answer IS NULL AND expires_at > ?1",
        [now],
        |row| Ok((row.get(0)?, row.get(1)?)),
    )?;
    let (asked, first_asked): (i64, Option<i64>) = transaction.query_row(
        "SELECT COUNT(*), MIN(created_at) FROM access_requests WHERE source = ?1 AND created_at > ?2",
        (source, now - ttl),
        |row| Ok((row.get(0)?, row.get(1)?)),
    )?;
    let until = if waiting >= MAX_WAITING {
        first_to_expire
    } else if asked >= MAX_PER_SOURCE {
        first_asked.map(|at| at + ttl)
    } else {
        return Ok(None);
    };
    Ok(Some(Duration::from_millis(until.map_or(1_000, |at| (at - now).max(1_000)) as u64)))
}

/// Ends what the device of this name and kind at `source` asked before.
fn replace_earlier(transaction: &Transaction<'_>, stamp: &Stamp, source: &str, name: &str, platform: &str) -> Result<(), SecurityError> {
    let mut statement = transaction.prepare(
        "SELECT id FROM access_requests
         WHERE answer IS NULL AND expires_at > ?1 AND source = ?2 AND name = ?3 AND platform = ?4",
    )?;
    let earlier = statement.query_map((stamp.at, source, name, platform), |row| row.get(0))?.collect::<Result<Vec<String>, _>>()?;
    earlier.iter().try_for_each(|id| close(transaction, stamp, id, REPLACED, None))
}

/// Four digits no other waiting request shows.
fn free_code(waiting: &[WaitingRequest]) -> Result<String, SecurityError> {
    loop {
        let drawn = u16::from_be_bytes(random_bytes::<2>()?);
        let is_fair = drawn < u16::MAX - u16::MAX % CODES;
        let code = format!("{:04}", drawn % CODES);
        if is_fair && waiting.iter().all(|request| request.code != code) {
            return Ok(code);
        }
    }
}

struct Stored {
    secret_hash: Vec<u8>,
    expires_at: i64,
    answer: Option<String>,
    device: Option<DeviceId>,
    user: Option<UserId>,
}

fn stored(connection: &Connection, id: &str) -> Result<Option<Stored>, SecurityError> {
    Ok(connection
        .query_row(
            "SELECT secret_hash, expires_at, answer, device_id, user_id FROM access_requests WHERE id = ?1",
            [id],
            |row| {
                Ok(Stored {
                    secret_hash: row.get(0)?,
                    expires_at: row.get(1)?,
                    answer: row.get(2)?,
                    device: row.get(3)?,
                    user: row.get(4)?,
                })
            },
        )
        .optional()?)
}

impl Stored {
    fn progress(self, now: i64) -> Progress {
        match (self.answer.as_deref(), self.device, self.user) {
            (Some(ALLOWED), Some(device), Some(user)) => Progress::Allowed { device, user },
            (Some(REPLACED), _, _) => Progress::Expired,
            (Some(_), _, _) => Progress::Denied,
            (None, _, _) if now >= self.expires_at => Progress::Expired,
            (None, _, _) => Progress::Waiting,
        }
    }
}

impl Store {
    /// Takes a request from a device at `source` that calls itself `name`. It replaces the one the same device left waiting,
    /// as when it was switched off with its code on screen, so a person is asked about each device once.
    pub async fn ask_to_join(&self, source: IpAddr, name: &str, platform: &str) -> Result<Asked, AskError> {
        let name = clean_name(name)?;
        let platform = known_platform(platform);
        let secret = new_device_token()?;
        let hash = hash_secret(&secret).to_vec();
        let id = random_uuid()?;
        let row_id = id.clone();
        let source = source.to_canonical().to_string();
        let taken = self
            .write(move |transaction, stamp| {
                replace_earlier(transaction, stamp, &source, &name, platform)?;
                if let Some(wait) = wait_for_room(transaction, &source, stamp.at)? {
                    return Ok(Err(wait));
                }
                let code = free_code(&read_waiting(transaction, stamp.at)?)?;
                let expires_at = stamp.at + REQUEST_TTL.as_millis() as i64;
                transaction.execute(
                    "DELETE FROM access_requests WHERE expires_at < ?1",
                    [stamp.at - KEPT_AFTER_EXPIRY.as_millis() as i64],
                )?;
                transaction.execute(
                    "INSERT INTO access_requests(id, secret_hash, code, name, platform, source, created_at, expires_at)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                    (&row_id, &hash, &code, &name, platform, &source, stamp.at, expires_at),
                )?;
                stamp.record(transaction, "request.create", &format!("request={row_id} platform={platform}"))?;
                Ok(Ok((code, expires_at)))
            })
            .await?;
        let (code, expires_at) = taken.map_err(|retry_after| AskError::Busy { retry_after })?;
        Ok(Asked { id, secret, code, expires_at })
    }

    /// The requests that wait for an answer, oldest first.
    pub async fn waiting_requests(&self) -> Result<Vec<WaitingRequest>, SecurityError> {
        let now = self.now();
        self.read(move |connection| read_waiting(connection, now)).await
    }

    /// What became of the request `id`, for the device that holds its `secret`; `None` for an unknown id or another's secret.
    pub async fn request_progress(&self, id: &str, secret: &str) -> Result<Option<Progress>, SecurityError> {
        let id = id.to_owned();
        let hash = hash_secret(secret);
        let now = self.now();
        self.read(move |connection| {
            let found = stored(connection, &id)?.filter(|request| hashes_match(&request.secret_hash, &hash));
            Ok(found.map(|request| request.progress(now)))
        })
        .await
    }

    /// Lets the waiting request `id` in as a device of `user`, or turns it away; `None` when it no longer waits.
    pub async fn answer_request(&self, id: &str, user: &UserId, allow: bool) -> Result<Option<Progress>, SecurityError> {
        let id = id.to_owned();
        let user = user.clone();
        self.write(move |transaction, stamp| {
            let Some(waiting) = read_waiting(transaction, stamp.at)?.into_iter().find(|request| request.id == id) else {
                return Ok(None);
            };
            if !allow {
                close(transaction, stamp, &id, DENIED, None)?;
                return Ok(Some(Progress::Denied));
            }
            let hash = stored(transaction, &id)?.map(|request| request.secret_hash).unwrap_or_default();
            let new_device = NewDevice::holding(hash, &waiting.name, &waiting.platform)?;
            new_device.insert(transaction, stamp, &user)?;
            let device = new_device.id;
            close(transaction, stamp, &id, ALLOWED, Some((&device, &user)))?;
            Ok(Some(Progress::Allowed { device, user }))
        })
        .await
    }

    /// Takes a request back, as when the person leaves the screen that shows its code; whether it still waited.
    pub async fn withdraw_request(&self, id: &str, secret: &str) -> Result<bool, SecurityError> {
        let id = id.to_owned();
        let hash = hash_secret(secret);
        self.write(move |transaction, stamp| {
            let own = stored(transaction, &id)?.is_some_and(|request| hashes_match(&request.secret_hash, &hash));
            let waits = own && read_waiting(transaction, stamp.at)?.iter().any(|request| request.id == id);
            if waits {
                close(transaction, stamp, &id, WITHDRAWN, None)?;
            }
            Ok(waits)
        })
        .await
    }
}

fn close(
    transaction: &Transaction<'_>,
    stamp: &Stamp,
    id: &str,
    answer: &str,
    device: Option<(&DeviceId, &UserId)>,
) -> Result<(), SecurityError> {
    let (device, user) = device.unzip();
    transaction.execute(
        "UPDATE access_requests SET answer = ?1, device_id = ?2, user_id = ?3 WHERE id = ?4",
        (answer, device, user, id),
    )?;
    stamp.record(transaction, "request.answer", &format!("request={id} answer={answer}"))?;
    Ok(())
}
