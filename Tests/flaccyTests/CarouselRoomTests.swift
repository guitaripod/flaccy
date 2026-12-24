import UIKit
import XCTest
@testable import flaccy

/// The Albums carousel shows the whole album between the header and the mini player: the cover and the name under it.
nonisolated final class CarouselRoomTests: XCTestCase {

    /// The pages it is seen on, with what the bars cover there: a small iPhone, a large one, one on its side, an iPad.
    private static let pages: [(size: CGSize, above: CGFloat, below: CGFloat)] = [
        (CGSize(width: 375, height: 667), 170, 139),
        (CGSize(width: 393, height: 852), 212, 145),
        (CGSize(width: 440, height: 956), 216, 145),
        (CGSize(width: 820, height: 1180), 190, 120),
    ]

    private func room(_ page: (size: CGSize, above: CGFloat, below: CGFloat)) -> CarouselRoom {
        var room = CarouselRoom()
        room.measure(size: page.size, header: 100, above: page.above, below: page.below)
        return room
    }

    func testTheNameUnderTheCoverStandsAboveThePlayer() {
        for page in Self.pages {
            for caption in [56, 80, 121] as [CGFloat] {
                let room = room(page)
                let end = room.topInset(caption: caption) + room.coverSide(caption: caption) + caption
                XCTAssertLessThanOrEqual(end, page.size.height - page.above - page.below, "\(page.size) \(caption)")
                XCTAssertGreaterThanOrEqual(room.topInset(caption: caption), 12)
            }
        }
    }

    func testTheCoverTakesMostOfTheWidthWhereTheHeightAllowsIt() {
        XCTAssertEqual(room(Self.pages[0]).coverSide(caption: 56), 255)
        XCTAssertEqual(room(Self.pages[1]).coverSide(caption: 56), 267)
        XCTAssertEqual(room(Self.pages[3]).coverSide(caption: 56), 420)
        XCTAssertEqual(room(Self.pages[0]).coverSide(caption: 121), 213)
    }

    func testALowPageKeepsACoverOneCanRecognise() {
        let onItsSide = room((CGSize(width: 667, height: 375), 122, 90))
        XCTAssertEqual(onItsSide.coverSide(caption: 56), 160)
        XCTAssertEqual(onItsSide.topInset(caption: 56), 12)
    }

    /// Pulling the search field out must not narrow the albums, or another one stands in the middle afterwards.
    func testTheSearchFieldMovesTheCoverAndKeepsItsEdge() {
        var room = room(Self.pages[0])
        let side = room.coverSide(caption: 56)
        let top = room.topInset(caption: 56)
        room.measure(size: Self.pages[0].size, header: 100, above: 222, below: 139)
        XCTAssertEqual(room.coverSide(caption: 56), side)
        XCTAssertLessThanOrEqual(room.topInset(caption: 56), top)
    }

    /// The first song brings the mini player, and a phone is turned: each is a page to be measured afresh.
    func testAnotherPageIsMeasuredAfresh() {
        var room = room((Self.pages[0].size, 170, 83))
        room.measure(size: Self.pages[0].size, header: 100, above: 222, below: 139)
        XCTAssertEqual(room.coverSide(caption: 56), 226)
        room.measure(size: Self.pages[1].size, header: 100, above: 212, below: 145)
        XCTAssertEqual(room.coverSide(caption: 56), 267)
    }

    /// The page is laid out for the text size it is shown in, not for the one the app was opened with.
    @MainActor func testTheNameTakesASecondLineAtTheAccessibilityTextSizes() {
        let usual = AlbumCell.captionHeight(for: UITraitCollection(preferredContentSizeCategory: .large))
        let large = AlbumCell.captionHeight(for: UITraitCollection(preferredContentSizeCategory: .accessibilityLarge))
        XCTAssertGreaterThan(usual, 45)
        XCTAssertLessThan(usual, 60)
        XCTAssertGreaterThan(large, usual * 1.8)
    }
}
