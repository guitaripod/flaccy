import FlaccyCore
import XCTest
@testable import flaccy

/// How the questions put to lrclib add up to one answer, driven by scripted
/// replies instead of a network. The Rust client proves the same rules in
/// `linux/src/lyrics.rs`.
nonisolated final class LyricsLookupTests: XCTestCase {

    private let found = LyricsService.Remote.found(
        LyricsService.Fetched(synced: "[00:01.00]words", plain: nil, lyricsfile: nil, instrumental: false)
    )

    private func run(
        track: String = "Song", answers: [LyricsService.Remote]
    ) async -> (outcome: String, asked: Int) {
        var asked = 0
        let remote = await LyricsService.lookup(track: track, artist: "Artist", album: "Album") { _ in
            defer { asked += 1 }
            return asked < answers.count ? answers[asked] : .missing
        }
        return (Self.describe(remote), asked)
    }

    private static func describe(_ remote: LyricsService.Remote) -> String {
        switch remote {
        case .found: return "found"
        case .missing: return "missing"
        case .failed(let failure): return "failed \(failure)"
        }
    }

    func testADurationIsSentOnlyWithinWhatLrclibAccepts() {
        XCTAssertNil(LyricsService.durationParameter(0))
        XCTAssertNil(LyricsService.durationParameter(0.4))
        XCTAssertNil(LyricsService.durationParameter(.nan))
        XCTAssertEqual(LyricsService.durationParameter(214.6), 215)
        XCTAssertEqual(LyricsService.durationParameter(3600), 3600)
        XCTAssertNil(LyricsService.durationParameter(3604))
    }

    func testABusyAnswerLetsThePlainerQuestionFindTheSong() async {
        let result = await run(answers: [.failed(.server(503)), found])
        XCTAssertEqual(result.outcome, "found")
        XCTAssertEqual(result.asked, 2)
    }

    func testQuestionsThatWereAllBusyMakeTheLookupAFailureNotAMiss() async {
        let result = await run(answers: [.failed(.server(503)), .missing, .missing])
        XCTAssertEqual(result.outcome, "failed server(503)")
        XCTAssertEqual(result.asked, 3)
    }

    func testALookupWhereEveryQuestionWasAnsweredEmptyIsAMiss() async {
        let result = await run(answers: [])
        XCTAssertEqual(result.outcome, "missing")
        XCTAssertEqual(result.asked, 3)
    }

    func testAServerThatIsNotAnsweringEndsTheLookupAtOnce() async {
        let failures: [LyricsFailure] = [.unreachable, .timedOut, .busy, .server(502), .rejected(403)]
        for failure in failures {
            let result = await run(answers: [.failed(failure)])
            XCTAssertEqual(result.outcome, "failed \(failure)")
            XCTAssertEqual(result.asked, 1, "\(failure)")
        }
    }

    func testADecoratedTitleAddsAQuestionWithTheEditionRemoved() async {
        let result = await run(track: "Song (Remastered 2011)", answers: [])
        XCTAssertEqual(result.outcome, "missing")
        XCTAssertEqual(result.asked, 4)
    }

    func testAFlaccyServersAnswerIsKeptLikeAnLrclibOne() throws {
        let answer = FlaccyServerLyrics(status: "found", synced: "[00:01.00]Rise", lyricsfile: "version: 1.0")
        guard case .found(let fetched) = LyricsService.remote(from: answer) else { return XCTFail("a found answer is lyrics") }
        XCTAssertEqual(fetched.synced, "[00:01.00]Rise")
        XCTAssertEqual(fetched.lyricsfile, "version: 1.0")
        XCTAssertEqual(Self.describe(LyricsService.remote(from: FlaccyServerLyrics(status: "missing"))), "missing")
        XCTAssertFalse(FlaccyServerLyrics(status: "pending").isSettled, "a pending answer sends the question to lrclib")
        XCTAssertFalse(FlaccyServerLyrics(status: "off").isSettled)
    }

    func testTheServersLyricsAnswerDecodesWithoutTheFieldsItLeavesOut() throws {
        let answer = try JSONDecoder().decode(FlaccyServerLyrics.self, from: Data(#"{"status":"found","instrumental":true}"#.utf8))
        XCTAssertEqual(answer, FlaccyServerLyrics(status: "found", instrumental: true))
    }
}
