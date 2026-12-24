import Foundation

/// Reads Discover's files from flaccy-api. The same whole files go to everyone, and an album's details come together with
/// those of some thirty others, so what is asked for says nothing of the person asking.
nonisolated struct DiscoverClient: Sendable {

    enum File: Hashable, Sendable {
        case catalog
        case feed
        /// What a country buys and plays, by its two letters in lower case.
        case charts(String)
        /// The details of the albums of one shard, by its three digits from `Discover.shard`.
        case albums(String)

        var path: String {
            switch self {
            case .catalog: "catalog"
            case .feed: "feed"
            case .charts(let country): "charts/\(country)"
            case .albums(let shard): "albums/\(shard)"
            }
        }
    }

    enum Answer: Sendable {
        /// What the tag stood for still stands.
        case unchanged
        case changed(Data, tag: String)
        /// There is no such file, as for the charts of a country Apple keeps none of.
        case missing
    }

    enum Failure: Error, Sendable, Equatable {
        case unreachable
        case server(Int)
    }

    /// Keeps no cache of its own: `DiscoverFiles` holds what was read, with its tag.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration)
    }()

    private let baseURL: URL?
    private let covers: URL?

    /// `baseURL` stands in for flaccy-api, and `covers` for where Apple keeps its pictures, in tests and in a debug launch
    /// with `FLACCY_DISCOVER_URL` and `FLACCY_DISCOVER_COVERS`.
    init(baseURL: URL? = DiscoverClient.standIn, covers: URL? = DiscoverClient.coversStandIn) {
        self.baseURL = baseURL
        self.covers = covers
    }

    /// Asks for `file`, sending the tag of what is kept so an answer that has not changed costs a few bytes.
    func read(_ file: File, tag: String?) async throws(Failure) -> Answer {
        var request = request(for: file)
        if let tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        guard let (data, response) = try? await Self.session.data(for: request), let http = response as? HTTPURLResponse else { throw .unreachable }
        switch http.statusCode {
        case 200: return .changed(data, tag: http.value(forHTTPHeaderField: "ETag") ?? "")
        case 304: return .unchanged
        case 404: return .missing
        default: throw .server(http.statusCode)
        }
    }

    /// The bytes of a cover, or `nil` when it cannot be had.
    func picture(_ address: URL) async -> Data? {
        guard let (data, response) = try? await Self.session.data(from: covers.map { $0.appending(path: address.path()) } ?? address),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private func request(for file: File) -> URLRequest {
        let path = "v1/discover/\(file.path)"
        if let baseURL { return URLRequest(url: baseURL.appending(path: path)) }
        let api = FlaccyAPIClient()
        return api.downloadRequest(url: api.url(path: path))
    }

    private static let standIn = address(in: "FLACCY_DISCOVER_URL")
    /// Where the drawn covers of the demo's invented catalogue come from.
    private static let coversStandIn = address(in: "FLACCY_DISCOVER_COVERS")

    private static func address(in variable: String) -> URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment[variable].flatMap(URL.init(string:))
        #else
        nil
        #endif
    }
}
