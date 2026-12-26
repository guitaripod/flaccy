import FlaccyCore
import Foundation

/// Asks the picture catalogs `BackdropSearch` knows and loads what they list. Nothing here costs money or needs a key.
nonisolated struct BackdropPictureClient: Sendable {

    private static let maximumBytes = 25 * 1024 * 1024
    private static let fetcher = BoundedHTTPSFetcher(maximumBytes: maximumBytes)
    private static let breather = Duration.seconds(1)

    /// What `catalog` has for `words`, nil when it did not answer. Wikimedia's search turns some requests away for a moment,
    /// so it is asked twice.
    func pictures(_ words: String, from catalog: BackdropSearch.Catalog, artist: String?) async -> [BackdropPicture]? {
        guard let url = BackdropSearch.request(words, from: catalog) else { return nil }
        let tries = catalog == .commons ? 2 : 1
        for attempt in 1...tries {
            if let answer = try? await data(from: url),
               let pictures = BackdropSearch.pictures(in: answer, from: catalog, words: words, artist: artist) {
                return pictures
            }
            guard attempt < tries, (try? await Task.sleep(for: Self.breather)) != nil else { break }
        }
        return nil
    }

    func data(from url: URL) async throws -> Data {
        try await Self.fetcher.fetch(url, headers: ["User-Agent": WikipediaClient.userAgent])
    }
}
