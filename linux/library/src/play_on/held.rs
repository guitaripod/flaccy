//! What this device asked the device it controls to change, shown at once and kept until a presence sent after the asking
//! confirms or replaces it, or until it is too old to trust. Mirrors `PlayOnHeld`.

use flaccy_shared::play_on::{Repeat, Sleep, Song, State};

/// How long an asked-for value is shown without the other device confirming it.
pub(super) const LIFETIME_MS: i64 = 2_500;

#[derive(Clone, Debug)]
pub(super) struct Value<T> {
    pub value: T,
    /// The server's time when it was asked for.
    pub asked_at: i64,
    /// This device's time when it stops being shown.
    pub expires: i64,
}

impl<T> Value<T> {
    pub fn new(value: T, asked_at: i64, now: i64) -> Value<T> {
        Value { value, asked_at, expires: now + LIFETIME_MS }
    }
}

#[derive(Clone, Debug, Default)]
pub(super) struct Held {
    pub state: Option<Value<State>>,
    pub position: Option<Value<(i64, i64)>>,
    pub shuffle: Option<Value<bool>>,
    pub repeat: Option<Value<Repeat>>,
    pub volume: Option<Value<f64>>,
    pub sleep: Option<Value<Option<Sleep>>>,
    pub next: Option<Value<Vec<Song>>>,
}

fn settled<T>(held: &mut Option<Value<T>>, at: i64) {
    if held.as_ref().is_some_and(|held| held.asked_at <= at) {
        *held = None;
    }
}

/// The value while it is still shown.
pub(super) fn live<T>(held: &Option<Value<T>>, now: i64) -> Option<&T> {
    held.as_ref().filter(|held| held.expires > now).map(|held| &held.value)
}

impl Held {
    /// Lets go of everything a presence relayed at `at` has answered.
    pub fn settle(&mut self, at: i64) {
        settled(&mut self.state, at);
        settled(&mut self.position, at);
        settled(&mut self.shuffle, at);
        settled(&mut self.repeat, at);
        settled(&mut self.volume, at);
        settled(&mut self.sleep, at);
        settled(&mut self.next, at);
    }

    /// The earliest moment a value still shown stops being shown.
    pub fn next_expiry(&self, now: i64) -> Option<i64> {
        [
            self.state.as_ref().map(|held| held.expires),
            self.position.as_ref().map(|held| held.expires),
            self.shuffle.as_ref().map(|held| held.expires),
            self.repeat.as_ref().map(|held| held.expires),
            self.volume.as_ref().map(|held| held.expires),
            self.sleep.as_ref().map(|held| held.expires),
            self.next.as_ref().map(|held| held.expires),
        ]
        .into_iter()
        .flatten()
        .filter(|expires| *expires > now)
        .min()
    }
}
