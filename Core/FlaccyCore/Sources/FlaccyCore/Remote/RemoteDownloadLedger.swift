import Foundation

/// The songs a person asked to keep on this device that are not all here yet, in the order they asked for them.
///
/// The ledger decides which song is fetched next and nothing else: who fetches, where the list is written down and
/// how it is drawn belong to each client. A song is waiting or being fetched; one that has arrived, or that can never
/// arrive, leaves the ledger.
///
/// Mirrored by `linux/shared/src/remote/download_ledger.rs`.
public struct RemoteDownloadLedger: Equatable, Sendable {

    public private(set) var waiting: [String] = []
    public private(set) var fetching: [String] = []
    private var known: Set<String> = []

    public init() {}

    public var isEmpty: Bool { known.isEmpty }
    public var count: Int { known.count }

    /// Every song in the ledger, the ones being fetched first.
    public var paths: [String] { fetching + waiting }

    public func contains(_ path: String) -> Bool { known.contains(path) }

    public func isFetching(_ path: String) -> Bool { fetching.contains(path) }

    /// Adds songs behind the ones already waiting and returns those that were not in the ledger yet.
    @discardableResult
    public mutating func add(_ paths: [String]) -> [String] {
        let added = paths.filter { known.insert($0).inserted }
        waiting += added
        return added
    }

    /// Moves the next songs from waiting to being fetched, so that at most `limit` are fetched at once. A song that is
    /// `held` back, because its server does not answer, is passed over and keeps its place.
    public mutating func start(limit: Int, held: (String) -> Bool) -> [String] {
        let free = limit - fetching.count
        guard free > 0 else { return [] }
        var started: [String] = []
        for path in waiting where !held(path) {
            started.append(path)
            if started.count == free { break }
        }
        guard !started.isEmpty else { return [] }
        let taken = Set(started)
        waiting.removeAll { taken.contains($0) }
        fetching += started
        return started
    }

    /// Puts a song whose fetch was interrupted back at the front, so the next start carries on with it.
    public mutating func resume(_ path: String) {
        guard take(path) else { return }
        waiting.insert(path, at: 0)
    }

    /// Puts a song whose fetch failed behind the others, so one song a server cannot send never keeps the rest waiting.
    public mutating func retryLater(_ path: String) {
        guard take(path) else { return }
        waiting.append(path)
    }

    /// Takes songs out: they arrived, can never arrive, or are no longer wanted.
    public mutating func remove(_ paths: [String]) {
        let gone = Set(paths).intersection(known)
        guard !gone.isEmpty else { return }
        known.subtract(gone)
        waiting.removeAll { gone.contains($0) }
        fetching.removeAll { gone.contains($0) }
    }

    private mutating func take(_ path: String) -> Bool {
        guard let index = fetching.firstIndex(of: path) else { return false }
        fetching.remove(at: index)
        return true
    }
}

/// How far a list of songs has got on its way to this device: what a Download button beside the list says.
///
/// Mirrored by `linux/shared/src/remote/download_ledger.rs`.
public enum RemoteDownloadProgress: Equatable, Sendable {
    /// None of the songs is on a server, so there is nothing to offer.
    case nothingToDownload
    /// `missing` of the songs are not on this device and nobody asked for them yet.
    case available(missing: Int)
    /// Some of the songs were asked for: `done` of `total` are here.
    case running(done: Int, total: Int)
    /// Every song that lives on a server is on this device.
    case complete(total: Int)

    /// - Parameters:
    ///   - total: how many of the list's songs live on a server.
    ///   - downloaded: how many of those are downloaded.
    ///   - queued: how many of those are waiting or being fetched.
    public static func of(total: Int, downloaded: Int, queued: Int) -> RemoteDownloadProgress {
        guard total > 0 else { return .nothingToDownload }
        if queued > 0 { return .running(done: downloaded, total: downloaded + queued) }
        return downloaded >= total ? .complete(total: total) : .available(missing: total - downloaded)
    }
}
