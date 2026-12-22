import XCTest
@testable import FlaccyCore

/// Mirrored in `linux/shared/src/playback_failure.rs`.
final class PlaybackFailureRunTests: XCTestCase {

    func testASongThatCannotPlayIsLeftForTheNextOne() {
        var run = PlaybackFailureRun()
        XCTAssertEqual(run.songFailed(at: 3, position: 42, queueCount: 10, repeatsAll: false), 4)
        XCTAssertEqual(run.count, 1)
        XCTAssertEqual(run.start, PlaybackFailureRun.Place(index: 3, position: 42))
    }

    func testARunRemembersWhereItBegan() {
        var run = PlaybackFailureRun()
        _ = run.songFailed(at: 3, position: 42, queueCount: 10, repeatsAll: false)
        XCTAssertEqual(run.songFailed(at: 4, position: 0, queueCount: 10, repeatsAll: false), 5)
        XCTAssertEqual(run.count, 2)
        XCTAssertEqual(run.start, PlaybackFailureRun.Place(index: 3, position: 42))
    }

    func testTheLastSongOfAQueueIsTheEndUnlessItRepeats() {
        var once = PlaybackFailureRun()
        XCTAssertNil(once.songFailed(at: 9, position: 0, queueCount: 10, repeatsAll: false))
        var round = PlaybackFailureRun()
        XCTAssertEqual(round.songFailed(at: 9, position: 0, queueCount: 10, repeatsAll: true), 0)
    }

    func testAQueueThatRepeatsIsTriedOnceAndNoMore() {
        var run = PlaybackFailureRun()
        XCTAssertEqual(run.songFailed(at: 1, position: 0, queueCount: 3, repeatsAll: true), 2)
        XCTAssertEqual(run.songFailed(at: 2, position: 0, queueCount: 3, repeatsAll: true), 0)
        XCTAssertNil(run.songFailed(at: 0, position: 0, queueCount: 3, repeatsAll: true))
    }

    func testAQueueOfOneStopsAtOnce() {
        var run = PlaybackFailureRun()
        XCTAssertNil(run.songFailed(at: 0, position: 0, queueCount: 1, repeatsAll: true))
        XCTAssertEqual(run.count, 1)
    }

    func testALongQueueIsGivenUpAfterTheLimit() {
        var run = PlaybackFailureRun()
        for index in 0..<(PlaybackFailureRun.limit - 1) {
            XCTAssertEqual(run.songFailed(at: index, position: 0, queueCount: 5_000, repeatsAll: false), index + 1)
        }
        XCTAssertNil(run.songFailed(at: PlaybackFailureRun.limit - 1, position: 0, queueCount: 5_000, repeatsAll: false))
        XCTAssertEqual(run.count, PlaybackFailureRun.limit)
    }

    func testASecondOfMusicEndsTheRun() {
        var run = PlaybackFailureRun()
        _ = run.songFailed(at: 3, position: 42, queueCount: 10, repeatsAll: false)
        run.played(0.25)
        run.played(0.25)
        run.played(0.25)
        XCTAssertEqual(run.count, 1)
        run.played(0.25)
        XCTAssertEqual(run, PlaybackFailureRun())
    }

    func testASeekAndAStandstillAreNotMusic() {
        var run = PlaybackFailureRun()
        _ = run.songFailed(at: 3, position: 42, queueCount: 10, repeatsAll: false)
        run.played(90)
        run.played(0)
        run.played(-12)
        XCTAssertEqual(run.count, 1)
    }

    func testMusicHeardBeforeTheNextFailureDoesNotCarryOver() {
        var run = PlaybackFailureRun()
        _ = run.songFailed(at: 3, position: 42, queueCount: 10, repeatsAll: false)
        run.played(0.75)
        _ = run.songFailed(at: 4, position: 0.75, queueCount: 10, repeatsAll: false)
        run.played(0.5)
        XCTAssertEqual(run.count, 2)
    }
}
