import FlaccyCore
import XCTest
@testable import flaccy

/// Where an album's story is read on.
nonisolated final class DiscoverStoryTests: XCTestCase {

    private func address(of article: String) -> String? {
        var details = Discover.AlbumDetails()
        details.article = article
        details.about = "A record."
        return DiscoverStory.english(details)?.url?.absoluteString
    }

    func testAnArticleIsFoundWhateverItsTitleIsMadeOf() {
        XCTAssertEqual(address(of: "OK Computer"), "https://en.wikipedia.org/wiki/OK_Computer")
        XCTAssertEqual(address(of: "Ágætis byrjun"), "https://en.wikipedia.org/wiki/%C3%81g%C3%A6tis_byrjun")
        XCTAssertEqual(address(of: "Is This It?"), "https://en.wikipedia.org/wiki/Is_This_It%3F")
        XCTAssertEqual(address(of: "50% Off #1"), "https://en.wikipedia.org/wiki/50%25_Off_%231")
    }

    func testAStoryIsReadOnGrokipediaAndOnWikipediaOnlyWithoutIt() throws {
        let article = try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/Kid_A"))
        let page = try XCTUnwrap(URL(string: "https://grokipedia.com/page/Kid_A"))
        let story = DiscoverStory(text: "A record.", url: article)
        XCTAssertEqual(DiscoverOnward(story, grokipedia: page)?.url, page)
        XCTAssertEqual(DiscoverOnward(story, grokipedia: nil)?.url, article)
        XCTAssertNil(DiscoverOnward(nil, grokipedia: nil))
    }

    func testAnArtistsStoryOpensOnePageOnly() {
        func labels(_ grokipedia: String?) -> [String] {
            let story = ArtistStory(text: "A band.", language: "en", url: "https://en.wikipedia.org/wiki/Air", grokipedia: grokipedia)
            return ArtistStoryLink.links(story: story, lastFMBio: false, artist: "Air").map(\.label)
        }
        XCTAssertEqual(labels("https://grokipedia.com/page/Air"), ["Grokipedia"])
        XCTAssertEqual(labels(nil), ["Wikipedia"])
    }

    func testAnArtistsCreditLeadsToTheArticleItsStoryCameFrom() throws {
        let article = try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/Air"))
        let sources = DiscoverSources.artist("Story from Wikipedia", article: article)
        XCTAssertEqual(sources.places.map(\.url), [article])
    }

    func testAnAlbumWithoutAnArticleHasNoStoryOfItsOwn() {
        XCTAssertNil(address(of: ""))
    }
}
