//! What a device says about itself on the live channel: its state, its song and where it is in it, and the `now` object with
//! everything a controller shows.

use serde_json::{json, Value};

use super::song::Song;

/// The version of `now` this client writes.
pub const NOW_VERSION: u32 = 1;
/// How many upcoming songs `now` carries at most.
pub const NEXT_LIMIT: usize = 20;
/// The largest `now` the server relays.
pub const NOW_LIMIT_BYTES: usize = 16 * 1024;
/// How often a playing device repeats its presence when nothing changed.
pub const HEARTBEAT_MS: i64 = 30_000;

/// What a device is doing.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum State {
    /// Playing a song.
    Playing,
    /// A song is loaded and paused.
    Paused,
    /// Nothing is loaded.
    Idle,
    /// The device's channel closed.
    Offline,
}

impl State {
    /// Reads the word a presence frame carries; a word this client does not know means the device is there but quiet.
    pub fn from_word(word: &str) -> State {
        match word {
            "playing" => State::Playing,
            "paused" => State::Paused,
            "offline" => State::Offline,
            _ => State::Idle,
        }
    }

    /// The word a presence frame carries.
    pub fn word(self) -> &'static str {
        match self {
            State::Playing => "playing",
            State::Paused => "paused",
            State::Idle => "idle",
            State::Offline => "offline",
        }
    }
}

/// What sort of device it is, for its icon and its name when it has none.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Kind {
    /// An iPhone.
    Iphone,
    /// An iPad.
    Ipad,
    /// A Mac.
    Mac,
    /// An Apple TV.
    Tv,
    /// A Linux computer.
    Linux,
    /// Anything else.
    Other,
}

impl Kind {
    /// Reads the word `now.kind` carries.
    pub fn from_word(word: &str) -> Kind {
        match word {
            "iphone" => Kind::Iphone,
            "ipad" => Kind::Ipad,
            "mac" => Kind::Mac,
            "tv" => Kind::Tv,
            "linux" => Kind::Linux,
            _ => Kind::Other,
        }
    }

    /// The word `now.kind` carries.
    pub fn word(self) -> &'static str {
        match self {
            Kind::Iphone => "iphone",
            Kind::Ipad => "ipad",
            Kind::Mac => "mac",
            Kind::Tv => "tv",
            Kind::Linux => "linux",
            Kind::Other => "other",
        }
    }
}

/// How the queue repeats.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Default)]
pub enum Repeat {
    /// It stops at the end.
    #[default]
    Off,
    /// It starts again from the top.
    All,
    /// The song plays again.
    One,
}

impl Repeat {
    /// Reads the word `now.repeat` and `playon.repeat` carry.
    pub fn from_word(word: &str) -> Option<Repeat> {
        match word {
            "off" => Some(Repeat::Off),
            "all" => Some(Repeat::All),
            "one" => Some(Repeat::One),
            _ => None,
        }
    }

    /// The word for it.
    pub fn word(self) -> &'static str {
        match self {
            Repeat::Off => "off",
            Repeat::All => "all",
            Repeat::One => "one",
        }
    }
}

/// Where the queue came from, as "Playing from" names it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Context {
    /// `album`, `artist`, `playlist`, `genre`, `station`, `search` or `songs`.
    pub kind: String,
    /// The album, artist, playlist or genre named.
    pub title: String,
}

impl Context {
    /// Reads a context; any object is one, its fields empty when missing.
    pub fn from_value(value: &Value) -> Option<Context> {
        value.as_object()?;
        let text = |key: &str| value[key].as_str().unwrap_or_default().to_owned();
        Some(Context { kind: text("kind"), title: text("title") })
    }

    /// The context as JSON.
    pub fn to_value(&self) -> Value {
        json!({ "kind": self.kind, "title": self.title })
    }
}

/// The device's sleep timer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sleep {
    /// It stops at this moment, in Unix milliseconds of the server's clock.
    EndsAt(i64),
    /// It stops when the song ends.
    EndOfSong,
}

impl Sleep {
    fn from_value(value: &Value) -> Option<Sleep> {
        if value["endOfSong"].as_bool() == Some(true) {
            return Some(Sleep::EndOfSong);
        }
        value["endsAtMs"].as_i64().map(Sleep::EndsAt)
    }

    fn to_value(self) -> Value {
        match self {
            Sleep::EndsAt(at) => json!({ "endsAtMs": at }),
            Sleep::EndOfSong => json!({ "endOfSong": true }),
        }
    }
}

/// Everything a controller shows about a device besides its song and position.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct Now {
    /// The device's name, as the person named it.
    pub name: String,
    /// What sort of device it is.
    pub kind: Option<Kind>,
    /// The length of the current song.
    pub duration_ms: i64,
    /// The player's own level from 0 to 1, when the device lets another set it.
    pub volume: Option<f64>,
    /// Whether shuffle is on.
    pub shuffle: bool,
    /// How the queue repeats.
    pub repeat: Repeat,
    /// Names the queue; a new one means the queue was replaced.
    pub queue_id: String,
    /// The edits to the queue since it was replaced.
    pub rev: i64,
    /// The current song's place in the queue.
    pub index: i64,
    /// The queue's length.
    pub count: i64,
    /// The songs after the current one, at most `NEXT_LIMIT`.
    pub next: Vec<Song>,
    /// Where the queue came from.
    pub context: Option<Context>,
    /// The file's format as the player shows it, such as "FLAC · 24/96".
    pub format: Option<String>,
    /// The sleep timer.
    pub sleep: Option<Sleep>,
    /// What the device accepts besides the transport: `volume`, `queue`, `sleep`.
    pub caps: Vec<String>,
}

impl Now {
    /// Reads `now`; anything missing takes its default and words this client does not know are ignored.
    pub fn from_value(value: &Value) -> Option<Now> {
        let object = value.as_object()?;
        let text = |key: &str| object.get(key).and_then(Value::as_str).map(str::to_owned);
        Some(Now {
            name: text("name").unwrap_or_default(),
            kind: text("kind").map(|word| Kind::from_word(&word)),
            duration_ms: object.get("durationMs").and_then(Value::as_i64).unwrap_or(0).max(0),
            volume: object.get("volume").and_then(Value::as_f64).map(|level| level.clamp(0.0, 1.0)),
            shuffle: object.get("shuffle").and_then(Value::as_bool).unwrap_or(false),
            repeat: text("repeat").and_then(|word| Repeat::from_word(&word)).unwrap_or_default(),
            queue_id: text("queueId").unwrap_or_default(),
            rev: object.get("rev").and_then(Value::as_i64).unwrap_or(0),
            index: object.get("index").and_then(Value::as_i64).unwrap_or(0).max(0),
            count: object.get("count").and_then(Value::as_i64).unwrap_or(0).max(0),
            next: object.get("next").map(super::song::songs_from).unwrap_or_default(),
            context: object.get("context").and_then(Context::from_value),
            format: text("format").filter(|format| !format.is_empty()),
            sleep: object.get("sleep").and_then(Sleep::from_value),
            caps: object
                .get("caps")
                .and_then(Value::as_array)
                .map(|caps| caps.iter().filter_map(Value::as_str).map(str::to_owned).collect())
                .unwrap_or_default(),
        })
    }

    /// `now` as JSON, with keys in a fixed order.
    pub fn to_value(&self) -> Value {
        let mut object = serde_json::Map::new();
        object.insert("v".into(), json!(NOW_VERSION));
        object.insert("name".into(), json!(self.name));
        object.insert("kind".into(), json!(self.kind.unwrap_or(Kind::Other).word()));
        object.insert("durationMs".into(), json!(self.duration_ms));
        if let Some(volume) = self.volume {
            object.insert("volume".into(), json!((volume.clamp(0.0, 1.0) * 1000.0).round() / 1000.0));
        }
        object.insert("shuffle".into(), json!(self.shuffle));
        object.insert("repeat".into(), json!(self.repeat.word()));
        object.insert("queueId".into(), json!(self.queue_id));
        object.insert("rev".into(), json!(self.rev));
        object.insert("index".into(), json!(self.index));
        object.insert("count".into(), json!(self.count));
        object.insert("next".into(), super::song::songs_value(&self.next));
        if let Some(context) = &self.context {
            object.insert("context".into(), context.to_value());
        }
        if let Some(format) = &self.format {
            object.insert("format".into(), json!(format));
        }
        object.insert("sleep".into(), self.sleep.map(Sleep::to_value).unwrap_or(Value::Null));
        object.insert("caps".into(), json!(self.caps));
        Value::Object(object)
    }

    /// Whether the device lets another device do `cap`.
    pub fn can(&self, cap: &str) -> bool {
        self.caps.iter().any(|known| known == cap)
    }

    /// `now` cut to fit what the server relays: at most `NEXT_LIMIT` songs after the current one, and fewer, dropped from the
    /// end, until its weight is within `NOW_LIMIT_BYTES` less a kilobyte for the frame around it.
    pub fn fitted(&self) -> Now {
        let mut fitted = self.clone();
        fitted.next.truncate(NEXT_LIMIT);
        while !fitted.next.is_empty() && fitted.weight() > NOW_LIMIT_BYTES - 1024 {
            fitted.next.pop();
        }
        fitted
    }

    /// What `now` costs, counted like `Song::weight`: 512 for its keys, numbers and punctuation, its texts, and its songs.
    pub fn weight(&self) -> usize {
        let texts = [
            Some(self.name.as_str()),
            Some(self.queue_id.as_str()),
            self.format.as_deref(),
            self.context.as_ref().map(|context| context.kind.as_str()),
            self.context.as_ref().map(|context| context.title.as_str()),
        ];
        512 + texts.into_iter().flatten().map(super::song::text_weight).sum::<usize>()
            + self.caps.iter().map(|cap| cap.len() + 3).sum::<usize>()
            + self.next.iter().map(|song| song.weight() + 1).sum::<usize>()
    }
}

/// One device's presence as the server relayed it.
#[derive(Clone, Debug, PartialEq)]
pub struct Presence {
    /// The device's id.
    pub device: String,
    /// What it is doing.
    pub state: State,
    /// The song loaded, if any.
    pub song: Option<Song>,
    /// Where it was in the song when it said so.
    pub position_ms: i64,
    /// When the server relayed it, in the server's Unix milliseconds.
    pub at: i64,
    /// The rest, from a server that relays it.
    pub now: Option<Now>,
}

impl Presence {
    /// Reads a presence frame; `None` when it is not one or names no device.
    pub fn from_frame(frame: &Value) -> Option<Presence> {
        if frame["t"].as_str() != Some("presence") {
            return None;
        }
        let device = frame["device"].as_str().filter(|device| !device.is_empty())?.to_owned();
        Some(Presence {
            device,
            state: State::from_word(frame["state"].as_str().unwrap_or_default()),
            song: Song::from_value(&frame["ref"]),
            position_ms: frame["positionMs"].as_i64().unwrap_or(0).max(0),
            at: frame["at"].as_i64().unwrap_or(0),
            now: frame.get("now").and_then(Now::from_value),
        })
    }
}

/// The presence frame this device sends, with `now` fitted to what the server relays.
pub fn presence_frame(state: State, song: Option<&Song>, position_ms: i64, now: &Now) -> Value {
    json!({
        "t": "presence",
        "state": state.word(),
        "ref": song.map(Song::to_value).unwrap_or(Value::Null),
        "positionMs": position_ms.max(0),
        "now": now.fitted().to_value(),
    })
}
