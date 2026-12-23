import Foundation

/// Decides which cached remote files to evict: those nobody has played for a long time, and more of them once the cache
/// outgrows its cap.
///
/// Pinned entries sit outside both and are never evicted. Among the rest, the least
/// recently used go first, ties broken by key, and protected keys (the playing and the
/// preloaded items) are skipped so playback never loses the file under it.
///
/// Mirrored in Rust as `linux/shared/src/remote/cache_policy.rs`, with times in milliseconds.
public enum RemoteCachePolicy {

    public static let defaultCapBytes: Int64 = 2_147_483_648

    /// How long a song stays after it was last played, however much room is left: ninety days.
    public static let maxUnused: TimeInterval = 90 * 24 * 60 * 60

    public struct Entry: Equatable, Sendable {
        public let key: String
        public let bytes: Int64
        public let lastUsed: Date
        public let pinned: Bool

        public init(key: String, bytes: Int64, lastUsed: Date, pinned: Bool) {
            self.key = key
            self.bytes = bytes
            self.lastUsed = lastUsed
            self.pinned = pinned
        }
    }

    /// The keys to delete, in eviction order, so that no unpinned entry is left that went unused for longer than
    /// `maxUnused` and the total of the rest fits under `capBytes`. Stops as soon as both hold.
    public static func victims(entries: [Entry], capBytes: Int64, now: Date, protected: Set<String>) -> [String] {
        let unpinned = entries.filter { !$0.pinned }
        var total = unpinned.reduce(0) { $0 + $1.bytes }
        var evicted: [String] = []
        for entry in unpinned.sorted(by: isEvictedBefore) {
            let isForgotten = now.timeIntervalSince(entry.lastUsed) > maxUnused
            guard isForgotten || total > capBytes else { break }
            guard !protected.contains(entry.key) else { continue }
            evicted.append(entry.key)
            total -= entry.bytes
        }
        return evicted
    }

    private static func isEvictedBefore(_ lhs: Entry, _ rhs: Entry) -> Bool {
        if lhs.lastUsed != rhs.lastUsed {
            return lhs.lastUsed < rhs.lastUsed
        }
        return lhs.key < rhs.key
    }
}
