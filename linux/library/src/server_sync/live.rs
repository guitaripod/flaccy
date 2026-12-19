//! The client of the live channel (`docs/server/PROTOCOL.md` section 9): a blocking WebSocket on a thread of its own that tells the sync worker when another device changed something, so a change shows within a second instead of at the next poll. Pokes go to the worker; presence, commands and the server's refusals go on as [`LiveEvent::Frame`] for Play On (section 9.1), which sends its own frames through a [`LiveOutbox`]. It never talks to the interface.

use crate::logger;
use crate::remote::pinned_tls::PinnedTls;
use rustls::ClientConfig;
use std::collections::VecDeque;
use std::io::{ErrorKind, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tungstenite::client::IntoClientRequest;
use tungstenite::handshake::HandshakeError;
use tungstenite::http::HeaderValue;
use tungstenite::protocol::frame::coding::CloseCode;
use tungstenite::{Connector, Error, Message, WebSocket};

const LOG: &str = "server-sync";
const PATH: &str = "/flaccy/v1/live";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(8);
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(8);
const READ_SLICE: Duration = Duration::from_secs(1);
const QUEUE_CHECK_MS: i32 = 40;
const SILENCE_LIMIT: Duration = Duration::from_secs(90);
const STABLE_AFTER: Duration = Duration::from_secs(30);
const BACKOFF_BASE: Duration = Duration::from_secs(1);
const BACKOFF_CEILING: Duration = Duration::from_secs(60);
const UNSUPPORTED_WAIT: Duration = Duration::from_secs(300);
const NAP: Duration = Duration::from_millis(200);

/// What the channel tells the worker.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LiveEvent {
    /// The socket is open; pull once to catch up on what happened while it was down.
    Up,
    /// The socket closed; the poll takes over until it is back.
    Down,
    /// Another device changed something; the highest change sequence number is `head`.
    Poke {
        /// The server's head at the commit.
        head: i64,
    },
    /// The server no longer accepts this device's token.
    Revoked,
    /// A presence, command or error frame, as the server sent it, for Play On.
    Frame(String),
}

/// The frames Play On hands the channel to send, and the bell that wakes the channel's thread for them.
///
/// The thread waits on the socket and the bell together, so a frame leaves the moment it is queued while an idle channel
/// wakes only once a second to check that the server is still there.
pub struct LiveOutbox {
    waiting: Mutex<VecDeque<String>>,
    bell: Option<(UnixStream, UnixStream)>,
}

impl LiveOutbox {
    /// A new, empty outbox to share between Play On and the channel.
    pub fn new() -> Arc<LiveOutbox> {
        let bell = UnixStream::pair().ok().filter(|(ring, hear)| {
            ring.set_nonblocking(true).is_ok() && hear.set_nonblocking(true).is_ok()
        });
        Arc::new(LiveOutbox { waiting: Mutex::new(VecDeque::new()), bell })
    }

    /// Queues a frame for the open channel and wakes its thread.
    pub fn send(&self, frame: String) {
        if let Ok(mut waiting) = self.waiting.lock() {
            waiting.push_back(frame);
        }
        if let Some((ring, _)) = &self.bell {
            let mut ring: &UnixStream = ring;
            let _ = ring.write(&[1]);
        }
    }

    /// Drops every frame not yet sent: a channel that closed or opened again starts from what Play On says next.
    pub fn clear(&self) {
        if let Ok(mut waiting) = self.waiting.lock() {
            waiting.clear();
        }
    }

    fn take(&self) -> Vec<String> {
        self.waiting.lock().map(|mut waiting| waiting.drain(..).collect()).unwrap_or_default()
    }

    /// Sleeps until the socket has something to read, a frame is queued, or `timeout` passes.
    fn wait(&self, socket: &TcpStream, timeout: Duration) {
        let hear = self.bell.as_ref().map(|(_, hear)| hear);
        let mut watched = [
            libc::pollfd { fd: socket.as_raw_fd(), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: hear.map_or(-1, AsRawFd::as_raw_fd), events: libc::POLLIN, revents: 0 },
        ];
        let millis = if hear.is_some() { timeout.as_millis().min(i32::MAX as u128) as i32 } else { QUEUE_CHECK_MS };
        poll(&mut watched, millis);
        if let Some(hear) = hear {
            let mut hear: &UnixStream = hear;
            let mut rung = [0u8; 64];
            while matches!(hear.read(&mut rung), Ok(count) if count > 0) {}
        }
    }
}

/// Waits for either descriptor to be readable. Sound for any input: the array outlives the call, its length is what is passed,
/// and `poll` skips a negative descriptor.
fn poll(watched: &mut [libc::pollfd; 2], millis: i32) {
    unsafe { libc::poll(watched.as_mut_ptr(), watched.len() as libc::nfds_t, millis) };
}

/// What a frame from the server says.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Frame {
    /// A hint to pull.
    Poke(i64),
    /// Another device of the same user changed what it plays.
    Presence,
    /// Another device asked this one to do something.
    Command,
    /// The server refused a frame this client sent.
    Failure(String),
    /// Anything else, which a newer server may send.
    Unknown,
}

/// Reads one text frame.
pub fn parse_frame(text: &str) -> Frame {
    let Ok(value) = serde_json::from_str::<serde_json::Value>(text) else {
        return Frame::Unknown;
    };
    match value["t"].as_str() {
        Some("poke") => Frame::Poke(value["head"].as_i64().unwrap_or(0)),
        Some("presence") => Frame::Presence,
        Some("command") => Frame::Command,
        Some("error") => Frame::Failure(value["code"].as_str().unwrap_or_default().to_owned()),
        _ => Frame::Unknown,
    }
}

/// The WebSocket address of the live channel of the server at `base`, an http or https base URL.
pub fn live_url(base: &str) -> Option<String> {
    let trimmed = base.trim_end_matches('/');
    let rest = trimmed
        .strip_prefix("https://")
        .map(|rest| ("wss", rest))
        .or_else(|| trimmed.strip_prefix("http://").map(|rest| ("ws", rest)))?;
    Some(format!("{}://{}{PATH}", rest.0, rest.1))
}

/// The wait before reconnect number `attempt` (from zero): doubling from a second to a minute, between half and all of it.
pub fn backoff(attempt: u32, jitter: f64) -> Duration {
    let doubled = BACKOFF_BASE.saturating_mul(1 << attempt.min(10));
    doubled
        .min(BACKOFF_CEILING)
        .mul_f64(0.5 + 0.5 * jitter.clamp(0.0, 1.0))
}

/// A running channel. Dropping it asks the thread to stop, which it does within a second.
pub struct Live {
    stop: Arc<AtomicBool>,
}

impl Live {
    /// Opens the channel to the server at `base` with `token` on a new thread and keeps it open, reporting to `notify` from that thread.
    /// An `https` base on the local network is trusted by `pin`. `None` when the thread could not start.
    pub fn start(
        base: &str,
        token: &str,
        pin: Option<&str>,
        notify: impl Fn(LiveEvent) + Send + 'static,
    ) -> Option<Live> {
        Live::start_with(base, token, pin, LiveOutbox::new(), notify)
    }

    /// The same, sending what Play On puts in `outbox`.
    pub fn start_with(
        base: &str,
        token: &str,
        pin: Option<&str>,
        outbox: Arc<LiveOutbox>,
        notify: impl Fn(LiveEvent) + Send + 'static,
    ) -> Option<Live> {
        let url = live_url(base)?;
        let token = token.to_owned();
        let tls = pin.filter(|_| base.starts_with("https://")).map(|pin| PinnedTls::pinned(pin).config());
        let stop = Arc::new(AtomicBool::new(false));
        let flag = Arc::clone(&stop);
        std::thread::Builder::new()
            .name("flaccy-server-live".into())
            .spawn(move || {
                let channel = Channel { url: &url, token: &token, tls: tls.as_ref(), stop: &flag, outbox: &outbox, notify: &notify };
                keep_open(&channel);
            })
            .ok()?;
        Some(Live { stop })
    }
}

/// What one channel thread works with.
struct Channel<'a> {
    url: &'a str,
    token: &'a str,
    tls: Option<&'a Arc<ClientConfig>>,
    stop: &'a AtomicBool,
    outbox: &'a LiveOutbox,
    notify: &'a dyn Fn(LiveEvent),
}

impl Drop for Live {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
    }
}

/// How one connection ended.
enum Ending {
    Stopped,
    Revoked,
    Unsupported,
    Lost { was_up_for: Option<Duration> },
}

fn keep_open(channel: &Channel) {
    let mut attempt = 0;
    while !channel.stop.load(Ordering::Relaxed) {
        let wait = match connect_and_read(channel) {
            Ending::Stopped => return,
            Ending::Revoked => {
                (channel.notify)(LiveEvent::Revoked);
                return;
            }
            Ending::Unsupported => UNSUPPORTED_WAIT,
            Ending::Lost { was_up_for } => {
                attempt = next_attempt(attempt, was_up_for);
                backoff(attempt, rand::random::<f64>())
            }
        };
        nap(wait, channel.stop);
    }
}

fn next_attempt(attempt: u32, was_up_for: Option<Duration>) -> u32 {
    match was_up_for {
        Some(up) if up >= STABLE_AFTER => 0,
        _ => attempt + 1,
    }
}

fn nap(total: Duration, stop: &AtomicBool) {
    let until = Instant::now() + total;
    while Instant::now() < until && !stop.load(Ordering::Relaxed) {
        std::thread::sleep(NAP);
    }
}

fn connect_and_read(channel: &Channel) -> Ending {
    let (mut socket, stream) = match open(channel.url, channel.token, channel.tls) {
        Ok(opened) => opened,
        Err(ending) => return ending,
    };
    logger::info(LOG, "live channel up");
    channel.outbox.clear();
    (channel.notify)(LiveEvent::Up);
    let opened = Instant::now();
    let ending = read_frames(&mut socket, &stream, channel);
    channel.outbox.clear();
    if !matches!(ending, Ending::Stopped | Ending::Revoked) {
        (channel.notify)(LiveEvent::Down);
    }
    match ending {
        Ending::Lost { .. } => Ending::Lost {
            was_up_for: Some(opened.elapsed()),
        },
        other => other,
    }
}

type Socket = WebSocket<tungstenite::stream::MaybeTlsStream<TcpStream>>;

fn open(url: &str, token: &str, tls: Option<&Arc<ClientConfig>>) -> Result<(Socket, TcpStream), Ending> {
    let mut request = url.into_client_request().map_err(|error| {
        logger::warn(LOG, &format!("live channel address unusable: {error}"));
        Ending::Unsupported
    })?;
    let header =
        HeaderValue::from_str(&format!("Bearer {token}")).map_err(|_| Ending::Unsupported)?;
    request.headers_mut().insert("Authorization", header);
    let stream = tcp_stream(request.uri()).map_err(|error| {
        logger::info(LOG, &format!("live channel unreachable: {error}"));
        Ending::Lost { was_up_for: None }
    })?;
    let timeouts = stream
        .try_clone()
        .map_err(|_| Ending::Lost { was_up_for: None })?;
    timeouts
        .set_read_timeout(Some(HANDSHAKE_TIMEOUT))
        .map_err(|_| Ending::Lost { was_up_for: None })?;
    let connector = tls.map(|config| Connector::Rustls(Arc::clone(config)));
    match tungstenite::client_tls_with_config(request, stream, None, connector) {
        Ok((socket, _)) => Ok((socket, timeouts)),
        Err(HandshakeError::Failure(error)) => Err(handshake_ending(&error)),
        Err(HandshakeError::Interrupted(_)) => Err(Ending::Lost { was_up_for: None }),
    }
}

fn tcp_stream(uri: &tungstenite::http::Uri) -> std::io::Result<TcpStream> {
    let host = uri
        .host()
        .ok_or_else(|| std::io::Error::new(ErrorKind::InvalidInput, "no host"))?;
    let port = uri
        .port_u16()
        .unwrap_or(if uri.scheme_str() == Some("wss") {
            443
        } else {
            80
        });
    let address = (host, port)
        .to_socket_addrs()?
        .next()
        .ok_or_else(|| std::io::Error::new(ErrorKind::NotFound, "name did not resolve"))?;
    let stream = TcpStream::connect_timeout(&address, CONNECT_TIMEOUT)?;
    stream.set_nodelay(true)?;
    Ok(stream)
}

fn handshake_ending(error: &Error) -> Ending {
    match error {
        Error::Http(response) if response.status().as_u16() == 401 => {
            logger::warn(LOG, "live channel refused the token (401)");
            Ending::Revoked
        }
        Error::Http(response) if matches!(response.status().as_u16(), 403 | 404 | 426) => {
            logger::info(
                LOG,
                &format!("live channel not offered ({})", response.status()),
            );
            Ending::Unsupported
        }
        other => {
            logger::info(LOG, &format!("live channel not opened: {other}"));
            Ending::Lost { was_up_for: None }
        }
    }
}

fn read_frames(socket: &mut Socket, stream: &TcpStream, channel: &Channel) -> Ending {
    if let Err(error) = stream.set_nonblocking(true) {
        logger::warn(LOG, &format!("live channel: cannot wait on the socket: {error}"));
        return Ending::Lost { was_up_for: None };
    }
    let mut last_heard = Instant::now();
    loop {
        if channel.stop.load(Ordering::Relaxed) {
            let _ = socket.close(None);
            let _ = socket.flush();
            return Ending::Stopped;
        }
        for frame in channel.outbox.take() {
            if let Err(error) = socket.send(Message::text(frame)) {
                if !is_waiting(&error) {
                    logger::info(LOG, &format!("live channel could not send: {error}"));
                    return Ending::Lost { was_up_for: None };
                }
            }
        }
        if let Some(ending) = read_waiting(socket, channel, &mut last_heard) {
            return ending;
        }
        if let Err(error) = socket.flush() {
            if !is_waiting(&error) {
                logger::info(LOG, &format!("live channel could not send: {error}"));
                return Ending::Lost { was_up_for: None };
            }
        }
        if last_heard.elapsed() > SILENCE_LIMIT {
            logger::info(LOG, "live channel silent; reconnecting");
            return Ending::Lost { was_up_for: None };
        }
        channel.outbox.wait(stream, READ_SLICE);
    }
}

/// Reads every frame that has arrived, until the socket has nothing more; `Some` when the connection ended.
fn read_waiting(socket: &mut Socket, channel: &Channel, last_heard: &mut Instant) -> Option<Ending> {
    loop {
        match socket.read() {
            Ok(Message::Text(text)) => {
                *last_heard = Instant::now();
                handle_frame(&text, channel.notify);
            }
            Ok(Message::Close(frame)) => return Some(closed_by_server(frame.map(|frame| frame.code))),
            Ok(_) => *last_heard = Instant::now(),
            Err(error) if is_waiting(&error) => return None,
            Err(Error::ConnectionClosed | Error::AlreadyClosed) => {
                return Some(Ending::Lost { was_up_for: None });
            }
            Err(error) => {
                logger::info(LOG, &format!("live channel broke: {error}"));
                return Some(Ending::Lost { was_up_for: None });
            }
        }
    }
}

fn is_waiting(error: &Error) -> bool {
    matches!(error, Error::Io(error) if is_idle(error))
}

fn is_idle(error: &std::io::Error) -> bool {
    matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut)
}

fn closed_by_server(code: Option<CloseCode>) -> Ending {
    if code == Some(CloseCode::Policy) {
        logger::warn(
            LOG,
            "live channel closed by the server: token no longer valid",
        );
        return Ending::Revoked;
    }
    logger::info(LOG, &format!("live channel closed by the server: {code:?}"));
    Ending::Lost { was_up_for: None }
}

fn handle_frame(text: &str, notify: &dyn Fn(LiveEvent)) {
    match parse_frame(text) {
        Frame::Poke(head) => notify(LiveEvent::Poke { head }),
        Frame::Presence | Frame::Command => notify(LiveEvent::Frame(text.to_owned())),
        Frame::Failure(code) => {
            logger::debug(LOG, &format!("live: server error frame {code}"));
            notify(LiveEvent::Frame(text.to_owned()));
        }
        Frame::Unknown => logger::debug(LOG, "live: unknown frame ignored"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;
    use std::sync::mpsc;

    #[test]
    fn frames_are_read_by_their_type() {
        assert_eq!(parse_frame(r#"{"t":"poke","head":42}"#), Frame::Poke(42));
        assert_eq!(
            parse_frame(r#"{"t":"presence","device":"x"}"#),
            Frame::Presence
        );
        assert_eq!(parse_frame(r#"{"t":"command","id":"1"}"#), Frame::Command);
        assert_eq!(
            parse_frame(r#"{"t":"error","code":"rate_limited"}"#),
            Frame::Failure("rate_limited".into())
        );
        assert_eq!(parse_frame(r#"{"t":"future"}"#), Frame::Unknown);
        assert_eq!(parse_frame("not json"), Frame::Unknown);
    }

    #[test]
    fn the_address_swaps_the_scheme_and_keeps_the_port() {
        assert_eq!(
            live_url("http://arch:4545/").as_deref(),
            Some("ws://arch:4545/flaccy/v1/live")
        );
        assert_eq!(
            live_url("https://arch.tail1.ts.net").as_deref(),
            Some("wss://arch.tail1.ts.net/flaccy/v1/live")
        );
        assert_eq!(live_url("ftp://arch"), None);
    }

    #[test]
    fn reconnects_double_up_to_a_minute_with_jitter() {
        assert_eq!(backoff(0, 1.0), Duration::from_secs(1));
        assert_eq!(backoff(0, 0.0), Duration::from_millis(500));
        assert_eq!(backoff(3, 1.0), Duration::from_secs(8));
        assert_eq!(backoff(20, 1.0), Duration::from_secs(60));
        assert!(backoff(20, 0.0) >= Duration::from_secs(30));
    }

    #[test]
    fn a_connection_that_held_resets_the_count_and_one_that_did_not_adds_to_it() {
        assert_eq!(next_attempt(4, Some(Duration::from_secs(120))), 0);
        assert_eq!(next_attempt(4, Some(Duration::from_secs(2))), 5);
        assert_eq!(next_attempt(0, None), 1);
    }

    fn serve_one(frames: Vec<&'static str>) -> (String, mpsc::Receiver<String>) {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let address = listener.local_addr().expect("address");
        let (headers, seen) = mpsc::channel();
        std::thread::spawn(move || {
            let Ok((stream, _)) = listener.accept() else {
                return;
            };
            let callback =
                |request: &tungstenite::handshake::server::Request,
                 response: tungstenite::handshake::server::Response| {
                    let auth = request
                        .headers()
                        .get("Authorization")
                        .and_then(|value| value.to_str().ok())
                        .unwrap_or_default()
                        .to_owned();
                    let origin = request.headers().contains_key("Origin");
                    let _ = headers.send(format!("{auth}|origin={origin}"));
                    Ok(response)
                };
            let Ok(mut socket) = tungstenite::accept_hdr(stream, callback) else {
                return;
            };
            for frame in frames {
                let _ = socket.send(Message::text(frame));
            }
            while socket.read().is_ok() {}
        });
        (format!("http://{address}"), seen)
    }

    fn collect(base: &str, token: &str, wanted: usize) -> Vec<LiveEvent> {
        let (events, inbox) = mpsc::channel();
        let live = Live::start(base, token, None, move |event| {
            let _ = events.send(event);
        })
        .expect("thread");
        let mut seen = Vec::new();
        while seen.len() < wanted {
            match inbox.recv_timeout(Duration::from_secs(5)) {
                Ok(event) => seen.push(event),
                Err(_) => break,
            }
        }
        drop(live);
        seen
    }

    #[test]
    fn the_token_goes_in_the_upgrade_and_pokes_come_out() {
        let (base, headers) = serve_one(vec![
            r#"{"t":"presence","state":"playing"}"#,
            r#"{"t":"poke","head":7}"#,
        ]);
        let seen = collect(&base, "tok-123", 3);
        assert_eq!(
            seen,
            vec![
                LiveEvent::Up,
                LiveEvent::Frame(r#"{"t":"presence","state":"playing"}"#.into()),
                LiveEvent::Poke { head: 7 }
            ]
        );
        assert_eq!(
            headers
                .recv_timeout(Duration::from_secs(1))
                .expect("headers"),
            "Bearer tok-123|origin=false"
        );
    }

    #[test]
    fn a_queued_frame_leaves_at_once_even_from_an_idle_channel() {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let address = listener.local_addr().expect("address");
        let (heard, frames) = mpsc::channel();
        std::thread::spawn(move || {
            let Ok((stream, _)) = listener.accept() else {
                return;
            };
            let Ok(mut socket) = tungstenite::accept(stream) else {
                return;
            };
            while let Ok(message) = socket.read() {
                if let Message::Text(text) = message {
                    let _ = heard.send((text.to_string(), Instant::now()));
                }
            }
        });
        let (events, inbox) = mpsc::channel();
        let outbox = LiveOutbox::new();
        let live = Live::start_with(&format!("http://{address}"), "tok", None, Arc::clone(&outbox), move |event| {
            let _ = events.send(event);
        })
        .expect("thread");
        assert_eq!(inbox.recv_timeout(Duration::from_secs(5)), Ok(LiveEvent::Up));
        let mut slowest = Duration::ZERO;
        for round in 0..6 {
            std::thread::sleep(Duration::from_millis(170 + 130 * round));
            let queued = Instant::now();
            outbox.send(format!(r#"{{"t":"presence","round":{round}}}"#));
            let (text, at) = frames.recv_timeout(Duration::from_secs(3)).expect("the server hears the frame");
            assert_eq!(text, format!(r#"{{"t":"presence","round":{round}}}"#));
            slowest = slowest.max(at.duration_since(queued));
        }
        drop(live);
        assert!(slowest < Duration::from_millis(50), "the slowest frame took {slowest:?}");
    }

    #[test]
    fn a_policy_close_means_the_token_is_revoked() {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let address = listener.local_addr().expect("address");
        std::thread::spawn(move || {
            let Ok((stream, _)) = listener.accept() else {
                return;
            };
            let Ok(mut socket) = tungstenite::accept(stream) else {
                return;
            };
            let frame = tungstenite::protocol::CloseFrame {
                code: CloseCode::Policy,
                reason: "revoked".into(),
            };
            let _ = socket.close(Some(frame));
            while socket.read().is_ok() {}
        });
        let seen = collect(&format!("http://{address}"), "gone", 2);
        assert_eq!(seen, vec![LiveEvent::Up, LiveEvent::Revoked]);
    }

    #[test]
    fn an_upgrade_answered_401_is_revoked_without_opening() {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let address = listener.local_addr().expect("address");
        std::thread::spawn(move || {
            use std::io::{Read, Write};
            let Ok((mut stream, _)) = listener.accept() else {
                return;
            };
            let mut buffer = [0u8; 2048];
            let _ = stream.read(&mut buffer);
            let _ = stream.write_all(
                b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            );
        });
        let seen = collect(&format!("http://{address}"), "bad", 1);
        assert_eq!(seen, vec![LiveEvent::Revoked]);
    }
}
