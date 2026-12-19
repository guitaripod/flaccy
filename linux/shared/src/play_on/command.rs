//! The commands one device sends another, and the answer to a `load`.

use serde_json::{json, Value};

use super::presence::{Context, Repeat};
use super::song::{songs_from, songs_value, Song};

/// The prefix of every Play On command name.
pub const PREFIX: &str = "playon.";

/// Where `enqueue` puts its songs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    /// Right after the current song.
    Next,
    /// At the end of the queue.
    Last,
}

/// A new queue for the device, or the first part of one when the music moves.
#[derive(Clone, Debug, PartialEq)]
pub struct Load {
    /// The sender's id for this move, which `extend` and `ack` repeat.
    pub transfer: String,
    /// The songs in the order they play.
    pub songs: Vec<Song>,
    /// The entry to start.
    pub index: i64,
    /// Where in it.
    pub position_ms: i64,
    /// Whether to play, or load paused.
    pub play: bool,
    /// Shuffle, as the sender had it; the songs are already in their played order.
    pub shuffle: bool,
    /// Repeat, as the sender had it.
    pub repeat: Repeat,
    /// Where the queue came from.
    pub context: Option<Context>,
    /// Whether `extend` frames follow.
    pub more: bool,
}

/// The sleep timer asked for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SleepRequest {
    /// Stop after this many minutes.
    Minutes(i64),
    /// Stop when the song ends.
    EndOfSong,
    /// No timer.
    Cancel,
}

/// The answer to a `load`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Ack {
    /// The `transfer` of the `load` it answers.
    pub transfer: String,
    /// Whether the device took the music.
    pub ok: bool,
    /// Why not: `none`, `busy` or `failed`.
    pub reason: Option<String>,
    /// How many songs it did not have and skipped.
    pub missing: i64,
}

/// One Play On command.
#[derive(Clone, Debug, PartialEq)]
pub enum Command {
    /// Say your presence now.
    Refresh,
    /// Play.
    Play,
    /// Pause.
    Pause,
    /// Next song.
    Next,
    /// Previous song, or the start of this one.
    Previous,
    /// Move to a place in the song.
    Seek {
        /// Milliseconds from the start.
        ms: i64,
    },
    /// Move by an amount.
    Skip {
        /// Milliseconds, back when negative.
        ms: i64,
    },
    /// Set the player's own level.
    Volume {
        /// From 0 to 1.
        value: f64,
    },
    /// Turn shuffle on or off.
    Shuffle {
        /// On.
        on: bool,
    },
    /// Set repeat.
    Repeat {
        /// The mode.
        mode: Repeat,
    },
    /// Play queue entry `index`.
    Jump {
        /// The entry.
        index: i64,
        /// The queue the sender saw.
        queue_id: String,
    },
    /// Remove queue entry `index`.
    Remove {
        /// The entry.
        index: i64,
        /// The queue the sender saw.
        queue_id: String,
    },
    /// Move a queue entry.
    Move {
        /// From this place.
        from: i64,
        /// To this one.
        to: i64,
        /// The queue the sender saw.
        queue_id: String,
    },
    /// Clear what plays after the current song.
    ClearUpNext,
    /// Add songs to the queue.
    Enqueue {
        /// The songs.
        songs: Vec<Song>,
        /// Where.
        place: Place,
    },
    /// Replace the queue.
    Load(Load),
    /// The rest of a moved queue.
    Extend {
        /// The `load` it continues.
        transfer: String,
        /// The songs to append.
        songs: Vec<Song>,
        /// Whether more follow.
        more: bool,
    },
    /// Move your music to device `to`.
    Handoff {
        /// The device.
        to: String,
    },
    /// The sleep timer.
    Sleep(SleepRequest),
    /// The answer to a `load`.
    Ack(Ack),
}

impl Command {
    /// The command's name on the wire.
    pub fn name(&self) -> &'static str {
        match self {
            Command::Refresh => "playon.refresh",
            Command::Play => "playon.play",
            Command::Pause => "playon.pause",
            Command::Next => "playon.next",
            Command::Previous => "playon.previous",
            Command::Seek { .. } => "playon.seek",
            Command::Skip { .. } => "playon.skip",
            Command::Volume { .. } => "playon.volume",
            Command::Shuffle { .. } => "playon.shuffle",
            Command::Repeat { .. } => "playon.repeat",
            Command::Jump { .. } => "playon.jump",
            Command::Remove { .. } => "playon.remove",
            Command::Move { .. } => "playon.move",
            Command::ClearUpNext => "playon.clearUpNext",
            Command::Enqueue { .. } => "playon.enqueue",
            Command::Load(_) => "playon.load",
            Command::Extend { .. } => "playon.extend",
            Command::Handoff { .. } => "playon.handoff",
            Command::Sleep(_) => "playon.sleep",
            Command::Ack(_) => "playon.ack",
        }
    }

    /// The command's arguments on the wire.
    pub fn args(&self) -> Value {
        match self {
            Command::Refresh
            | Command::Play
            | Command::Pause
            | Command::Next
            | Command::Previous
            | Command::ClearUpNext => json!({}),
            Command::Seek { ms } | Command::Skip { ms } => json!({ "ms": ms }),
            Command::Volume { value } => json!({ "value": (value.clamp(0.0, 1.0) * 1000.0).round() / 1000.0 }),
            Command::Shuffle { on } => json!({ "on": on }),
            Command::Repeat { mode } => json!({ "mode": mode.word() }),
            Command::Jump { index, queue_id } | Command::Remove { index, queue_id } => {
                json!({ "index": index, "queueId": queue_id })
            }
            Command::Move { from, to, queue_id } => json!({ "from": from, "to": to, "queueId": queue_id }),
            Command::Enqueue { songs, place } => json!({
                "refs": songs_value(songs),
                "place": match place { Place::Next => "next", Place::Last => "last" },
            }),
            Command::Load(load) => json!({
                "transfer": load.transfer,
                "refs": songs_value(&load.songs),
                "index": load.index,
                "positionMs": load.position_ms,
                "play": load.play,
                "shuffle": load.shuffle,
                "repeat": load.repeat.word(),
                "context": load.context.as_ref().map(Context::to_value).unwrap_or(Value::Null),
                "more": load.more,
            }),
            Command::Extend { transfer, songs, more } => {
                json!({ "transfer": transfer, "refs": songs_value(songs), "more": more })
            }
            Command::Handoff { to } => json!({ "to": to }),
            Command::Sleep(SleepRequest::Minutes(minutes)) => json!({ "minutes": minutes }),
            Command::Sleep(SleepRequest::EndOfSong) => json!({ "endOfSong": true }),
            Command::Sleep(SleepRequest::Cancel) => json!({ "cancel": true }),
            Command::Ack(ack) => json!({
                "transfer": ack.transfer,
                "ok": ack.ok,
                "reason": ack.reason.clone().map(Value::String).unwrap_or(Value::Null),
                "missing": ack.missing,
            }),
        }
    }

    /// Reads a command by its name and arguments; `None` for a name this client does not know or arguments that do not fit it.
    pub fn parse(name: &str, args: &Value) -> Option<Command> {
        let int = |key: &str| args[key].as_i64();
        let text = |key: &str| args[key].as_str().filter(|text| !text.is_empty()).map(str::to_owned);
        let flag = |key: &str| args[key].as_bool();
        Some(match name {
            "playon.refresh" => Command::Refresh,
            "playon.play" => Command::Play,
            "playon.pause" => Command::Pause,
            "playon.next" => Command::Next,
            "playon.previous" => Command::Previous,
            "playon.clearUpNext" => Command::ClearUpNext,
            "playon.seek" => Command::Seek { ms: int("ms")?.max(0) },
            "playon.skip" => Command::Skip { ms: int("ms")? },
            "playon.volume" => Command::Volume { value: args["value"].as_f64()?.clamp(0.0, 1.0) },
            "playon.shuffle" => Command::Shuffle { on: flag("on")? },
            "playon.repeat" => Command::Repeat { mode: Repeat::from_word(args["mode"].as_str()?)? },
            "playon.jump" => Command::Jump { index: int("index")?.max(0), queue_id: text("queueId")? },
            "playon.remove" => Command::Remove { index: int("index")?.max(0), queue_id: text("queueId")? },
            "playon.move" => Command::Move {
                from: int("from")?.max(0),
                to: int("to")?.max(0),
                queue_id: text("queueId")?,
            },
            "playon.enqueue" => Command::Enqueue {
                songs: non_empty(songs_from(&args["refs"]))?,
                place: match args["place"].as_str()? {
                    "next" => Place::Next,
                    "last" => Place::Last,
                    _ => return None,
                },
            },
            "playon.load" => Command::Load(Load {
                transfer: text("transfer")?,
                songs: non_empty(songs_from(&args["refs"]))?,
                index: int("index").unwrap_or(0).max(0),
                position_ms: int("positionMs").unwrap_or(0).max(0),
                play: flag("play").unwrap_or(true),
                shuffle: flag("shuffle").unwrap_or(false),
                repeat: args["repeat"].as_str().and_then(Repeat::from_word).unwrap_or_default(),
                context: Context::from_value(&args["context"]),
                more: flag("more").unwrap_or(false),
            }),
            "playon.extend" => Command::Extend {
                transfer: text("transfer")?,
                songs: songs_from(&args["refs"]),
                more: flag("more").unwrap_or(false),
            },
            "playon.handoff" => Command::Handoff { to: text("to")? },
            "playon.sleep" => Command::Sleep(if flag("cancel") == Some(true) {
                SleepRequest::Cancel
            } else if flag("endOfSong") == Some(true) {
                SleepRequest::EndOfSong
            } else {
                SleepRequest::Minutes(int("minutes").filter(|minutes| *minutes > 0)?)
            }),
            "playon.ack" => Command::Ack(Ack {
                transfer: text("transfer")?,
                ok: flag("ok")?,
                reason: text("reason"),
                missing: int("missing").unwrap_or(0).max(0),
            }),
            _ => return None,
        })
    }

    /// The command frame that sends this command to device `to`.
    pub fn frame(&self, to: &str) -> Value {
        json!({ "t": "command", "to": to, "name": self.name(), "args": self.args() })
    }

    /// Whether the command changes what the device plays, as opposed to asking it something or answering.
    pub fn is_control(&self) -> bool {
        !matches!(self, Command::Refresh | Command::Ack(_))
    }
}

fn non_empty(songs: Vec<Song>) -> Option<Vec<Song>> {
    (!songs.is_empty()).then_some(songs)
}

/// A command another device sent this one.
#[derive(Clone, Debug, PartialEq)]
pub struct Received {
    /// The server's id for it.
    pub id: String,
    /// The device that sent it.
    pub from: String,
    /// When the server relayed it, in its Unix milliseconds.
    pub sent_at: i64,
    /// The command.
    pub command: Command,
}

impl Received {
    /// Reads a command frame; `None` when it is not a Play On command this client knows.
    pub fn from_frame(frame: &Value) -> Option<Received> {
        if frame["t"].as_str() != Some("command") {
            return None;
        }
        let name = frame["name"].as_str()?;
        if !name.starts_with(PREFIX) {
            return None;
        }
        Some(Received {
            id: frame["id"].as_str().unwrap_or_default().to_owned(),
            from: frame["from"].as_str().filter(|from| !from.is_empty())?.to_owned(),
            sent_at: frame["sentAt"].as_i64().unwrap_or(0),
            command: Command::parse(name, &frame["args"])?,
        })
    }
}
