import FlaccyCore
import XCTest
@testable import flaccy

nonisolated extension RequestPacing {

    /// A line without a gap or a rest, for the stand-ins of tests.
    static var open: RequestPacing { RequestPacing(gap: .zero, tries: 5, unsaidRest: .zero) }
}

/// The line requests to one service wait in, and the patience a busy service is asked with. The Rust twin proves the same in
/// `linux/library/src/pacing.rs`.
nonisolated final class RequestPacingTests: XCTestCase {

    private let clock = ContinuousClock()

    func testRequestsLeaveAGapWhoeverSendsThem() async throws {
        let line = RequestPacing(gap: .milliseconds(80))
        let began = clock.now
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { try await line.turn() } }
            try await group.waitForAll()
        }
        XCTAssertGreaterThanOrEqual(clock.now - began, .milliseconds(240))
    }

    func testAShortRestIsWaitedForAndALongOneIsNot() async throws {
        let line = RequestPacing(gap: .zero)
        await line.rest(for: .milliseconds(200))
        let began = clock.now
        try await line.turn()
        XCTAssertGreaterThanOrEqual(clock.now - began, .milliseconds(190))

        await line.rest(for: .seconds(60))
        do {
            try await line.turn()
            XCTFail("a rest of a minute was waited for")
        } catch {
            XCTAssertEqual(error, .rateLimited)
        }
        XCTAssertLessThan(clock.now - began, .seconds(5))
    }

    func testARequestAlreadyInLineWaitsOutARestThatBegins() async throws {
        let line = RequestPacing(gap: .milliseconds(100))
        try await line.turn()
        let began = clock.now
        async let waiting: Void = line.turn()
        try await Task.sleep(for: .milliseconds(30))
        await line.rest(for: .milliseconds(300))
        try await waiting
        XCTAssertGreaterThanOrEqual(clock.now - began, .milliseconds(320))
    }

    /// How one question to a service that answers with each of `answers` in turn, the last one from then on, ends in `line`,
    /// and how often it was put. An answer of 200 whose body is "busy" says so in so many words.
    private func ask(
        _ answers: [(status: Int, body: String)], in line: any RequestLine = RequestPacing.open
    ) async -> (failure: EnrichmentFailure?, times: Int) {
        var left = answers
        var times = 0
        do {
            _ = try await line.answer {
                times += 1
                let answer = left.count > 1 ? left.removeFirst() : left[0]
                let response = HTTPURLResponse(
                    url: URL(filePath: "/"), statusCode: answer.status, httpVersion: nil,
                    headerFields: answer.status == 429 ? ["Retry-After": "0"] : nil
                )
                return (Data(answer.body.utf8), response ?? URLResponse())
            } refusal: { data, status in
                EnrichmentFailure(status: status) ?? (data == Data("busy".utf8) ? .rateLimited : nil)
            }
            return (nil, times)
        } catch {
            return (error, times)
        }
    }

    func testABusyServiceIsAskedAgainAndABrokenOneIsNot() async throws {
        for (answers, failure, times) in [
            ([(503, ""), (503, ""), (200, "busy"), (200, "{}")], nil, 4), ([(503, "")], .rateLimited, 5),
            ([(500, "")], .rateLimited, 1), ([(404, "")], .notFound, 1), ([(511, "")], .transport, 1),
        ] as [([(Int, String)], EnrichmentFailure?, Int)] {
            let asked = await ask(answers)
            XCTAssertEqual(asked.failure, failure, "\(answers)")
            XCTAssertEqual(asked.times, times, "\(answers)")
        }
    }

    func testAServiceIsLeftAloneForAsLongAsItAsks() async throws {
        let began = clock.now
        let asked = await ask([(429, ""), (200, "{}")])
        XCTAssertNil(asked.failure)
        XCTAssertEqual(asked.times, 2)
        XCTAssertGreaterThanOrEqual(clock.now - began, .seconds(1))
    }

    func testAJobLeavesAServiceAloneThatStaysBusyAndAPersonDoesNot() async throws {
        let line = RequestPacing.open
        let job = JobLine(line)
        for _ in 0..<BusyRest.runBeforeResting {
            let asked = await ask([(503, "")], in: job)
            XCTAssertEqual(asked.times, 5)
        }
        let resting = await ask([(200, "{}")], in: job)
        XCTAssertEqual(resting.failure, .rateLimited)
        XCTAssertEqual(resting.times, 0)
        let person = await ask([(200, "{}")], in: line)
        XCTAssertNil(person.failure)

        let other = JobLine(line)
        for answer in [(503, ""), (503, ""), (404, ""), (503, ""), (503, "")] { _ = await ask([answer], in: other) }
        let answered = await ask([(200, "{}")], in: other)
        XCTAssertNil(answered.failure)
    }
}
