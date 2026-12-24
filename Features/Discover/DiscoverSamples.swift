import FlaccyCore
import Foundation

/// What Apple's public store lookups give Discover: half a minute of every song of an album, and albums the catalogue does
/// not hold. A question names the album or the words typed, and nothing of the person.
actor DiscoverSamples {

    static let shared = DiscoverSamples()

    /// How many albums' songs are remembered while the app runs.
    private static let remembered = 200

    private let country: String
    /// Puts a question to the store, `nil` when it did not answer.
    private let ask: @Sendable (URL) async -> Data?
    private var kept: [Int64: [Discover.Sample]] = [:]
    private var order: [Int64] = []

    init(
        country: String = Locale.current.region?.identifier.lowercased() ?? DiscoverEdition.otherCountry,
        ask: @escaping @Sendable (URL) async -> Data? = DiscoverSamples.askApple
    ) {
        self.country = country
        self.ask = ask
    }

    /// The songs of the album `apple` in the person's own store, or in the American one when theirs does not have it.
    func samples(of apple: Int64) async -> [Discover.Sample] {
        guard apple > 0 else { return [] }
        if let kept = kept[apple] { return kept }
        for country in Set([country, DiscoverEdition.otherCountry]).sorted(by: { one, _ in one == country }) {
            guard let answer = await answer(Discover.AppleStore.samplesURL(apple, country: country)) else { return [] }
            let found = Discover.AppleStore.samples(in: answer)
            guard !found.isEmpty else { continue }
            keep(found, of: apple)
            return found
        }
        return []
    }

    /// Albums that answer `words` in the person's own store, `nil` when it did not answer.
    func albums(for words: String) async -> [Discover.Album]? {
        await answer(Discover.AppleStore.searchURL(words, country: country)).map(Discover.AppleStore.albums)
    }

    private func keep(_ samples: [Discover.Sample], of apple: Int64) {
        kept[apple] = samples
        order.append(apple)
        if order.count > Self.remembered { kept[order.removeFirst()] = nil }
    }

    private func answer(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        return await ask(url)
    }

    static func askApple(_ url: URL) async -> Data? {
        guard let (data, response) = try? await ITunesSearchClient().data(from: DiscoverClient.store(url)), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
