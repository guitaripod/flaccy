//! Pacing for the servers preparation talks to: a minimum gap between
//! requests, a cooldown a server's `Retry-After` can start, and a breaker that
//! rests a whole lane after repeated trouble. The clock is a parameter so the
//! rules are testable.

use flaccy_shared::enrichment_job::{self, BusyRest};
use flaccy_shared::precache::{retry_delay_seconds, Failure};
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// Spaces the requests of one server, whoever sends them, and honours the
/// cooldown it asked for. lrclib bans clients that ignore `Retry-After`, and
/// it bans by address, so the lyrics panel and the background lane share one
/// gate.
pub struct Gate {
    gap: Duration,
    /// How often [`ask`] puts one question to a server that says it is too busy,
    /// and how long the server is given in between when it does not say.
    tries: u32,
    unsaid_rest: Duration,
    state: Mutex<GateState>,
}

#[derive(Default)]
struct GateState {
    next_slot: Option<Instant>,
    cooldown_until: Option<Instant>,
}

/// How much longer than asked a cooldown lasts, at most, so clients that were
/// throttled together do not return together.
const COOLDOWN_JITTER: f64 = 0.3;

impl Gate {
    pub const fn new(gap: Duration) -> Self {
        Self::asking(gap, 2, Duration::from_secs(2))
    }

    /// A gate for a server that is asked one question up to `tries` times and
    /// left alone for `unsaid_rest` in between.
    pub const fn asking(gap: Duration, tries: u32, unsaid_rest: Duration) -> Self {
        Self {
            gap,
            tries,
            unsaid_rest,
            state: Mutex::new(GateState {
                next_slot: None,
                cooldown_until: None,
            }),
        }
    }

    /// Claims the next request slot and says how long to wait for it. `Err`
    /// holds the cooldown still left when that is longer than `patience`: the
    /// caller should not send at all.
    pub fn claim_at(&self, now: Instant, patience: Duration) -> Result<Duration, Duration> {
        let Ok(mut state) = self.state.lock() else {
            return Ok(Duration::ZERO);
        };
        let cooling = state
            .cooldown_until
            .map(|until| until.saturating_duration_since(now))
            .unwrap_or_default();
        if cooling > patience {
            return Err(cooling);
        }
        let slot = state
            .next_slot
            .map_or(now, |next| next.max(now))
            .max(now + cooling);
        state.next_slot = Some(slot + self.gap);
        Ok(slot.saturating_duration_since(now))
    }

    /// Waits for a slot, or gives up with the cooldown left. A request that was
    /// already in line when a cooldown began waits that out too.
    pub fn wait_turn(&self, patience: Duration) -> Result<(), Duration> {
        loop {
            let wait = self.claim_at(Instant::now(), patience)?;
            if wait.is_zero() {
                return Ok(());
            }
            std::thread::sleep(wait);
            if self.cooldown_left().is_zero() {
                return Ok(());
            }
        }
    }

    /// The server said to slow down: nothing is sent for `retry_after`, plus
    /// up to 30 % so a crowd of clients spreads out.
    pub fn throttled_at(&self, now: Instant, retry_after: Duration, jitter: f64) {
        let until = now + retry_after.mul_f64(1.0 + COOLDOWN_JITTER * jitter.clamp(0.0, 1.0));
        if let Ok(mut state) = self.state.lock() {
            if state.cooldown_until.is_none_or(|current| current < until) {
                state.cooldown_until = Some(until);
            }
        }
    }

    pub fn throttled(&self, retry_after: Duration) {
        self.throttled_at(Instant::now(), retry_after, rand::random::<f64>());
    }

    pub fn cooldown_left_at(&self, now: Instant) -> Duration {
        self.state
            .lock()
            .ok()
            .and_then(|state| state.cooldown_until)
            .map(|until| until.saturating_duration_since(now))
            .unwrap_or_default()
    }

    pub fn cooldown_left(&self) -> Duration {
        self.cooldown_left_at(Instant::now())
    }
}

/// lrclib asks identified clients to stay under about 90 requests a minute
/// and library scans to leave 200 to 500 ms between requests.
pub static LRCLIB: Gate = Gate::new(Duration::from_millis(450));

/// YouTube answers a searching, resolving client that keeps a human pace and
/// turns away one that does not. This is the gap between the background
/// lane's yt-dlp runs; the jitter is added by the lane.
pub static YOUTUBE: Gate = Gate::new(Duration::from_secs(6));

/// MusicBrainz serves one request a second to an identified client and
/// refuses a client that goes faster, so every album lookup waits its turn
/// here, a little past the second. At its busiest it turns two of three
/// requests away whoever sends them, so one refusal says little about the next
/// request.
pub static MUSICBRAINZ: Gate = Gate::asking(Duration::from_millis(1100), 5, Duration::from_secs(2));

/// Deezer's search allows about fifty requests in five seconds; a cover and a
/// photo lookup a quarter of a second apart stays far inside that, and five
/// seconds later a full count is an empty one.
pub static DEEZER: Gate = Gate::asking(Duration::from_millis(250), 2, Duration::from_secs(5));

/// The Cover Art Archive, which has no limit of its own but is often in trouble.
pub static COVER_ART_ARCHIVE: Gate = Gate::new(Duration::from_millis(200));

/// The picture servers of Last.fm and Deezer.
pub static PICTURES: Gate = Gate::new(Duration::from_millis(200));

/// A gate without a gap or a rest, for the stand-ins of tests.
pub static OPEN: Gate = Gate::asking(Duration::ZERO, 5, Duration::ZERO);

/// Last.fm asks a client not to make several requests a second for long.
pub static LASTFM: Gate = Gate::new(Duration::from_millis(250));

/// How a server turned a question away.
pub enum Refusal {
    /// It is too busy, and perhaps said for how long to leave it alone.
    Busy(Option<Duration>),
    Failed(enrichment_job::Failure),
}

/// The answer to `question`, put when its turn comes at `gate` and again while
/// the server is too busy for it. A gate that cools for longer than `patience`
/// is not waited for: the server counts as too busy then.
pub fn put<T>(
    gate: &Gate,
    patience: Duration,
    question: impl Fn() -> Result<T, Refusal>,
) -> Result<T, enrichment_job::Failure> {
    for _ in 0..gate.tries {
        gate.wait_turn(patience).map_err(|_| enrichment_job::Failure::RateLimited)?;
        match question() {
            Ok(answer) => return Ok(answer),
            Err(Refusal::Failed(failure)) => return Err(failure),
            Err(Refusal::Busy(said)) => gate.throttled(said.unwrap_or(gate.unsaid_rest)),
        }
    }
    Err(enrichment_job::Failure::RateLimited)
}

/// The answer to `request` as `reads` makes it out, [`put`] to the server.
pub fn ask<T>(
    gate: &Gate,
    patience: Duration,
    request: impl Fn() -> Result<ureq::Response, ureq::Error>,
    reads: impl Fn(ureq::Response) -> Result<T, enrichment_job::Failure>,
) -> Result<T, enrichment_job::Failure> {
    put(gate, patience, || heard(request(), &reads))
}

/// What came of one request, its answer made out by `reads`. A server says it is
/// too busy with its status, or in an answer `reads` finds that in.
fn heard<T>(
    came: Result<ureq::Response, ureq::Error>,
    reads: impl Fn(ureq::Response) -> Result<T, enrichment_job::Failure>,
) -> Result<T, Refusal> {
    match came {
        Ok(response) => reads(response).map_err(|failure| match failure {
            enrichment_job::Failure::RateLimited => Refusal::Busy(None),
            failure => Refusal::Failed(failure),
        }),
        Err(ureq::Error::Status(429 | 503, response)) => Err(Refusal::Busy(retry_after(&response))),
        Err(error) => Err(Refusal::Failed(lookup_failure(&error))),
    }
}

/// How long a job waits for a gate that is cooling down before the service
/// counts as busy.
const JOB_PATIENCE: Duration = Duration::from_secs(10);

/// One service as a job asks it: at its gate, and not at all for a minute once it
/// was too busy for several questions in a row. It counts as busy meanwhile, so
/// nothing waits on it that another service can answer.
pub struct Service {
    gate: &'static Gate,
    rest: Mutex<BusyRest>,
}

impl Service {
    pub fn new(gate: &'static Gate) -> Self {
        Self { gate, rest: Mutex::default() }
    }

    /// The answer to `question`, [`put`] to the service unless it is resting.
    pub fn put<T>(&self, question: impl Fn() -> Result<T, Refusal>) -> Result<T, enrichment_job::Failure> {
        if self.rest.lock().is_ok_and(|rest| rest.is_resting(chrono::Utc::now())) {
            return Err(enrichment_job::Failure::RateLimited);
        }
        let answer = put(self.gate, JOB_PATIENCE, question);
        if let Ok(mut rest) = self.rest.lock() {
            match answer {
                Err(enrichment_job::Failure::RateLimited) => rest.was_too_busy(chrono::Utc::now()),
                _ => rest.answered(),
            }
        }
        answer
    }

    /// The answer to `request` as `reads` makes it out, unless it is resting.
    pub fn ask<T>(
        &self,
        request: impl Fn() -> Result<ureq::Response, ureq::Error>,
        reads: impl Fn(ureq::Response) -> Result<T, enrichment_job::Failure>,
    ) -> Result<T, enrichment_job::Failure> {
        self.put(|| heard(request(), &reads))
    }
}

/// How long a refusing server asked to be left alone, if it did.
fn retry_after(response: &ureq::Response) -> Option<Duration> {
    let seconds = response.header("Retry-After")?.trim().parse::<u64>().ok()?;
    Some(Duration::from_secs(seconds.clamp(1, 600)))
}

/// What a request that brought no answer says about its source.
pub fn lookup_failure(error: &ureq::Error) -> enrichment_job::Failure {
    let status = match error {
        ureq::Error::Status(status, _) => enrichment_job::Failure::of_status(*status),
        ureq::Error::Transport(_) => None,
    };
    status.unwrap_or(enrichment_job::Failure::Transport)
}

/// Rests a lane after consecutive failures, for longer each time.
#[derive(Default)]
pub struct Breaker {
    consecutive: u32,
    resting_until: Option<Instant>,
    last: Option<Failure>,
}

/// Failures in a row before the lane rests.
const TRIP_AFTER: u32 = 3;

/// A server that answers "busy" is alive and merely slow on the questions it
/// was asked, so it takes a longer run of them, with no song done in between,
/// before the whole lane rests: a few songs lrclib has to think about must not
/// hold up the ones behind them.
const BUSY_TRIP_AFTER: u32 = 8;

impl Breaker {
    pub fn succeeded(&mut self) {
        self.consecutive = 0;
        self.resting_until = None;
        self.last = None;
    }

    /// Counts a failure. A refusal (`Throttled`, `Blocked`) rests the lane at
    /// once, since the server has said it does not want more; a hiccup needs
    /// `TRIP_AFTER` in a row and a busy answer `BUSY_TRIP_AFTER`, after which
    /// the rests lengthen from the shortest.
    pub fn failed_at(&mut self, now: Instant, failure: Failure, jitter: f64) {
        self.consecutive += 1;
        self.last = Some(failure);
        let refused = matches!(failure, Failure::Throttled | Failure::Blocked);
        let busy = failure == Failure::Busy;
        let threshold = if busy { BUSY_TRIP_AFTER } else { TRIP_AFTER };
        if refused || self.consecutive >= threshold {
            let attempts = if busy {
                self.consecutive - BUSY_TRIP_AFTER + 1
            } else {
                self.consecutive
            };
            let rest = retry_delay_seconds(failure, attempts, jitter);
            self.resting_until = Some(now + Duration::from_secs(rest.max(1) as u64));
        }
    }

    pub fn failed(&mut self, failure: Failure) {
        self.failed_at(Instant::now(), failure, rand::random::<f64>());
    }

    pub fn rest_left_at(&self, now: Instant) -> Duration {
        self.resting_until
            .map(|until| until.saturating_duration_since(now))
            .unwrap_or_default()
    }

    pub fn rest_left(&self) -> Duration {
        self.rest_left_at(Instant::now())
    }

    pub fn last(&self) -> Option<Failure> {
        self.last
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const GAP: Duration = Duration::from_millis(400);

    #[test]
    fn requests_leave_a_gap_whoever_sends_them() {
        let gate = Gate::new(GAP);
        let now = Instant::now();
        let patience = Duration::from_secs(3);
        assert_eq!(gate.claim_at(now, patience), Ok(Duration::ZERO));
        assert_eq!(gate.claim_at(now, patience), Ok(GAP));
        assert_eq!(gate.claim_at(now, patience), Ok(GAP * 2));
        let later = now + Duration::from_secs(10);
        assert_eq!(gate.claim_at(later, patience), Ok(Duration::ZERO));
    }

    #[test]
    fn a_cooldown_holds_every_request_until_it_ends() {
        let gate = Gate::new(GAP);
        let now = Instant::now();
        gate.throttled_at(now, Duration::from_secs(2), 0.0);
        assert_eq!(
            gate.claim_at(now, Duration::from_secs(3)),
            Ok(Duration::from_secs(2))
        );
        assert_eq!(gate.cooldown_left_at(now), Duration::from_secs(2));
        assert_eq!(gate.cooldown_left_at(now + Duration::from_secs(5)), Duration::ZERO);
    }

    #[test]
    fn a_caller_with_little_patience_is_told_not_to_send() {
        let gate = Gate::new(GAP);
        let now = Instant::now();
        gate.throttled_at(now, Duration::from_secs(60), 0.0);
        assert_eq!(
            gate.claim_at(now, Duration::from_secs(3)),
            Err(Duration::from_secs(60))
        );
        assert_eq!(
            gate.claim_at(now, Duration::from_secs(120)),
            Ok(Duration::from_secs(60))
        );
    }

    #[test]
    fn jitter_stretches_a_cooldown_by_up_to_thirty_percent_and_never_shortens_one() {
        let gate = Gate::new(GAP);
        let now = Instant::now();
        gate.throttled_at(now, Duration::from_secs(10), 1.0);
        assert_eq!(gate.cooldown_left_at(now), Duration::from_secs(13));
        gate.throttled_at(now, Duration::from_secs(1), 0.0);
        assert_eq!(gate.cooldown_left_at(now), Duration::from_secs(13));
    }

    /// A server that answers with each status in turn, and how often it was asked.
    fn answering(statuses: &'static [&'static str]) -> (String, std::sync::Arc<std::sync::atomic::AtomicUsize>) {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let asked = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let count = asked.clone();
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(mut stream) = stream else { return };
                let _ = stream.read(&mut [0; 2048]);
                let index = count.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                let status = statuses[index.min(statuses.len() - 1)];
                let _ = write!(stream, "HTTP/1.1 {status}
Content-Length: 2
Connection: close

ok");
            }
        });
        (url, asked)
    }

    #[test]
    fn a_busy_server_is_asked_again_and_a_broken_one_is_not() {
        let ask_of = |statuses| {
            let (url, asked) = answering(statuses);
            let answer = ask(&OPEN, Duration::ZERO, || ureq::get(&url).call(), |response| Ok(response.status()));
            (answer, asked.load(std::sync::atomic::Ordering::SeqCst))
        };
        assert_eq!(ask_of(&["503 Busy", "503 Busy", "429 Slow", "200 Fine"]), (Ok(200), 4));
        assert_eq!(ask_of(&["503 Busy"]), (Err(enrichment_job::Failure::RateLimited), 5));
        assert_eq!(ask_of(&["500 Broken"]), (Err(enrichment_job::Failure::RateLimited), 1));
        assert_eq!(ask_of(&["404 Nothing"]), (Err(enrichment_job::Failure::NotFound), 1));
        assert_eq!(ask_of(&["511 Sign in"]), (Err(enrichment_job::Failure::Transport), 1));
        let dead = || ureq::get("http://127.0.0.1:9").timeout(Duration::from_millis(200)).call();
        assert_eq!(ask(&OPEN, Duration::ZERO, dead, |response| Ok(response.status())), Err(enrichment_job::Failure::Transport));
    }

    #[test]
    fn a_server_that_says_it_is_busy_in_its_answer_is_asked_again_too() {
        let (url, asked) = answering(&["200 Fine"]);
        let asked_so_far = || asked.load(std::sync::atomic::Ordering::SeqCst);
        let answer = ask(&OPEN, Duration::ZERO, || ureq::get(&url).call(), |_| {
            if asked_so_far() < 3 { Err(enrichment_job::Failure::RateLimited) } else { Ok(asked_so_far()) }
        });
        assert_eq!(answer, Ok(3));
        let miss = ask(&OPEN, Duration::ZERO, || ureq::get(&url).call(), |_| Err::<(), _>(enrichment_job::Failure::NotFound));
        assert_eq!((miss, asked_so_far()), (Err(enrichment_job::Failure::NotFound), 4));
    }

    #[test]
    fn a_request_in_line_when_a_cooldown_begins_waits_it_out() {
        let gate = Gate::new(Duration::from_millis(100));
        let patience = Duration::from_secs(5);
        assert_eq!(gate.wait_turn(patience), Ok(()));
        let began = Instant::now();
        std::thread::scope(|scope| {
            let in_line = scope.spawn(|| (gate.wait_turn(patience), began.elapsed()));
            std::thread::sleep(Duration::from_millis(30));
            gate.throttled_at(Instant::now(), Duration::from_millis(400), 0.0);
            let (turn, waited) = in_line.join().unwrap();
            assert_eq!(turn, Ok(()));
            assert!(waited >= Duration::from_millis(430), "{waited:?}");
        });
    }

    #[test]
    fn a_question_waits_as_long_as_the_server_asked_but_not_past_its_patience() {
        let (url, asked) = answering(&["503 Busy
Retry-After: 1", "200 Fine"]);
        let gate = Gate::new(Duration::from_millis(1));
        let began = Instant::now();
        let status = |response: ureq::Response| Ok(response.status());
        assert_eq!(ask(&gate, Duration::from_secs(5), || ureq::get(&url).call(), status), Ok(200));
        assert!(began.elapsed() >= Duration::from_secs(1));
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 2);

        let (url, asked) = answering(&["503 Busy
Retry-After: 60", "200 Fine"]);
        let gate = Gate::new(Duration::from_millis(1));
        let answer = ask(&gate, Duration::from_secs(5), || ureq::get(&url).call(), status);
        assert_eq!(answer, Err(enrichment_job::Failure::RateLimited));
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1);
    }

    #[test]
    fn a_refusal_rests_the_lane_at_once_and_a_hiccup_needs_three() {
        let now = Instant::now();
        let mut refused = Breaker::default();
        refused.failed_at(now, Failure::Throttled, 0.0);
        assert_eq!(refused.rest_left_at(now), Duration::from_secs(300));

        let mut hiccups = Breaker::default();
        hiccups.failed_at(now, Failure::Transient, 0.0);
        hiccups.failed_at(now, Failure::Transient, 0.0);
        assert_eq!(hiccups.rest_left_at(now), Duration::ZERO);
        hiccups.failed_at(now, Failure::Transient, 0.0);
        assert_eq!(hiccups.rest_left_at(now), Duration::from_secs(120));
    }

    #[test]
    fn a_busy_answer_needs_eight_in_a_row_and_then_rests_briefly() {
        let now = Instant::now();
        let mut busy = Breaker::default();
        for _ in 0..7 {
            busy.failed_at(now, Failure::Busy, 0.0);
        }
        assert_eq!(busy.rest_left_at(now), Duration::ZERO);
        busy.failed_at(now, Failure::Busy, 0.0);
        assert_eq!(busy.rest_left_at(now), Duration::from_secs(30));
        busy.failed_at(now, Failure::Busy, 0.0);
        assert_eq!(busy.rest_left_at(now), Duration::from_secs(60));
        busy.succeeded();
        assert_eq!(busy.rest_left_at(now), Duration::ZERO);
    }

    #[test]
    fn rests_lengthen_and_a_success_ends_them() {
        let now = Instant::now();
        let mut breaker = Breaker::default();
        breaker.failed_at(now, Failure::Throttled, 0.0);
        breaker.failed_at(now, Failure::Throttled, 0.0);
        assert_eq!(breaker.rest_left_at(now), Duration::from_secs(600));
        assert_eq!(breaker.last(), Some(Failure::Throttled));
        breaker.succeeded();
        assert_eq!(breaker.rest_left_at(now), Duration::ZERO);
        assert_eq!(breaker.last(), None);
    }
}
