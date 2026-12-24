import Foundation

/// Where a page of Discover has its facts from and under which licence, in a sentence whose names lead there. Wikipedia's
/// words are shared under CC BY-SA 4.0, which asks for both.
nonisolated struct DiscoverSources: Sendable {

    let sentence: String
    let links: [(name: String, url: String)]

    static let page = DiscoverSources(
        sentence: String(localized: "Picked on this device, from the music you play. Nothing about you leaves it. The albums and what is said of them come from Wikipedia, MusicBrainz, Wikidata, ListenBrainz and Apple, and are shared under CC BY-SA 4.0."),
        links: commons
    )

    /// The words under an album's page, which lead to its own article.
    static func album(article: URL?) -> DiscoverSources {
        DiscoverSources(
            sentence: String(localized: "From Wikipedia, MusicBrainz and Wikidata, shared under CC BY-SA 4.0. Previews provided courtesy of iTunes."),
            links: commons.map { link in
                link.name == "Wikipedia" ? (name: link.name, url: article?.absoluteString ?? link.url) : link
            }
        )
    }

    private static let commons: [(name: String, url: String)] = [
        ("Wikipedia", "https://en.wikipedia.org"), ("MusicBrainz", "https://musicbrainz.org"), ("Wikidata", "https://www.wikidata.org"),
        ("ListenBrainz", "https://listenbrainz.org"), ("CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/"),
    ]

    /// Where each name stands in the sentence.
    var places: [(range: NSRange, url: URL)] {
        links.compactMap { link in
            let range = (sentence as NSString).range(of: link.name)
            guard range.location != NSNotFound, let url = URL(string: link.url) else { return nil }
            return (range, url)
        }
    }
}
