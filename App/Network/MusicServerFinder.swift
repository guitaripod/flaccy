import FlaccyCore
import Foundation

/// Looks for the music server a person means by the address they typed: at the address itself, then wherever
/// `ServerAddress.alternatives` says it may be instead. Every place is asked at once and nobody is signed in, so no name,
/// password or key reaches a machine before it has shown that it is a music server.
nonisolated struct MusicServerFinder: Sendable {

    enum Found: Equatable, Sendable {
        case subsonic(URL)
        /// A Jellyfin server Subsonic apps can't play yet, because it lacks the plugin that speaks their language.
        case jellyfin(URL)
        /// Something else that answers there, such as a router's page.
        case website(URL)
    }

    struct Page: Sendable {
        /// How a port that expects encryption turns away a request without it.
        static let badRequest = 400

        let status: Int
        let body: Data
    }

    /// Whatever answers at a URL, with any HTTP status; nil when nothing does.
    typealias Fetch = @Sendable (URL) async -> Page?

    private enum Answer { case subsonic, jellyfin, website, silence }

    private struct JellyfinInfo: Decodable {
        let productName: String

        enum CodingKeys: String, CodingKey { case productName = "ProductName" }
    }

    private static let patience: TimeInterval = 5
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = patience
        configuration.timeoutIntervalForResource = patience
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    private let fetch: Fetch

    init(fetch: @escaping Fetch = { await Self.page(at: $0) }) {
        self.fetch = fetch
    }

    private static func page(at url: URL) async -> Page? {
        guard let (body, response) = try? await session.data(from: url), let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        return Page(status: status, body: body)
    }

    /// The first place, in the order worth looking, that is a Subsonic server; without one, the first that is a Jellyfin,
    /// then the first that is anything at all. Nil when nothing answers within a few seconds.
    func find(from address: String) async -> Found? {
        guard let typed = ServerAddress.normalize(address) else { return nil }
        let places = [typed] + ServerAddress.alternatives(to: address)
        return await withTaskGroup(of: (Int, Answer).self) { group in
            for (rank, place) in places.enumerated() {
                group.addTask { (rank, await answer(at: place)) }
            }
            var answers = [Answer?](repeating: nil, count: places.count)
            for await (rank, answer) in group {
                answers[rank] = answer
                guard let first = answers.prefix(while: { $0 != nil }).firstIndex(of: .subsonic) else { continue }
                group.cancelAll()
                return .subsonic(places[first])
            }
            return answers.firstIndex(of: .jellyfin).map { .jellyfin(places[$0]) }
                ?? answers.firstIndex(of: .website).map { .website(places[$0]) }
        }
    }

    private func answer(at place: URL) async -> Answer {
        guard let greeting = await fetch(SubsonicRequest.unsigned(base: place, method: "ping")) else { return .silence }
        if (try? SubsonicResponse.decode(greeting.body)) != nil { return .subsonic }
        if let info = await fetch(place.appending(path: "System/Info/Public")),
           let name = try? JSONDecoder().decode(JellyfinInfo.self, from: info.body).productName,
           name.lowercased().contains("jellyfin") {
            return .jellyfin
        }
        return greeting.status == Page.badRequest ? .silence : .website
    }
}
