//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/EnrichmentJob.swift`.
//!
//! Enrichment is a durable job, not a phase of a progress bar: one row per
//! entity, an explicit terminal negative cache, a producer version for
//! selective invalidation, and transport failures that never burn an attempt.
//! `is_due` is the only thing in either codebase allowed to gate an attempt.

use chrono::{DateTime, Duration, SecondsFormat, TimeZone, Utc};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Scope {
    Album,
    Artist,
    AiBatch,
}

impl Scope {
    pub const ALL: [Scope; 3] = [Scope::Album, Scope::Artist, Scope::AiBatch];

    /// How often the way this scope is looked up has changed for the better: what
    /// an older version gave up on is tried once more. Artists are at 2 since an
    /// answer has to be the artist asked about, and albums, for which the same
    /// holds, at 3 since the songs' own tags name the year and the genre.
    pub fn current_version(self) -> i64 {
        match self {
            Scope::Album => 3,
            Scope::Artist => 2,
            Scope::AiBatch => 1,
        }
    }

    pub fn max_attempts(self) -> i64 {
        match self {
            Scope::Album => 4,
            Scope::Artist => 3,
            Scope::AiBatch => 3,
        }
    }

    /// The `scope` column value, identical to the Swift raw value and to the
    /// literals in the SQL seeds.
    pub fn as_str(self) -> &'static str {
        match self {
            Scope::Album => "album",
            Scope::Artist => "artist",
            Scope::AiBatch => "aiBatch",
        }
    }

    pub fn parse(value: &str) -> Option<Scope> {
        Scope::ALL.into_iter().find(|scope| scope.as_str() == value)
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(try_from = "i64", into = "i64")]
pub enum Status {
    Pending,
    Satisfied,
    Exhausted,
    Partial,
}

impl Status {
    pub fn as_i64(self) -> i64 {
        match self {
            Status::Pending => 0,
            Status::Satisfied => 1,
            Status::Exhausted => 2,
            Status::Partial => 3,
        }
    }
}

impl TryFrom<i64> for Status {
    type Error = &'static str;

    fn try_from(value: i64) -> Result<Self, Self::Error> {
        match value {
            0 => Ok(Status::Pending),
            1 => Ok(Status::Satisfied),
            2 => Ok(Status::Exhausted),
            3 => Ok(Status::Partial),
            _ => Err("unknown enrichment status"),
        }
    }
}

impl From<Status> for i64 {
    fn from(value: Status) -> i64 {
        value.as_i64()
    }
}

/// Why a source did not hand over what was asked of it.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Failure {
    /// Nobody answered, or somebody on the way did: a dead connection, a
    /// sign-in page.
    Transport,
    /// The source answered that it has nothing.
    NotFound,
    /// The source answered that it cannot serve this now: it is over its limit,
    /// overloaded or broken. The connection is fine and asking later may help.
    RateLimited,
    Unauthorized,
}

impl Failure {
    pub const ALL: [Failure; 4] = [
        Failure::Transport,
        Failure::NotFound,
        Failure::RateLimited,
        Failure::Unauthorized,
    ];

    /// What an answer with the HTTP `status` says, `None` when it carries what
    /// was asked for. A service that is overloaded or broken still answered, so
    /// it says nothing against the connection; a page that wants a sign-in (511)
    /// is not the service at all.
    pub fn of_status(status: u16) -> Option<Failure> {
        match status {
            200..=299 => None,
            400 | 404 | 410 => Some(Failure::NotFound),
            429 | 500..=510 | 512..=599 => Some(Failure::RateLimited),
            _ => Some(Failure::Transport),
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Failure::Transport => "transport",
            Failure::NotFound => "notFound",
            Failure::RateLimited => "rateLimited",
            Failure::Unauthorized => "unauthorized",
        }
    }

    pub fn parse(value: &str) -> Option<Failure> {
        Failure::ALL
            .into_iter()
            .find(|failure| failure.as_str() == value)
    }
}

/// A plain `i64` bitmask rather than a `bitflags` dependency — the shared crate
/// stays buildable anywhere, which is the whole reason it exists.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Fields(pub i64);

impl Fields {
    pub const NONE: Fields = Fields(0);
    pub const COVER: Fields = Fields(1 << 0);
    pub const YEAR: Fields = Fields(1 << 1);
    pub const GENRE: Fields = Fields(1 << 2);
    pub const MBID: Fields = Fields(1 << 3);
    pub const ARTIST_BIO: Fields = Fields(1 << 4);
    pub const ARTIST_IMAGE: Fields = Fields(1 << 5);
    pub const IDENTIFIED: Fields = Fields(1 << 6);
    /// Nobody has to be asked for the genre: it is known, or the sources have
    /// answered about the album once.
    pub const GENRE_ASKED: Fields = Fields(1 << 7);

    /// What must be present for an entity to be settled. A genre is asked for
    /// once and never insisted on: MusicBrainz routinely returns an empty tag
    /// array, so requiring one would make a correctly-tagged album unsatisfiable
    /// forever, while an album whose files bring its cover and its year would
    /// never be asked about at all.
    pub fn required(scope: Scope) -> Fields {
        match scope {
            Scope::Album => Fields(Fields::COVER.0 | Fields::YEAR.0 | Fields::GENRE_ASKED.0),
            Scope::Artist => Fields::ARTIST_IMAGE,
            Scope::AiBatch => Fields::IDENTIFIED,
        }
    }

    pub const fn union(self, other: Fields) -> Fields {
        Fields(self.0 | other.0)
    }

    pub const fn contains(self, other: Fields) -> bool {
        self.0 & other.0 == other.0
    }

    pub fn form_union(&mut self, other: Fields) {
        self.0 |= other.0;
    }

    /// Of these fields only whether the genre has been asked about, which an
    /// album's row and songs cannot tell.
    pub fn genre_asked(self) -> Fields {
        Fields(self.0 & Fields::GENRE_ASKED.0)
    }

    /// These fields and what follows from them: nobody has to be asked for a
    /// genre that is known.
    pub fn settled(self) -> Fields {
        if self.contains(Fields::GENRE) {
            self.union(Fields::GENRE_ASKED)
        } else {
            self
        }
    }
}

#[derive(Clone, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub struct EnrichmentRecord {
    pub scope: Scope,
    pub key: String,
    pub version: i64,
    pub status: Status,
    pub fields: Fields,
    pub attempts: i64,
    pub last_attempt_at: Option<DateTime<Utc>>,
    pub next_eligible_at: Option<DateTime<Utc>>,
    pub last_failure: Option<Failure>,
}

impl EnrichmentRecord {
    pub fn new(scope: Scope, key: impl Into<String>) -> Self {
        Self {
            scope,
            key: key.into(),
            version: 0,
            status: Status::Pending,
            fields: Fields::NONE,
            attempts: 0,
            last_attempt_at: None,
            next_eligible_at: None,
            last_failure: None,
        }
    }

    /// The `enrichmentState` row, in column order, so every caller writes the
    /// same shape and the timestamp encoding lives in exactly one place.
    pub fn columns(&self) -> RecordColumns {
        RecordColumns {
            scope: self.scope.as_str(),
            key: self.key.clone(),
            version: self.version,
            status: self.status.as_i64(),
            fields: self.fields.0,
            attempts: self.attempts,
            last_attempt_at: self.last_attempt_at.map(encode_timestamp),
            next_eligible_at: self.next_eligible_at.map(encode_timestamp),
            last_failure: self.last_failure.map(Failure::as_str),
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn from_columns(
        scope: &str,
        key: impl Into<String>,
        version: i64,
        status: i64,
        fields: i64,
        attempts: i64,
        last_attempt_at: Option<&str>,
        next_eligible_at: Option<&str>,
        last_failure: Option<&str>,
    ) -> Option<Self> {
        Some(Self {
            scope: Scope::parse(scope)?,
            key: key.into(),
            version,
            status: Status::try_from(status).ok()?,
            fields: Fields(fields),
            attempts,
            last_attempt_at: last_attempt_at.and_then(decode_timestamp),
            next_eligible_at: next_eligible_at.and_then(decode_timestamp),
            last_failure: last_failure.and_then(Failure::parse),
        })
    }
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct RecordColumns {
    pub scope: &'static str,
    pub key: String,
    pub version: i64,
    pub status: i64,
    pub fields: i64,
    pub attempts: i64,
    pub last_attempt_at: Option<String>,
    pub next_eligible_at: Option<String>,
    pub last_failure: Option<&'static str>,
}

/// 1 day, then 7, then 30, then terminal.
pub const BACKOFF_SECONDS: [i64; 3] = [86_400, 7 * 86_400, 30 * 86_400];

/// How long an album or artist waits after a source was too busy for it,
/// without burning an attempt, and the longest that grows to.
pub const RATE_LIMIT_DEFERRAL_SECONDS: i64 = 15 * 60;
pub const LONGEST_RATE_LIMIT_DEFERRAL_SECONDS: i64 = 30 * 86_400;

/// How long `record` waits for a source that was too busy for it just now: twice
/// as long as the last time when it was then too. One that a country blocks, or
/// that is broken for a single album, never says that it has nothing, so this
/// is all that keeps it from being asked for good: once a month in the end.
/// Mirrors `EnrichmentPolicy.busyWait(of:)`.
fn busy_wait(record: &EnrichmentRecord) -> Duration {
    let shortest = Duration::seconds(RATE_LIMIT_DEFERRAL_SECONDS);
    match (record.last_failure, record.last_attempt_at, record.next_eligible_at) {
        (Some(Failure::RateLimited), Some(asked), Some(due)) => {
            ((due - asked) * 2).clamp(shortest, Duration::seconds(LONGEST_RATE_LIMIT_DEFERRAL_SECONDS))
        }
        _ => shortest,
    }
}

/// The least a job rests before it looks again at what was put off.
pub const DEFERRAL_FLOOR_SECONDS: i64 = 60;

/// How long until a job looks again at what a busy source put off, the first of
/// which comes due at `due`. A pass starts only when the library changes or the
/// app opens, so without this a cover missed at a busy moment would wait for
/// one of those. Mirrors `EnrichmentPolicy.deferralWait(until:now:)`.
pub fn deferral_wait(due: DateTime<Utc>, now: DateTime<Utc>) -> std::time::Duration {
    let wait = (due - now).max(Duration::seconds(DEFERRAL_FLOOR_SECONDS));
    wait.to_std().unwrap_or_default()
}

/// How long the library may stand still once lookups start changing it. A reload
/// redraws every page, so a pass that settles an album every second waits for a
/// quiet stretch, but never past the longest wait, so a long pass still shows
/// its progress. Mirrors `EnrichmentPolicy.refreshQuiet` and `refreshLongestWait`.
pub const REFRESH_QUIET: std::time::Duration = std::time::Duration::from_secs(15);
pub const REFRESH_LONGEST_WAIT: std::time::Duration = std::time::Duration::from_secs(60);

/// How long after a pass ends the last of what it found is shown. Mirrors
/// `EnrichmentPolicy.refreshAfterPass`.
pub const REFRESH_AFTER_PASS: std::time::Duration = std::time::Duration::from_secs(1);

/// When the library is next read again, given how long the first change it has
/// not shown has been `waiting`. Mirrors `EnrichmentPolicy.refreshDelay`, whose
/// shorter wait for songs that got new names has no use here: nothing on Linux
/// renames them.
pub fn refresh_delay(waiting: std::time::Duration) -> std::time::Duration {
    REFRESH_QUIET.min(REFRESH_LONGEST_WAIT.saturating_sub(waiting))
}

/// Consecutive transport outcomes after which a pass stops guessing and parks
/// until the route genuinely changes. Transport failures write nothing durable,
/// so parking costs the queue nothing and spares a captive portal five more
/// round trips per page. Mirrors `EnrichmentPolicy.transportFailuresBeforeWaiting`.
pub const TRANSPORT_FAILURES_BEFORE_WAITING: i64 = 5;

/// How long a pass leaves the AI proxy alone after it kept answering with
/// errors. Mirrors `EnrichmentPolicy.serviceRetryInterval`.
pub const SERVICE_RETRY_SECONDS: i64 = 15 * 60;

/// The proxy counts its daily allowance by UTC calendar day, so a spent
/// allowance comes back at the next UTC midnight; this cushion keeps the first
/// request after it off the wrong side of the boundary. Mirrors
/// `EnrichmentPolicy.quotaResetCushion`.
pub const QUOTA_RESET_CUSHION_SECONDS: i64 = 30;

/// The first instant a day's allowance can be assumed fresh again. Mirrors
/// `EnrichmentPolicy.nextQuotaReset(after:)`.
pub fn next_quota_reset(now: DateTime<Utc>) -> DateTime<Utc> {
    let midnight = (now.date_naive() + Duration::days(1))
        .and_hms_opt(0, 0, 0)
        .map(|naive| Utc.from_utc_datetime(&naive))
        .unwrap_or(now + Duration::days(1));
    midnight + Duration::seconds(QUOTA_RESET_CUSHION_SECONDS)
}

/// Last.fm's white star for artists it has no photo of, by the hash in its
/// address.
pub const LASTFM_PLACEHOLDER: &str = "2a96cbd8b46e442fc41c2b86b821562f";

/// Whether the photo at `url` settles an artist who is due to be looked up. The
/// star is no photo, and Deezer's may show somebody else: its first answer to a
/// name was once taken whoever that was, and an artist whose Deezer photo was
/// checked is settled and not due. A photo in doubt stays on screen until the
/// sources have answered about it. Mirrors `EnrichmentPolicy.isPortraitCertain(_:)`.
pub fn is_portrait_certain(url: &str) -> bool {
    !url.contains(LASTFM_PLACEHOLDER) && !url.contains("dzcdn.net/")
}

/// Asks once more about every artist whose photo is in doubt, the same test as
/// [`is_portrait_certain`].
pub const DOUBT_PORTRAITS_SQL: &str = "\
UPDATE enrichmentState SET fields = fields & ~32
WHERE scope = 'artist' AND (fields & 32) <> 0 AND key IN (
    SELECT flaccy_norm(name) FROM artists
    WHERE imageURL LIKE '%dzcdn.net/%' OR imageURL LIKE '%2a96cbd8b46e442fc41c2b86b821562f%'
)";

/// What the sources one attempt asked have said, so an album or artist is
/// charged for exactly one outcome. Mirrors `EnrichmentAttempt` in FlaccyCore.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Attempt {
    answered: bool,
    rate_limited: bool,
    transport: bool,
    unauthorized: bool,
}

impl Attempt {
    /// What a source handed over, `None` when it has nothing or did not say.
    pub fn hear<T>(&mut self, answer: Result<Option<T>, Failure>) -> Option<T> {
        match answer {
            Ok(value) => {
                self.answered = true;
                return value;
            }
            Err(Failure::NotFound) => self.answered = true,
            Err(Failure::RateLimited) => self.rate_limited = true,
            Err(Failure::Transport) => self.transport = true,
            Err(Failure::Unauthorized) => self.unauthorized = true,
        }
        None
    }

    /// The one outcome of an attempt that leaves an entity with `fields`, `None`
    /// when it has what its `scope` requires. Only when nobody answered is the
    /// connection at fault: a source that could not be reached while another
    /// answered is in trouble by itself and defers the entity like a busy one,
    /// or a listener whose country blocks one source would wait for a connection
    /// they have. Only when every source answered has nobody what is missing.
    pub fn verdict(&self, fields: Fields, scope: Scope) -> Option<Failure> {
        if fields.settled().contains(Fields::required(scope)) {
            None
        } else if self.rate_limited || (self.answered && (self.transport || self.unauthorized)) {
            Some(Failure::RateLimited)
        } else if self.transport {
            Some(Failure::Transport)
        } else if self.unauthorized {
            Some(Failure::Unauthorized)
        } else {
            Some(Failure::NotFound)
        }
    }
}

/// Leaves a service alone for a while once it was too busy for several
/// questions in a row, each asked more than once. A job goes on with its other
/// sources meanwhile, so covers keep coming at their own pace while MusicBrainz
/// recovers, and the first question after the rest finds out whether it has.
/// Mirrors `BusyRest` in FlaccyCore.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BusyRest {
    unanswered: u32,
    until: Option<DateTime<Utc>>,
}

impl BusyRest {
    /// Questions in a row a service was too busy for before it is left alone.
    pub const AFTER: u32 = 3;
    pub const SECONDS: i64 = 60;

    pub fn is_resting(&self, now: DateTime<Utc>) -> bool {
        self.until.is_some_and(|until| now < until)
    }

    pub fn answered(&mut self) {
        *self = Self::default();
    }

    pub fn was_too_busy(&mut self, now: DateTime<Utc>) {
        self.unanswered += 1;
        if self.unanswered >= Self::AFTER {
            self.until = Some(now + Duration::seconds(Self::SECONDS));
        }
    }
}

/// Satisfaction is re-derived from `fields` on every read rather than trusted
/// from `status`, so widening `Fields::required` in a future release revives
/// exactly the entities that no longer meet the bar, with no migration.
pub fn is_due(record: Option<&EnrichmentRecord>, scope: Scope, now: DateTime<Utc>) -> bool {
    let Some(record) = record else { return true };
    if record.fields.contains(Fields::required(scope)) {
        return false;
    }
    match record.status {
        Status::Satisfied | Status::Pending => true,
        Status::Exhausted => record.version < scope.current_version(),
        Status::Partial => {
            record.version < scope.current_version()
                || record.next_eligible_at.unwrap_or(now) <= now
        }
    }
}

/// Applies one attempt's outcome. `attempts` and `next_eligible_at` are left
/// untouched for failures the sources never actually answered, which is what
/// makes an entirely offline launch cost zero durable state. An album all of
/// whose sources answered has been asked about its genre, whether or not one of
/// them had it.
pub fn apply(
    record: &mut EnrichmentRecord,
    scope: Scope,
    resolved: Fields,
    failure: Option<Failure>,
    now: DateTime<Utc>,
) {
    let busy_wait = busy_wait(record);
    record.version = scope.current_version();
    record.fields = record.fields.union(resolved).settled();
    if scope == Scope::Album && matches!(failure, None | Some(Failure::NotFound)) {
        record.fields.form_union(Fields::GENRE_ASKED);
    }
    record.last_failure = failure;

    match failure {
        Some(Failure::Transport) | Some(Failure::Unauthorized) => {
            record.status = if record.fields.contains(Fields::required(scope)) {
                Status::Satisfied
            } else {
                Status::Pending
            };
            record.next_eligible_at = None;
            return;
        }
        Some(Failure::RateLimited) => {
            record.status = Status::Partial;
            record.last_attempt_at = Some(now);
            record.next_eligible_at = Some(now + busy_wait);
            return;
        }
        Some(Failure::NotFound) | None => {
            record.attempts += 1;
            record.last_attempt_at = Some(now);
        }
    }

    if record.fields.contains(Fields::required(scope)) {
        record.status = Status::Satisfied;
        record.next_eligible_at = None;
    } else if record.attempts >= scope.max_attempts() {
        record.status = Status::Exhausted;
        record.next_eligible_at = None;
    } else {
        let step = (record.attempts - 1).clamp(0, BACKOFF_SECONDS.len() as i64 - 1) as usize;
        record.status = Status::Partial;
        record.next_eligible_at = Some(now + Duration::seconds(BACKOFF_SECONDS[step]));
    }
}

pub const KEY_SEPARATOR: char = '\u{1F}';

pub fn key_album(title: &str, artist: &str) -> String {
    let mut key = normalize(title);
    key.push(KEY_SEPARATOR);
    key.push_str(&normalize(artist));
    key
}

pub fn key_artist(name: &str) -> String {
    normalize(name)
}

/// The directory `Library.analyzeLibrary` batches by: the file's parent path
/// with no trailing slash, or "" for a track at the library root.
pub fn key_ai_batch(directory: &str) -> String {
    normalize(directory)
}

/// The Rust twin of the SQL `rtrim(path, replace(path, '/', ''))` idiom the
/// seeds use, so a batch key derived here and one derived in SQLite agree.
pub fn ai_batch_directory(file_path: &str) -> &str {
    match file_path.rfind('/') {
        Some(index) => file_path[..index + 1].trim_end_matches('/'),
        None => "",
    }
}

/// The name every statement in this file calls to derive a key. It is a
/// deterministic scalar function registered on each connection over
/// [`normalize`], because SQLite's own `lower()` is ASCII-only and its `trim()`
/// strips spaces alone — so an album titled "Ágætis byrjun" would otherwise be
/// keyed one way by the queue and another by the code that reads and writes the
/// row, and the orphan sweep would delete the state on every scan.
pub const NORM_FN: &str = "flaccy_norm";

/// The single definition of a key component, shared by the Rust code and — via
/// [`NORM_FN`] — by every SQL statement here.
pub fn normalize(value: &str) -> String {
    compose(value.trim().to_lowercase().as_str())
}

/// Canonical composition over the Latin ranges music tags actually carry. A
/// full NFC implementation would mean a new dependency for a crate whose point
/// is having none; the pairs below are the ones `precomposedStringWithCanonicalMapping`
/// and this function have to agree on, and `composition_table_is_well_formed`
/// checks the table itself.
fn compose(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for ch in value.chars() {
        match out.pop() {
            Some(base) => match composed(base, ch) {
                Some(pair) => out.push(pair),
                None => {
                    out.push(base);
                    out.push(ch);
                }
            },
            None => out.push(ch),
        }
    }
    out
}

fn composed(base: char, mark: char) -> Option<char> {
    let (_, bases, composed) = COMPOSITIONS
        .iter()
        .find(|(candidate, _, _)| *candidate == mark)?;
    let index = bases.chars().position(|candidate| candidate == base)?;
    composed.chars().nth(index)
}

const COMPOSITIONS: &[(char, &str, &str)] = &[
    ('\u{0300}', "aeinouy", "àèìǹòùỳ"),
    ('\u{0301}', "aceginorsuyz", "áćéǵíńóŕśúýź"),
    ('\u{0302}', "aceghijosuwy", "âĉêĝĥîĵôŝûŵŷ"),
    ('\u{0303}', "aeinou", "ãẽĩñõũ"),
    ('\u{0304}', "aeiou", "āēīōū"),
    ('\u{0306}', "aegiou", "ăĕğĭŏŭ"),
    ('\u{0307}', "cegz", "ċėġż"),
    ('\u{0308}', "aeiouy", "äëïöüÿ"),
    ('\u{0309}', "aeiouy", "ảẻỉỏủỷ"),
    ('\u{030a}', "au", "åů"),
    ('\u{030b}', "ou", "őű"),
    ('\u{030c}', "cdeghlnrstz", "čďěǧȟľňřšťž"),
    ('\u{0323}', "aeiouy", "ạẹịọụỵ"),
    ('\u{0327}', "cgklnrst", "çģķļņŗşţ"),
    ('\u{0328}', "aeiou", "ąęįǫų"),
];

pub fn encode_timestamp(value: DateTime<Utc>) -> String {
    value.to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn decode_timestamp(value: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(value)
        .ok()
        .map(|value| value.with_timezone(&Utc))
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Activity {
    Idle,
    Running,
    WaitingForNetwork,
    NeedsEntitlement,
    /// The AI proxy has spent its allowance for the day and the job sleeps until
    /// `resumes_at`. Linux never calls the proxy, so it never reports this; the
    /// variant exists so the two models stay the same shape.
    DailyLimit,
    /// The AI proxy keeps answering with errors; the job retries on a timer.
    ServiceUnavailable,
}

impl Activity {
    /// Stopped on purpose, with a reason worth saying out loud and a way back
    /// that needs nothing from the reader.
    pub fn is_paused(self) -> bool {
        matches!(
            self,
            Activity::WaitingForNetwork | Activity::DailyLimit | Activity::ServiceUnavailable
        )
    }
}

/// Deliberately fraction-free: the job is unbounded network work, so it is
/// reported as a countdown. A client that wants a bar would have to invent one.
#[derive(Clone, PartialEq, Eq, Debug, Serialize, Deserialize)]
pub struct JobProgress {
    pub activity: Activity,
    pub scope: Scope,
    pub remaining: usize,
    pub completed_this_run: usize,
    pub exhausted: usize,
    pub current_title: Option<String>,
    pub started_at: Option<DateTime<Utc>>,
    /// When a paused job tries again on its own; absent for every state that has
    /// no such moment, and from snapshots written before it existed.
    #[serde(default)]
    pub resumes_at: Option<DateTime<Utc>>,
}

impl JobProgress {
    pub fn idle() -> Self {
        Self {
            activity: Activity::Idle,
            scope: Scope::Album,
            remaining: 0,
            completed_this_run: 0,
            exhausted: 0,
            current_title: None,
            started_at: None,
            resumes_at: None,
        }
    }

    pub fn is_active(&self) -> bool {
        self.activity != Activity::Idle
    }
}

impl Default for JobProgress {
    fn default() -> Self {
        Self::idle()
    }
}

/// The §2.3 queue query, kept here so the shipped text is the tested text.
/// An album whose every song is on a Flaccy Server that looks things up itself
/// (`serverLookups`) is the server's to enrich, so it is never queued here.
/// `:requiredFields` is `Fields::required(Scope::Album).0` (= 131). Ordered so
/// the visible gap — a coverless tile in the grid — is repaired first.
pub const DUE_ALBUMS_SQL: &str = "\
SELECT a.title, a.artist
FROM (
    SELECT albumTitle AS title, artist FROM tracks
    WHERE albumTitle <> '' AND (remoteServer IS NULL OR remoteServer NOT IN (SELECT server FROM serverLookups))
    GROUP BY 1, 2
) a
LEFT JOIN enrichmentState e
       ON e.scope = 'album'
      AND e.key = flaccy_norm(a.title) || char(31) || flaccy_norm(a.artist)
LEFT JOIN albumInfo i
       ON i.title = a.title AND i.artist = a.artist
WHERE e.key IS NULL
   OR (e.fields & :requiredFields) <> :requiredFields
  AND (
        e.status = 0
     OR e.status = 1
     OR (e.status = 2 AND e.version < :version)
     OR (e.status = 3 AND (e.version < :version OR e.nextEligibleAt IS NULL OR e.nextEligibleAt <= :now))
      )
ORDER BY (i.coverArtData IS NULL) DESC, a.artist, a.title
LIMIT :limit";

/// `count_due` over the same `FROM`/`WHERE` as `DUE_ALBUMS_SQL`; the SQL parity
/// test runs both and asserts they agree on cardinality.
pub const COUNT_DUE_ALBUMS_SQL: &str = "\
SELECT count(*)
FROM (
    SELECT albumTitle AS title, artist FROM tracks
    WHERE albumTitle <> '' AND (remoteServer IS NULL OR remoteServer NOT IN (SELECT server FROM serverLookups))
    GROUP BY 1, 2
) a
LEFT JOIN enrichmentState e
       ON e.scope = 'album'
      AND e.key = flaccy_norm(a.title) || char(31) || flaccy_norm(a.artist)
WHERE e.key IS NULL
   OR (e.fields & :requiredFields) <> :requiredFields
  AND (
        e.status = 0
     OR e.status = 1
     OR (e.status = 2 AND e.version < :version)
     OR (e.status = 3 AND (e.version < :version OR e.nextEligibleAt IS NULL OR e.nextEligibleAt <= :now))
      )";

/// When the first of what a busy source put off comes due, `NULL` when nothing
/// was put off since `:since`, the moment the last pass began. What was put off
/// before that and is still there belongs to an album or artist the library no
/// longer holds. Mirrors `DatabaseManager.nextDeferredEnrichment(since:)`.
pub const NEXT_DEFERRED_SQL: &str = "\
SELECT min(nextEligibleAt) FROM enrichmentState
WHERE status = 3 AND lastFailure = 'rateLimited' AND nextEligibleAt > :since";

/// A moment past every rung of the ladder. Counting what is due then counts
/// everything still without its fields that nobody gave up on, waiting or not.
/// Mirrors `EnrichmentPolicy.endOfTime`.
pub fn end_of_time() -> DateTime<Utc> {
    Utc.with_ymd_and_hms(9999, 12, 31, 0, 0, 0).single().unwrap_or(DateTime::<Utc>::MAX_UTC)
}

/// Takes every album the lookups were done with before they minded the genre as
/// asked about it, which it was along with its cover and its year.
pub const MARK_GENRES_ASKED_SQL: &str = "\
UPDATE enrichmentState SET fields = fields | 128
WHERE scope = 'album' AND (status IN (1, 2) OR attempts > 0 OR (fields & 4) <> 0)";

/// An AI retitle changes the key, so the renamed album becomes a new pending
/// entity; this runs in the same transaction as the track delete.
pub const ORPHAN_SWEEP_SQL: &str = "\
DELETE FROM enrichmentState
WHERE scope = 'album'
  AND key NOT IN (
      SELECT flaccy_norm(albumTitle) || char(31) || flaccy_norm(artist)
      FROM tracks WHERE albumTitle <> ''
  )";

/// The artist half of the §2.3 predicate: the same WHERE clause over the
/// artists the track table credits, joined on the same normalized key. It lives
/// here rather than in the binary crate so `sql_predicate_agrees_with_is_due`
/// can prove both scopes the Linux client actually runs.
pub const DUE_ARTISTS_SQL: &str = "\
SELECT a.name
FROM (
    SELECT artist AS name FROM tracks WHERE artist <> '' GROUP BY 1
) a
LEFT JOIN enrichmentState e
       ON e.scope = 'artist'
      AND e.key = flaccy_norm(a.name)
WHERE e.key IS NULL
   OR (e.fields & :requiredFields) <> :requiredFields
  AND (
        e.status = 0
     OR e.status = 1
     OR (e.status = 2 AND e.version < :version)
     OR (e.status = 3 AND (e.version < :version OR e.nextEligibleAt IS NULL OR e.nextEligibleAt <= :now))
      )
ORDER BY a.name
LIMIT :limit";

pub const COUNT_DUE_ARTISTS_SQL: &str = "\
SELECT count(*)
FROM (
    SELECT artist AS name FROM tracks WHERE artist <> '' GROUP BY 1
) a
LEFT JOIN enrichmentState e
       ON e.scope = 'artist'
      AND e.key = flaccy_norm(a.name)
WHERE e.key IS NULL
   OR (e.fields & :requiredFields) <> :requiredFields
  AND (
        e.status = 0
     OR e.status = 1
     OR (e.status = 2 AND e.version < :version)
     OR (e.status = 3 AND (e.version < :version OR e.nextEligibleAt IS NULL OR e.nextEligibleAt <= :now))
      )";

/// Seeds stamp `version = 0`, below `current_version`, so legacy `exhausted` and
/// `partial` rows are due once and legacy `satisfied` rows are left alone.
pub const SEED_ALBUM_STATE_SQL: &str = "\
INSERT OR IGNORE INTO enrichmentState
    (scope, key, version, status, fields, attempts, lastAttemptAt, nextEligibleAt, lastFailure)
SELECT 'album',
       flaccy_norm(title) || char(31) || flaccy_norm(artist),
       0,
       CASE WHEN coverArtData IS NOT NULL AND year IS NOT NULL THEN 1 ELSE 0 END,
         (CASE WHEN coverArtData  IS NOT NULL THEN 1  ELSE 0 END)
       + (CASE WHEN year          IS NOT NULL THEN 2  ELSE 0 END)
       + (CASE WHEN genre         IS NOT NULL THEN 4  ELSE 0 END)
       + (CASE WHEN musicBrainzID IS NOT NULL THEN 8  ELSE 0 END),
       0, lastFetched, NULL, NULL
FROM albumInfo";

pub const SEED_ARTIST_STATE_SQL: &str = "\
INSERT OR IGNORE INTO enrichmentState
    (scope, key, version, status, fields, attempts)
SELECT 'artist',
       flaccy_norm(name),
       0,
       CASE WHEN imageURL IS NOT NULL THEN 1 ELSE 0 END,
         (CASE WHEN bio      IS NOT NULL THEN 16 ELSE 0 END)
       + (CASE WHEN imageURL IS NOT NULL THEN 32 ELSE 0 END),
       0
FROM artists";

/// Every user-visible job string, matching the Apple `EnrichmentJobCopy` deck
/// word for word. Number grouping is the one recorded divergence: thin spaces
/// here, a locale-aware formatter on Apple, identical below 1000.
pub mod copy {
    use super::{Activity, Fields, JobProgress, Scope};
    use crate::load_progress::group_digits;
    use chrono::{Local, Utc};

    pub const WAITING_FOR_NETWORK: &str = "Waiting for a connection";
    pub const NEEDS_ENTITLEMENT: &str = "AI cleanup needs Flaccy Lifetime";
    pub const DAILY_LIMIT: &str = "Daily AI limit reached";
    pub const SERVICE_UNAVAILABLE: &str = "AI is unavailable right now";
    pub const UP_TO_DATE: &str = "Up to date — every album has artwork and a year.";
    pub const FIND_MISSING_ARTWORK: &str = "Find Missing Artwork";
    pub const TRY_AGAIN: &str = "Try Again";
    pub const GAVE_UP_LIST: &str = "Albums Flaccy gave up on";
    pub const OPEN_LIBRARY_SETTINGS: &str = "Open Library Settings";

    pub fn headline(scope: Scope) -> &'static str {
        match scope {
            Scope::Album => "Finding artwork",
            Scope::Artist => "Finding artists",
            Scope::AiBatch => "Identifying albums",
        }
    }

    pub fn detail(remaining: usize) -> String {
        if remaining == 1 {
            "1 left".to_string()
        } else {
            format!("{} left", group_digits(remaining))
        }
    }

    /// "Resumes at 03:00": the time arrives already formatted. Apple formats it
    /// with the reader's own locale; the recorded divergence here is a 24-hour
    /// local clock.
    pub fn resumes_at(time: &str) -> String {
        format!("Resumes at {time}")
    }

    fn resume_clock(job: &JobProgress) -> String {
        job.resumes_at
            .unwrap_or_else(|| super::next_quota_reset(Utc::now()))
            .with_timezone(&Local)
            .format("%H:%M")
            .to_string()
    }

    /// The one line a client shows for a running job, or nothing at all — an
    /// unentitled AI pass is reported in Settings, never as launch chrome.
    pub fn ambient(job: &JobProgress) -> Option<String> {
        match job.activity {
            Activity::Idle | Activity::NeedsEntitlement => None,
            Activity::WaitingForNetwork => Some(WAITING_FOR_NETWORK.to_string()),
            Activity::ServiceUnavailable => Some(SERVICE_UNAVAILABLE.to_string()),
            Activity::DailyLimit => Some(format!(
                "{DAILY_LIMIT} · {}",
                resumes_at(&resume_clock(job))
            )),
            Activity::Running => Some(format!(
                "{} · {}",
                headline(job.scope),
                detail(job.remaining)
            )),
        }
    }

    pub fn still_missing(count: usize) -> String {
        format!("{} albums are still missing artwork.", group_digits(count))
    }

    pub fn gave_up(count: usize) -> String {
        format!(
            "Flaccy gave up on {} albums — no source has them.",
            group_digits(count)
        )
    }

    /// What Settings and the report say once the job is asleep, in the order the
    /// reader can act on: what is still queued, then what was given up on, then
    /// the all-clear. Mirrors `EnrichmentJobCopy.settled(remaining:gaveUp:)`.
    pub fn settled(remaining: usize, exhausted: usize) -> String {
        if remaining > 0 {
            still_missing(remaining)
        } else if exhausted > 0 {
            gave_up(exhausted)
        } else {
            UP_TO_DATE.to_string()
        }
    }

    pub fn report_counts(complete: usize, in_progress: usize, gave_up: usize) -> String {
        format!(
            "Complete {} · In progress {} · Gave up {}",
            group_digits(complete),
            group_digits(in_progress),
            group_digits(gave_up)
        )
    }

    /// One exhausted entity, named by the first thing that was never found.
    pub fn report_row(missing: Fields, tries: usize, when: &str) -> String {
        let reason = if !missing.contains(Fields::COVER) {
            "No cover found"
        } else if !missing.contains(Fields::YEAR) {
            "No release date found"
        } else {
            "No artist photo found"
        };
        format!("{reason} · {} tries · {when}", group_digits(tries))
    }

    pub fn accessibility(job: &JobProgress) -> String {
        match job.activity {
            Activity::WaitingForNetwork => {
                format!("{}, waiting for a connection", headline(job.scope))
            }
            Activity::DailyLimit => format!(
                "{}, daily AI limit reached, resumes at {}",
                headline(job.scope),
                resume_clock(job)
            ),
            Activity::ServiceUnavailable => {
                format!("{}, AI is unavailable right now", headline(job.scope))
            }
            _ => format!(
                "{}, {} albums left",
                headline(job.scope),
                group_digits(job.remaining)
            ),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    fn now() -> DateTime<Utc> {
        Utc.with_ymd_and_hms(2026, 8, 21, 12, 0, 0).unwrap()
    }

    fn record(status: Status, fields: Fields) -> EnrichmentRecord {
        EnrichmentRecord {
            status,
            fields,
            ..EnrichmentRecord::new(Scope::Album, "album\u{1F}artist")
        }
    }

    #[test]
    fn nil_record_is_due() {
        assert!(is_due(None, Scope::Album, now()));
        assert!(is_due(None, Scope::Artist, now()));
        assert!(is_due(None, Scope::AiBatch, now()));
    }

    #[test]
    fn satisfied_record_is_never_due() {
        let settled = record(Status::Satisfied, Fields::required(Scope::Album));
        assert!(!is_due(Some(&settled), Scope::Album, now()));
        assert!(!is_due(
            Some(&settled),
            Scope::Album,
            now() + Duration::days(4000)
        ));
    }

    #[test]
    fn exhausted_record_is_never_due_at_the_current_version() {
        let mut dead = record(Status::Exhausted, Fields::COVER);
        dead.version = Scope::Album.current_version();
        assert!(!is_due(Some(&dead), Scope::Album, now()));
        assert!(!is_due(
            Some(&dead),
            Scope::Album,
            now() + Duration::days(4000)
        ));
    }

    #[test]
    fn version_bump_revives_exhausted_and_partial() {
        let mut dead = record(Status::Exhausted, Fields::COVER);
        dead.version = Scope::Album.current_version() - 1;
        assert!(is_due(Some(&dead), Scope::Album, now()));

        let mut waiting = record(Status::Partial, Fields::COVER);
        waiting.version = Scope::Album.current_version() - 1;
        waiting.next_eligible_at = Some(now() + Duration::days(30));
        assert!(is_due(Some(&waiting), Scope::Album, now()));
    }

    #[test]
    fn version_bump_does_not_revive_a_satisfied_record() {
        let mut settled = record(Status::Satisfied, Fields::required(Scope::Album));
        settled.version = Scope::Album.current_version() - 1;
        assert!(!is_due(Some(&settled), Scope::Album, now()));
    }

    #[test]
    fn widening_required_fields_revives_a_satisfied_record() {
        let mut settled = record(Status::Satisfied, Fields::COVER);
        settled.version = Scope::Album.current_version();
        assert!(is_due(Some(&settled), Scope::Album, now()));
    }

    #[test]
    fn partial_is_not_due_before_next_eligible_at() {
        let mut waiting = record(Status::Partial, Fields::COVER);
        waiting.version = Scope::Album.current_version();
        waiting.next_eligible_at = Some(now() + Duration::seconds(1));
        assert!(!is_due(Some(&waiting), Scope::Album, now()));
        assert!(is_due(
            Some(&waiting),
            Scope::Album,
            now() + Duration::seconds(1)
        ));
    }

    #[test]
    fn transport_failure_leaves_attempts_and_schedule_untouched() {
        let mut state = record(Status::Partial, Fields::NONE);
        state.attempts = 2;
        state.last_attempt_at = Some(now() - Duration::days(3));
        apply(
            &mut state,
            Scope::Album,
            Fields::NONE,
            Some(Failure::Transport),
            now(),
        );
        assert_eq!(state.attempts, 2);
        assert_eq!(state.last_attempt_at, Some(now() - Duration::days(3)));
        assert_eq!(state.next_eligible_at, None);
        assert_eq!(state.status, Status::Pending);
        assert!(is_due(Some(&state), Scope::Album, now()));
    }

    #[test]
    fn unauthorized_leaves_the_record_pending_and_unstamped() {
        let mut state = EnrichmentRecord::new(Scope::AiBatch, "/music/unsorted");
        apply(
            &mut state,
            Scope::AiBatch,
            Fields::NONE,
            Some(Failure::Unauthorized),
            now(),
        );
        assert_eq!(state.attempts, 0);
        assert_eq!(state.last_attempt_at, None);
        assert_eq!(state.next_eligible_at, None);
        assert_eq!(state.status, Status::Pending);
        assert!(is_due(Some(&state), Scope::AiBatch, now()));
    }

    #[test]
    fn rate_limited_defers_fifteen_minutes_without_burning_an_attempt() {
        let mut state = record(Status::Pending, Fields::NONE);
        apply(
            &mut state,
            Scope::Album,
            Fields::NONE,
            Some(Failure::RateLimited),
            now(),
        );
        assert_eq!(state.attempts, 0);
        assert_eq!(state.status, Status::Partial);
        assert_eq!(state.next_eligible_at, Some(now() + Duration::minutes(15)));
        assert!(!is_due(Some(&state), Scope::Album, now()));
        assert!(is_due(
            Some(&state),
            Scope::Album,
            now() + Duration::minutes(15)
        ));
    }

    #[test]
    fn a_source_that_stays_too_busy_is_asked_less_and_less_often_until_it_answers() {
        let mut state = record(Status::Pending, Fields::NONE);
        let mut at = now();
        let mut fail = |state: &mut EnrichmentRecord, failure| {
            apply(state, Scope::Album, Fields::NONE, Some(failure), at);
            let wait = state.next_eligible_at.map(|due| (due - at).num_minutes());
            at = state.next_eligible_at.unwrap_or(at) + Duration::minutes(3);
            wait
        };
        for minutes in [15, 30, 60, 120, 240, 480, 960, 1920, 3840, 7680, 15_360, 30_720, 43_200, 43_200] {
            assert_eq!(fail(&mut state, Failure::RateLimited), Some(minutes));
        }
        assert_eq!(state.attempts, 0);
        assert_eq!(fail(&mut state, Failure::NotFound), Some(1440));
        assert_eq!(fail(&mut state, Failure::RateLimited), Some(15));
        assert_eq!(fail(&mut state, Failure::Transport), None);
        assert_eq!(fail(&mut state, Failure::RateLimited), Some(15));
    }

    #[test]
    fn only_silence_from_everybody_is_a_dead_connection_and_only_a_full_round_of_answers_a_miss() {
        let verdict = |answers: &[Result<Option<()>, Failure>]| {
            let mut attempt = Attempt::default();
            answers.iter().for_each(|answer| {
                attempt.hear(*answer);
            });
            attempt.verdict(Fields::COVER, Scope::Album)
        };
        assert_eq!(verdict(&[]), Some(Failure::NotFound));
        assert_eq!(verdict(&[Ok(None), Err(Failure::NotFound), Ok(Some(()))]), Some(Failure::NotFound));
        assert_eq!(verdict(&[Err(Failure::Transport), Err(Failure::Unauthorized)]), Some(Failure::Transport));
        assert_eq!(verdict(&[Err(Failure::Unauthorized)]), Some(Failure::Unauthorized));
        assert_eq!(verdict(&[Err(Failure::Transport), Err(Failure::RateLimited)]), Some(Failure::RateLimited));
        for answered in [Ok(None), Ok(Some(())), Err(Failure::NotFound)] {
            assert_eq!(verdict(&[Err(Failure::Transport), answered]), Some(Failure::RateLimited));
            assert_eq!(verdict(&[answered, Err(Failure::Unauthorized)]), Some(Failure::RateLimited));
        }
        let mut attempt = Attempt::default();
        assert_eq!(attempt.hear(Ok(Some(7))), Some(7));
        assert_eq!(attempt.hear::<i32>(Err(Failure::RateLimited)), None);
        assert_eq!(attempt.verdict(Fields::required(Scope::Album), Scope::Album), None);
        assert_eq!(attempt.verdict(Fields(Fields::COVER.0 | Fields::YEAR.0 | Fields::GENRE.0), Scope::Album), None);
        assert_eq!(attempt.verdict(Fields(Fields::COVER.0 | Fields::YEAR.0), Scope::Album), Some(Failure::RateLimited));
    }

    #[test]
    fn a_busy_service_answered_and_a_sign_in_page_did_not() {
        for status in [200, 204] {
            assert_eq!(Failure::of_status(status), None);
        }
        for status in [400, 404, 410] {
            assert_eq!(Failure::of_status(status), Some(Failure::NotFound));
        }
        for status in [429, 500, 502, 503, 504, 520] {
            assert_eq!(Failure::of_status(status), Some(Failure::RateLimited));
        }
        for status in [302, 401, 403, 407, 511] {
            assert_eq!(Failure::of_status(status), Some(Failure::Transport));
        }
    }

    #[test]
    fn a_photo_that_may_be_somebody_elses_settles_nobody() {
        assert!(!is_portrait_certain("https://cdn-images.dzcdn.net/images/artist/abc/1000x1000-000000-80-0-0.jpg"));
        assert!(!is_portrait_certain(&format!("https://lastfm.freetls.fastly.net/i/u/300x300/{LASTFM_PLACEHOLDER}.png")));
        assert!(is_portrait_certain("https://lastfm.freetls.fastly.net/i/u/300x300/abc.png"));
        assert!(DOUBT_PORTRAITS_SQL.contains(LASTFM_PLACEHOLDER));
        assert!(DOUBT_PORTRAITS_SQL.contains("dzcdn.net/"));
    }

    #[test]
    fn a_service_rests_after_three_questions_it_was_too_busy_for() {
        let mut service = BusyRest::default();
        service.was_too_busy(now());
        service.was_too_busy(now());
        assert!(!service.is_resting(now()));
        service.answered();
        service.was_too_busy(now());
        service.was_too_busy(now());
        assert!(!service.is_resting(now()));
        service.was_too_busy(now());
        assert!(service.is_resting(now()));
        assert!(service.is_resting(now() + Duration::seconds(59)));
        let rested = now() + Duration::seconds(60);
        assert!(!service.is_resting(rested));
        service.was_too_busy(rested);
        assert!(service.is_resting(rested));
        service.answered();
        assert!(!service.is_resting(rested));
    }

    #[test]
    fn what_was_put_off_is_looked_at_again_when_it_is_due_and_no_sooner_than_a_minute() {
        let seconds = |due: i64| deferral_wait(now() + Duration::seconds(due), now()).as_secs();
        assert_eq!(seconds(900), 900);
        assert_eq!(seconds(61), 61);
        assert_eq!(seconds(3), 60);
        assert_eq!(seconds(-3_600), 60);
    }

    #[test]
    fn a_changed_library_is_shown_after_a_quiet_stretch_and_never_later_than_a_minute() {
        let delay = |waiting: u64| refresh_delay(std::time::Duration::from_secs(waiting)).as_secs();
        assert_eq!([0, 30, 45, 50, 60, 65].map(delay), [15, 15, 15, 10, 0, 0]);
    }

    #[test]
    fn not_found_backs_off_one_day_seven_days_thirty_days_then_exhausts() {
        let mut state = record(Status::Pending, Fields::NONE);
        let ladder = [Duration::days(1), Duration::days(7), Duration::days(30)];
        for (index, step) in ladder.iter().enumerate() {
            apply(
                &mut state,
                Scope::Album,
                Fields::NONE,
                Some(Failure::NotFound),
                now(),
            );
            assert_eq!(state.attempts as usize, index + 1);
            assert_eq!(state.status, Status::Partial);
            assert_eq!(state.next_eligible_at, Some(now() + *step));
        }
        apply(
            &mut state,
            Scope::Album,
            Fields::NONE,
            Some(Failure::NotFound),
            now(),
        );
        assert_eq!(state.attempts, 4);
        assert_eq!(state.status, Status::Exhausted);
        assert_eq!(state.next_eligible_at, None);
        assert!(!is_due(
            Some(&state),
            Scope::Album,
            now() + Duration::days(4000)
        ));
    }

    #[test]
    fn cover_and_year_satisfy_an_album_without_genre() {
        let mut state = record(Status::Pending, Fields::NONE);
        apply(
            &mut state,
            Scope::Album,
            Fields::COVER.union(Fields::YEAR),
            None,
            now(),
        );
        assert_eq!(state.status, Status::Satisfied);
        assert!(!state.fields.contains(Fields::GENRE));
        assert!(!is_due(Some(&state), Scope::Album, now()));
    }

    #[test]
    fn an_album_whose_files_name_no_genre_is_asked_about_it_until_the_sources_have_answered_once() {
        let from_its_files = Fields::COVER.union(Fields::YEAR);
        let outcome = |failure| {
            let mut state = record(Status::Pending, from_its_files);
            apply(&mut state, Scope::Album, from_its_files, Some(failure), now());
            (state.status, state.attempts, is_due(Some(&state), Scope::Album, now() + Duration::hours(1)))
        };
        assert!(is_due(Some(&record(Status::Pending, from_its_files)), Scope::Album, now()));
        assert_eq!(outcome(Failure::Transport), (Status::Pending, 0, true));
        assert_eq!(outcome(Failure::RateLimited), (Status::Partial, 0, true));
        assert_eq!(outcome(Failure::NotFound), (Status::Satisfied, 1, false));

        let mut offline = record(Status::Pending, Fields::NONE);
        apply(&mut offline, Scope::Album, from_its_files.union(Fields::GENRE), Some(Failure::Transport), now());
        assert_eq!(offline.fields, from_its_files.union(Fields::GENRE).union(Fields::GENRE_ASKED));
        assert_eq!(offline.status, Status::Satisfied);

        let mut artist = EnrichmentRecord::new(Scope::Artist, "artist");
        apply(&mut artist, Scope::Artist, Fields::ARTIST_IMAGE, None, now());
        assert_eq!(artist.fields, Fields::ARTIST_IMAGE);
    }

    #[test]
    fn partial_resolution_is_persisted_so_a_retry_only_chases_what_is_missing() {
        let mut state = record(Status::Pending, Fields::NONE);
        apply(
            &mut state,
            Scope::Album,
            Fields::COVER,
            Some(Failure::NotFound),
            now(),
        );
        assert!(state.fields.contains(Fields::COVER));
        assert_eq!(state.status, Status::Partial);

        apply(
            &mut state,
            Scope::Album,
            Fields::YEAR,
            None,
            now() + Duration::days(1),
        );
        assert!(state.fields.contains(Fields::COVER.union(Fields::YEAR)));
        assert_eq!(state.status, Status::Satisfied);
    }

    #[test]
    fn album_key_is_case_and_diacritic_normalized() {
        let precomposed = key_album("Homogenic", "Björk");
        let uppercased = key_album("HOMOGENIC", "BJÖRK");
        let decomposed = key_album("Homogenic", "Bjo\u{308}rk");
        assert_eq!(precomposed, uppercased);
        assert_eq!(precomposed, decomposed);
        assert_eq!(precomposed, key_album("  Homogenic  ", " Björk "));
    }

    /// The separator is U+001F precisely because no tag contains it: bare
    /// concatenation collides, and a printable separator collides on titles
    /// that merely look like "title - artist".
    #[test]
    fn album_key_uses_unit_separator_so_title_artist_cannot_collide() {
        let first = key_album("ab", "c");
        let second = key_album("a", "bc");
        assert_ne!(first, second);
        assert_eq!(first, "ab\u{1F}c");
        assert_eq!(second, "a\u{1F}bc");
        assert_ne!(
            key_album("Live - 1975", "Bowie"),
            key_album("Live", "1975 - Bowie")
        );
    }

    #[test]
    fn ai_batch_key_matches_the_directory_grouping() {
        assert_eq!(ai_batch_directory("/music/Jazz/track.flac"), "/music/Jazz");
        assert_eq!(ai_batch_directory("track.flac"), "");
        assert_eq!(ai_batch_directory("/music//track.flac"), "/music");
        assert_eq!(key_ai_batch(ai_batch_directory("track.flac")), "");
        assert_eq!(
            key_ai_batch(ai_batch_directory("/music/Jazz/track.flac")),
            "/music/jazz"
        );
    }

    #[test]
    fn record_round_trips_through_its_columns() {
        let mut state = record(Status::Partial, Fields::COVER.union(Fields::MBID));
        state.attempts = 2;
        state.version = 1;
        state.last_attempt_at = Some(now());
        state.next_eligible_at = Some(now() + Duration::days(7));
        state.last_failure = Some(Failure::NotFound);

        let columns = state.columns();
        let restored = EnrichmentRecord::from_columns(
            columns.scope,
            columns.key.clone(),
            columns.version,
            columns.status,
            columns.fields,
            columns.attempts,
            columns.last_attempt_at.as_deref(),
            columns.next_eligible_at.as_deref(),
            columns.last_failure,
        )
        .expect("columns decode");
        assert_eq!(restored, state);
    }

    /// Exhaustive destructuring is the Rust twin of the Swift `Mirror` check:
    /// adding a fraction to `JobProgress` stops this file compiling.
    #[test]
    fn job_progress_exposes_no_fraction() {
        let JobProgress {
            activity: _,
            scope: _,
            remaining: _,
            completed_this_run: _,
            exhausted: _,
            current_title: _,
            started_at: _,
            resumes_at: _,
        } = JobProgress::idle();
        assert!(!JobProgress::idle().is_active());
    }

    #[test]
    fn required_fields_match_the_apple_clients() {
        assert_eq!(Fields::required(Scope::Album).0, 131);
        assert_eq!(Fields::required(Scope::Artist).0, 32);
        assert_eq!(Fields::required(Scope::AiBatch).0, 64);
    }

    #[test]
    fn policy_constants_match_the_apple_clients() {
        assert_eq!(BACKOFF_SECONDS, [86_400, 7 * 86_400, 30 * 86_400]);
        assert_eq!(RATE_LIMIT_DEFERRAL_SECONDS, 15 * 60);
        assert_eq!(LONGEST_RATE_LIMIT_DEFERRAL_SECONDS, 30 * 86_400);
        assert_eq!(TRANSPORT_FAILURES_BEFORE_WAITING, 5);
        assert_eq!(Scope::Album.max_attempts(), 4);
        assert_eq!(Scope::Artist.max_attempts(), 3);
        assert_eq!(Scope::AiBatch.max_attempts(), 3);
    }

    #[test]
    fn composition_table_is_well_formed() {
        let mut seen = std::collections::HashSet::new();
        for (mark, bases, composed) in COMPOSITIONS {
            assert_eq!(
                bases.chars().count(),
                composed.chars().count(),
                "{mark:?} table row"
            );
            assert!(bases.chars().all(|ch| ch.is_lowercase()), "{mark:?} bases");
            let mut unique_bases = std::collections::HashSet::new();
            for base in bases.chars() {
                assert!(unique_bases.insert(base), "{mark:?} repeats base {base:?}");
            }
            for pair in composed.chars() {
                assert!(!pair.is_ascii(), "{mark:?} composes to bare {pair:?}");
                assert!(pair.is_lowercase(), "{mark:?} composes to {pair:?}");
                assert!(
                    seen.insert(pair),
                    "{pair:?} is produced by two different marks"
                );
            }
        }
    }

    /// Every row of [`COMPOSITIONS`], checked against an oracle rather than
    /// against itself: the expected strings below are what Foundation's
    /// `precomposedStringWithCanonicalMapping` produces, so a row that is
    /// internally consistent but not what the Apple clients key with still
    /// fails. `EnrichmentJobTests.testCompositionCorpusMatchesFoundationNFC`
    /// pins the same corpus on the Swift side.
    #[test]
    fn every_composition_row_matches_foundation_nfc() {
        let expected: &[(char, &str, &str)] = &[
            ('\u{0300}', "aeinouy", "àèìǹòùỳ"),
            ('\u{0301}', "aceginorsuyz", "áćéǵíńóŕśúýź"),
            ('\u{0302}', "aceghijosuwy", "âĉêĝĥîĵôŝûŵŷ"),
            ('\u{0303}', "aeinou", "ãẽĩñõũ"),
            ('\u{0304}', "aeiou", "āēīōū"),
            ('\u{0306}', "aegiou", "ăĕğĭŏŭ"),
            ('\u{0307}', "cegz", "ċėġż"),
            ('\u{0308}', "aeiouy", "äëïöüÿ"),
            ('\u{0309}', "aeiouy", "ảẻỉỏủỷ"),
            ('\u{030a}', "au", "åů"),
            ('\u{030b}', "ou", "őű"),
            ('\u{030c}', "cdeghlnrstz", "čďěǧȟľňřšťž"),
            ('\u{0323}', "aeiouy", "ạẹịọụỵ"),
            ('\u{0327}', "cgklnrst", "çģķļņŗşţ"),
            ('\u{0328}', "aeiou", "ąęįǫų"),
        ];
        assert_eq!(expected.len(), COMPOSITIONS.len());
        for (mark, bases, composed) in expected {
            let decomposed: String = bases.chars().flat_map(|base| [base, *mark]).collect();
            assert_eq!(&normalize(&decomposed), composed, "{mark:?} row");
            assert_eq!(
                &normalize(composed),
                composed,
                "{mark:?} row already composed"
            );
        }
    }

    #[test]
    fn caron_and_acute_keys_agree_between_nfc_and_nfd() {
        for (nfc, nfd) in [
            ("Ľubomír", "L\u{030c}ubomi\u{0301}r"),
            ("Hana Hegerová", "Hana Hegerova\u{0301}"),
            ("Ťažký", "T\u{030c}az\u{030c}ky\u{0301}"),
            ("Ǵ", "G\u{0301}"),
            ("Ȟ", "H\u{030c}"),
        ] {
            assert_eq!(key_artist(nfc), key_artist(nfd), "{nfc}");
        }
    }

    #[test]
    fn ambient_line_reads_as_a_countdown() {
        let mut job = JobProgress::idle();
        job.activity = Activity::Running;
        job.remaining = 12;
        assert_eq!(
            copy::ambient(&job).as_deref(),
            Some("Finding artwork · 12 left")
        );
        job.remaining = 1;
        assert_eq!(
            copy::ambient(&job).as_deref(),
            Some("Finding artwork · 1 left")
        );
        job.activity = Activity::WaitingForNetwork;
        assert_eq!(
            copy::ambient(&job).as_deref(),
            Some("Waiting for a connection")
        );
        job.activity = Activity::NeedsEntitlement;
        assert_eq!(copy::ambient(&job), None);
    }

    #[test]
    fn quota_reset_is_the_next_utc_midnight_plus_the_cushion() {
        let afternoon = Utc.timestamp_opt(1_791_815_331, 0).unwrap();
        assert_eq!(
            next_quota_reset(afternoon),
            Utc.timestamp_opt(1_791_849_600 + QUOTA_RESET_CUSHION_SECONDS, 0).unwrap()
        );
        let just_before = Utc.timestamp_opt(1_791_849_599, 0).unwrap();
        assert_eq!(
            next_quota_reset(just_before),
            Utc.timestamp_opt(1_791_849_600 + QUOTA_RESET_CUSHION_SECONDS, 0).unwrap()
        );
        let midnight = Utc.timestamp_opt(1_791_849_600, 0).unwrap();
        assert_eq!(
            next_quota_reset(midnight),
            Utc.timestamp_opt(1_791_849_600 + 86_400 + QUOTA_RESET_CUSHION_SECONDS, 0).unwrap()
        );
    }

    #[test]
    fn quota_reset_is_never_more_than_a_day_ahead() {
        let mut offset = 0;
        while offset < 3 * 86_400 {
            let moment = Utc.timestamp_opt(1_791_763_200 + offset, 0).unwrap();
            let reset = next_quota_reset(moment);
            assert!(reset > moment);
            assert!(reset - moment <= Duration::seconds(86_400 + QUOTA_RESET_CUSHION_SECONDS));
            offset += 5_417;
        }
    }

    #[test]
    fn only_the_stopped_activities_are_paused() {
        let paused = [
            Activity::WaitingForNetwork,
            Activity::DailyLimit,
            Activity::ServiceUnavailable,
        ];
        for activity in [
            Activity::Idle,
            Activity::Running,
            Activity::WaitingForNetwork,
            Activity::NeedsEntitlement,
            Activity::DailyLimit,
            Activity::ServiceUnavailable,
        ] {
            assert_eq!(activity.is_paused(), paused.contains(&activity), "{activity:?}");
        }
    }

    #[test]
    fn a_snapshot_written_before_resumes_at_existed_still_decodes() {
        let legacy = r#"{"activity":"waitingForNetwork","scope":"album","remaining":7,"completed_this_run":2,"exhausted":0,"current_title":null,"started_at":null}"#;
        let decoded: JobProgress = serde_json::from_str(legacy).unwrap();
        assert_eq!(decoded.activity, Activity::WaitingForNetwork);
        assert_eq!(decoded.resumes_at, None);
    }

    #[test]
    fn paused_lines_read_as_the_apple_copy_deck() {
        let mut job = JobProgress::idle();
        job.activity = Activity::ServiceUnavailable;
        assert_eq!(
            copy::ambient(&job).as_deref(),
            Some("AI is unavailable right now")
        );
        job.activity = Activity::DailyLimit;
        job.resumes_at = Some(Utc.timestamp_opt(1_791_849_630, 0).unwrap());
        let line = copy::ambient(&job).unwrap();
        assert!(line.starts_with("Daily AI limit reached · Resumes at "), "{line}");
        assert_eq!(copy::resumes_at("03:00"), "Resumes at 03:00");
        assert!(copy::accessibility(&job).starts_with("Finding artwork, daily AI limit reached, resumes at "));
    }

    #[test]
    fn settled_reads_in_the_order_a_reader_can_act_on() {
        assert_eq!(copy::settled(40, 3), copy::still_missing(40));
        assert_eq!(copy::settled(0, 3), copy::gave_up(3));
        assert_eq!(copy::settled(0, 0), copy::UP_TO_DATE);
        assert_eq!(copy::settled(1, 0), copy::still_missing(1));
    }

    mod sql {
        use super::*;
        use rusqlite::{named_params, Connection};

        /// The registration `Db::open` performs, repeated here so the statements
        /// under test run against the connection shape they ship on. The body is
        /// the shared [`normalize`], so the two sites cannot disagree about what
        /// a key is — only about whether the function exists at all, which every
        /// statement below would fail loudly on.
        fn register_normalizer(conn: &Connection) {
            conn.create_scalar_function(
                NORM_FN,
                1,
                rusqlite::functions::FunctionFlags::SQLITE_UTF8
                    | rusqlite::functions::FunctionFlags::SQLITE_DETERMINISTIC
                    | rusqlite::functions::FunctionFlags::SQLITE_INNOCUOUS,
                |ctx| Ok(normalize(ctx.get_raw(0).as_str()?)),
            )
            .expect("flaccy_norm");
        }

        fn schema(conn: &Connection) {
            register_normalizer(conn);
            conn.execute_batch(
                "CREATE TABLE tracks (
                     fileURL TEXT PRIMARY KEY,
                     albumTitle TEXT NOT NULL,
                     artist TEXT NOT NULL,
                     aiAnalyzed INTEGER NOT NULL DEFAULT 0,
                     remoteServer TEXT
                 );
                 CREATE TABLE serverLookups (server TEXT PRIMARY KEY) WITHOUT ROWID;
                 CREATE TABLE albumInfo (
                     title TEXT NOT NULL,
                     artist TEXT NOT NULL,
                     coverArtData BLOB,
                     coverArtURL TEXT,
                     year TEXT,
                     genre TEXT,
                     musicBrainzID TEXT,
                     lastFetched DATETIME,
                     PRIMARY KEY (title, artist)
                 );
                 CREATE TABLE artists (
                     name TEXT PRIMARY KEY,
                     bio TEXT,
                     imageURL TEXT
                 );
                 CREATE TABLE enrichmentState (
                     scope TEXT NOT NULL,
                     key TEXT NOT NULL,
                     version INTEGER NOT NULL DEFAULT 0,
                     status INTEGER NOT NULL DEFAULT 0,
                     fields INTEGER NOT NULL DEFAULT 0,
                     attempts INTEGER NOT NULL DEFAULT 0,
                     lastAttemptAt DATETIME,
                     nextEligibleAt DATETIME,
                     lastFailure TEXT,
                     PRIMARY KEY (scope, key)
                 ) WITHOUT ROWID;
                 CREATE INDEX enrichmentState_on_due
                     ON enrichmentState(scope, status, nextEligibleAt);",
            )
            .expect("schema");
        }

        /// 48 seeded rows covering every status × schedule × field mask, plus
        /// four albums with no state row at all — the "never attempted" case
        /// the `e.key IS NULL` arm exists for.
        fn seed_matrix(
            conn: &Connection,
            at: DateTime<Utc>,
        ) -> Vec<(String, Option<EnrichmentRecord>)> {
            let statuses = [
                Status::Pending,
                Status::Satisfied,
                Status::Exhausted,
                Status::Partial,
            ];
            let masks = [
                Fields::NONE,
                Fields::COVER,
                Fields::COVER.union(Fields::YEAR),
                Fields::required(Scope::Album),
            ];
            let schedules = [
                None,
                Some(at - Duration::days(1)),
                Some(at + Duration::days(1)),
            ];
            let mut expectations = Vec::new();
            let mut index = 0;
            for status in statuses {
                for mask in masks {
                    for schedule in schedules {
                        let title = spelling(index);
                        let artist = credited(index);
                        insert_track(conn, index, &title, &artist);
                        let mut state =
                            EnrichmentRecord::new(Scope::Album, key_album(&title, &artist));
                        state.status = status;
                        state.fields = mask;
                        state.version = (index % 2) as i64;
                        state.next_eligible_at = schedule;
                        insert_state(conn, &state);
                        expectations.push((key_album(&title, &artist), Some(state)));
                        index += 1;
                    }
                }
            }
            for offset in 0..4 {
                let title = format!("Unseeded {offset}");
                let artist = "Nobödy".to_string();
                insert_track(conn, index, &title, &artist);
                expectations.push((key_album(&title, &artist), None));
                index += 1;
            }
            expectations
        }

        /// Album titles as real tag data spells them: padded with plain spaces,
        /// carrying an uppercase letter SQLite's ASCII-only `lower()` refuses to
        /// fold, decomposed the way an APFS-derived path arrives, and padded with
        /// a tab `trim()` leaves behind.
        fn spelling(index: usize) -> String {
            match index % 4 {
                0 => format!("  Album {index} "),
                1 => format!("Ágætis byrjun {index}"),
                2 => format!("Bjo\u{308}rk Album {index}"),
                _ => format!("\tMOTÖRHEAD {index} \t"),
            }
        }

        /// The same four spellings on the artist half of the key, so a mismatch
        /// on either side of the unit separator fails the parity test.
        fn credited(index: usize) -> String {
            match index % 3 {
                0 => format!("Artist {}", index % 7),
                1 => format!("Sigur Rós {}", index % 7),
                _ => format!(" Sigur Ro\u{301}s {} \t", index % 7),
            }
        }

        fn insert_track(conn: &Connection, index: usize, title: &str, artist: &str) {
            conn.execute(
                "INSERT INTO tracks (fileURL, albumTitle, artist) VALUES (?1, ?2, ?3)",
                rusqlite::params![format!("/music/{index}.flac"), title, artist],
            )
            .expect("track");
        }

        fn insert_state(conn: &Connection, state: &EnrichmentRecord) {
            let columns = state.columns();
            conn.execute(
                "INSERT INTO enrichmentState
                     (scope, key, version, status, fields, attempts, lastAttemptAt, nextEligibleAt, lastFailure)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
                rusqlite::params![
                    columns.scope,
                    columns.key,
                    columns.version,
                    columns.status,
                    columns.fields,
                    columns.attempts,
                    columns.last_attempt_at,
                    columns.next_eligible_at,
                    columns.last_failure,
                ],
            )
            .expect("state");
        }

        #[test]
        fn sql_predicate_agrees_with_is_due() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            let at = now();
            let expectations = seed_matrix(&conn, at);
            assert_eq!(expectations.len(), 52);

            let expected: std::collections::BTreeSet<String> = expectations
                .iter()
                .filter(|(_, state)| is_due(state.as_ref(), Scope::Album, at))
                .map(|(key, _)| key.clone())
                .collect();

            let mut statement = conn.prepare(DUE_ALBUMS_SQL).expect("prepare");
            let rows = statement
                .query_map(
                    named_params! {
                        ":requiredFields": Fields::required(Scope::Album).0,
                        ":version": Scope::Album.current_version(),
                        ":now": encode_timestamp(at),
                        ":limit": 1000i64,
                    },
                    |row| {
                        let title: String = row.get(0)?;
                        let artist: String = row.get(1)?;
                        Ok(key_album(&title, &artist))
                    },
                )
                .expect("query")
                .collect::<Result<std::collections::BTreeSet<String>, _>>()
                .expect("rows");

            assert_eq!(rows, expected);
            assert!(!expected.is_empty());
            assert!(expected.len() < expectations.len());

            let counted: i64 = conn
                .query_row(
                    COUNT_DUE_ALBUMS_SQL,
                    named_params! {
                        ":requiredFields": Fields::required(Scope::Album).0,
                        ":version": Scope::Album.current_version(),
                        ":now": encode_timestamp(at),
                    },
                    |row| row.get(0),
                )
                .expect("count");
            assert_eq!(counted as usize, expected.len());
        }

        #[test]
        fn an_album_wholly_on_a_server_that_looks_up_leaves_the_queue() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            for (file, album, server) in [
                ("remote://home/s1", "Served", Some("home")),
                ("remote://home/s2", "Mixed", Some("home")),
                ("/music/mixed.flac", "Mixed", None),
                ("remote://navi/s1", "Elsewhere", Some("navi")),
            ] {
                conn.execute(
                    "INSERT INTO tracks (fileURL, albumTitle, artist, remoteServer) VALUES (?1, ?2, 'Band', ?3)",
                    rusqlite::params![file, album, server],
                )
                .expect("track");
            }
            conn.execute("INSERT INTO serverLookups (server) VALUES ('home')", []).expect("server");
            let params = named_params! {
                ":requiredFields": Fields::required(Scope::Album).0,
                ":version": Scope::Album.current_version(),
                ":now": encode_timestamp(now()),
                ":limit": 100i64,
            };
            let due: std::collections::BTreeSet<String> = conn
                .prepare(DUE_ALBUMS_SQL)
                .expect("prepare")
                .query_map(params, |row| row.get::<_, String>(0))
                .expect("query")
                .collect::<Result<_, _>>()
                .expect("rows");
            assert_eq!(due, ["Elsewhere", "Mixed"].into_iter().map(String::from).collect());
            let counted: i64 = conn
                .query_row(
                    COUNT_DUE_ALBUMS_SQL,
                    named_params! {
                        ":requiredFields": Fields::required(Scope::Album).0,
                        ":version": Scope::Album.current_version(),
                        ":now": encode_timestamp(now()),
                    },
                    |row| row.get(0),
                )
                .expect("count");
            assert_eq!(counted, 2);
        }

        #[test]
        fn orphan_sweep_drops_state_for_albums_that_left() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            let at = now();
            seed_matrix(&conn, at);
            let survivors: std::collections::BTreeSet<String> = (0..4)
                .map(|index| key_album(&spelling(index), &credited(index)))
                .collect();
            assert_eq!(survivors.len(), 4);

            conn.execute(
                "DELETE FROM tracks WHERE fileURL NOT IN
                     ('/music/0.flac', '/music/1.flac', '/music/2.flac', '/music/3.flac')",
                [],
            )
            .expect("delete tracks");
            conn.execute(ORPHAN_SWEEP_SQL, []).expect("sweep");

            let remaining: std::collections::BTreeSet<String> = conn
                .prepare("SELECT key FROM enrichmentState WHERE scope = 'album'")
                .expect("prepare")
                .query_map([], |row| row.get(0))
                .expect("query")
                .collect::<Result<_, _>>()
                .expect("rows");
            assert_eq!(remaining, survivors);
        }

        /// The defect this whole registration exists to prevent: an album whose
        /// title carries an uppercase non-ASCII letter is written by the app,
        /// swept by SQL, and counted by SQL — and all three have to agree, or
        /// every scan deletes the state and re-enriches the library from zero.
        #[test]
        fn a_non_ascii_album_survives_the_sweep_and_reports_settled() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            let at = now();
            let title = "Ágætis byrjun";
            let artist = "Sigur Rós";
            insert_track(&conn, 0, title, artist);
            let mut state = EnrichmentRecord::new(Scope::Album, key_album(title, artist));
            state.version = Scope::Album.current_version();
            state.status = Status::Satisfied;
            state.fields = Fields::required(Scope::Album);
            insert_state(&conn, &state);

            conn.execute(ORPHAN_SWEEP_SQL, []).expect("sweep");
            let surviving: i64 = conn
                .query_row(
                    "SELECT count(*) FROM enrichmentState WHERE scope = 'album' AND key = ?1",
                    rusqlite::params![key_album(title, artist)],
                    |row| row.get(0),
                )
                .expect("count");
            assert_eq!(surviving, 1);

            let due: i64 = conn
                .query_row(
                    COUNT_DUE_ALBUMS_SQL,
                    named_params! {
                        ":requiredFields": Fields::required(Scope::Album).0,
                        ":version": Scope::Album.current_version(),
                        ":now": encode_timestamp(at),
                    },
                    |row| row.get(0),
                )
                .expect("count due");
            assert_eq!(due, 0);
        }

        #[test]
        fn sql_normalizer_agrees_with_the_rust_one() {
            let conn = Connection::open_in_memory().expect("memory db");
            register_normalizer(&conn);
            for value in [
                "  Album 0 ",
                "Ágætis byrjun",
                "Bjo\u{308}rk",
                "\tMOTÖRHEAD \t",
                "ÓLAFUR ARNALDS",
                "L\u{030c}ubomír",
                "",
                "  ",
            ] {
                let through_sql: String = conn
                    .query_row("SELECT flaccy_norm(?1)", rusqlite::params![value], |row| {
                        row.get(0)
                    })
                    .expect("flaccy_norm");
                assert_eq!(through_sql, normalize(value), "{value:?}");
            }
        }

        #[test]
        fn sql_artist_predicate_agrees_with_is_due() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            let at = now();
            let statuses = [
                Status::Pending,
                Status::Satisfied,
                Status::Exhausted,
                Status::Partial,
            ];
            let masks = [Fields::NONE, Fields::ARTIST_BIO, Fields::ARTIST_IMAGE];
            let schedules = [
                None,
                Some(at - Duration::days(1)),
                Some(at + Duration::days(1)),
            ];
            let mut expectations: Vec<(String, Option<EnrichmentRecord>)> = Vec::new();
            let mut index = 0;
            for status in statuses {
                for mask in masks {
                    for schedule in schedules {
                        let name = format!("{} {index}", credited(index));
                        insert_track(&conn, index, "Album", &name);
                        let mut state = EnrichmentRecord::new(Scope::Artist, key_artist(&name));
                        state.status = status;
                        state.fields = mask;
                        state.version = (index % 2) as i64;
                        state.next_eligible_at = schedule;
                        insert_state(&conn, &state);
                        expectations.push((key_artist(&name), Some(state)));
                        index += 1;
                    }
                }
            }
            for offset in 0..4 {
                let name = format!("Unseeded Ártist {offset}");
                insert_track(&conn, index, "Album", &name);
                expectations.push((key_artist(&name), None));
                index += 1;
            }

            let expected: std::collections::BTreeSet<String> = expectations
                .iter()
                .filter(|(_, state)| is_due(state.as_ref(), Scope::Artist, at))
                .map(|(key, _)| key.clone())
                .collect();

            let mut statement = conn.prepare(DUE_ARTISTS_SQL).expect("prepare");
            let rows = statement
                .query_map(
                    named_params! {
                        ":requiredFields": Fields::required(Scope::Artist).0,
                        ":version": Scope::Artist.current_version(),
                        ":now": encode_timestamp(at),
                        ":limit": 1000i64,
                    },
                    |row| Ok(key_artist(&row.get::<_, String>(0)?)),
                )
                .expect("query")
                .collect::<Result<std::collections::BTreeSet<String>, _>>()
                .expect("rows");
            assert_eq!(rows, expected);
            assert!(!expected.is_empty());
            assert!(expected.len() < expectations.len());

            let counted: i64 = conn
                .query_row(
                    COUNT_DUE_ARTISTS_SQL,
                    named_params! {
                        ":requiredFields": Fields::required(Scope::Artist).0,
                        ":version": Scope::Artist.current_version(),
                        ":now": encode_timestamp(at),
                    },
                    |row| row.get(0),
                )
                .expect("count");
            assert_eq!(counted as usize, expected.len());
        }

        #[test]
        fn albums_the_lookups_were_done_with_are_not_asked_about_their_genre_again() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            let both = Fields::COVER.union(Fields::YEAR);
            let states = [
                ("settled", Status::Satisfied, both, 0, true),
                ("given up", Status::Exhausted, Fields::COVER, 4, true),
                ("asked once", Status::Partial, Fields::COVER, 1, true),
                ("genre known", Status::Pending, Fields::GENRE, 0, true),
                ("put off", Status::Partial, Fields::COVER, 0, false),
                ("never asked", Status::Pending, Fields::NONE, 0, false),
            ];
            for (key, status, fields, attempts, _) in states {
                let state = EnrichmentRecord { status, fields, attempts, ..EnrichmentRecord::new(Scope::Album, key) };
                insert_state(&conn, &state);
            }
            insert_state(&conn, &EnrichmentRecord { status: Status::Satisfied, ..EnrichmentRecord::new(Scope::Artist, "artist") });
            conn.execute(MARK_GENRES_ASKED_SQL, []).expect("mark");

            let fields = |key: &str| -> i64 {
                conn.query_row("SELECT fields FROM enrichmentState WHERE key = ?1", [key], |row| row.get(0)).expect(key)
            };
            for (key, _, before, _, asked) in states {
                let expected = if asked { before.union(Fields::GENRE_ASKED) } else { before };
                assert_eq!(fields(key), expected.0, "{key}");
            }
            assert_eq!(fields("artist"), 0);
        }

        #[test]
        fn seed_classifies_legacy_rows_exactly_once() {
            let conn = Connection::open_in_memory().expect("memory db");
            schema(&conn);
            conn.execute(
                "INSERT INTO albumInfo (title, artist, coverArtData, year, genre, musicBrainzID, lastFetched)
                 VALUES ('Kind of Blue', 'Miles Davis', x'00', '1959', 'Jazz', 'mbid-1', '2026-01-01T00:00:00Z'),
                        ('  Homogenic ', 'Bjork', NULL, NULL, NULL, NULL, NULL),
                        ('Ágætis byrjun', 'Sigur Rós', x'00', '1999', NULL, NULL, NULL),
                        ('Blue', 'Joni Mitchell', x'00', NULL, NULL, NULL, NULL)",
                [],
            )
            .expect("albumInfo");
            conn.execute(
                "INSERT INTO artists (name, bio, imageURL)
                 VALUES ('Miles Davis', 'bio', 'https://example.invalid/miles.jpg'),
                        ('SIGUR RÓS', NULL, NULL),
                        ('  Bjork ', NULL, NULL)",
                [],
            )
            .expect("artists");

            let snapshot = |conn: &Connection| -> Vec<(String, String, i64, i64, i64)> {
                conn.prepare(
                    "SELECT scope, key, version, status, fields FROM enrichmentState
                     ORDER BY scope, key",
                )
                .expect("prepare")
                .query_map([], |row| {
                    Ok((
                        row.get(0)?,
                        row.get(1)?,
                        row.get(2)?,
                        row.get(3)?,
                        row.get(4)?,
                    ))
                })
                .expect("query")
                .collect::<Result<_, _>>()
                .expect("rows")
            };

            conn.execute(SEED_ALBUM_STATE_SQL, []).expect("album seed");
            conn.execute(SEED_ARTIST_STATE_SQL, [])
                .expect("artist seed");
            let first = snapshot(&conn);

            conn.execute(SEED_ALBUM_STATE_SQL, [])
                .expect("album reseed");
            conn.execute(SEED_ARTIST_STATE_SQL, [])
                .expect("artist reseed");
            let second = snapshot(&conn);

            assert_eq!(first, second);
            assert_eq!(first.len(), 7);

            let album_of = |key: &str| -> (i64, i64, i64) {
                let row = first
                    .iter()
                    .find(|(scope, candidate, _, _, _)| scope == "album" && candidate == key)
                    .unwrap_or_else(|| panic!("missing {key}"));
                (row.2, row.3, row.4)
            };
            assert_eq!(
                album_of(&key_album("Kind of Blue", "Miles Davis")),
                (0, 1, 15)
            );
            assert_eq!(album_of(&key_album("  Homogenic ", "Bjork")), (0, 0, 0));
            assert_eq!(album_of(&key_album("Blue", "Joni Mitchell")), (0, 0, 1));
            assert_eq!(
                album_of(&key_album("Ágætis byrjun", "Sigur Rós")),
                (0, 1, 3)
            );

            let artist_of = |key: &str| -> (i64, i64, i64) {
                let row = first
                    .iter()
                    .find(|(scope, candidate, _, _, _)| scope == "artist" && candidate == key)
                    .unwrap_or_else(|| panic!("missing {key}"));
                (row.2, row.3, row.4)
            };
            assert_eq!(artist_of(&key_artist("Miles Davis")), (0, 1, 48));
            assert_eq!(artist_of(&key_artist("SIGUR RÓS")), (0, 0, 0));
            assert_eq!(artist_of(&key_artist("  Bjork ")), (0, 0, 0));
        }
    }
}
