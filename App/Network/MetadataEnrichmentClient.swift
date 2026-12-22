import Foundation
import MidgarCore

/// Sends the metadata enrichment requests to Deezer and the servers pictures come from, over a default session with a 15
/// second request timeout and Flaccy's `User-Agent`. Names are asked for in English: Deezer translates "Various Artists" and
/// some artists' names to the language it takes the listener for.
nonisolated struct MetadataEnrichmentClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = [
            "User-Agent": "flaccy/1.0 (https://github.com/guitaripod/flaccy)",
            "Accept-Language": "en",
        ]
        session = URLSession(configuration: config)
    }

    /// What is at `url`, for a `RequestLine` to ask for and make out.
    func data(from url: URL) async throws -> (Data, URLResponse) {
        try await session.data(from: url)
    }
}

nonisolated extension URL {

    /// `address` with `items` as its query. A "+" in a name is sent encoded, because it is read as a space otherwise.
    init?(_ address: String, query items: [URLQueryItem]) {
        var components = URLComponents(string: address)
        components?.queryItems = items
        let encoded = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encoded
        guard let url = components?.url else { return nil }
        self = url
    }
}

nonisolated extension EnrichmentFailure {

    /// What a request that threw `error` says. It never reached its source, so it must not count towards the attempts an
    /// album gets before it is given up on. The error is logged by its code, so an offline pass is recognisable in the log.
    static func unanswered(_ error: any Error) -> EnrichmentFailure {
        MidgarLog.debug("Enrichment request unanswered: \((error as? URLError).map { "URLError \($0.code.rawValue)" } ?? "\(error)")", category: .content)
        return .transport
    }
}
