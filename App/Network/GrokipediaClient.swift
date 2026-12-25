import FlaccyCore
import Foundation

/// Reads Grokipedia's API for the Meaning sheet: a full-text search for a
/// song's article, then the article's markdown preview. Mirrors the Linux
/// lookup in `linux/src/meaning/grokipedia.rs`.
nonisolated struct GrokipediaClient: Sendable {

    struct SearchResult: Sendable, Equatable {
        let slug: String
        let title: String
    }

    struct Article: Sendable, Equatable {
        let slug: String
        let title: String
        let url: String
        let content: String
    }

    /// Why Grokipedia gave no answer, as opposed to answering that it has no
    /// article about the song.
    enum Failure: Error, Sendable, Equatable {
        case unreachable
        case timedOut
        case server(Int)
    }

    private let session: URLSession
    private let baseURL: URL

    init(baseURL: URL = URL(string: "https://grokipedia.com")!) {
        self.baseURL = baseURL
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        session = URLSession(configuration: config)
    }

    private static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "flaccy/\(version) (https://github.com/guitaripod/flaccy)"
    }

    /// Grokipedia's results for `query`, in its own ranking.
    func search(_ query: String) async throws(Failure) -> [SearchResult] {
        let reply: SearchReply = try await get(
            path: "/api/full-text-search",
            items: [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "limit", value: String(MeaningGrokipedia.searchLimit)),
                URLQueryItem(name: "offset", value: "0"),
            ]
        )
        return (reply.results ?? []).prefix(MeaningGrokipedia.searchLimit).map {
            SearchResult(slug: $0.slug, title: $0.title)
        }
    }

    /// The article's preview, or `nil` when Grokipedia has no page for `slug`.
    func article(_ slug: String) async throws(Failure) -> Article? {
        let reply: PreviewReply = try await get(
            path: "/api/page-preview",
            items: [URLQueryItem(name: "slug", value: slug)]
        )
        guard reply.found == true, let page = reply.page,
              !page.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        let url = "\(baseURL.absoluteString)/page/\(slug)"
        return Article(slug: slug, title: page.title, url: url, content: page.content)
    }

    /// Whether Grokipedia has the page at `url`, asked with a HEAD request so a story offers Grokipedia only where
    /// the link leads somewhere. Anything but a 200 (a missing page, an error, no network) reads as no page, and
    /// Wikipedia stands in.
    func hasPage(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Grokipedia's page about what the English Wikipedia calls `title`, `nil` when it has none or does not answer.
    func page(titled title: String) async -> URL? {
        for url in Grokipedia.pageURLs(title: title) where await hasPage(url) { return url }
        return nil
    }

    private func get<Reply: Decodable>(path: String, items: [URLQueryItem]) async throws(Failure) -> Reply {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.path += path
        components?.queryItems = items
        guard let url = components?.url else { throw .unreachable }
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw .timedOut
        } catch {
            throw .unreachable
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw .server(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(Reply.self, from: data)
        } catch {
            throw .unreachable
        }
    }

    private struct SearchReply: Decodable {
        let results: [Page]?
        struct Page: Decodable {
            let slug: String
            let title: String
        }
    }

    private struct PreviewReply: Decodable {
        let found: Bool?
        let page: Page?
        struct Page: Decodable {
            let title: String
            let content: String
        }
    }
}
