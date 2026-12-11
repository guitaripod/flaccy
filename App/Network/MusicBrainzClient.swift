import Foundation

/// Reads MusicBrainz's JSON web service for artist pages, one request at a time across the whole app (MusicBrainz
/// allows one a second per client) and with Flaccy's `User-Agent`, which MusicBrainz requires. A busy answer (503)
/// waits and asks again twice before it counts as a failure.
nonisolated struct MusicBrainzClient: Sendable {

    enum Failure: Error, Sendable, Equatable {
        case unreachable
        case busy
        case server(Int)
    }

    static let shared = MusicBrainzClient()

    private static let retryDelays: [Duration] = [.milliseconds(1_500), .milliseconds(3_000)]

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "flaccy/1.0 (https://github.com/guitaripod/flaccy)"]
        session = URLSession(configuration: config)
    }

    /// The answer at `/ws/2/<path>` with `items` and `fmt=json`.
    func json(_ path: String, _ items: [URLQueryItem]) async throws(Failure) -> Data {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "musicbrainz.org"
        components.path = "/ws/2/\(path)"
        components.queryItems = items + [URLQueryItem(name: "fmt", value: "json")]
        guard let url = components.url else { throw .unreachable }
        var attempt = 0
        while true {
            await MusicBrainzPacing.shared.turn()
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(from: url)
            } catch {
                throw .unreachable
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(status) { return data }
            if status == 503, attempt < Self.retryDelays.count {
                try? await Task.sleep(for: Self.retryDelays[attempt])
                attempt += 1
                continue
            }
            throw status == 503 ? .busy : .server(status)
        }
    }
}

/// The one-request-a-second line every MusicBrainz request in the app waits in: the enrichment job's album lookups
/// and the artist pages' profiles alike.
actor MusicBrainzPacing {
    static let shared = MusicBrainzPacing()

    private static let spacing: TimeInterval = 1.0
    private var nextSlot: Date = .distantPast

    func turn() async {
        let now = Date()
        let slot = max(now, nextSlot)
        nextSlot = slot.addingTimeInterval(Self.spacing)
        let wait = slot.timeIntervalSince(now)
        if wait > 0 { try? await Task.sleep(for: .milliseconds(Int(wait * 1000))) }
    }
}
