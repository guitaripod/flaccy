import Foundation

/// A folder of files that can be fetched or made again, such as artist photos and shared videos, held to an age and a size:
/// what was used longest ago goes first. Whoever reads a file marks it as used. Folders inside it are left alone.
///
/// Mirrors `linux/library/src/disk_cache.rs`.
public struct CacheFolder: Sendable {

    /// What one sweep of a folder removed.
    public struct Pruned: Equatable, Sendable {
        public var files = 0
        public var bytes: Int64 = 0
    }

    private static let day: TimeInterval = 24 * 60 * 60
    /// How long a file is left alone whatever the size says: a video being written and the photo on screen are both this
    /// young.
    private static let settling: TimeInterval = 60 * 60

    public let url: URL
    private let maxAge: TimeInterval
    private let maxBytes: Int64

    /// The folder at `url`, holding files for `maxDays` after their last use and no more than `maxBytes` of them.
    public init(_ url: URL, maxDays: Int, maxBytes: Int64) {
        self.url = url
        maxAge = Self.day * TimeInterval(maxDays)
        self.maxBytes = maxBytes
    }

    /// Removes what went unused for longer than the folder's age, then, used longest ago first, whatever is over its size.
    public func prune(now: Date = Date()) -> Pruned {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let found = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))) ?? []
        let files = found.compactMap { file -> (url: URL, bytes: Int64, unusedFor: TimeInterval)? in
            guard let values = try? file.resourceValues(forKeys: keys), values.isDirectory != true else { return nil }
            let unusedFor = values.contentModificationDate.map { Self.unusedFor($0, now: now) } ?? 0
            return (file, Int64(values.fileSize ?? 0), unusedFor)
        }
        var pruned = Pruned()
        var total: Int64 = 0
        for file in files.sorted(by: { $0.unusedFor < $1.unusedFor }) {
            total += file.bytes
            let isOver = total > maxBytes && file.unusedFor > Self.settling
            guard isOver || file.unusedFor > maxAge, (try? FileManager.default.removeItem(at: file.url)) != nil else { continue }
            pruned.files += 1
            pruned.bytes += file.bytes
        }
        return pruned
    }

    /// Dates the file at `url` today, at most once a day, so a sweep sees that it is still in use.
    public static func markUsed(_ url: URL) {
        let now = Date()
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let modified, unusedFor(modified, now: now) >= day else { return }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }

    /// How long ago `modified` was. A date more than a day ahead was written by a clock that has been set back since, and
    /// says nothing: it counts as the oldest there is.
    private static func unusedFor(_ modified: Date, now: Date) -> TimeInterval {
        let elapsed = now.timeIntervalSince(modified)
        return elapsed < -day ? .infinity : max(0, elapsed)
    }
}
