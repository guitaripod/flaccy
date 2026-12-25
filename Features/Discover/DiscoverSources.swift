import Foundation

/// Where a page of Discover's, or an artist's, has its facts from and under which licence, in a sentence whose names lead there. Wikipedia's
/// words are shared under CC BY-SA 4.0, which asks for both.
nonisolated struct DiscoverSources: Sendable {

    let sentence: String
    let links: [(name: String, url: String)]

    /// The licence as the sentences name it, and as it is shown: on one line.
    private static let licence = (name: "CC BY-SA 4.0", shown: "CC\u{00A0}BY\u{2011}SA\u{00A0}4.0")

    private init(sentence: String, links: [(name: String, url: String)]) {
        self.sentence = sentence.replacing(Self.licence.name, with: Self.licence.shown)
        self.links = links
    }

    static let page = DiscoverSources(
        sentence: String(localized: "Picked on this device, from the music you play. Nothing you play is sent anywhere for it. The albums and what is said of them come from MusicBrainz, Wikidata, ListenBrainz, Apple and Wikipedia, whose words are shortened here and shared under CC BY-SA 4.0."),
        links: commons
    )

    /// The words under an album's page, which lead to its own article.
    static func album(article: URL?) -> DiscoverSources {
        DiscoverSources(
            sentence: String(localized: "From MusicBrainz, Wikidata and Wikipedia, whose words are shortened here and shared under CC BY-SA 4.0. Previews provided courtesy of iTunes."),
            links: names(leadingTo: article)
        )
    }

    /// The words under an artist's page, whose story comes from an article of its own.
    static func artist(_ sentence: String, article: URL?) -> DiscoverSources {
        DiscoverSources(sentence: sentence, links: names(leadingTo: article))
    }

    private static func names(leadingTo article: URL?) -> [(name: String, url: String)] {
        commons.map { link in link.name == "Wikipedia" ? (name: link.name, url: article?.absoluteString ?? link.url) : link }
    }

    private static let commons: [(name: String, url: String)] = [
        ("Wikipedia", "https://en.wikipedia.org"), ("MusicBrainz", "https://musicbrainz.org"), ("Wikidata", "https://www.wikidata.org"),
        ("ListenBrainz", "https://listenbrainz.org"), (licence.shown, "https://creativecommons.org/licenses/by-sa/4.0/"),
    ]

    /// Where each name stands in the sentence, Wikipedia also where a language writes it with an accent.
    var places: [(range: NSRange, url: URL)] {
        links.compactMap { link in
            let range = (sentence as NSString).range(of: link.name, options: .diacriticInsensitive)
            guard range.location != NSNotFound, let url = URL(string: link.url) else { return nil }
            return (range, url)
        }
    }
}
