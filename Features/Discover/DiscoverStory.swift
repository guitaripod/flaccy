import FlaccyCore
import Foundation

/// The opening of an album's article in the person's own language, for one whose Wikipedia has the album. In English the
/// catalogue's own words stand.
nonisolated struct DiscoverStory: Hashable, Sendable {

    let text: String
    let url: URL?

    /// Asks Wikidata which article the item has in the app's language and reads its opening, `nil` when there is none.
    @concurrent
    static func own(of item: String) async -> DiscoverStory? {
        let wiki = WikipediaWiki.forLocalization(Bundle.main.preferredLocalizations.first ?? "en")
        guard wiki.language != "en", !item.isEmpty else { return nil }
        let client = WikipediaClient()
        guard let links = try? await client.sitelinks(item),
              let found = ArtistProfileLookup.wikipediaArticle(fromSitelinks: links, item: item, languages: [wiki.language]),
              let page = try? await client.article(found.title, wiki: wiki, introOnly: true),
              let text = ArtistProfileLookup.cleanedIntro(page.extract) else { return nil }
        return DiscoverStory(text: text, url: URL(string: page.url))
    }

    /// The English article the catalogue's own words come from.
    static func english(_ details: Discover.AlbumDetails) -> DiscoverStory? {
        guard !details.article.isEmpty else { return nil }
        let name = details.article.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return DiscoverStory(text: details.about, url: URL(string: "https://en.wikipedia.org/wiki/\(name)"))
    }
}
