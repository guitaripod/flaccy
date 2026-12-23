import Combine
import GRDB
import XCTest
@testable import FlaccyEngine
@testable import flaccy

/// Recap against songs heard after it was first read. Its tab is opened once behind the launch screen and kept from then
/// on, so what it read there must not be what it shows for the rest of the day.
nonisolated final class RecapFreshnessTests: XCTestCase {

    private static let title = "Rainlight over Pier Nine"

    override func tearDown() async throws {
        try await DatabaseManager.shared.dbQueue.write { db in
            try db.execute(sql: "DELETE FROM scrobbles WHERE trackTitle = ?", arguments: [Self.title])
        }
        try await super.tearDown()
    }

    @MainActor func testASongHeardWhileRecapIsAwayCountsWhenItComesBack() async throws {
        let recap = ChartsViewModel(initialPeriod: .week)
        let before = try await plays(in: recap) { recap.setOnScreen(true) }
        recap.setOnScreen(false)
        await hearASong()
        let after = try await plays(in: recap) { recap.setOnScreen(true) }
        XCTAssertEqual(after, before + 1)
    }

    @MainActor func testASongHeardWhileRecapIsOpenCountsAtOnce() async throws {
        let recap = ChartsViewModel(initialPeriod: .week)
        let before = try await plays(in: recap) { recap.setOnScreen(true) }
        let after = try await plays(in: recap) { await hearASong() }
        XCTAssertEqual(after, before + 1)
    }

    @MainActor func testRecapIsNotReadAgainWhenNothingWasHeard() async throws {
        let recap = ChartsViewModel(initialPeriod: .week)
        _ = try await plays(in: recap) { recap.setOnScreen(true) }
        recap.setOnScreen(false)
        var readings = 0
        let listener = recap.dataPublisher.dropFirst().sink { _ in readings += 1 }
        recap.setOnScreen(true)
        try await Task.sleep(for: .milliseconds(300))
        listener.cancel()
        XCTAssertEqual(readings, 0)
    }

    @MainActor private func hearASong() async {
        await AudioPlayer.store(
            ScrobbleRecord(
                trackTitle: Self.title, artist: "Meridian Wolde", albumTitle: "Harbour Tapes",
                timestamp: Date(), duration: 214, submitted: true
            ),
            playCountTrackID: nil
        )
    }

    /// The number of plays in the next snapshot Recap publishes once `act` has happened.
    @MainActor private func plays(in recap: ChartsViewModel, after act: @MainActor () async -> Void) async throws -> Int {
        let arrived = expectation(description: "Recap was read")
        var counted: Int?
        let listener = recap.dataPublisher.dropFirst().compactMap { $0 }.first().sink { snapshot in
            counted = snapshot.totalPlays
            arrived.fulfill()
        }
        await act()
        await fulfillment(of: [arrived], timeout: 8)
        listener.cancel()
        return try XCTUnwrap(counted)
    }
}
