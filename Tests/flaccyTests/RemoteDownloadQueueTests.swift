import FlaccyCore
import XCTest
@testable import flaccy

/// The download queue against a server that is scripted to be slow, away, or unable to send a song.
nonisolated final class RemoteDownloadQueueTests: XCTestCase {

    /// Stands in for the server and the database. Every fetch waits until the test lets it end.
    private nonisolated final class Stage: @unchecked Sendable {
        private let lock = NSLock()
        private var failures: [String: [Error]] = [:]
        private var held: Set<String> = []
        private var away = false
        private var writtenDown: [String] = []
        private(set) var started: [String] = []
        private(set) var abandoned: [String] = []

        func fail(_ path: String, _ errors: [Error]) { lock.withLock { failures[path] = errors } }
        func hold(_ paths: [String]) { lock.withLock { held = Set(paths) } }
        func setAway(_ isAway: Bool) { lock.withLock { away = isAway } }
        var written: [String] { lock.withLock { writtenDown } }
        var starts: [String] { lock.withLock { started } }
        var letGo: [String] { lock.withLock { abandoned } }

        func fetch(_ song: RemoteTrackPath) async throws {
            lock.withLock { started.append(song.path) }
            while lock.withLock({ held.contains(song.path) }) { try await Task.sleep(for: .milliseconds(2)) }
            if lock.withLock({ away }) { throw RemoteFailure.unreachable(host: "arch") }
            let failure = lock.withLock { () -> Error? in
                guard let first = failures[song.path]?.first else { return nil }
                failures[song.path]?.removeFirst()
                return first
            }
            if let failure { throw failure }
        }

        func answers() -> Bool { lock.withLock { !away } }
        func abandon(_ path: String) { lock.withLock { abandoned.append(path) } }
        func write(_ added: [String], _ gone: [String]) {
            lock.withLock {
                writtenDown += added.filter { !writtenDown.contains($0) }
                writtenDown.removeAll(where: gone.contains)
            }
        }
    }

    @MainActor private var stage: Stage!
    /// The stage of the app that was closed, whose fetches hang until the test is over.
    @MainActor private var closedStage: Stage?
    @MainActor private var defaults: UserDefaults!
    @MainActor private var suite: String!
    /// What the queue said when it settled.
    @MainActor private final class Heard {
        var outcomes: [RemoteDownloadQueue.Outcome] = []
    }

    @MainActor private var heard = Heard()
    @MainActor private var outcomes: [RemoteDownloadQueue.Outcome] { heard.outcomes }
    @MainActor private var observer: NSObjectProtocol?

    @MainActor override func setUp() async throws {
        stage = Stage()
        suite = "download-queue-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        heard = Heard()
    }

    @MainActor override func tearDown() async throws {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        closedStage?.hold([])
        closedStage = nil
        defaults.removePersistentDomain(forName: suite)
    }

    @MainActor private func makeQueue() -> RemoteDownloadQueue {
        let stage = stage!
        let queue = RemoteDownloadQueue(surroundings: .init(
            fetch: { try await stage.fetch($0) },
            answers: { _ in stage.answers() },
            abandon: { stage.abandon($0.path) },
            write: { stage.write($0, $1) },
            defaults: defaults,
            probeDelays: [.milliseconds(5)]
        ))
        observer = NotificationCenter.default.addObserver(
            forName: RemoteDownloadQueue.didSettle, object: queue, queue: nil
        ) { [heard] note in
            guard let outcome = note.userInfo?[RemoteDownloadQueue.outcomeKey] as? RemoteDownloadQueue.Outcome else { return }
            MainActor.assumeIsolated { heard.outcomes.append(outcome) }
        }
        return queue
    }

    /// A launch after the app was closed mid-download: nothing of the first one is heard any more.
    @MainActor private func relaunchedQueue() -> RemoteDownloadQueue {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        closedStage = stage
        stage = Stage()
        heard = Heard()
        return makeQueue()
    }

    @MainActor private func songs(_ count: Int, on server: String = "srv") -> [String] {
        (1...count).map { RemoteTrackPath(serverID: server, songID: "\($0)").path }
    }

    @MainActor private func wait(_ what: String, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(condition(), what)
    }

    @MainActor func testEverySongArrivesInOrderAndLeavesTheList() async {
        let queue = makeQueue()
        let paths = songs(8)
        queue.add(paths)
        XCTAssertEqual(queue.ledger.fetching.count, RemoteDownloadQueue.parallelism)
        XCTAssertEqual(stage.written, paths)
        await wait("the queue empties") { queue.ledger.isEmpty }
        XCTAssertEqual(Set(stage.starts), Set(paths))
        XCTAssertEqual(stage.written, [])
        XCTAssertEqual(outcomes, [.init(downloaded: 8)])
        XCTAssertEqual(queue.standing, .idle)
    }

    @MainActor func testARelaunchCarriesOnWhereTheAppClosed() async {
        let paths = songs(5)
        stage.hold(Array(paths.dropFirst()))
        let first = makeQueue()
        first.add(paths)
        await wait("the first song arrives") { first.ledger.count == 4 }
        let remembered = stage.written
        XCTAssertEqual(remembered, Array(paths.dropFirst()))

        let second = relaunchedQueue()
        second.restore(remembered)
        await wait("the rest arrives") { second.ledger.isEmpty }
        XCTAssertEqual(outcomes, [.init(downloaded: 4)])
    }

    @MainActor func testAPauseSurvivesARelaunchAndResumeCarriesOn() async {
        let paths = songs(4)
        stage.hold(paths)
        let first = makeQueue()
        first.add(paths)
        first.pause()
        XCTAssertEqual(first.standing, .paused)
        XCTAssertEqual(first.ledger.fetching, [])
        XCTAssertEqual(Set(first.ledger.waiting), Set(paths))

        let second = relaunchedQueue()
        second.restore(paths)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(stage.starts, [])
        XCTAssertEqual(second.standing, .paused)
        second.resume()
        await wait("the songs arrive") { second.ledger.isEmpty }
    }

    @MainActor func testAServerThatWentAwayKeepsItsSongsUntilItAnswers() async {
        let queue = makeQueue()
        stage.setAway(true)
        queue.add(songs(5))
        await wait("the queue waits") { queue.standing == .waitingForConnection }
        XCTAssertEqual(queue.ledger.count, 5)
        XCTAssertEqual(outcomes, [])
        stage.setAway(false)
        await wait("the songs arrive") { queue.ledger.isEmpty }
        XCTAssertEqual(outcomes, [.init(downloaded: 5)])
    }

    @MainActor func testASongTheServerCannotSendIsGivenUpAndTheRestArrives() async {
        let queue = makeQueue()
        let paths = songs(5)
        let broken = RemoteFailure.httpStatus(502, host: "arch")
        stage.fail(paths[0], [broken, broken, broken, broken])
        stage.fail(paths[1], [broken])
        stage.fail(paths[2], [RemoteFailure.server(code: 70, message: "gone")])
        stage.fail(paths[3], [RemoteFailure.songMissing])
        queue.add(paths)
        await wait("the queue empties") { queue.ledger.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertEqual(outcomes.first?.downloaded, 2)
        XCTAssertEqual(outcomes.first?.failed, 2)
        XCTAssertNotNil(outcomes.first?.reason)
        XCTAssertEqual(stage.starts.filter { $0 == paths[0] }.count, 3)
        await wait("the pins are let go") { Set(self.stage.letGo) == [paths[0], paths[2]] }
    }

    @MainActor func testAFullDeviceStopsTheQueueOnceAndResumingTriesAgain() async {
        let queue = makeQueue()
        let paths = songs(6)
        paths.prefix(3).forEach { stage.fail($0, [RemoteFailure.storage]) }
        queue.add(paths)
        await wait("the queue is stuck") { if case .stuck = queue.standing { true } else { false } }
        XCTAssertEqual(queue.ledger.count, 6)
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertEqual(outcomes.first?.left, 6)
        queue.becameActive()
        await wait("the songs arrive") { queue.ledger.isEmpty }
        XCTAssertEqual(outcomes.last?.downloaded, 6)
    }

    @MainActor func testAServerThatRefusesDoesNotHoldUpAnother() async {
        let queue = makeQueue()
        let refused = songs(3, on: "one")
        refused.forEach { stage.fail($0, [RemoteFailure.wrongPassword(host: "one")]) }
        queue.add(refused + songs(4, on: "two"))
        await wait("the other server's songs arrive") { queue.ledger.count == 3 }
        XCTAssertEqual(Set(queue.ledger.paths), Set(refused))
        guard case .stuck = queue.standing else { return XCTFail("the queue says what stands in the way") }
    }

    @MainActor func testStoppingLetsGoWithoutAWord() async {
        let queue = makeQueue()
        let paths = songs(5)
        stage.hold(paths)
        queue.add(paths)
        queue.stop(paths)
        XCTAssertTrue(queue.ledger.isEmpty)
        XCTAssertEqual(stage.written, [])
        await wait("what arrived is let go") { Set(self.stage.letGo) == Set(paths) }
        XCTAssertEqual(outcomes, [])
    }

    @MainActor func testAskingAgainWhilePausedCarriesOn() async {
        let queue = makeQueue()
        let paths = songs(2)
        stage.hold(paths)
        queue.add(paths)
        queue.pause()
        stage.hold([])
        queue.add(paths)
        XCTAssertFalse(queue.isPaused)
        await wait("the songs arrive") { queue.ledger.isEmpty }
    }
}
