//! Every sentence the Play On engine says, the same words as the Apple clients.

/// The name of a device that gave none.
pub const ANOTHER_DEVICE: &str = "Another Device";

pub fn lost_touch(name: &str) -> String {
    format!("Lost touch with {name}. This device plays its own music again.")
}

pub fn went_offline(name: &str) -> String {
    format!("{name} went offline. This device plays its own music again.")
}

pub fn now_playing_on(name: &str) -> String {
    format!("Now playing on {name}.")
}

pub fn now_playing_here(from: &str) -> String {
    format!("Now playing here, from {from}.")
}

pub fn left_out(missing: i64, name: &str) -> String {
    if missing == 1 {
        format!("1 song isn't on {name}, so it was left out.")
    } else {
        format!("{missing} songs aren't on {name}, so they were left out.")
    }
}

pub fn did_not_move(name: &str) -> String {
    format!("{name} didn't move the music.")
}

/// Why music did not move.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// The other device has none of the songs.
    None,
    /// The other device cannot play now.
    Busy,
    /// The other device tried and failed.
    Failed,
    /// No answer came in time.
    NoAnswer,
    /// The other device is not online.
    Offline,
}

impl Refusal {
    /// The refusal an `ack` names.
    pub fn from_reason(reason: Option<&str>) -> Refusal {
        match reason {
            Some("none") => Refusal::None,
            Some("busy") => Refusal::Busy,
            _ => Refusal::Failed,
        }
    }

    pub fn sentence(self, name: &str) -> String {
        match self {
            Refusal::None => format!("{name} doesn't have these songs."),
            Refusal::Busy => format!("{name} can't play right now."),
            Refusal::Failed => format!("{name} couldn't start the music."),
            Refusal::NoAnswer => format!("{name} didn't answer."),
            Refusal::Offline => format!("{name} is offline."),
        }
    }
}

/// Added when the music this device tried to move keeps playing here.
pub const STAYS_HERE: &str = "The music stays here.";
