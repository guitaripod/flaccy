import FlaccyCore
import XCTest

final class DiscoverLinkTests: XCTestCase {

    func testOnlyTheLinkToDiscoverMatches() throws {
        for link in ["flaccy://discover", "FLACCY://Discover", "flaccy://discover/"] {
            XCTAssertTrue(DiscoverLink.matches(try XCTUnwrap(URL(string: link))), link)
        }
        for link in ["flaccy://home", "flaccy://server?url=arch", "flaccy://widget/now-playing", "https://discover", "flaccy://song/42"] {
            XCTAssertFalse(DiscoverLink.matches(try XCTUnwrap(URL(string: link))), link)
        }
    }
}
