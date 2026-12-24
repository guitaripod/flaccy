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

    func testAnAlbumWithoutAnArticleHasNoStoryOfItsOwn() {
        XCTAssertNil(address(of: ""))
    }
}
