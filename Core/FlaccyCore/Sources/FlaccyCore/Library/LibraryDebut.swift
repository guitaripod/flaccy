import Foundation

/// The once-per-library figures the summary card reports. Written exactly once,
/// alongside `libraryDebut.completedAt`, and cleared only by "Reset Library".
public struct LibraryDebutSummary: Codable, Sendable, Equatable {
    public var trackCount: Int
    public var albumCount: Int
    public var artistCount: Int
    public var coversResolved: Int
    public var albumsDated: Int
    public var aiCleanedTracks: Int
    public var losslessTrackCount: Int
    public var averageBitrate: Int
    public var totalDurationSeconds: Double
    public var completedAt: Date

    public init(
        trackCount: Int,
        albumCount: Int,
        artistCount: Int,
        coversResolved: Int,
        albumsDated: Int,
        aiCleanedTracks: Int,
        losslessTrackCount: Int,
        averageBitrate: Int,
        totalDurationSeconds: Double,
        completedAt: Date
    ) {
        self.trackCount = trackCount
        self.albumCount = albumCount
        self.artistCount = artistCount
        self.coversResolved = coversResolved
        self.albumsDated = albumsDated
        self.aiCleanedTracks = aiCleanedTracks
        self.losslessTrackCount = losslessTrackCount
        self.averageBitrate = averageBitrate
        self.totalDurationSeconds = totalDurationSeconds
        self.completedAt = completedAt
    }
}

public enum LibraryDebutAct: Int, Codable, Sendable, Comparable {
    case indexing, finishing, summary, done
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Tells an enrichment job that is over from one that has not begun. Both read as idle with nothing remaining, and taking the
/// second for the first ends the finishing act before a single cover was looked for.
///
/// The job begins once the disk has been read, the covers that lie beside the songs included, which in a large library takes
/// longer than anybody would wait for a word from it. So its silence says that nothing is due only when it has lasted
/// `silenceAllowed` since then, and what it said before was about the build before.
public struct LibraryDebutJobWatch: Sendable {

    public static let silenceAllowed: TimeInterval = 2

    private var hasReported = false
    private var freeSince: Date?

    public init() {}

    public mutating func jobReported() {
        hasReported = true
    }

    /// Whether an idle job is a finished one at `now`. Asked again and again while the act is on, since it is how it learns
    /// when the disk was done with.
    public mutating func isWordFinal(isReadingDisk: Bool, now: Date) -> Bool {
        if isReadingDisk {
            hasReported = false
            freeSince = now
        }
        let since = freeSince ?? now
        freeSince = since
        return hasReported || now.timeIntervalSince(since) >= Self.silenceAllowed
    }
}

public struct LibraryDebutDirector: Sendable {

    /// The longest the finishing act may hold a new user's library. Whatever is
    /// still queued after this continues on the ambient surface.
    public static let curtainBudget: TimeInterval = 90

    public private(set) var act: LibraryDebutAct = .indexing

    public init() {}

    /// Advances the act, never backwards while there is something to show.
    /// Returns true when the act changed.
    ///
    /// A build that found no album is done with nothing shown, so the next one
    /// begins the show: a new listener's first build is of an empty folder, and
    /// the folder they choose after it is the library this is the debut of.
    ///
    /// `jobHeardFrom` is what `LibraryDebutJobWatch` says: false while an idle
    /// job is one that has yet to begin. The curtain remains the hard ceiling,
    /// so a job that never reports still cannot hold the debut open.
    ///
    /// Only an idle job is a finished one. It works through one kind of lookup
    /// after another and counts each down to nothing, so a count of zero ends
    /// the tag cleanup before the first cover has been asked for.
    @discardableResult
    public mutating func advance(
        load: LibraryLoadProgress,
        job: EnrichmentJobProgress,
        albumCount: Int,
        elapsedInFinishing: TimeInterval,
        jobHeardFrom: Bool = true
    ) -> Bool {
        if act == .done, albumCount == 0, load.phase.blocksLibrary {
            act = .indexing
            return true
        }
        let next = Self.target(load: load, job: job, albumCount: albumCount,
                               elapsedInFinishing: elapsedInFinishing,
                               jobHeardFrom: jobHeardFrom, current: act)
        guard next > act else { return false }
        act = next
        return true
    }

    private static func target(
        load: LibraryLoadProgress, job: EnrichmentJobProgress, albumCount: Int,
        elapsedInFinishing: TimeInterval, jobHeardFrom: Bool, current: LibraryDebutAct
    ) -> LibraryDebutAct {
        if load.phase.blocksLibrary { return .indexing }
        guard albumCount > 0 else { return .done }
        if current == .indexing { return .finishing }
        if current == .finishing {
            let drained = jobHeardFrom && job.activity == .idle
            let curtain = elapsedInFinishing >= curtainBudget
            let blocked = job.activity == .needsEntitlement || job.activity == .dailyLimit
            return (drained || curtain || blocked) ? .summary : .finishing
        }
        return current
    }
}
