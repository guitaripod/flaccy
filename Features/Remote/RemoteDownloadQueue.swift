import FlaccyCore
import FlaccyEngine
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Fetches the songs the person asked to keep on this device, three at a time and in the order they asked, until every
/// one is here.
///
/// What is still to come is written down in the library database, so closing the app, a crash or a restart only pauses
/// it: `restore()` carries on at the next launch. A server that stops answering is asked again until it does, a song
/// the server cannot send is given up with its reason, and what only the person can put right (a full device, a changed
/// password) stops the queue and says so.
@MainActor
final class RemoteDownloadQueue {

    static let shared = RemoteDownloadQueue()

    /// Posted when a song starts, arrives or leaves the queue, and when the queue stops or starts; once per run-loop turn.
    static let didChange = Notification.Name("RemoteDownloadQueueDidChange")
    /// Posted with an `Outcome` under `outcomeKey` when the last song is dealt with, or when the queue is stuck.
    static let didSettle = Notification.Name("RemoteDownloadQueueDidSettle")
    static let outcomeKey = "outcome"
    static let pausedKey = "flaccy.remote.downloadsPaused"

    /// What the queue is doing, as a button beside a list says it.
    enum Standing: Equatable {
        case idle
        case downloading
        case paused
        case waitingForConnection
        /// Nothing more can be fetched until the person puts something right.
        case stuck(reason: String)
    }

    struct Outcome: Equatable {
        var downloaded = 0
        var failed = 0
        var left = 0
        var reason: String?

        var total: Int { downloaded + failed + left }
    }

    /// What the queue needs from the rest of the app, so that a test can stand in for the server and the database.
    struct Surroundings {
        var fetch: @Sendable (RemoteTrackPath) async throws -> Void
        var answers: @Sendable (_ serverID: String) async -> Bool
        var abandon: @Sendable (RemoteTrackPath) async -> Void
        var write: @Sendable (_ added: [String], _ gone: [String]) -> Void
        var defaults: UserDefaults
        var probeDelays: [Duration]
    }

    private enum Trouble: Equatable {
        case away
        case refused(reason: String)
    }

    private struct Fetching {
        let token: UUID
        let task: Task<Void, Never>
    }

    static let parallelism = 3
    private static let triesPerSong = 3

    private(set) var ledger = RemoteDownloadLedger()
    private var active: [String: Fetching] = [:]
    private var troubles: [String: Trouble] = [:]
    private var probes: [String: Task<Void, Never>] = [:]
    private var tries: [String: Int] = [:]
    private var run = Outcome()
    private(set) var lastOutcome: Outcome?
    private var speaksOfRun = false
    private var lastStuckReason: String?
    private var isSuspended = false
    private var changePending = false
    private let surroundings: Surroundings
    private let hold: DownloadHold

    init(surroundings: Surroundings = .live, hold: DownloadHold = DownloadHold()) {
        self.surroundings = surroundings
        self.hold = hold
        hold.onExpiry = { [weak self] in self?.suspend() }
    }

    private(set) var isPaused: Bool {
        get { surroundings.defaults.bool(forKey: Self.pausedKey) }
        set { surroundings.defaults.set(newValue, forKey: Self.pausedKey) }
    }

    var standing: Standing {
        if ledger.isEmpty { return .idle }
        if isPaused { return .paused }
        if !ledger.fetching.isEmpty || isSuspended { return .downloading }
        var refusal: String?
        for serverID in Set(ledger.waiting.compactMap(Self.serverID)) {
            switch troubles[serverID] {
            case .none: return .downloading
            case .away: return .waitingForConnection
            case .refused(let reason): refusal = reason
            }
        }
        return refusal.map { .stuck(reason: $0) } ?? .downloading
    }

    func contains(_ path: String) -> Bool { ledger.contains(path) }

    func isFetching(_ path: String) -> Bool { ledger.isFetching(path) }

    /// Puts songs behind the ones already waiting and starts fetching. Asking for more also ends a pause: somebody
    /// who taps Download wants the songs now. `quietly` is for songs the app fetches again by itself, whose arrival
    /// is not announced.
    func add(_ paths: [String], quietly: Bool = false) {
        let added = ledger.add(paths.filter(RemoteTrackPath.isRemote))
        guard !added.isEmpty || isPaused else { return }
        surroundings.write(added, [])
        if !quietly {
            speaksOfRun = true
            isPaused = false
            clearTroubles()
        }
        RemoteLog.info("Queued \(added.count) downloads, \(ledger.count) to go")
        pump()
    }

    /// Carries on with what was still to come when the app last closed.
    func restore(_ paths: [String]) {
        let added = ledger.add(paths)
        guard !added.isEmpty else { return }
        surroundings.write(added, [])
        speaksOfRun = true
        RemoteLog.info("Carrying on with \(added.count) downloads\(isPaused ? ", paused" : "")")
        pump()
    }

    func pause() {
        guard !isPaused, !ledger.isEmpty else { return }
        isPaused = true
        interruptActive()
        RemoteLog.info("Downloads paused with \(ledger.count) to go")
        pump()
    }

    func resume() {
        isPaused = false
        isSuspended = false
        clearTroubles()
        RemoteLog.info("Downloads resumed with \(ledger.count) to go")
        pump()
    }

    /// Takes songs out that are no longer wanted, and lets go of the part of them that already arrived.
    func stop(_ paths: [String]) {
        let wanted = paths.filter(ledger.contains)
        guard !wanted.isEmpty else { return }
        let fetching = wanted.compactMap { active.removeValue(forKey: $0)?.task }
        fetching.forEach { $0.cancel() }
        leave(wanted)
        let abandon = surroundings.abandon
        Task {
            for task in fetching { await task.value }
            for song in wanted.compactMap({ RemoteTrackPath(path: $0) }) where !self.ledger.contains(song.path) {
                await abandon(song)
            }
        }
        RemoteLog.info("Stopped \(wanted.count) downloads, \(ledger.count) to go")
        if ledger.isEmpty { endRun() }
        pump()
    }

    /// Takes songs out that left the library, whose files go with them.
    func forget(_ paths: [String]) {
        let known = paths.filter(ledger.contains)
        guard !known.isEmpty else { return }
        known.forEach { active.removeValue(forKey: $0)?.task.cancel() }
        leave(known)
        if ledger.isEmpty { endRun() }
        pump()
    }

    /// The person is back, so everything that stood in the way is tried again.
    func becameActive() {
        guard !ledger.isEmpty else { return }
        isSuspended = false
        clearTroubles()
        pump()
    }

    /// A server that answers again gets its songs asked for at once instead of at the next try.
    func serverAnswered(_ serverID: String) {
        guard troubles[serverID] == .away else { return }
        clear(serverID)
        pump()
    }

    private func pump() {
        if !isPaused, !isSuspended {
            let troubles = troubles
            let next = ledger.start(limit: Self.parallelism) { path in
                Self.serverID(path).map { troubles[$0] != nil } ?? false
            }
            next.forEach(fetch)
        }
        if !isSuspended {
            let done = run.downloaded + run.failed
            hold.follow(standing, done: done, total: done + ledger.count)
        }
        reportIfStuck()
        announce()
    }

    private func fetch(_ path: String) {
        guard let song = RemoteTrackPath(path: path) else { return leave([path]) }
        let token = UUID()
        let work = surroundings.fetch
        active[path] = Fetching(token: token, task: Task { [weak self] in
            let failure: Error?
            do {
                try await work(song)
                failure = nil
            } catch {
                failure = error
            }
            await self?.ended(song, token: token, failure: failure)
        })
    }

    /// Deals with a fetch that ended. One that was called off meanwhile no longer holds its token and changes nothing.
    private func ended(_ song: RemoteTrackPath, token: UUID, failure: Error?) async {
        guard active[song.path]?.token == token else { return }
        switch RemoteDownloadFailure(failure) {
        case .none:
            run.downloaded += 1
            lastStuckReason = nil
            leave([song.path])
        case .interrupted:
            active[song.path] = nil
            ledger.resume(song.path)
        case .gone:
            leave([song.path])
        case .songRefused(let reason):
            giveUp(song, reason: reason)
        case .needsPerson(let reason):
            active[song.path] = nil
            ledger.resume(song.path)
            troubles[song.serverID] = .refused(reason: reason)
        case .mayPass(let reason):
            await settle(song, token: token, mayPass: reason)
        }
        if ledger.isEmpty { endRun() }
        pump()
    }

    /// A fetch failed for a reason that can pass. When the server does not answer either, its songs wait for it;
    /// when it does, the song goes to the back, and is given up once it failed every try.
    private func settle(_ song: RemoteTrackPath, token: UUID, mayPass reason: String) async {
        let answers = await surroundings.answers(song.serverID)
        guard active[song.path]?.token == token else { return }
        active[song.path] = nil
        guard answers else {
            ledger.resume(song.path)
            waitFor(song.serverID)
            return
        }
        tries[song.path, default: 0] += 1
        if tries[song.path, default: 0] >= Self.triesPerSong {
            giveUp(song, reason: reason)
        } else {
            ledger.retryLater(song.path)
        }
    }

    private func giveUp(_ song: RemoteTrackPath, reason: String) {
        RemoteLog.error("Gave up the download of \(song.path): \(reason)")
        run.failed += 1
        run.reason = run.reason ?? reason
        leave([song.path])
        let abandon = surroundings.abandon
        Task { await abandon(song) }
    }

    private func leave(_ paths: [String]) {
        for path in paths {
            active[path] = nil
            tries[path] = nil
        }
        ledger.remove(paths)
        surroundings.write([], paths)
    }

    /// Asks a server that went away again and again, a little less often each time, until it answers.
    private func waitFor(_ serverID: String) {
        guard troubles[serverID] == nil else { return }
        troubles[serverID] = .away
        RemoteLog.info("Downloads wait for \(serverID) to answer")
        let delays = surroundings.probeDelays
        let answers = surroundings.answers
        probes[serverID] = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let delay = delays.last.map({ attempt < delays.count ? delays[attempt] : $0 }) else { return }
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                if await answers(serverID) {
                    self?.serverAnswered(serverID)
                    return
                }
                attempt += 1
            }
        }
    }

    private func clear(_ serverID: String) {
        troubles[serverID] = nil
        probes.removeValue(forKey: serverID)?.cancel()
    }

    private func clearTroubles() {
        Array(troubles.keys).forEach(clear)
    }

    private func interruptActive() {
        for (path, fetching) in active {
            fetching.task.cancel()
            ledger.resume(path)
        }
        active.removeAll()
    }

    /// The time the system gave for work out of sight ran out. The songs in hand go back to the front of the queue,
    /// which carries on when the person returns.
    private func suspend() {
        guard !ledger.isEmpty else { return }
        RemoteLog.info("Downloads wait for the app to come back, \(ledger.count) to go")
        isSuspended = true
        interruptActive()
        pump()
    }

    private func reportIfStuck() {
        guard case .stuck(let reason) = standing, reason != lastStuckReason else { return }
        lastStuckReason = reason
        var outcome = run
        outcome.left = ledger.count
        outcome.reason = reason
        NotificationCenter.default.post(name: Self.didSettle, object: self, userInfo: [Self.outcomeKey: outcome])
    }

    private func endRun() {
        let outcome = run
        lastOutcome = outcome
        let speaks = speaksOfRun && outcome.total > 0
        run = Outcome()
        speaksOfRun = false
        lastStuckReason = nil
        tries.removeAll()
        clearTroubles()
        RemoteLog.info("Downloads done: \(outcome.downloaded) downloaded, \(outcome.failed) given up")
        guard speaks else { return }
        NotificationCenter.default.post(name: Self.didSettle, object: self, userInfo: [Self.outcomeKey: outcome])
    }

    private func announce() {
        guard !changePending else { return }
        changePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            changePending = false
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    private nonisolated static func serverID(_ path: String) -> String? {
        RemoteTrackPath(path: path)?.serverID
    }
}

extension RemoteDownloadQueue.Surroundings {

    private nonisolated static let writer = DispatchQueue(label: "flaccy.download-queue", qos: .utility)

    /// The real server, cache and database. The queue is written down off the main thread, in order.
    static var live: Self {
        Self(
            fetch: { song in
                do {
                    try await RemoteStreamCache.shared.download(song, quality: RemoteStreamCache.downloadQuality)
                } catch let error as RemoteFailure {
                    throw error
                } catch {
                    if RemoteDownloadFailure(error) == .interrupted { throw CancellationError() }
                    throw RemoteFailure.from(error, host: await RemoteServers.shared.displayHost(for: song.serverID))
                }
            },
            answers: { serverID in await RemoteServers.shared.answers(id: serverID) },
            abandon: { song in
                guard !RemoteAvailability.shared.isDownloaded(path: song.path),
                      RemoteAvailability.shared.isPinned(path: song.path)
                else { return }
                try? await RemoteStreamCache.shared.unpin(song, reason: .user)
            },
            write: { added, gone in
                writer.async {
                    do {
                        try DatabaseManager.shared.enqueueDownloads(paths: added)
                        try DatabaseManager.shared.dequeueDownloads(paths: gone)
                    } catch {
                        RemoteLog.error("Could not write the download queue down: \(error.localizedDescription)")
                    }
                }
            },
            defaults: .standard,
            probeDelays: [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30)]
        )
    }
}

/// What a failed fetch means for the queue.
nonisolated enum RemoteDownloadFailure: Equatable {
    /// The fetch was called off, so the song is fetched again when the queue goes on.
    case interrupted
    /// The song left the library.
    case gone
    /// The server answers but will never send this song.
    case songRefused(reason: String)
    /// Nothing from this server can be saved until the person puts something right.
    case needsPerson(reason: String)
    /// The network, the server or a proxy in front of it failed, which can pass.
    case mayPass(reason: String)

    init?(_ error: Error?) {
        guard let error else { return nil }
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            self = .interrupted
            return
        }
        let failure = RemoteFailure.from(error, host: "")
        let reason = failure.errorDescription ?? ""
        switch failure {
        case .songMissing:
            self = .gone
        case .unreachable, .notSubsonic:
            self = .mayPass(reason: reason)
        case .httpStatus(let status, _):
            switch status {
            case 401, 403, 507: self = .needsPerson(reason: reason)
            case _ where RemoteFetchRetry.isTransient(httpStatus: status): self = .mayPass(reason: reason)
            default: self = .songRefused(reason: reason)
            }
        case .server:
            self = .songRefused(reason: reason)
        case .invalidAddress, .tlsFailure, .keyChanged, .wrongPassword, .wrongAPIKey, .tokenAuthUnsupported,
             .jellyfinWithoutSubfin, .subfinSignIn, .localNetworkOff, .storage, .keychain:
            self = .needsPerson(reason: reason)
        }
    }
}
