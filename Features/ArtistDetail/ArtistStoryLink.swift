import Foundation

/// A page an artist's story opens: Grokipedia first with Wikipedia beside it as the fallback, or Last.fm's page
/// under a Last.fm biography. `mark` names the brand image the link wears; a link without one wears an arrow.
nonisolated struct ArtistStoryLink: Hashable, Sendable {
    let label: String
    let url: URL
    let mark: String?

    /// The links under the story: Grokipedia when it has the artist, then the Wikipedia article the story came
    /// from; else, under a Last.fm biography, the artist's Last.fm page.
    static func links(story: ArtistStory?, lastFMBio: Bool, artist: String) -> [ArtistStoryLink] {
        if let story, let wikipedia = URL(string: story.url) {
            let grokipedia = story.grokipedia.flatMap(URL.init(string:)).map {
                ArtistStoryLink(label: "Grokipedia", url: $0, mark: "brand-grokipedia")
            }
            return [grokipedia, ArtistStoryLink(label: "Wikipedia", url: wikipedia, mark: "brand-wikipedia")].compactMap { $0 }
        }
        guard lastFMBio, let name = artist.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://www.last.fm/music/\(name.replacingOccurrences(of: "%20", with: "+"))") else { return [] }
        return [ArtistStoryLink(label: "Last.fm", url: url, mark: nil)]
    }
}
