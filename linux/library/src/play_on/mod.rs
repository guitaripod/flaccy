//! Play On for the Linux client (`docs/server/PROTOCOL.md` section 9.1): the person's other devices and what each one plays,
//! this computer's own presence, the commands other devices send it, moving the music from one device to another, and the
//! device this one controls. The rules are `flaccy_shared::play_on`; the [`Engine`] here holds the state and the timers without
//! doing any input or output, and [`worker::spawn`] runs it on a thread of its own beside the live channel. Mirrors
//! `PlayOnService` and its extensions on the Apple clients.

mod copy;
mod engine;
mod held;
mod local;
mod moves;
mod outbox;
mod publisher;
mod remote;
pub mod songs;
pub mod worker;

#[cfg(test)]
mod tests;

pub use engine::{Adoption, Clock, Effect, Engine, Notice, NoticeStyle, Shelf};
pub use local::{Local, LocalSleep};
pub use remote::{DeviceView, RemoteView, View};
pub use worker::{Input, Named, Output, PlayOnHandle};
