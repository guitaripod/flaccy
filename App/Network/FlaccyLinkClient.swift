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

    /// Trades a long chart link for its short one: the Worker stores the code
    /// under eight characters and answers `{ "url": … }`.
    func shortChartURL(for long: URL) async throws -> URL {
        guard let host = long.host(), long.pathComponents.count == 3, long.pathComponents[1] == "c",
              let endpoint = URL(string: "https://\(host)/api/c")
        else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint, timeoutInterval: 4)
        request.httpMethod = "POST"
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(long.lastPathComponent.utf8)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        struct Body: Decodable { let url: URL }
        return try JSONDecoder().decode(Body.self, from: data).url
    }
}
