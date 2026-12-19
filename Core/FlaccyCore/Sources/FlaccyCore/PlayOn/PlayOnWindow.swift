import Foundation

/// How a queue is cut into frames when the music moves: the first `load` carries the current song with up to 25 before it and
/// as many after as fit, and `extend` frames carry the rest in order. Mirrors `play_on::window`.
public enum PlayOnWindow {
    /// The most song weight one command carries, well under the server's 64 KiB frame.
    public static let loadBudget = 48 * 1024
    /// How many songs before the current one a move carries, so Previous still works where the music lands.
    public static let history = 25
    /// The pause between `extend` frames, which keeps a move under the server's five commands a second.
    public static let extendInterval: Duration = .milliseconds(250)
    /// How long the sender waits for the answer to a `load` before it keeps the music.
    public static let answerTimeout: Duration = .seconds(8)

    private static func cost(_ weights: ArraySlice<Int>) -> Int {
        weights.reduce(0) { $0 + $1 + 1 }
    }

    /// The entries of a queue the first `load` carries, given each song's weight: from up to `history` before `index` (fewer
    /// when they do not fit) through the current song and on while the total stays within `budget`. The current song is always in it.
    public static func firstWindow(weights: [Int], index: Int, budget: Int = loadBudget) -> Range<Int> {
        guard !weights.isEmpty else { return 0..<0 }
        let index = min(max(index, 0), weights.count - 1)
        var start = max(index - history, 0)
        while start < index, cost(weights[start...index]) > budget {
            start += 1
        }
        var end = index + 1
        var total = cost(weights[start..<end])
        while end < weights.count, total + weights[end] + 1 <= budget {
            total += weights[end] + 1
            end += 1
        }
        return start..<end
    }

    /// The `extend` frames that carry the entries from `from` to the end, each within `budget` and each with at least one song.
    public static func chunks(weights: [Int], from: Int, budget: Int = loadBudget) -> [Range<Int>] {
        var found: [Range<Int>] = []
        var start = from
        while start < weights.count {
            var end = start + 1
            var total = weights[start] + 1
            while end < weights.count, total + weights[end] + 1 <= budget {
                total += weights[end] + 1
                end += 1
            }
            found.append(start..<end)
            start = end
        }
        return found
    }

    /// Where a moved queue starts once the songs this device lacks are left out, as an index into the songs it kept: the entry
    /// at `index` when it was found, else the next one found, else the last one found before it; nil when none was. Only when
    /// the entry itself was found does the position within the song carry over. Mirrors `play_on::window::start_index`.
    public static func startIndex(found: [Bool], index: Int) -> Int? {
        let kept = found.indices.filter { found[$0] }
        guard !kept.isEmpty else { return nil }
        return kept.firstIndex { $0 >= index } ?? kept.count - 1
    }
}
