import Foundation

/// The kinds of entity the enrichment job settles, each with its own producer
/// version and its own patience.
public enum EnrichmentScope: String, Codable, Sendable, CaseIterable {
    case album, artist, aiBatch

    /// How often the way this scope is looked up has changed for the better:
    /// bumping it revives `exhausted` and `partial` records without touching
    /// entities that already have everything they need. Artists are at 2 since
    /// an answer has to be the artist asked about, and albums, for which the
    /// same holds, at 3 since the songs' own tags name the year and the genre.
    public var currentVersion: Int {
        switch self {
        case .album: return 3
        case .artist: return 2
        case .aiBatch: return 1
        }
    }

    public var maxAttempts: Int {
        switch self {
        case .album: return 4
        case .artist: return 3
        case .aiBatch: return 3
        }
    }
}

public enum EnrichmentStatus: Int, Codable, Sendable {
    case pending = 0
    case satisfied = 1
    case exhausted = 2
    case partial = 3
}

/// Why a source did not hand over what was asked of it.
public enum EnrichmentFailure: String, Error, Codable, Sendable {
    /// Nobody answered, or somebody on the way did: a dead connection, a
    /// sign-in page.
    case transport

    /// The source answered that it has nothing.
    case notFound

    /// The source answered that it cannot serve this now: it is over its limit,
    /// overloaded or broken. The connection is fine and asking later may help.
    case rateLimited

    case unauthorized

    /// What an answer with the HTTP `status` says, nil when it carries what was
    /// asked for. A service that is overloaded or broken still answered, so it
    /// says nothing against the connection; a page that wants a sign-in (511) is
    /// not the service at all.
    public init?(status: Int) {
        switch status {
        case 200...299: return nil
        case 400, 404, 410: self = .notFound
        case 429, 500...510, 512...599: self = .rateLimited
        default: self = .transport
        }
    }
}

extension EnrichmentFailure: LocalizedError {

    /// What the source did, in words for the log.
    public var errorDescription: String? {
        switch self {
        case .transport: "the source could not be reached"
        case .notFound: "the source has nothing"
        case .rateLimited: "the source is busy or in trouble"
        case .unauthorized: "the source refused the request"
        }
    }
}

public struct EnrichmentFields: OptionSet, Codable, Sendable, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let cover       = EnrichmentFields(rawValue: 1 << 0)
    public static let year        = EnrichmentFields(rawValue: 1 << 1)
    public static let genre       = EnrichmentFields(rawValue: 1 << 2)
    public static let mbid        = EnrichmentFields(rawValue: 1 << 3)
    public static let artistBio   = EnrichmentFields(rawValue: 1 << 4)
    public static let artistImage = EnrichmentFields(rawValue: 1 << 5)
    public static let identified  = EnrichmentFields(rawValue: 1 << 6)
    /// Nobody has to be asked for the genre: it is known, or the sources have
    /// answered about the album once.
    public static let genreAsked  = EnrichmentFields(rawValue: 1 << 7)

    /// What must be present for an entity to be settled. A genre is asked for
    /// once and never insisted on: MusicBrainz routinely returns an empty tag
    /// array, so requiring one would make a correctly-tagged album unsatisfiable
    /// forever, while an album whose files bring its cover and its year would
    /// never be asked about at all.
    public static func required(for scope: EnrichmentScope) -> EnrichmentFields {
        switch scope {
        case .album: return [.cover, .year, .genreAsked]
        case .artist: return [.artistImage]
        case .aiBatch: return [.identified]
        }
    }

    /// These fields and what follows from them: nobody has to be asked for a
    /// genre that is known.
    public var settled: EnrichmentFields {
        contains(.genre) ? union(.genreAsked) : self
    }
}

public struct EnrichmentRecord: Codable, Sendable, Equatable {
    public var scope: EnrichmentScope
    public var key: String
    public var version: Int
    public var status: EnrichmentStatus
    public var fields: EnrichmentFields
    public var attempts: Int
    public var lastAttemptAt: Date?
    public var nextEligibleAt: Date?
    public var lastFailure: EnrichmentFailure?

    public init(
        scope: EnrichmentScope,
        key: String,
        version: Int = 0,
        status: EnrichmentStatus = .pending,
        fields: EnrichmentFields = [],
        attempts: Int = 0,
        lastAttemptAt: Date? = nil,
        nextEligibleAt: Date? = nil,
        lastFailure: EnrichmentFailure? = nil
    ) {
        self.scope = scope
        self.key = key
        self.version = version
        self.status = status
        self.fields = fields
        self.attempts = attempts
        self.lastAttemptAt = lastAttemptAt
        self.nextEligibleAt = nextEligibleAt
        self.lastFailure = lastFailure
    }
}

/// The idempotence predicate. One function; nothing else in either codebase may
/// gate an attempt. Satisfaction is re-derived from `fields` on every read
/// rather than trusted from `status`, so widening `required(for:)` in a future
/// release revives exactly the entities that no longer meet the bar, with no
/// migration.
public enum EnrichmentPolicy {

    /// 1 day, then 7, then 30, then terminal.
    public static let backoff: [TimeInterval] = [86_400, 7 * 86_400, 30 * 86_400]

    /// Consecutive transport outcomes after which a pass stops guessing and
    /// parks until the route genuinely changes. Transport failures write
    /// nothing durable, so parking costs the queue nothing and spares a
    /// captive portal five more round trips per page.
    public static let transportFailuresBeforeWaiting = 5

    /// How long a pass leaves the AI proxy alone after it has failed
    /// `transportFailuresBeforeWaiting` times running with an answer of its own —
    /// an error status, not silence. The route is fine, so waiting for it to
    /// change would wait forever; the service gets a fixed breather instead.
    public static let serviceRetryInterval: TimeInterval = 15 * 60

    /// How long an album or artist waits after a source was too busy for it,
    /// without burning an attempt, and the longest that grows to.
    public static let busyWaits: ClosedRange<TimeInterval> = (15 * 60)...(30 * 86_400)

    /// How long `record` waits for a source that was too busy for it just now:
    /// twice as long as the last time when it was then too. One that a country
    /// blocks, or that is broken for a single album, never says that it has
    /// nothing, so this is all that keeps it from being asked for good: once a
    /// month in the end.
    private static func busyWait(of record: EnrichmentRecord) -> TimeInterval {
        guard record.lastFailure == .rateLimited, let asked = record.lastAttemptAt, let due = record.nextEligibleAt
        else { return busyWaits.lowerBound }
        return min(max(due.timeIntervalSince(asked) * 2, busyWaits.lowerBound), busyWaits.upperBound)
    }

    /// The least a job rests before it looks again at what was put off.
    public static let deferralFloor: TimeInterval = 60

    /// How long until a job looks again at what a busy source put off, the first
    /// of which comes due at `due`. A pass starts only when the library changes
    /// or the app opens, so without this a cover missed at a busy moment would
    /// wait for one of those.
    public static func deferralWait(until due: Date, now: Date) -> TimeInterval {
        max(due.timeIntervalSince(now), deferralFloor)
    }

    /// How long the library may stand still once lookups start changing it. A
    /// reload redraws every screen, so a pass that settles an album every second
    /// waits for a quiet stretch, but never past the longest wait, so a long pass
    /// still shows its progress.
    public static let refreshQuiet: TimeInterval = 15
    public static let refreshLongestWait: TimeInterval = 60

    /// The same for songs that got new names, whose old ones are on screen and wrong.
    public static let renamedRefreshQuiet: TimeInterval = 5
    public static let renamedRefreshLongestWait: TimeInterval = 10

    /// How long after a pass ends the last of what it found is shown.
    public static let refreshAfterPass: TimeInterval = 1

    /// When the library is next read again, given how long the first change it
    /// has not shown has been `waiting`.
    public static func refreshDelay(waiting: TimeInterval, renamed: Bool) -> TimeInterval {
        let quiet = renamed ? renamedRefreshQuiet : refreshQuiet
        let longest = renamed ? renamedRefreshLongestWait : refreshLongestWait
        return min(quiet, max(0, longest - waiting))
    }

    /// A moment past every rung of the ladder. Counting what is due then counts
    /// everything still without its fields that nobody gave up on, waiting or not.
    public static let endOfTime = Date(timeIntervalSince1970: 253_402_214_400)

    /// Last.fm's white star for artists it has no photo of, by the hash in its
    /// address.
    public static let lastFMPlaceholderHash = "2a96cbd8b46e442fc41c2b86b821562f"

    /// Whether the photo at `url` settles an artist who is due to be looked up.
    /// The star is no photo, and Deezer's may show somebody else: its first
    /// answer to a name was once taken whoever that was, and an artist whose
    /// Deezer photo was checked is settled and not due. A photo in doubt stays on
    /// screen until the sources have answered about it.
    public static func isPortraitCertain(_ url: String) -> Bool {
        !url.contains(lastFMPlaceholderHash) && !url.contains("dzcdn.net/")
    }

    /// Asks once more about every artist whose photo is in doubt, the same test
    /// as `isPortraitCertain(_:)`.
    public static let doubtPortraitsSQL = """
        UPDATE enrichmentState SET fields = fields & ~32
        WHERE scope = 'artist' AND (fields & 32) <> 0 AND key IN (
            SELECT flaccy_norm(name) FROM artists
            WHERE imageURL LIKE '%dzcdn.net/%' OR imageURL LIKE '%\(lastFMPlaceholderHash)%'
        )
        """

    /// Takes every album the lookups were done with before they minded the genre
    /// as asked about it, which it was along with its cover and its year.
    public static let markGenresAskedSQL = """
        UPDATE enrichmentState SET fields = fields | 128
        WHERE scope = 'album' AND (status IN (1, 2) OR attempts > 0 OR (fields & 4) <> 0)
        """

    /// The proxy counts its daily allowance by UTC calendar day, so a spent
    /// allowance comes back at the next UTC midnight whatever the reader's time
    /// zone says. The cushion keeps the first request after it from landing on
    /// the wrong side of the boundary when the two clocks disagree by a moment.
    public static let quotaResetCushion: TimeInterval = 30

    /// The first instant at which a day's allowance can be assumed fresh again.
    public static func nextQuotaReset(after now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        return tomorrow.addingTimeInterval(quotaResetCushion)
    }

    public static func isDue(_ record: EnrichmentRecord?, scope: EnrichmentScope, now: Date) -> Bool {
        guard let record else { return true }
        if record.fields.isSuperset(of: EnrichmentFields.required(for: scope)) { return false }
        switch record.status {
        case .satisfied, .pending: return true
        case .exhausted: return record.version < scope.currentVersion
        case .partial:
            return record.version < scope.currentVersion || (record.nextEligibleAt ?? now) <= now
        }
    }

    /// Applies one attempt's outcome. `attempts` and `nextEligibleAt` are left
    /// untouched for failures the sources never actually answered, which is what
    /// makes an entirely offline launch cost zero durable state. An album all of
    /// whose sources answered has been asked about its genre, whether or not one
    /// of them had it.
    public static func apply(
        to record: inout EnrichmentRecord,
        scope: EnrichmentScope,
        resolved: EnrichmentFields,
        failure: EnrichmentFailure?,
        now: Date
    ) {
        let busyWait = busyWait(of: record)
        record.version = scope.currentVersion
        record.fields = record.fields.union(resolved).settled
        if scope == .album, failure == nil || failure == .notFound { record.fields.insert(.genreAsked) }
        record.lastFailure = failure

        switch failure {
        case .transport, .unauthorized:
            record.status = record.fields.isSuperset(of: EnrichmentFields.required(for: scope))
                ? .satisfied : .pending
            record.nextEligibleAt = nil
            return
        case .rateLimited:
            record.status = .partial
            record.lastAttemptAt = now
            record.nextEligibleAt = now.addingTimeInterval(busyWait)
            return
        case .notFound, nil:
            record.attempts += 1
            record.lastAttemptAt = now
        }

        if record.fields.isSuperset(of: EnrichmentFields.required(for: scope)) {
            record.status = .satisfied
            record.nextEligibleAt = nil
        } else if record.attempts >= scope.maxAttempts {
            record.status = .exhausted
            record.nextEligibleAt = nil
        } else {
            record.status = .partial
            record.nextEligibleAt = now.addingTimeInterval(backoff[min(record.attempts - 1, backoff.count - 1)])
        }
    }
}

/// What the sources one attempt asked have said, so an album or artist is
/// charged for exactly one outcome.
public struct EnrichmentAttempt: Sendable, Equatable {

    private var isAnswered = false
    private var failures: Set<EnrichmentFailure> = []

    public init() {}

    /// What a source handed over, nil when it has nothing or did not say.
    public mutating func hear<Value>(_ answer: Result<Value?, EnrichmentFailure>) -> Value? {
        switch answer {
        case .success(let value):
            isAnswered = true
            return value
        case .failure(.notFound): isAnswered = true
        case .failure(let failure): failures.insert(failure)
        }
        return nil
    }

    /// The one outcome of an attempt that leaves an entity with `fields`, nil
    /// when it has what its `scope` requires. Only when nobody answered is the
    /// connection at fault: a source that could not be reached while another
    /// answered is in trouble by itself and defers the entity like a busy one,
    /// or a listener whose country blocks one source would wait for a connection
    /// they have. Only when every source answered has nobody what is missing.
    public func verdict(on fields: EnrichmentFields, scope: EnrichmentScope) -> EnrichmentFailure? {
        if fields.settled.isSuperset(of: .required(for: scope)) { return nil }
        if failures.contains(.rateLimited) || (isAnswered && !failures.isEmpty) { return .rateLimited }
        return [.transport, .unauthorized].first(where: failures.contains) ?? .notFound
    }
}

/// Leaves a service alone for a while once it was too busy for several
/// questions in a row, each asked more than once. A job goes on with its other
/// sources meanwhile, so covers keep coming at their own pace while MusicBrainz
/// recovers, and the first question after the rest finds out whether it has.
public struct BusyRest: Sendable, Equatable {

    /// Questions in a row a service was too busy for before it is left alone.
    public static let runBeforeResting = 3
    public static let length: TimeInterval = 60

    private var unanswered = 0
    private var until: Date?

    public init() {}

    public func isResting(at now: Date) -> Bool {
        until.map { now < $0 } ?? false
    }

    public mutating func answered() {
        self = BusyRest()
    }

    public mutating func wasTooBusy(at now: Date) {
        unanswered += 1
        if unanswered >= Self.runBeforeResting {
            until = now.addingTimeInterval(Self.length)
        }
    }
}

/// Key normalization, identical in Swift, Rust and the SQL seeds. A mismatch
/// produces a silent full re-enrichment rather than an error, so the
/// cross-language key test is load-bearing.
public enum EnrichmentKey {
    public static func album(title: String, artist: String) -> String {
        normalize(title) + "\u{1F}" + normalize(artist)
    }
    public static func artist(_ name: String) -> String { normalize(name) }
    /// The directory that `Library.analyzeLibrary` batches by: the file's parent
    /// path with no trailing slash, or "" for a track at the library root.
    public static func aiBatch(directory: String) -> String { normalize(directory) }

    /// The name each client registers this normalizer under, so every SQL
    /// statement that derives a key calls the same code the app does. SQLite's
    /// own `lower()` is ASCII-only and its `trim()` strips spaces alone.
    public static let sqlFunctionName = "flaccy_norm"

    public static func normalize(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}

/// What the job tells a surface. Deliberately fraction-free: the work is
/// unbounded network work and a percentage over it would be a guess, so clients
/// count down instead of drawing a bar.
public struct EnrichmentJobProgress: Codable, Sendable, Equatable {
    public enum Activity: String, Codable, Sendable {
        case idle, running, waitingForNetwork, needsEntitlement

        /// The AI proxy has spent its allowance for the day and the job is asleep
        /// until `resumesAt`. The connection is fine, so it must never be reported
        /// as one that is missing.
        case dailyLimit

        /// The AI proxy keeps answering with errors; the job retries on a timer.
        case serviceUnavailable

        /// Stopped on purpose, with a reason worth saying out loud and a way back
        /// that needs nothing from the reader.
        public var isPaused: Bool {
            self == .waitingForNetwork || self == .dailyLimit || self == .serviceUnavailable
        }
    }
    public var activity: Activity
    public var scope: EnrichmentScope
    public var remaining: Int
    public var completedThisRun: Int
    public var exhausted: Int
    public var currentTitle: String?
    public var startedAt: Date?

    /// When a paused job will try again on its own. Nil for every state that has
    /// no such moment, and absent from snapshots written before it existed.
    public var resumesAt: Date?

    public init(
        activity: Activity,
        scope: EnrichmentScope,
        remaining: Int,
        completedThisRun: Int,
        exhausted: Int,
        currentTitle: String?,
        startedAt: Date?,
        resumesAt: Date? = nil
    ) {
        self.activity = activity
        self.scope = scope
        self.remaining = remaining
        self.completedThisRun = completedThisRun
        self.exhausted = exhausted
        self.currentTitle = currentTitle
        self.startedAt = startedAt
        self.resumesAt = resumesAt
    }

    public static let idle = EnrichmentJobProgress(
        activity: .idle, scope: .album, remaining: 0,
        completedThisRun: 0, exhausted: 0, currentTitle: nil, startedAt: nil
    )
    public var isActive: Bool { activity != .idle }
}
