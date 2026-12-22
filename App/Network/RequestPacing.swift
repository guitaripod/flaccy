import FlaccyCore
import Foundation
import os

/// Where the requests to one service wait for their turn.
nonisolated protocol RequestLine: Sendable {

    /// The body the service answers `request` with, sent when its turn comes and again while the service is too busy for it.
    /// `refusal` says from a body and its status why that is no answer: some services refuse in one that looks well.
    func answer(
        to request: () async throws -> (Data, URLResponse),
        refusal: (_ data: Data, _ status: Int) -> EnrichmentFailure?
    ) async throws(EnrichmentFailure) -> Data
}

nonisolated extension RequestLine {

    /// The same for a service that refuses with its status alone.
    func answer(to request: () async throws -> (Data, URLResponse)) async throws(EnrichmentFailure) -> Data {
        try await answer(to: request) { _, status in EnrichmentFailure(status: status) }
    }
}

/// The line every request to one service waits in, whoever sends it: a gap between two requests, the rest a service that is
/// too busy asks for, and how often one question is put to it. Mirrors `Gate` in `linux/library/src/pacing.rs`.
actor RequestPacing: RequestLine {

    /// MusicBrainz serves one request a second to an identified client and refuses one that goes faster. At its busiest it
    /// turns two of three requests away whoever sends them, so one refusal says little about the next request.
    static let musicBrainz = RequestPacing(gap: .milliseconds(1_100), tries: 5)

    /// Deezer's search allows about fifty requests in five seconds, after which a full count is an empty one.
    static let deezer = RequestPacing(gap: .milliseconds(250), unsaidRest: .seconds(5))

    /// The Cover Art Archive has no limit of its own but is often in trouble.
    static let coverArtArchive = RequestPacing(gap: .milliseconds(200))

    /// The picture servers of Last.fm and Deezer.
    static let pictures = RequestPacing(gap: .milliseconds(200))

    /// Last.fm asks a client not to make several requests a second for long.
    static let lastFM = RequestPacing(gap: .milliseconds(250))

    /// How long a request waits for a service that is resting before it counts as too busy.
    private static let patience: Duration = .seconds(10)

    /// How much longer than asked a rest lasts, at most, so devices that were refused together do not return together.
    private static let jitter = 0.3

    /// The longest rest a service is taken at its word for, in seconds.
    private static let longestRest = 600

    private let gap: Duration
    private let tries: Int
    private let unsaidRest: Duration
    private var nextTurn = ContinuousClock.now
    private var restingUntil = ContinuousClock.now

    /// A service is asked one question up to `tries` times and left alone for `unsaidRest` in between when it does not say
    /// how long.
    init(gap: Duration, tries: Int = 2, unsaidRest: Duration = .seconds(2)) {
        self.gap = gap
        self.tries = tries
        self.unsaidRest = unsaidRest
    }

    /// Waits for this request's turn, or throws when the service asked to be left alone for longer than anybody waits. A
    /// request that was already in line when a rest began waits that out too.
    func turn() async throws(EnrichmentFailure) {
        while true {
            let now = ContinuousClock.now
            guard restingUntil - now <= Self.patience else { throw .rateLimited }
            let turn = max(now, nextTurn, restingUntil)
            nextTurn = turn + gap
            guard turn > now else { return }
            do { try await Task.sleep(until: turn, clock: .continuous) } catch { throw .transport }
            if restingUntil <= .now { return }
        }
    }

    /// The service said to slow down: nothing is sent to it for `rest`.
    func rest(for rest: Duration) {
        restingUntil = max(restingUntil, .now + rest * Double.random(in: 1...(1 + Self.jitter)))
    }

    /// A service that is broken is not asked again, since the same question breaks it again; one that is too busy is.
    nonisolated func answer(
        to request: () async throws -> (Data, URLResponse),
        refusal: (_ data: Data, _ status: Int) -> EnrichmentFailure?
    ) async throws(EnrichmentFailure) -> Data {
        for _ in 0..<tries {
            try await turn()
            let data: Data, response: URLResponse
            do { (data, response) = try await request() } catch { throw .unanswered(error) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let failure = refusal(data, status) else { return data }
            guard failure == .rateLimited, status < 500 || status == 503 else { throw failure }
            await rest(for: Self.rest(askedFor: response) ?? unsaidRest)
        }
        throw .rateLimited
    }

    /// How long a refusing service asked to be left alone, nil when it did not say.
    private static func rest(askedFor response: URLResponse) -> Duration? {
        let said = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
        guard let seconds = said.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        return .seconds(min(max(seconds, 1), longestRest))
    }
}

/// The line of one service as a job waits in it: not at all for a minute once the service was too busy for several questions
/// in a row. It counts as busy meanwhile, so nothing waits on it that another service can answer. Mirrors `Service` in
/// `linux/library/src/pacing.rs`.
nonisolated final class JobLine: RequestLine {
    private let line: RequestPacing
    private let rest = OSAllocatedUnfairLock(initialState: BusyRest())

    init(_ line: RequestPacing) {
        self.line = line
    }

    func answer(
        to request: () async throws -> (Data, URLResponse),
        refusal: (_ data: Data, _ status: Int) -> EnrichmentFailure?
    ) async throws(EnrichmentFailure) -> Data {
        if rest.withLock({ $0.isResting(at: Date()) }) { throw .rateLimited }
        do {
            let data = try await line.answer(to: request, refusal: refusal)
            rest.withLock { $0.answered() }
            return data
        } catch {
            rest.withLock { if error == .rateLimited { $0.wasTooBusy(at: Date()) } else { $0.answered() } }
            throw error
        }
    }
}
