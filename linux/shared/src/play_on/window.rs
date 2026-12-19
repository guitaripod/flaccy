//! How a queue is cut into frames when the music moves: the first `load` carries the current song with up to 25 before it and
//! as many after as fit, and `extend` frames carry the rest in order.

use std::ops::Range;

/// The most bytes of songs one command carries, well under the server's 64 KiB frame.
pub const LOAD_BUDGET: usize = 48 * 1024;
/// How many songs before the current one a move carries, so Previous still works where the music lands.
pub const HISTORY: usize = 25;
/// The pause between `extend` frames, which keeps a move under the server's five commands a second.
pub const EXTEND_INTERVAL_MS: u64 = 250;
/// How long the sender waits for the answer to a `load` before it keeps the music.
pub const ANSWER_TIMEOUT_MS: u64 = 8_000;

const SEPARATOR: usize = 1;

fn cost(sizes: &[usize]) -> usize {
    sizes.iter().map(|size| size + SEPARATOR).sum()
}

/// The entries of a queue the first `load` carries, given each song's weight (`Song::weight`): from up to `HISTORY` before `index`
/// (fewer when they do not fit) through the current song and on while the total stays within `budget`. The current song is
/// always in it.
pub fn first_window(sizes: &[usize], index: usize, budget: usize) -> Range<usize> {
    if sizes.is_empty() {
        return 0..0;
    }
    let index = index.min(sizes.len() - 1);
    let mut start = index.saturating_sub(HISTORY);
    while start < index && cost(&sizes[start..=index]) > budget {
        start += 1;
    }
    let mut end = index + 1;
    let mut total = cost(&sizes[start..end]);
    while end < sizes.len() && total + sizes[end] + SEPARATOR <= budget {
        total += sizes[end] + SEPARATOR;
        end += 1;
    }
    start..end
}

/// The `extend` frames that carry the entries from `from` to the end, each within `budget` and each with at least one song.
pub fn chunks(sizes: &[usize], from: usize, budget: usize) -> Vec<Range<usize>> {
    let mut found = Vec::new();
    let mut start = from;
    while start < sizes.len() {
        let mut end = start + 1;
        let mut total = sizes[start] + SEPARATOR;
        while end < sizes.len() && total + sizes[end] + SEPARATOR <= budget {
            total += sizes[end] + SEPARATOR;
            end += 1;
        }
        found.push(start..end);
        start = end;
    }
    found
}

/// Where a moved queue starts once the songs this device lacks are left out, as an index into the songs it kept: the entry at
/// `index` when it was found, else the next one found, else the last one found before it; `None` when none was. Only when the
/// entry itself was found does the position within the song carry over.
pub fn start_index(found: &[bool], index: usize) -> Option<usize> {
    let kept: Vec<usize> = found.iter().enumerate().filter(|(_, present)| **present).map(|(at, _)| at).collect();
    if kept.is_empty() {
        return None;
    }
    Some(kept.iter().position(|&at| at >= index).unwrap_or(kept.len() - 1))
}
