import Foundation

/// Reads the flaccy.link page's JSON over a session with a short timeout: the
/// recipient of a shared link should see the sheet, or a reason, quickly.
nonisolated struct FlaccyLinkClient: Sendable {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        session = URLSession(configuration: configuration)
    }

    func data(from url: URL) async throws -> (Data, URLResponse) {
        try await session.data(from: url)
    }
}
