import Foundation

/// Reads MusicBrainz's JSON web service, one request at a time across the whole app and with Flaccy's `User-Agent`, which
/// MusicBrainz requires.
nonisolated struct MusicBrainzClient: Sendable {

    static let shared = MusicBrainzClient(line: RequestPacing.musicBrainz)

    private let address: String
    private let line: any RequestLine
    private let session: URLSession

    /// An `address` of its own lets a test stand in for the service.
    init(address: String = "https://musicbrainz.org", line: any RequestLine) {
        self.address = address
        self.line = line
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "flaccy/1.0 (https://github.com/guitaripod/flaccy)"]
        session = URLSession(configuration: config)
    }

    /// The answer at `/ws/2/<path>` with `items` and `fmt=json`.
    func json(_ path: String, _ items: [URLQueryItem]) async throws(EnrichmentFailure) -> Data {
        let items = items + [URLQueryItem(name: "fmt", value: "json")]
        guard let url = URL("\(address)/ws/2/\(path)", query: items) else { throw .notFound }
        return try await line.answer { try await session.data(from: url) }
    }
}
