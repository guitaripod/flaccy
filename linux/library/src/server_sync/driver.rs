use super::credentials::TokenStore;
use super::engine::{Dirty, Engine, Enrollment, PullOutcome, PushFailure, PushRecovery};
use super::error::{Incompatibility, Result, SyncError};
use super::ids::new_uuid_v7;
use super::import::ImportReport;
use super::link::ServerLink;
use super::merge::MergeReport;
use super::poke::PokeHandle;
use super::sink::ScalarSink;
use super::status::{api_state, sync_state};
pub use super::status::{Blocker, ServerIdentity, SyncState, SyncStatus};
use super::transport::{ApiError, DeviceInfo, Transport};
use crate::db::{now_ms, Db};
use flaccy_server_core::wire::Hello;
use std::collections::HashSet;
use std::sync::Arc;
use std::time::{Duration, Instant};

const MAX_RESTARTS: usize = 4;
const UNREADABLE_LIMIT: u32 = 3;
const MAX_PUSH_ROUNDS: usize = 200;
const VERSION_RECHECK: Duration = Duration::from_secs(600);

/// How long to wait between retries of a call that failed in a way that may pass.
#[derive(Clone, Copy, Debug)]
pub struct Backoff {
    /// The first pause in milliseconds; each retry doubles it.
    pub base_ms: u64,
    /// The longest pause.
    pub max_ms: u64,
    /// How many times a call is tried in all.
    pub attempts: u32,
}

impl Backoff {
    /// The default: 0.5 s, doubling to 8 s, four tries.
    pub const STANDARD: Backoff = Backoff {
        base_ms: 500,
        max_ms: 8_000,
        attempts: 4,
    };
    /// Tries once and never waits; for tests.
    pub const NONE: Backoff = Backoff {
        base_ms: 0,
        max_ms: 0,
        attempts: 1,
    };

    fn pause(&self, attempt: u32) -> Duration {
        let ceiling = self
            .base_ms
            .saturating_mul(1 << attempt.min(16))
            .min(self.max_ms);
        let jitter = if ceiling == 0 {
            0
        } else {
            rand::random::<u64>() % (ceiling / 2 + 1)
        };
        Duration::from_millis(ceiling / 2 + jitter)
    }
}

enum Flow {
    Done,
    Restart,
}

enum Stop {
    Api(ApiError),
    Sync(SyncError),
}

impl From<ApiError> for Stop {
    fn from(error: ApiError) -> Self {
        Stop::Api(error)
    }
}

impl From<SyncError> for Stop {
    fn from(error: SyncError) -> Self {
        Stop::Sync(error)
    }
}

/// Where the live channel connects, the token it presents and the pin it trusts the server's key by.
#[derive(Clone)]
pub struct LiveTarget {
    /// The server's base URL.
    pub url: String,
    /// This device's token. Secret.
    pub token: String,
    /// The pin of the server's key, for an `https` address on the local network.
    pub pin: Option<String>,
    /// This device's id on the server, which Play On answers to.
    pub device: String,
}

impl std::fmt::Debug for LiveTarget {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("LiveTarget")
            .field("url", &self.url)
            .field("pin", &self.pin)
            .field("device", &self.device)
            .finish_non_exhaustive()
    }
}

/// Runs the sync loop against one server: enrolls, then pulls, pushes and reads the play history.
pub struct Driver {
    engine: Engine,
    tokens: TokenStore,
    backoff: Backoff,
    poke: PokeHandle,
    dirty: Dirty,
    listener: Option<DirtyListener>,
    merge: Option<MergeReport>,
    version_checked_at: Option<Instant>,
    version_recheck: Duration,
    uploaded: HashSet<String>,
    requeued: HashSet<String>,
    absent_covers: HashSet<String>,
    unreadable_answers: u32,
}

type DirtyListener = Box<dyn Fn(&Dirty) + Send>;

impl Driver {
    /// A driver that keeps its token in `tokens` and hands GUI-owned scalars to `sink`.
    pub fn new(tokens: TokenStore, sink: Option<Arc<dyn ScalarSink>>) -> Self {
        let engine = match sink {
            Some(sink) => Engine::with_sink(sink),
            None => Engine::new(),
        };
        Driver {
            engine,
            tokens,
            backoff: Backoff::STANDARD,
            poke: PokeHandle::default(),
            dirty: Dirty::default(),
            listener: None,
            merge: None,
            version_checked_at: None,
            version_recheck: VERSION_RECHECK,
            uploaded: HashSet::new(),
            requeued: HashSet::new(),
            absent_covers: HashSet::new(),
            unreadable_answers: 0,
        }
    }

    /// Calls `listener` with what each pulled or pushed page recomputed, as soon as the page is applied, so the GUI repaints while a long sync is still running.
    pub fn on_dirty(&mut self, listener: impl Fn(&Dirty) + Send + 'static) {
        self.listener = Some(Box::new(listener));
    }

    fn publish(&mut self, dirty: Dirty) {
        if let (Some(listener), true) = (&self.listener, dirty.changed()) {
            listener(&dirty);
        }
        self.dirty.merge(dirty);
    }

    /// The same driver with another retry schedule.
    pub fn with_backoff(mut self, backoff: Backoff) -> Self {
        self.backoff = backoff;
        self
    }

    /// The same driver asking the server for its protocol again after this long instead of ten minutes, which is what notices a server updated while Flaccy runs.
    pub fn with_version_recheck(mut self, every: Duration) -> Self {
        self.version_recheck = every;
        self
    }

    /// Asks the loop that waits on [`Driver::poke_handle`] to sync now.
    pub fn poke(&self) {
        self.poke.poke();
    }

    /// A clone of the poke flag, for the thread that waits between runs and for the GUI that raises it.
    pub fn poke_handle(&self) -> PokeHandle {
        self.poke.clone()
    }

    /// Everything the engine recomputed since the last call, so the GUI repaints once.
    pub fn take_dirty(&mut self) -> Dirty {
        std::mem::take(&mut self.dirty)
    }

    /// The engine, for calls that need no network.
    pub fn engine(&self) -> &Engine {
        &self.engine
    }

    /// One look at a server: who it says it is, and whether this Flaccy and it can sync. Tries once, five seconds at most, and keeps no state.
    /// An `https` address typed by hand is looked at whatever key it shows; enrolling pins that key.
    pub fn probe(&self, url: &str) -> Result<ServerIdentity> {
        identity_of(Transport::probing(url).first_contact().hello()?)
    }

    /// One look at the server a pairing link names: its address, then its fallback when the first cannot be reached,
    /// each checked against the link's pin.
    pub fn probe_link(&self, link: &ServerLink) -> Result<ServerIdentity> {
        let (_, _, hello) = reach_link(link)?;
        identity_of(hello)
    }

    /// The devices of this account on the connected server. Tries once, five seconds at most.
    pub fn devices(&self, db: &Db) -> Result<Vec<DeviceInfo>> {
        Ok(self.signed(db)?.devices()?)
    }

    /// Renames a device of this account on the connected server. Tries once, five seconds at most.
    pub fn rename_device(&self, db: &Db, id: &str, name: &str) -> Result<()> {
        Ok(self.signed(db)?.rename_device(id, name)?)
    }

    /// Removes a device of this account from the connected server, which stops its token at once. Tries once, five seconds at most.
    pub fn remove_device(&self, db: &Db, id: &str) -> Result<()> {
        Ok(self.signed(db)?.remove_device(id)?)
    }

    /// Lets a device that asks to join the connected server in, or turns it away. Tries once, five seconds at most.
    pub fn answer_waiting(&self, db: &Db, id: &str, allow: bool) -> Result<()> {
        Ok(self.signed(db)?.answer_waiting(id, allow)?)
    }

    fn signed(&self, db: &Db) -> Result<Transport> {
        let (url, pin) = self.endpoint(db)?;
        Ok(Transport::probing(&url).pinned(pin.as_deref()).with_token(self.tokens.load()))
    }

    /// The connected server's base URL and the pin of its key.
    fn endpoint(&self, db: &Db) -> Result<(String, Option<String>)> {
        let url = self
            .engine
            .server_url(db)?
            .ok_or(SyncError::NotConfigured)?;
        Ok((url, self.engine.server_pin(db)?))
    }

    /// Where the live channel connects, the token it presents and the pin it checks, when a server is connected and this device holds a token.
    pub fn live_target(&self, db: &Db) -> Option<LiveTarget> {
        let (url, pin) = self.endpoint(db).ok()?;
        let device = self.engine.device_id(db).ok().flatten()?;
        Some(LiveTarget { url, token: self.tokens.load()?, pin, device })
    }

    /// What the first connect combined, once, after the pull that showed it. `None` when nothing merged or it was already taken.
    pub fn take_merge(&mut self) -> Option<MergeReport> {
        self.merge.take()
    }

    /// Redeems the code of a pairing link, stores the token, and queues the local playlists, loves and plays for the server.
    pub fn enroll(
        &mut self,
        db: &Db,
        link: &ServerLink,
        device_name: &str,
    ) -> Result<ImportReport> {
        let code = link.enroll.as_deref().ok_or_else(|| {
            SyncError::Protocol(
                "The link has no enrollment code. Ask the server for a new link.".into(),
            )
        })?;
        let (url, transport, hello) = reach_link(link)?;
        identity_of(hello)?;
        self.version_checked_at = None;
        let instance = new_uuid_v7();
        let reply = transport.enroll(code, device_name, &instance)?;
        let server_pin = link.pin.clone().or_else(|| transport.seen_pin());
        self.tokens.save(&reply.token)?;
        self.engine.attach(
            db,
            &Enrollment {
                server_url: url,
                server_pin,
                device: reply.device,
                user: reply.user.id,
                incarnation: reply.incarnation,
                instance,
                server_time_ms: reply.server_time_ms,
            },
        )
    }

    /// Enrolls this computer with the key in the server's data folder, for a
    /// Flaccy Server running on the same machine.
    pub fn enroll_local(
        &mut self,
        db: &Db,
        url: &str,
        key: &str,
        device_name: &str,
    ) -> Result<ImportReport> {
        let link = ServerLink::new(url, None, None);
        let (url, transport, hello) = reach_link(&link)?;
        if !hello.features.iter().any(|feature| feature == "local.enroll") {
            return Err(SyncError::Incompatible(Incompatibility::ServerTooOld));
        }
        identity_of(hello)?;
        self.version_checked_at = None;
        let instance = new_uuid_v7();
        let reply = transport.enroll_local(key, device_name, &instance)?;
        let server_pin = transport.seen_pin();
        self.tokens.save(&reply.token)?;
        self.engine.attach(
            db,
            &Enrollment {
                server_url: url,
                server_pin,
                device: reply.device,
                user: reply.user.id,
                incarnation: reply.incarnation,
                instance,
                server_time_ms: reply.server_time_ms,
            },
        )
    }

    /// Forgets the server: the token, the base and the queue.
    pub fn disconnect(&mut self, db: &Db) -> Result<()> {
        self.engine.detach(db)?;
        self.tokens.clear()?;
        self.merge = None;
        self.version_checked_at = None;
        Ok(())
    }

    /// What the status line shows without touching the network.
    pub fn status(&self, db: &Db) -> SyncStatus {
        let pending = self.engine.pending_count(db).unwrap_or(0);
        let waiting = self.engine.unsent_count(db).unwrap_or(0);
        let state = match (self.engine.is_attached(db), waiting) {
            (false, _) => SyncState::NeedsAttention(
                "No Flaccy Server is connected. Open a server link to connect.".into(),
            ),
            (true, 0) => SyncState::UpToDate,
            (true, count) => SyncState::Syncing(count),
        };
        self.report(db, state, pending)
    }

    /// One round: pull, push what is queued, pull again to retire it, then read new plays.
    pub fn run_once(&mut self, db: &Db) -> SyncStatus {
        if !self.engine.is_attached(db) {
            return self.status(db);
        }
        let state = match self.sync(db) {
            Ok(()) => {
                self.unreadable_answers = 0;
                SyncState::UpToDate
            }
            Err(Stop::Api(error)) => {
                let state = self.failure_state(&error);
                if matches!(state, SyncState::Offline) {
                    self.version_checked_at = None;
                }
                state
            }
            Err(Stop::Sync(error)) => sync_state(&error),
        };
        let pending = self.engine.pending_count(db).unwrap_or(0);
        self.report(db, state, pending)
    }

    /// An unreadable answer is the server's fault once, a network hiccup twice, and a problem to report the third round running.
    fn failure_state(&mut self, error: &ApiError) -> SyncState {
        if !matches!(error, ApiError::Malformed(_)) {
            return api_state(error);
        }
        self.unreadable_answers += 1;
        if self.unreadable_answers >= UNREADABLE_LIMIT {
            return SyncState::NeedsAttention(format!(
                "The server keeps sending answers Flaccy cannot read ({error}). Update Flaccy and the server to the same release; if it persists, check the server log."
            ));
        }
        SyncState::Offline
    }

    fn report(&self, db: &Db, state: SyncState, pending: usize) -> SyncStatus {
        SyncStatus {
            state,
            pending,
            last_synced_at: self.engine.last_synced_at(db).unwrap_or(None),
        }
    }

    fn sync(&mut self, db: &Db) -> std::result::Result<(), Stop> {
        self.check_version(db)?;
        for _ in 0..=MAX_RESTARTS {
            if matches!(self.sync_pass(db)?, Flow::Done) {
                return Ok(());
            }
            self.uploaded.clear();
        }
        Err(Stop::Api(ApiError::Malformed(
            "The server kept replacing its data.".into(),
        )))
    }

    fn sync_pass(&mut self, db: &Db) -> std::result::Result<Flow, Stop> {
        let transport = self.transport(db)?;
        if matches!(self.pull_all(db, &transport)?, Flow::Restart) {
            return Ok(Flow::Restart);
        }
        if let Some(report) = self.engine.take_merge(db)? {
            self.merge = Some(report);
        }
        let mut pushed = false;
        for _ in 0..MAX_PUSH_ROUNDS {
            match self.push_next(db, &transport)? {
                Push::Nothing => break,
                Push::Sent => pushed = true,
                Push::Restart => return Ok(Flow::Restart),
            }
        }
        if pushed && matches!(self.pull_all(db, &transport)?, Flow::Restart) {
            return Ok(Flow::Restart);
        }
        if matches!(self.read_listens(db, &transport)?, Flow::Restart) {
            return Ok(Flow::Restart);
        }
        self.fetch_covers(db, &transport)?;
        Ok(Flow::Done)
    }

    /// Fetches the covers chosen on other devices. One the server does not hold is not asked for again while Flaccy runs, and does not hold up the rest.
    fn fetch_covers(&mut self, db: &Db, transport: &Transport) -> std::result::Result<(), Stop> {
        for need in self.engine.missing_covers(db)? {
            if self.absent_covers.contains(&need.hash) {
                continue;
            }
            match self.retry(|| transport.blob(&need.hash)) {
                Ok(bytes) => {
                    let dirty = self.engine.on_cover(db, &need, &bytes)?;
                    self.publish(dirty);
                }
                Err(error) if error.is_transient() => return Err(error.into()),
                Err(error) => {
                    crate::logger::info("server-sync", &format!("a chosen cover could not be fetched: {error}"));
                    self.absent_covers.insert(need.hash);
                }
            }
        }
        Ok(())
    }

    fn check_version(&mut self, db: &Db) -> std::result::Result<(), Stop> {
        if self
            .version_checked_at
            .is_some_and(|at| at.elapsed() < self.version_recheck)
        {
            return Ok(());
        }
        let (url, pin) = self.endpoint(db)?;
        let hello = self.retry(|| Transport::probing(&url).pinned(pin.as_deref()).hello())?;
        let features = hello.features.clone();
        identity_of(hello)?;
        self.engine.note_features(db, &features)?;
        self.absent_covers.clear();
        self.version_checked_at = Some(Instant::now());
        Ok(())
    }

    fn transport(&self, db: &Db) -> std::result::Result<Transport, Stop> {
        let (url, pin) = self.endpoint(db)?;
        Ok(Transport::new(&url).pinned(pin.as_deref()).with_token(self.tokens.load()))
    }

    fn pull_all(&mut self, db: &Db, transport: &Transport) -> std::result::Result<Flow, Stop> {
        loop {
            let request = self.engine.pull_request(db)?;
            let response = match self.retry(|| transport.pull(&request)) {
                Ok(response) => response,
                Err(ApiError::IncarnationChanged(incarnation)) => {
                    self.engine.on_incarnation_changed(db, &incarnation)?;
                    return Ok(Flow::Restart);
                }
                Err(ApiError::CookieAhead(_)) => {
                    self.engine.on_cookie_ahead(db, &request)?;
                    return Ok(Flow::Restart);
                }
                Err(error) => return Err(error.into()),
            };
            match self
                .engine
                .on_pull_page(db, &request, &response, now_ms())?
            {
                PullOutcome::Applied { more, dirty } => {
                    self.publish(dirty);
                    if !more {
                        return Ok(Flow::Done);
                    }
                }
                PullOutcome::Stale => return Ok(Flow::Done),
                PullOutcome::Reset => return Ok(Flow::Restart),
            }
        }
    }

    fn push_next(&mut self, db: &Db, transport: &Transport) -> std::result::Result<Push, Stop> {
        self.engine.offer_earlier_covers(db)?;
        self.upload_covers(db, transport)?;
        let Some(request) = self.engine.next_push(db)? else {
            self.uploaded.clear();
            return Ok(Push::Nothing);
        };
        let incarnation = self.incarnation(db)?;
        match self.retry(|| transport.push(&request, incarnation.as_deref())) {
            Ok(response) => {
                crate::logger::info(
                    "server-sync",
                    &format!("pushed {} changes", request.mutations.len()),
                );
                let dirty =
                    self.engine
                        .on_push_response(db, &request.instance, &response, now_ms())?;
                self.publish(dirty);
                self.retry_refused_covers(db, transport)?;
                Ok(Push::Sent)
            }
            Err(ApiError::IncarnationChanged(incarnation)) => {
                self.engine.on_incarnation_changed(db, &incarnation)?;
                Ok(Push::Restart)
            }
            Err(ApiError::InstanceConflict) => {
                self.recover(db, &request.instance, PushFailure::InstanceConflict)
            }
            Err(ApiError::MutationGap { have }) => {
                self.recover(db, &request.instance, PushFailure::MutationGap { have })
            }
            Err(error) => Err(error.into()),
        }
    }

    fn upload_covers(&mut self, db: &Db, transport: &Transport) -> std::result::Result<(), Stop> {
        for hash in self.engine.unsent_cover_hashes(db)? {
            if self.uploaded.contains(&hash) {
                continue;
            }
            match self.upload_cover(db, transport, &hash) {
                Ok(true) => {
                    self.uploaded.insert(hash);
                }
                Ok(false) => self.engine.drop_cover(db, &hash)?,
                Err(error) => return Err(error),
            }
        }
        Ok(())
    }

    fn upload_cover(
        &self,
        db: &Db,
        transport: &Transport,
        hash: &str,
    ) -> std::result::Result<bool, Stop> {
        let Some((mime, bytes)) = self.engine.local_cover(db, hash)? else {
            return Ok(false);
        };
        match self.retry(|| transport.put_blob(hash, mime, &bytes)) {
            Ok(()) => Ok(true),
            Err(error) if error.is_transient() => Err(error.into()),
            Err(_) => Ok(false),
        }
    }

    fn retry_refused_covers(
        &mut self,
        db: &Db,
        transport: &Transport,
    ) -> std::result::Result<(), Stop> {
        for (id, args_hash, hashes) in self.engine.refused_cover_reseeds(db)? {
            if !self.requeued.insert(args_hash) {
                continue;
            }
            let mut every_blob_sent = true;
            for hash in &hashes {
                every_blob_sent &= self.upload_cover(db, transport, hash)?;
            }
            if every_blob_sent {
                self.uploaded.extend(hashes);
                self.engine.requeue_reseed(db, id)?;
            }
        }
        Ok(())
    }

    fn recover(
        &mut self,
        db: &Db,
        instance: &str,
        failure: PushFailure,
    ) -> std::result::Result<Push, Stop> {
        Ok(match self.engine.on_push_error(db, instance, &failure)? {
            PushRecovery::Resend => Push::Sent,
            PushRecovery::Reset => Push::Restart,
            PushRecovery::Wait => Push::Nothing,
        })
    }

    fn read_listens(&mut self, db: &Db, transport: &Transport) -> std::result::Result<Flow, Stop> {
        loop {
            let request = self.engine.listens_request(db)?;
            let incarnation = self.incarnation(db)?;
            let page = match self.retry(|| transport.listens(&request, incarnation.as_deref())) {
                Ok(page) => page,
                Err(ApiError::IncarnationChanged(incarnation)) => {
                    self.engine.on_incarnation_changed(db, &incarnation)?;
                    return Ok(Flow::Restart);
                }
                Err(ApiError::CookieAhead(_)) => {
                    self.engine.on_listens_cookie_ahead(db)?;
                    return Ok(Flow::Restart);
                }
                Err(error) => return Err(error.into()),
            };
            let written = self.engine.on_listens_page(db, &page)?;
            self.publish(Dirty {
                listens: written,
                ..Dirty::default()
            });
            if !page.more && self.engine.listens_backfilled(db)? {
                return Ok(Flow::Done);
            }
        }
    }

    fn incarnation(&self, db: &Db) -> std::result::Result<Option<String>, Stop> {
        Ok(self.engine.pull_request(db)?.incarnation)
    }

    fn retry<T>(
        &self,
        mut call: impl FnMut() -> std::result::Result<T, ApiError>,
    ) -> std::result::Result<T, ApiError> {
        let mut attempt = 0;
        loop {
            match call() {
                Err(error) if error.is_transient() && attempt + 1 < self.backoff.attempts => {
                    std::thread::sleep(self.backoff.pause(attempt));
                    attempt += 1;
                }
                other => return other,
            }
        }
    }
}

enum Push {
    Nothing,
    Sent,
    Restart,
}

/// Who a server says it is, once this Flaccy and it can speak: it must offer sync and protocol 1.
fn identity_of(hello: Hello) -> Result<ServerIdentity> {
    if !hello.features.iter().any(|feature| feature == "sync") {
        return Err(SyncError::Incompatible(Incompatibility::ServerTooOld));
    }
    if hello.protocol.contains(&1) {
        return Ok(ServerIdentity {
            name: hello.server.name,
            version: hello.server.version,
        });
    }
    let newer_only =
        !hello.protocol.is_empty() && hello.protocol.iter().all(|version| *version > 1);
    Err(SyncError::Incompatible(if newer_only {
        Incompatibility::AppTooOld
    } else {
        Incompatibility::ServerTooOld
    }))
}

/// The first address of `link` that answers `hello`, with a client that trusts it by the link's pin, or by the key
/// it shows first when the link has none. Only an unreachable address moves on to the next; any other answer is final.
fn reach_link(link: &ServerLink) -> std::result::Result<(String, Transport, Hello), ApiError> {
    let mut last = None;
    for url in link.candidates() {
        let transport = match &link.pin {
            Some(pin) => Transport::probing(&url).pinned(Some(pin)),
            None => Transport::probing(&url).first_contact(),
        };
        match transport.hello() {
            Ok(hello) => return Ok((url, transport, hello)),
            Err(error @ ApiError::Offline(_)) => last = Some(error),
            Err(error) => return Err(error),
        }
    }
    Err(last.unwrap_or_else(|| ApiError::Offline("the link names no address".into())))
}
