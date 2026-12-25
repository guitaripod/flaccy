import FlaccyCore
import XCTest

@testable import flaccy

/// The question about a device that wants to join: asked once, one at a time, and gone when nobody waits.
nonisolated final class ServerJoinRequestsTests: XCTestCase {

    private func frame(_ devices: [(id: String, code: String)]) throws -> PlayOnJSON {
        let entries = devices.map { #"{"id":"\#($0.id)","name":"TV \#($0.id)","platform":"tvos","code":"\#($0.code)","createdAtMs":1,"expiresAtMs":2}"# }
        return try JSONDecoder().decode(PlayOnJSON.self, from: Data(#"{"t":"requests","waiting":[\#(entries.joined(separator: ","))]}"#.utf8))
    }

    @MainActor private func requests() -> (ServerJoinRequests, () -> [String?]) {
        let requests = ServerJoinRequests()
        var asked: [String?] = []
        requests.onQuestion = { asked.append($0?.id) }
        return (requests, { asked })
    }

    @MainActor func testARepeatedListAsksOnce() throws {
        let (requests, asked) = requests()
        XCTAssertTrue(requests.take(try frame([("a", "0781")])))
        XCTAssertTrue(requests.take(try frame([("a", "0781")])))
        XCTAssertTrue(requests.take(try frame([("a", "0781"), ("b", "0504")])))
        XCTAssertEqual(asked(), ["a"], "the first question stays on screen while a second device waits")
    }

    @MainActor func testAnAnswerElsewhereTakesTheQuestionAway() throws {
        let (requests, asked) = requests()
        _ = requests.take(try frame([("a", "0781")]))
        _ = requests.take(try frame([]))
        XCTAssertEqual(asked(), ["a", nil])
    }

    @MainActor func testPuttingAQuestionAwayBringsTheNextAndNeverTheSame() throws {
        let (requests, asked) = requests()
        _ = requests.take(try frame([("a", "0781"), ("b", "0504")]))
        requests.dismiss(try XCTUnwrap(requests.waiting.first))
        _ = requests.take(try frame([("a", "0781"), ("b", "0504")]))
        XCTAssertEqual(asked(), ["a", "b"])
    }

    @MainActor func testAScreenThatComesLaterIsAskedAtOnce() throws {
        let requests = ServerJoinRequests()
        _ = requests.take(try frame([("a", "0781")]))
        var asked: [String?] = []
        requests.onQuestion = { asked.append($0?.id) }
        XCTAssertEqual(asked, ["a"])
    }

    @MainActor func testAnotherFrameIsLeftToTheOthers() throws {
        let poke = try JSONDecoder().decode(PlayOnJSON.self, from: Data(#"{"t":"poke","head":3}"#.utf8))
        XCTAssertFalse(ServerJoinRequests().take(poke))
    }
}
