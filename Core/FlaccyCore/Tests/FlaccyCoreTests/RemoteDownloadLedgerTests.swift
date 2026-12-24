import XCTest
@testable import FlaccyCore

final class RemoteDownloadLedgerTests: XCTestCase {

    private let anyServer: (String) -> Bool = { _ in false }

    func testSongsAreFetchedInTheOrderTheyWereAskedFor() {
        var ledger = RemoteDownloadLedger()
        XCTAssertEqual(ledger.add(["a", "b", "c", "d"]), ["a", "b", "c", "d"])
        XCTAssertEqual(ledger.start(limit: 3, held: anyServer), ["a", "b", "c"])
        XCTAssertEqual(ledger.start(limit: 3, held: anyServer), [])
        ledger.remove(["b"])
        XCTAssertEqual(ledger.start(limit: 3, held: anyServer), ["d"])
        XCTAssertEqual(ledger.paths, ["a", "c", "d"])
    }

    func testASongAskedForTwiceIsFetchedOnce() {
        var ledger = RemoteDownloadLedger()
        ledger.add(["a", "b", "a"])
        _ = ledger.start(limit: 1, held: anyServer)
        XCTAssertEqual(ledger.add(["a", "c", "b"]), ["c"])
        XCTAssertEqual(ledger.paths, ["a", "b", "c"])
        XCTAssertEqual(ledger.count, 3)
    }

    func testAHeldServerLetsTheOthersPassAndKeepsItsPlace() {
        var ledger = RemoteDownloadLedger()
        ledger.add(["x/1", "x/2", "y/1"])
        XCTAssertEqual(ledger.start(limit: 2, held: { $0.hasPrefix("x/") }), ["y/1"])
        XCTAssertEqual(ledger.start(limit: 2, held: anyServer), ["x/1"])
        XCTAssertEqual(ledger.waiting, ["x/2"])
    }

    func testAnInterruptedSongComesNextAndAFailedOneLast() {
        var ledger = RemoteDownloadLedger()
        ledger.add(["a", "b", "c"])
        _ = ledger.start(limit: 2, held: anyServer)
        ledger.resume("b")
        ledger.retryLater("a")
        XCTAssertEqual(ledger.waiting, ["b", "c", "a"])
        XCTAssertEqual(ledger.fetching, [])
    }

    func testASongTakenOutWhileItIsFetchedDoesNotComeBack() {
        var ledger = RemoteDownloadLedger()
        ledger.add(["a"])
        _ = ledger.start(limit: 1, held: anyServer)
        ledger.remove(["a", "unknown"])
        ledger.resume("a")
        ledger.retryLater("a")
        XCTAssertTrue(ledger.isEmpty)
        XCTAssertEqual(ledger.waiting, [])
    }

    func testNoOrderOfEventsLosesOrDoublesASong() {
        var random = SplitMix(state: 20_261_224)
        for _ in 0..<200 {
            var ledger = RemoteDownloadLedger()
            var wanted: Set<String> = []
            for _ in 0..<60 {
                let path = "s\(random.next() % 3)/\(random.next() % 12)"
                switch random.next() % 6 {
                case 0, 1: ledger.add([path]); wanted.insert(path)
                case 2:
                    let server = "s\(random.next() % 3)/"
                    _ = ledger.start(limit: 3) { $0.hasPrefix(server) }
                case 3: ledger.resume(path)
                case 4: ledger.retryLater(path)
                default: ledger.remove([path]); wanted.remove(path)
                }
                XCTAssertEqual(ledger.paths.count, wanted.count)
                XCTAssertEqual(Set(ledger.paths), wanted)
                XCTAssertEqual(ledger.count, wanted.count)
                XCTAssertLessThanOrEqual(ledger.fetching.count, 3)
            }
        }
    }

    func testAListSaysWhatItsDownloadButtonOffers() {
        XCTAssertEqual(RemoteDownloadProgress.of(total: 0, downloaded: 0, queued: 0), .nothingToDownload)
        XCTAssertEqual(RemoteDownloadProgress.of(total: 5, downloaded: 2, queued: 0), .available(missing: 3))
        XCTAssertEqual(RemoteDownloadProgress.of(total: 5, downloaded: 2, queued: 3), .running(done: 2, total: 5))
        XCTAssertEqual(RemoteDownloadProgress.of(total: 5, downloaded: 2, queued: 1), .running(done: 2, total: 3))
        XCTAssertEqual(RemoteDownloadProgress.of(total: 5, downloaded: 5, queued: 0), .complete(total: 5))
    }

    func testAConversionCountsForWhatItTakes() {
        XCTAssertEqual(RemoteDownloadQuality.original.expectedBytes(size: 30_000_000, duration: 240), 30_000_000)
        XCTAssertEqual(RemoteDownloadQuality.aac256.expectedBytes(size: 30_000_000, duration: 240), 7_680_000)
        XCTAssertEqual(RemoteDownloadQuality.aac128.expectedBytes(size: nil, duration: 240), 3_840_000)
        XCTAssertEqual(RemoteDownloadQuality.aac256.expectedBytes(size: 5_000_000, duration: 240), 5_000_000)
        XCTAssertEqual(RemoteDownloadQuality.aac256.expectedBytes(size: 5_000_000, duration: 0), 5_000_000)
    }
}

/// A small seeded generator, so a failing order of events can be run again. The Rust mirror draws the same numbers.
private struct SplitMix {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
