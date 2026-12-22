//! How long a streamed song keeps trying after its connection to the server drops. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Remote/RemoteFetchRetry.swift`.
//!
//! A laptop changes network, a tunnel reconnects and a server restarts in seconds, so a song that fails for a reason
//! that can pass is tried again after each of [`DELAYS`] (about half a minute in all) before it is given up. Progress
//! between two failures starts the count over.

use std::time::Duration;

pub const DELAYS: [Duration; 7] = [
    Duration::from_millis(500),
    Duration::from_secs(1),
    Duration::from_secs(2),
    Duration::from_secs(4),
    Duration::from_secs(8),
    Duration::from_secs(8),
    Duration::from_secs(8),
];

/// The wait before the next try after the `failures`th failure in a row, `None` when the song is given up.
pub fn delay(after_failures: u32) -> Option<Duration> {
    let index = usize::try_from(after_failures).ok()?.checked_sub(1)?;
    DELAYS.get(index).copied()
}

/// Mirrored in `Core/FlaccyCore/Tests/FlaccyCoreTests/RemoteFetchRetryTests.swift`.
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_waits_double_up_to_eight_seconds_and_then_end() {
        let waits: Vec<f64> = (1..=7).filter_map(delay).map(|wait| wait.as_secs_f64()).collect();
        assert_eq!(waits, [0.5, 1.0, 2.0, 4.0, 8.0, 8.0, 8.0]);
        assert_eq!(delay(8), None);
        assert_eq!(delay(0), None);
        assert_eq!(DELAYS.iter().sum::<Duration>().as_secs_f64(), 31.5);
    }
}
