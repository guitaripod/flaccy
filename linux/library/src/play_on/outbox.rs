//! Commands waiting to leave within the server's budget of five a second from one device (`docs/server/PROTOCOL.md` section
//! 9). A seek or a volume still waiting is replaced by a newer one for the same device, so a scrub or a slider never builds a
//! backlog. Mirrors `PlayOnOutbox`.

use flaccy_shared::play_on::Command;
use std::collections::VecDeque;

const BUDGET: usize = 5;
const WINDOW_MS: i64 = 1_100;

/// What depends on a command leaving this device.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) enum Riding {
    /// The `load` of a move this device started.
    Outgoing(String),
    /// The `handoff` that asked `from` to move its music.
    Follow(String),
}

/// One command for one device.
#[derive(Clone, Debug)]
pub(super) struct Letter {
    pub to: String,
    pub command: Command,
    pub riding: Option<Riding>,
}

#[derive(Default)]
pub(super) struct Outbox {
    waiting: VecDeque<Letter>,
    recent: VecDeque<i64>,
}

impl Outbox {
    pub fn push(&mut self, to: &str, command: Command, riding: Option<Riding>) {
        if supersedes(&command) {
            if let Some(letter) = self
                .waiting
                .iter_mut()
                .rev()
                .find(|letter| letter.to == to && letter.command.name() == command.name())
            {
                letter.command = command;
                return;
            }
        }
        self.waiting.push_back(Letter { to: to.to_owned(), command, riding });
    }

    /// The letters that may leave at `now`, oldest first.
    pub fn ready(&mut self, now: i64) -> Vec<Letter> {
        while self.recent.front().is_some_and(|sent| now - sent >= WINDOW_MS) {
            self.recent.pop_front();
        }
        let mut ready = Vec::new();
        while self.recent.len() < BUDGET {
            let Some(letter) = self.waiting.pop_front() else { break };
            self.recent.push_back(now);
            ready.push(letter);
        }
        ready
    }

    /// When the next waiting letter may leave, while the budget is spent.
    pub fn next_slot(&self) -> Option<i64> {
        if self.waiting.is_empty() {
            return None;
        }
        self.recent.front().map(|oldest| oldest + WINDOW_MS)
    }

    /// Drops everything not yet sent, for a channel that closed, and hands it back.
    pub fn clear(&mut self) -> Vec<Letter> {
        self.waiting.drain(..).collect()
    }
}

fn supersedes(command: &Command) -> bool {
    matches!(command, Command::Seek { .. } | Command::Volume { .. })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn five_leave_at_once_and_the_sixth_waits_for_the_window() {
        let mut outbox = Outbox::default();
        for _ in 0..6 {
            outbox.push("b", Command::Next, None);
        }
        assert_eq!(outbox.ready(1_000).len(), 5);
        assert_eq!(outbox.next_slot(), Some(2_100));
        assert!(outbox.ready(2_099).is_empty());
        assert_eq!(outbox.ready(2_100).len(), 1);
        assert_eq!(outbox.next_slot(), None);
    }

    #[test]
    fn a_newer_seek_replaces_the_one_still_waiting() {
        let mut outbox = Outbox::default();
        for _ in 0..5 {
            outbox.push("b", Command::Next, None);
        }
        outbox.ready(0);
        outbox.push("b", Command::Seek { ms: 1_000 }, None);
        outbox.push("b", Command::Seek { ms: 9_000 }, None);
        outbox.push("c", Command::Seek { ms: 5_000 }, None);
        let left: Vec<Command> = outbox.ready(WINDOW_MS).into_iter().map(|letter| letter.command).collect();
        assert_eq!(left, vec![Command::Seek { ms: 9_000 }, Command::Seek { ms: 5_000 }]);
    }
}
