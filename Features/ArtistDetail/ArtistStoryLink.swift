import Foundation

/// The page an artist's story opens: Grokipedia's, Wikipedia's only when Grokipedia has none, or Last.fm's page under
/// a Last.fm biography. `mark` names the brand image the link wears; a link without one wears an arrow.
nonisolated struct ArtistStoryLink: Hashable, Sendable {
    let label: String
    let url: URL
    let mark: String?

    /// The link under the story: Grokipedia when it has the artist, else the Wikipedia article the story came from;
    /// under a Last.fm biography, the artist's Last.fm page.
    static func links(story: ArtistStory?, lastFMBio: Bool, artist: String) -> [ArtistStoryLink] {
        if let grokipedia = story?.grokipedia.flatMap(URL.init(string:)) {
            return [ArtistStoryLink(label: "Grokipedia", url: grokipedia, mark: "brand-grokipedia")]
        }
        if let wikipedia = story.flatMap({ URL(string: $0.url) }) {
            return [ArtistStoryLink(label: "Wikipedia", url: wikipedia, mark: "brand-wikipedia")]
        }
        guard lastFMBio, let name = artist.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://www.last.fm/music/\(name.replacingOccurrences(of: "%20", with: "+"))") else { return [] }
        return [ArtistStoryLink(label: "Last.fm", url: url, mark: nil)]
    }
}
