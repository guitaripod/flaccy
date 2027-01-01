//! Play On (`docs/server/PROTOCOL.md` section 9.1): what one device says about what it plays, the commands another device sends
//! it, how a queue is cut into frames when the music moves, and the roster of the person's devices with where each one is in its
//! song. Mirrors FlaccyCore `PlayOn`; both halves replay `Tests/FlaccyCoreTests/Fixtures/play-on-golden.json`, which this crate
//! writes.

pub mod board;
pub mod command;
#[cfg(test)]
mod golden;
pub mod offer;
mod playback;
pub mod presence;
pub mod roster;
pub mod song;
pub mod volume_glide;
pub mod window;

pub use board::{Board, Lead};
pub use command::{Ack, Command, Load, Place, Received, SleepRequest};
pub use offer::Offer;
pub use presence::{Context, Kind, Now, Presence, Repeat, Sleep, State};
pub use roster::{Clock, Device, Roster};
pub use song::Song;
