//! Runs the Play On [`Engine`] on a thread of its own with its own handle on the library, so naming and finding songs never
//! stalls the interface: the live channel and the interface hand it [`Input`]s, frames leave through the channel's
//! [`LiveOutbox`], and everything else comes back to the interface as [`Output`]s.

use super::engine::{Clock, Effect, Engine, LOG};
use super::local::Local;
use super::remote::View;
use super::songs::DbShelf;
use crate::db::Db;
use crate::library::Track;
use crate::logger;
use crate::server_sync::live::LiveOutbox;
use flaccy_shared::play_on::{Command, Context, Kind, Place};
use std::path::PathBuf;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError};
use std::sync::Arc;
use std::time::Duration;

/// A device of the person as the server lists it.
#[derive(Clone, Debug)]
pub struct Named {
    pub id: String,
    pub name: String,
    pub platform: String,
    /// True for this computer.
    pub current: bool,
}

/// What the engine's thread is told.
#[derive(Clone, Debug)]
pub enum Input {
    /// This computer is enrolled with a server as `me`, and calls itself `name` until the server says otherwise.
    Enrolled { me: String, name: String },
    /// This computer left its server.
    Unenrolled,
    /// The live channel opened.
    Opened,
    /// The live channel closed.
    Closed,
    /// A presence, command or error frame from the live channel.
    Frame(String),
    /// This computer's player changed.
    Local(Local),
    /// The names the server keeps for the person's devices.
    Names(Vec<Named>),
    /// The person chose a device in the list, `None` for this computer.
    SendTo(Option<String>),
    /// The person took control of a device without moving anything.
    Control(Option<String>),
    /// The person asked a device to move its music here.
    BringHere(String),
    /// The person put away the offer to take over a device's music.
    DeclineOffer(String),
    /// A control for the device this one controls.
    Ask(Command),
    /// A scrub of the device this one controls came to rest here.
    SeekRemote(i64),
    /// The level of the device this one controls.
    RemoteVolume(f64),
    /// Music the person chose, for the device this one controls.
    PlayElsewhere { tracks: Vec<Track>, index: usize, offset_ms: i64, context: Option<Context> },
    /// Songs the person queued, for the device this one controls.
    QueueElsewhere { tracks: Vec<Track>, place: Place },
    /// The player took the queue of move `transfer` as the queue named by `Ok`, or could not for the reason in `Err`.
    Adopted { transfer: String, result: Result<String, String> },
}

/// What the engine's thread tells the interface.
#[derive(Clone, Debug)]
pub enum Output {
    /// Work for the player or the interface.
    Effect(Effect),
    /// What the lists and the transport show changed.
    View(Box<View>),
}

/// The way into a running engine.
#[derive(Clone)]
pub struct PlayOnHandle {
    inputs: mpsc::Sender<Input>,
    outbox: Arc<LiveOutbox>,
}

impl PlayOnHandle {
    /// Hands the engine an input; false once its thread has ended.
    pub fn send(&self, input: Input) -> bool {
        self.inputs.send(input).is_ok()
    }

    /// The outbox the live channel sends Play On's frames from.
    pub fn outbox(&self) -> Arc<LiveOutbox> {
        Arc::clone(&self.outbox)
    }
}

/// Starts the engine for a device of `kind` over the library at `db_path`, reporting to `host` from its thread. `None` when
/// the thread could not start.
pub fn spawn(db_path: PathBuf, kind: Kind, host: impl Fn(Output) + Send + 'static) -> Option<PlayOnHandle> {
    spawn_with(db_path, kind, Arc::new(crate::db::now_ms), host)
}

/// The same with the time read from `clock`.
pub fn spawn_with(db_path: PathBuf, kind: Kind, clock: Clock, host: impl Fn(Output) + Send + 'static) -> Option<PlayOnHandle> {
    let (inputs, inbox) = mpsc::channel();
    let outbox = LiveOutbox::new();
    let sending = Arc::clone(&outbox);
    std::thread::Builder::new()
        .name("flaccy-play-on".into())
        .spawn(move || {
            let db = match Db::open(&db_path) {
                Ok(db) => db,
                Err(error) => {
                    logger::error(LOG, &format!("cannot open the library: {error}"));
                    return;
                }
            };
            let mut shelf = DbShelf { db };
            let mut engine = Engine::new(kind, Arc::clone(&clock));
            run(&mut engine, &mut shelf, &inbox, &sending, &clock, &host);
        })
        .ok()?;
    Some(PlayOnHandle { inputs, outbox })
}

fn run(
    engine: &mut Engine,
    shelf: &mut DbShelf,
    inbox: &Receiver<Input>,
    outbox: &LiveOutbox,
    clock: &Clock,
    host: &dyn Fn(Output),
) {
    loop {
        let first = match engine.next_deadline() {
            Some(at) => match inbox.recv_timeout(Duration::from_millis((at - clock()).max(0) as u64)) {
                Ok(input) => Some(input),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => return,
            },
            None => match inbox.recv() {
                Ok(input) => Some(input),
                Err(_) => return,
            },
        };
        if let Some(input) = first {
            handle(engine, shelf, input);
            while let Ok(more) = inbox.try_recv() {
                handle(engine, shelf, more);
            }
        }
        engine.tick(shelf);
        for effect in engine.take_effects() {
            match effect {
                Effect::Send(frame) => outbox.send(frame),
                other => host(Output::Effect(other)),
            }
        }
        if engine.take_changed() {
            host(Output::View(Box::new(engine.view())));
        }
    }
}

fn handle(engine: &mut Engine, shelf: &mut DbShelf, input: Input) {
    match input {
        Input::Enrolled { me, name } => engine.enrolled(&me, &name),
        Input::Unenrolled => engine.unenrolled(),
        Input::Opened => engine.opened(),
        Input::Closed => engine.closed(),
        Input::Frame(text) => engine.frame(&text, shelf),
        Input::Local(local) => engine.local(local),
        Input::Names(devices) => {
            engine.names(devices.into_iter().map(|device| (device.id, device.name, device.platform, device.current)).collect())
        }
        Input::SendTo(device) => engine.send_to(device.as_deref(), shelf),
        Input::Control(device) => engine.control(device.as_deref()),
        Input::BringHere(device) => engine.bring_here(&device),
        Input::DeclineOffer(device) => engine.decline_offer(&device),
        Input::Ask(command) => engine.ask(command),
        Input::SeekRemote(ms) => engine.seek_remote(ms),
        Input::RemoteVolume(level) => engine.set_remote_volume(level),
        Input::PlayElsewhere { tracks, index, offset_ms, context } => {
            engine.play_elsewhere(tracks, index, offset_ms, context, shelf)
        }
        Input::QueueElsewhere { tracks, place } => engine.queue_elsewhere(tracks, place, shelf),
        Input::Adopted { transfer, result } => engine.adopted(&transfer, result),
    }
}
