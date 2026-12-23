use crate::app::AppCore;
use crate::db::Db;
use crate::events::AppEvent;
use crate::lastfm::LastFmClient;
use flaccy_library::album_lookup::Sources;
use flaccy_library::catalog_match::{is_somebody, Wanted};
use flaccy_library::pacing::{Refusal, Service, LASTFM};
use flaccy_shared::enrichment_job::{
    self as job, refresh_delay, Attempt, EnrichmentRecord, Failure, Fields, Scope, REFRESH_AFTER_PASS,
};
use gtk::gio;
use gtk::glib;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub const USER_AGENT: &str = "flaccy/1.0 (https://github.com/guitaripod/flaccy)";
const SIMILAR_FRESH_SECONDS: i64 = 30 * 86_400;
const WORKER_COUNT: usize = 3;
const QUEUE_LIMIT: usize = 100_000;
const NETWORK_POLL: Duration = Duration::from_secs(1);
/// How long the workers stay parked after a run of transport failures when no
/// route change ever arrives to clear the suspicion.
const NETWORK_SUSPICION: Duration = Duration::from_secs(60);
/// Matches the Apple coordinator's coalescing window. `remaining` is two
/// `count(*)` queries, and three workers finishing in a burst must not run them
/// once per album.
const PROGRESS_COALESCE: Duration = Duration::from_millis(250);

pub enum EnrichRequest {
    Album { title: String, artist: String },
    Artist { name: String },
}

struct Outcome {
    title: String,
    artist: String,
    changed: bool,
}

/// How the workers ask Last.fm, and what their attempts say about the
/// connection. The other services are asked by `Sources`.
struct Gates {
    lastfm: Service,
    consecutive_transport: AtomicI64,
    network_suspect: Arc<AtomicBool>,
}

impl Gates {
    fn new(network_suspect: Arc<AtomicBool>) -> Self {
        Self {
            lastfm: Service::new(&LASTFM),
            consecutive_transport: AtomicI64::new(0),
            network_suspect,
        }
    }

    /// The circuit breaker Apple's coordinator spells `consecutiveTransportFailures`.
    /// A run of transport verdicts means the route is answering nothing, so the
    /// workers park rather than burn the rest of the backlog against it; every
    /// other verdict — including a clean pass — is evidence the route works.
    fn note_verdict(&self, failure: Option<Failure>) {
        if failure == Some(Failure::Transport) {
            let seen = self.consecutive_transport.fetch_add(1, Ordering::Relaxed) + 1;
            if seen >= job::TRANSPORT_FAILURES_BEFORE_WAITING {
                self.consecutive_transport.store(0, Ordering::Relaxed);
                self.network_suspect.store(true, Ordering::Relaxed);
                crate::logger::warn(
                    "enrichment",
                    "no source answered five times running — enrichment parked until the route changes",
                );
            }
            return;
        }
        self.consecutive_transport.store(0, Ordering::Relaxed);
    }

    /// What Last.fm says to `question`, which asks it for `what`.
    fn ask_lastfm<T>(&self, what: &str, question: impl Fn() -> Result<T, String>) -> Result<T, Failure> {
        self.lastfm.put(|| {
            question().map_err(|err| {
                crate::logger::warn("enrichment", &format!("{what} failed: {err}"));
                match classify_lastfm(&err) {
                    Failure::RateLimited => Refusal::Busy(None),
                    failure => Refusal::Failed(failure),
                }
            })
        })
    }
}

pub fn start(core: &Rc<AppCore>) {
    let (req_tx, req_rx) = async_channel::unbounded::<EnrichRequest>();
    let (done_tx, done_rx) = async_channel::unbounded::<Outcome>();
    let gates = Arc::new(Gates::new(Arc::clone(&core.network_suspect)));
    let session_key = core.session.borrow().as_ref().map(|s| s.key.clone());
    let sources = Arc::new(Sources::new(USER_AGENT));
    for index in 0..WORKER_COUNT {
        let db_path = core.db_path.clone();
        let session_key = session_key.clone();
        let sources = Arc::clone(&sources);
        let gates = Arc::clone(&gates);
        let network = Arc::clone(&core.network_available);
        let rx = req_rx.clone();
        let tx = done_tx.clone();
        std::thread::Builder::new()
            .name(format!("flaccy-enrich-{index}"))
            .spawn(move || enrich_worker(db_path, session_key, &sources, gates, network, rx, tx))
            .ok();
    }
    *core.enrich_tx.borrow_mut() = Some(req_tx);
    watch_network(core);
    drain_completions(core, done_rx);
}

/// Mirrors GIO's reachability into the flag the workers poll. Nothing durable
/// is written while the network is down, so an offline stretch costs the queue
/// exactly nothing and it resumes from where it stopped.
///
/// A route change is also the evidence the circuit breaker was waiting for, so
/// it clears the suspicion flag: the whole point of parking is that the next
/// genuinely different route is worth trying.
fn watch_network(core: &Rc<AppCore>) {
    let monitor = gio::NetworkMonitor::default();
    core.network_available
        .store(monitor.is_network_available(), Ordering::Relaxed);
    let weak = Rc::downgrade(core);
    monitor.connect_network_changed(move |_, available| {
        let Some(core) = weak.upgrade() else { return };
        core.network_available.store(available, Ordering::Relaxed);
        core.network_suspect.store(false, Ordering::Relaxed);
        crate::logger::info(
            "enrichment",
            if available {
                "network reachable — enrichment resumed"
            } else {
                "network unreachable — enrichment suspended"
            },
        );
        core.refresh_job_progress();
    });
}

fn drain_completions(core: &Rc<AppCore>, done_rx: async_channel::Receiver<Outcome>) {
    let weak = Rc::downgrade(core);
    let reload = Rc::new(ReloadDebounce::default());
    let publish_scheduled = Rc::new(Cell::new(false));
    let unpark_scheduled = Rc::new(Cell::new(false));
    glib::spawn_future_local(async move {
        while let Ok(outcome) = done_rx.recv().await {
            let Some(core) = weak.upgrade() else { break };
            let label = if outcome.title.is_empty() {
                outcome.artist.clone()
            } else {
                outcome.title.clone()
            };
            core.enrich_in_flight
                .set(core.enrich_in_flight.get().saturating_sub(1));
            core.note_enrichment_completed(Some(label));
            schedule_unpark(&core, &unpark_scheduled);
            schedule_publish(&core, &publish_scheduled);
            drain_rerun(&core);
            if outcome.changed {
                if !outcome.title.is_empty() {
                    core.album_artwork_changed(&[(outcome.title.clone(), outcome.artist.clone())]);
                    core.hub.emit(&AppEvent::AlbumEnriched {
                        title: outcome.title.clone(),
                        artist: outcome.artist.clone(),
                    });
                } else {
                    core.hub.emit(&AppEvent::ArtistEnriched {
                        name: outcome.artist.clone(),
                    });
                }
                reload.note_change(&core);
            }
            if core.enrich_in_flight.get() == 0 && !queue_is_draining(&core) {
                reload.note_idle(&core);
                schedule_deferred_pass(&core);
            }
        }
    });
}

/// Trailing debounce for the library reload enrichment owes the UI. The timer
/// is re-armed by every change (`refresh_delay`), and the pass going idle
/// flushes what is left almost at once.
#[derive(Default)]
struct ReloadDebounce {
    first_pending: Cell<Option<Instant>>,
    timer: RefCell<Option<glib::SourceId>>,
}

impl ReloadDebounce {
    fn note_change(self: &Rc<Self>, core: &Rc<AppCore>) {
        let first = self.first_pending.get().unwrap_or_else(Instant::now);
        self.first_pending.set(Some(first));
        self.arm(core, refresh_delay(first.elapsed()));
    }

    fn note_idle(self: &Rc<Self>, core: &Rc<AppCore>) {
        if let Some(first) = self.first_pending.get() {
            self.arm(core, REFRESH_AFTER_PASS.min(refresh_delay(first.elapsed())));
        }
    }

    fn arm(self: &Rc<Self>, core: &Rc<AppCore>, delay: Duration) {
        if let Some(previous) = self.timer.borrow_mut().take() {
            previous.remove();
        }
        let debounce = Rc::clone(self);
        let weak = Rc::downgrade(core);
        let source = glib::timeout_add_local_once(delay, move || {
            debounce.timer.borrow_mut().take();
            debounce.first_pending.set(None);
            if let Some(core) = weak.upgrade() {
                core.reload_library();
            }
        });
        *self.timer.borrow_mut() = Some(source);
    }
}

/// Runs the pass a scan asked for while the previous one was still draining,
/// once the channel is empty. One flag, one extra pass: the requests that were
/// coalesced into it are the same rows the SELECT will find again.
fn drain_rerun(core: &Rc<AppCore>) {
    if !core.enrich_rerun.get() || queue_is_draining(core) {
        return;
    }
    core.enrich_rerun.set(false);
    schedule_background_pass(core);
}

/// Looks again at what a busy source put off, once the first of it comes due. A
/// pass starts when a scan settles or Flaccy opens, and neither may come for
/// hours after a first import that met MusicBrainz at a busy moment.
fn schedule_deferred_pass(core: &Rc<AppCore>) {
    if core.enrich_deferred.get() {
        return;
    }
    let Some(due) = core.db.next_deferred_enrichment(core.enrich_began.get()) else { return };
    core.enrich_deferred.set(true);
    let weak = Rc::downgrade(core);
    glib::timeout_add_local_once(job::deferral_wait(due, chrono::Utc::now()), move || {
        let Some(core) = weak.upgrade() else { return };
        core.enrich_deferred.set(false);
        crate::logger::info("enrichment", "looking again at what a busy source put off");
        request_background_pass(&core);
    });
}

/// Gives the parked workers a way out that does not depend on the route
/// changing. Without it a run of five timeouts on an otherwise working
/// connection would park the queue until the next relaunch, which is a worse
/// bug than the one the breaker exists to fix.
fn schedule_unpark(core: &Rc<AppCore>, scheduled: &Rc<Cell<bool>>) {
    if !core.network_suspect.load(Ordering::Relaxed) || scheduled.replace(true) {
        return;
    }
    let weak = Rc::downgrade(core);
    let flag = Rc::clone(scheduled);
    glib::timeout_add_local_once(NETWORK_SUSPICION, move || {
        flag.set(false);
        let Some(core) = weak.upgrade() else { return };
        core.network_suspect.store(false, Ordering::Relaxed);
        crate::logger::info(
            "enrichment",
            "network suspicion expired — enrichment resumed",
        );
        core.refresh_job_progress();
    });
}

fn schedule_publish(core: &Rc<AppCore>, scheduled: &Rc<Cell<bool>>) {
    if scheduled.replace(true) {
        return;
    }
    let weak = Rc::downgrade(core);
    let flag = Rc::clone(scheduled);
    glib::timeout_add_local_once(PROGRESS_COALESCE, move || {
        flag.set(false);
        if let Some(core) = weak.upgrade() {
            core.refresh_job_progress();
        }
    });
}

/// Asks about one album at once. The pass that starts when the songs have been
/// asked themselves finds an album that is due by itself, so one asked for
/// before then waits for it.
pub fn request_album(core: &Rc<AppCore>, title: &str, artist: &str) {
    if !core.songs_asked.get() {
        return;
    }
    let sent = core
        .enrich_tx
        .borrow()
        .as_ref()
        .map(|tx| {
            tx.send_blocking(EnrichRequest::Album {
                title: title.to_string(),
                artist: artist.to_string(),
            })
            .is_ok()
        })
        .unwrap_or(false);
    if sent {
        note_requested(core);
    }
}

pub fn request_artist(core: &Rc<AppCore>, name: &str) {
    let sent = core
        .enrich_tx
        .borrow()
        .as_ref()
        .map(|tx| {
            tx.send_blocking(EnrichRequest::Artist {
                name: name.to_string(),
            })
            .is_ok()
        })
        .unwrap_or(false);
    if sent {
        note_requested(core);
    }
}

/// Every accepted request produces exactly one `Outcome` — including the
/// `is_due == false` early return — so this counter balances, and it is what
/// tells "the job is working" from "a hundred albums a transport failure left
/// pending are still due while nothing is in flight".
fn note_requested(core: &Rc<AppCore>) {
    core.enrich_in_flight.set(core.enrich_in_flight.get() + 1);
}

/// The Linux twin of `EnrichmentCoordinator.resume()`: cheap to call every time
/// a scan settles, which is what keeps an album dropped into the watched folder
/// mid-session from waiting for the next launch to be enriched. A pass asked for
/// while the queue is still draining is remembered rather than re-pushed, so a
/// rescan mid-pass costs one flag instead of a second copy of the backlog.
pub fn request_background_pass(core: &Rc<AppCore>) {
    if queue_is_draining(core) {
        core.enrich_rerun.set(true);
    } else {
        schedule_background_pass(core);
    }
    core.refresh_job_progress();
}

fn queue_is_draining(core: &Rc<AppCore>) -> bool {
    core.enrich_tx
        .borrow()
        .as_ref()
        .map(|tx| !tx.is_empty())
        .unwrap_or(false)
}

/// Queues exactly what the database says is due — one SELECT for albums, one
/// for artists — instead of walking the in-memory library and interrogating
/// every album in turn. An entity that is settled, backing off, or terminal
/// never reaches the channel.
///
/// Asking for a pass clears the circuit breaker: every caller is either a scan
/// settling or a reader pressing Try Again, and a Try Again that queues work
/// nobody will pick up is a button that does nothing. Before the songs have been
/// asked themselves it only does that: the scan behind them starts the pass.
pub fn schedule_background_pass(core: &Rc<AppCore>) {
    core.network_suspect.store(false, Ordering::Relaxed);
    if !core.songs_asked.get() {
        return;
    }
    let now = chrono::Utc::now();
    core.enrich_began.set(now);
    let albums = core
        .db
        .due_album_keys(Scope::Album.current_version(), now, QUEUE_LIMIT);
    let artists = core
        .db
        .due_artist_names(Scope::Artist.current_version(), now, QUEUE_LIMIT);
    for (title, artist) in &albums {
        request_album(core, title, artist);
    }
    for name in &artists {
        request_artist(core, name);
    }
    if !albums.is_empty() || !artists.is_empty() {
        crate::logger::info(
            "enrichment",
            &format!(
                "background pass queued {} albums and {} artists",
                albums.len(),
                artists.len()
            ),
        );
    } else {
        schedule_deferred_pass(core);
    }
}

fn enrich_worker(
    db_path: PathBuf,
    session_key: Option<String>,
    sources: &Sources,
    gates: Arc<Gates>,
    network: Arc<AtomicBool>,
    rx: async_channel::Receiver<EnrichRequest>,
    tx: async_channel::Sender<Outcome>,
) {
    let Ok(db) = Db::open(&db_path) else {
        crate::logger::error("enrichment", "worker db open failed");
        return;
    };
    let client = LastFmClient::new(session_key);

    while let Ok(request) = rx.recv_blocking() {
        if !wait_for_network(&network, &gates, &rx) {
            break;
        }
        let outcome = match request {
            EnrichRequest::Album { title, artist } => {
                let changed = enrich_album(&db, client.as_ref(), sources, &gates, &title, &artist);
                Outcome {
                    title,
                    artist,
                    changed,
                }
            }
            EnrichRequest::Artist { name } => {
                let changed = enrich_artist(&db, client.as_ref(), sources, &gates, &name);
                Outcome {
                    title: String::new(),
                    artist: name,
                    changed,
                }
            }
        };
        if tx.send_blocking(outcome).is_err() {
            break;
        }
    }
}

/// Parks the worker while there is no route out — either because GIO says so,
/// or because the requests themselves have stopped being answered. Returns
/// false once the queue is closed, so a shutdown during an offline stretch is
/// not a hung thread.
fn wait_for_network(
    network: &AtomicBool,
    gates: &Gates,
    rx: &async_channel::Receiver<EnrichRequest>,
) -> bool {
    while !network.load(Ordering::Relaxed) || gates.network_suspect.load(Ordering::Relaxed) {
        if rx.is_closed() {
            return false;
        }
        std::thread::sleep(NETWORK_POLL);
    }
    true
}

/// Resolves one album and records the attempt. The idempotence predicate is the
/// only gate: a settled, backing-off or terminal album returns without touching
/// the network, which is what replaces the old per-process "already seen" set.
/// Nobody is asked about an album filed under the names that stand in for
/// missing ones, and no answer takes the place of a year or a genre the songs'
/// own tags name.
fn enrich_album(
    db: &Db,
    client: Option<&LastFmClient>,
    sources: &Sources,
    gates: &Gates,
    title: &str,
    artist: &str,
) -> bool {
    let key = job::key_album(title, artist);
    let mut record = db
        .fetch_enrichment_record(Scope::Album, &key)
        .unwrap_or_else(|| EnrichmentRecord::new(Scope::Album, key));
    let now = chrono::Utc::now();
    if !job::is_due(Some(&record), Scope::Album, now) {
        return false;
    }

    let status = db.album_info_status(title, artist);
    let has_cover = status.as_ref().is_some_and(|status| status.has_cover);
    let year_known = status.as_ref().is_some_and(|status| status.year_known);
    let genre_known = status.as_ref().is_some_and(|status| status.genre_known);

    let known = album_fields(has_cover, year_known, genre_known, false).union(record.fields.genre_asked());
    if known.settled().contains(Fields::required(Scope::Album)) {
        settle_album(db, &mut record, known, now, title, artist);
        return false;
    }

    let mut attempt = Attempt::default();
    let mut cover_url: Option<String> = None;
    let mut cover_data: Option<Vec<u8>> = None;
    let mut mbid: Option<String> = None;
    let mut year: Option<String> = None;
    let mut genre: Option<String> = None;
    let mut artist_names: Vec<String> = Vec::new();

    let needs_lastfm = !has_cover || !record.fields.contains(Fields::MBID);
    if let Some(client) = client.filter(|_| needs_lastfm && Wanted::new(title, artist).is_some()) {
        let info = gates.ask_lastfm(&format!("album.getInfo for {title}"), || client.fetch_album_info(artist, title));
        (cover_url, mbid) = attempt.hear(info.map(Some)).unwrap_or_default();
    }

    if let Some(url) = cover_url.as_ref().filter(|_| !has_cover) {
        cover_data = attempt.hear(sources.download(url).map(Some));
    }

    if let Some(release) = attempt.hear(sources.musicbrainz_release(artist, title)) {
        if !has_cover && cover_data.is_none() {
            cover_data = sources.release_cover(&release, &mut attempt);
        }
        year = release.year.filter(|_| !year_known);
        genre = release.genre.filter(|_| !genre_known);
        artist_names = release.artist_names;
        mbid = mbid.or(Some(release.id));
    }

    if !has_cover && cover_data.is_none() {
        cover_data = attempt.hear(sources.deezer_album_cover(artist, title, &artist_names));
    }

    let resolved = known.union(album_fields(cover_data.is_some(), year.is_some(), genre.is_some(), mbid.is_some()));
    let failure = attempt.verdict(resolved, Scope::Album);
    gates.note_verdict(failure);
    job::apply(&mut record, Scope::Album, resolved, failure, now);

    if let Err(err) = db.commit_album_enrichment(
        title,
        artist,
        year.as_deref(),
        genre.as_deref(),
        cover_url.as_deref(),
        cover_data.as_deref(),
        mbid.as_deref(),
        &record,
    ) {
        crate::logger::error(
            "enrichment",
            &format!("albumInfo write failed for {title}: {err}"),
        );
        return false;
    }

    crate::logger::info(
        "enrichment",
        &format!(
            "enriched {title} — {artist} (year {year:?}, genre {genre:?}, cover {}, outcome {:?})",
            cover_data.as_ref().map(|d| d.len()).unwrap_or(0),
            failure
        ),
    );
    year.is_some() || genre.is_some() || cover_data.is_some()
}

/// An artist is its own durable entity, so a photo and a bio are looked up once
/// ever rather than once per launch for every artist the library credits. A
/// photo that may be somebody else's counts as missing until the sources have
/// answered about it.
fn enrich_artist(db: &Db, client: Option<&LastFmClient>, sources: &Sources, gates: &Gates, name: &str) -> bool {
    let key = job::key_artist(name);
    let mut record = db
        .fetch_enrichment_record(Scope::Artist, &key)
        .unwrap_or_else(|| EnrichmentRecord::new(Scope::Artist, key));
    let now = chrono::Utc::now();
    if !job::is_due(Some(&record), Scope::Artist, now) {
        return false;
    }

    let had_bio = db.artist_bio(name).is_some();
    let had_image = db.artist_image_url(name).is_some_and(|url| job::is_portrait_certain(&url));
    if had_bio && had_image {
        settle_artist(db, &mut record, artist_fields(true, true, false), now, name);
        return false;
    }

    let mut attempt = Attempt::default();
    let mut bio: Option<String> = None;
    let mut image_url: Option<String> = None;
    let mut mbid: Option<String> = None;

    if let Some(client) = client.filter(|_| is_somebody(name)) {
        let info = gates.ask_lastfm(&format!("artist.getInfo for {name}"), || client.fetch_artist_info(name));
        (bio, image_url, mbid) = attempt.hear(info.map(Some)).unwrap_or_default();
        image_url = image_url.filter(|url| !url.contains(job::LASTFM_PLACEHOLDER));
    }

    image_url = attempt.hear(sources.deezer_artist_image(name)).or(image_url);

    let resolved = artist_fields(
        had_bio || bio.is_some(),
        had_image || image_url.is_some(),
        mbid.is_some(),
    );
    let failure = attempt.verdict(resolved, Scope::Artist);
    gates.note_verdict(failure);
    job::apply(&mut record, Scope::Artist, resolved, failure, now);

    if let Err(err) = db.commit_artist_enrichment(
        name,
        bio.as_deref(),
        image_url.as_deref(),
        mbid.as_deref(),
        &record,
    ) {
        crate::logger::error(
            "enrichment",
            &format!("artist write failed for {name}: {err}"),
        );
        return false;
    }
    bio.is_some() || image_url.is_some()
}

fn album_fields(cover: bool, year: bool, genre: bool, mbid: bool) -> Fields {
    let mut fields = Fields::NONE;
    if cover {
        fields.form_union(Fields::COVER);
    }
    if year {
        fields.form_union(Fields::YEAR);
    }
    if genre {
        fields.form_union(Fields::GENRE);
    }
    if mbid {
        fields.form_union(Fields::MBID);
    }
    fields
}

fn artist_fields(bio: bool, image: bool, mbid: bool) -> Fields {
    let mut fields = Fields::NONE;
    if bio {
        fields.form_union(Fields::ARTIST_BIO);
    }
    if image {
        fields.form_union(Fields::ARTIST_IMAGE);
    }
    if mbid {
        fields.form_union(Fields::MBID);
    }
    fields
}

/// Records an album the database already satisfied, so it leaves the queue for
/// good without a single request. This is the path that closes the "400 albums
/// enriched daily" hole for libraries whose covers came from their own files.
fn settle_album(
    db: &Db,
    record: &mut EnrichmentRecord,
    resolved: Fields,
    now: chrono::DateTime<chrono::Utc>,
    title: &str,
    artist: &str,
) {
    job::apply(record, Scope::Album, resolved, None, now);
    if let Err(err) =
        db.commit_album_enrichment(title, artist, None, None, None, None, None, record)
    {
        crate::logger::error(
            "enrichment",
            &format!("enrichmentState write failed for {title}: {err}"),
        );
    }
}

/// The artist twin of `settle_album`.
fn settle_artist(
    db: &Db,
    record: &mut EnrichmentRecord,
    resolved: Fields,
    now: chrono::DateTime<chrono::Utc>,
    name: &str,
) {
    job::apply(record, Scope::Artist, resolved, None, now);
    if let Err(err) = db.commit_artist_enrichment(name, None, None, None, record) {
        crate::logger::error(
            "enrichment",
            &format!("enrichmentState write failed for {name}: {err}"),
        );
    }
}

/// Last.fm's client collapses every failure into a message string. A parsed,
/// well-formed negative names itself ("Album not found") and a service that is
/// down for now says to try again; anything else is treated as transport,
/// because writing an album off on a lie is recoverable only by Try Again.
fn classify_lastfm(message: &str) -> Failure {
    let lower = message.to_lowercase();
    if lower.contains("rate limit") || lower.contains("try again") {
        return Failure::RateLimited;
    }
    if lower.contains("not found") || lower.contains("no album") || lower.contains("no artist") {
        return Failure::NotFound;
    }
    Failure::Transport
}

/// Blocking similar-artists lookup with the 30-day similarArtistCache window,
/// kept to the artists the library lists. Nobody is similar to a compilation's
/// credit or to a name that stands in for a missing one. Runs on worker threads
/// only.
pub fn similar_in_library_blocking(
    db: &Db,
    client: Option<&LastFmClient>,
    seed_artist: &str,
    library_artists: &[String],
) -> Vec<(String, f64)> {
    if !is_somebody(seed_artist) {
        return Vec::new();
    }
    let now = chrono::Utc::now().timestamp();
    let cached = db.similar_artists(seed_artist);
    let fresh = cached
        .first()
        .map(|(_, _, fetched)| now - fetched < SIMILAR_FRESH_SECONDS)
        .unwrap_or(false);
    let similar: Vec<(String, f64)> = if fresh {
        cached
            .into_iter()
            .map(|(name, matched, _)| (name, matched))
            .collect()
    } else if let Some(client) = client {
        match client.fetch_similar_artists(seed_artist) {
            Ok(entries) => {
                if let Err(err) = db.replace_similar_artists(seed_artist, &entries) {
                    crate::logger::warn(
                        "enrichment",
                        &format!("similarArtistCache write failed: {err}"),
                    );
                }
                entries
            }
            Err(err) => {
                crate::logger::warn(
                    "enrichment",
                    &format!("artist.getSimilar failed for {seed_artist}: {err}"),
                );
                cached
                    .into_iter()
                    .map(|(name, matched, _)| (name, matched))
                    .collect()
            }
        }
    } else {
        cached
            .into_iter()
            .map(|(name, matched, _)| (name, matched))
            .collect()
    };

    listed(similar, seed_artist, library_artists)
}

/// The similar artists the library holds, each once under the name it lists
/// them by and never the seed itself, best match first.
fn listed(
    mut similar: Vec<(String, f64)>,
    seed_artist: &str,
    library_artists: &[String],
) -> Vec<(String, f64)> {
    let names: std::collections::HashMap<String, &String> = library_artists
        .iter()
        .map(|name| (crate::artist_names::key(name), name))
        .collect();
    let mut seen = std::collections::HashSet::from([crate::artist_names::key(seed_artist)]);
    similar.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    similar
        .into_iter()
        .filter_map(|(name, matched)| {
            let key = crate::artist_names::key(&name);
            let shown = (*names.get(&key)?).clone();
            seen.insert(key).then_some((shown, matched))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::{classify_lastfm, enrich_album, enrich_artist, listed, Gates};
    use crate::db::{Db, NewTrack};
    use flaccy_library::album_lookup::Sources;
    use flaccy_shared::enrichment_job::{self as job, EnrichmentRecord, Failure, Fields, Scope, Status};
    use flaccy_shared::song_details::SongDetails;
    use std::io::{BufRead, BufReader, Write};
    use std::sync::atomic::AtomicBool;
    use std::sync::Arc;

    /// A server that gives each request the next of `answers`, all with status 200.
    fn stand_in(answers: Vec<String>) -> String {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        std::thread::spawn(move || {
            for answer in answers {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = BufReader::new(stream.try_clone().unwrap());
                let mut line = String::new();
                while request.read_line(&mut line).unwrap_or(0) > 2 {
                    line.clear();
                }
                let length = answer.len();
                let _ = write!(stream, "HTTP/1.1 200 OK\r\nContent-Length: {length}\r\nConnection: close\r\n\r\n{answer}");
            }
        });
        address
    }

    /// What the song's own tags say is never asked about, and a genre they do not
    /// name is asked about once.
    #[test]
    fn an_album_is_asked_only_about_what_its_songs_do_not_say() {
        let dir = std::env::temp_dir().join(format!("flaccy-enrichment-own-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = Db::open(&dir.join("library.sqlite")).unwrap();
        for (album, genre) in [("Told", Some("Jazz")), ("Half Told", None), ("Unheard Of", None)] {
            db.insert_track(&NewTrack {
                rel_path: format!("{album}/1.flac"),
                title: "Song".into(),
                artist: "Amber Vale".into(),
                album: album.into(),
                album_artist: None,
                track_number: 1,
                duration: 200.0,
                codec: None,
                bit_depth: None,
                sample_rate: None,
                channels: None,
                artwork: Some(vec![1]),
                signature: None,
                fingerprint: None,
                tagged: SongDetails { year: Some("1973".into()), genre: genre.map(String::from) },
            })
            .unwrap();
        }
        let release = r#"{"release-groups":[{"id":"g","title":"Half Told","score":100,"first-release-date":"1999",
            "artist-credit":[{"name":"Amber Vale","artist":{"name":"Amber Vale"}}],"releases":[{"id":"r"}],"tags":[{"count":3,"name":"soul"}]}]}"#;
        let musicbrainz = stand_in(vec![release.to_string(), r#"{"release-groups":[]}"#.to_string()]);
        let sources = Sources::at("flaccy-tests", &musicbrainz, "http://127.0.0.1:9", "http://127.0.0.1:9");
        let gates = Gates::new(Arc::new(AtomicBool::new(false)));
        let look_up = |album: &str| enrich_album(&db, None, &sources, &gates, album, "Amber Vale");
        let state = |album: &str| {
            let record = db.fetch_enrichment_record(Scope::Album, &job::key_album(album, "Amber Vale")).unwrap();
            (record.status, record.last_failure, record.fields.contains(Fields::required(Scope::Album)))
        };

        assert!(!look_up("Told"));
        assert_eq!(state("Told"), (Status::Satisfied, None, true));
        assert!(look_up("Half Told"));
        assert_eq!(state("Half Told"), (Status::Satisfied, None, true));
        assert!(!look_up("Unheard Of"));
        assert_eq!(state("Unheard Of"), (Status::Satisfied, Some(Failure::NotFound), true));
        assert!(!look_up("Half Told") && !look_up("Unheard Of"), "nobody is asked again");

        let kept = db.album_meta();
        let kept = |album: &str| kept.get(&(album.to_string(), "Amber Vale".to_string())).cloned().unwrap();
        assert_eq!(kept("Told"), (None, None));
        assert_eq!(kept("Half Told"), (None, Some("soul".into())), "the year of the tags is not overruled");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_photo_in_doubt_stays_and_stays_in_doubt_until_somebody_answers() {
        const NAME: &str = "Amber Vale";
        /// How often a source that is too busy is asked one question.
        const QUESTIONS: usize = 5;
        let photo = |hash: &str| format!("https://cdn-images.dzcdn.net/images/artist/{hash}/1000x1000-000000-80-0-0.jpg");
        let dir = std::env::temp_dir().join(format!("flaccy-enrichment-doubt-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = Db::open(&dir.join("library.sqlite")).unwrap();
        let mut record = EnrichmentRecord::new(Scope::Artist, job::key_artist(NAME));
        record.fields = Fields::ARTIST_BIO;
        db.commit_artist_enrichment(NAME, Some("A singer."), Some(&photo("old")), None, &record).unwrap();

        let too_many = r#"{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}"#.to_string();
        let mut answers = vec![too_many; QUESTIONS];
        answers.push(format!(r#"{{"data":[{{"name":"{NAME}","picture_xl":"{}"}}]}}"#, photo("new")));
        let deezer = stand_in(answers);
        let sources = Sources::at("flaccy-tests", "http://127.0.0.1:9", "http://127.0.0.1:9", &deezer);
        let gates = Gates::new(Arc::new(AtomicBool::new(false)));

        assert!(!enrich_artist(&db, None, &sources, &gates, NAME));
        assert_eq!(db.artist_image_url(NAME), Some(photo("old")));
        let mut waiting = db.fetch_enrichment_record(Scope::Artist, &record.key).unwrap();
        assert_eq!((waiting.status, waiting.last_failure), (Status::Partial, Some(Failure::RateLimited)));
        assert!(!waiting.fields.contains(Fields::ARTIST_IMAGE));

        waiting.next_eligible_at = Some(chrono::Utc::now() - chrono::Duration::seconds(1));
        db.upsert_enrichment_record(&waiting).unwrap();
        assert!(enrich_artist(&db, None, &sources, &gates, NAME));
        assert_eq!(db.artist_image_url(NAME), Some(photo("new")));
        assert_eq!(db.fetch_enrichment_record(Scope::Artist, &record.key).unwrap().status, Status::Satisfied);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn lastfm_says_in_words_whether_to_come_back() {
        for busy in [
            "Rate Limit Exceded - Your IP has made too many requests in a short period",
            "album.getInfo: Operation failed - Most likely the backend service failed. Please try again.",
            "album.getInfo: Service Offline - This service is temporarily offline. Try again later.",
            "Last.fm answered 502, try again later",
        ] {
            assert_eq!(classify_lastfm(busy), Failure::RateLimited, "{busy}");
        }
        assert_eq!(classify_lastfm("album.getInfo: Album not found"), Failure::NotFound);
        assert_eq!(classify_lastfm("Dns Failed: resolve dns name"), Failure::Transport);
    }

    #[test]
    fn similar_artists_are_named_as_the_library_lists_them_and_each_once() {
        let library = ["Simon & Garfunkel", "Nick Cave", "Pitbull", "Bob Dylan"].map(String::from);
        let similar = vec![
            ("Leonard Cohen".to_string(), 0.9),
            ("Nick Cave & Warren Ellis".to_string(), 0.4),
            ("SIMON & GARFUNKEL".to_string(), 0.7),
            ("Nick Cave & The Bad Seeds".to_string(), 0.8),
            ("Bob Dylan & The Band".to_string(), 1.0),
        ];
        assert_eq!(
            listed(similar, "Bob Dylan", &library),
            [("Nick Cave".to_string(), 0.8), ("Simon & Garfunkel".to_string(), 0.7)]
        );
    }
}
