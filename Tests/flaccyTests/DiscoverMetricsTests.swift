import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// How today's album is laid out on a page that is low or folded.
nonisolated final class DiscoverMetricsTests: XCTestCase {

    private static let name = "A Map of the Quiet Zone"
    /// What an open iPhone Duo on its side reports with nothing playing: its bars at the right, its fold a little off the middle.
    private static let open = (size: CGSize(width: 951, height: 669), bar: CGFloat(85), fold: CGFloat(455)...CGFloat(495))

    @MainActor private var traits: UITraitCollection { UITraitCollection(preferredContentSizeCategory: .large) }

    @MainActor
    private func metrics(_ size: CGSize, _ safeArea: UIEdgeInsets, fold: ClosedRange<CGFloat>? = nil, isReversed: Bool = false) -> DiscoverMetrics {
        DiscoverMetrics(size: size, safeArea: safeArea, top: 0, fold: fold, isReversed: isReversed, traits: traits)
    }

    /// The card begins 78 points down such a page, and the tab bar floats 64 over its lower edge.
    @MainActor
    func testAPhoneOnItsSideShowsTodaysButtonsWholeOverItsTabBar() {
        let phones: [(width: CGFloat, height: CGFloat, side: CGFloat)] = [
            (667, 375, 0), (812, 375, 50), (844, 390, 47), (852, 393, 59), (874, 402, 62), (912, 420, 68), (932, 430, 59), (956, 440, 62),
        ]
        for phone in phones {
            let page = metrics(CGSize(width: phone.width, height: phone.height), UIEdgeInsets(top: 68, left: phone.side, bottom: 64, right: phone.side))
            XCTAssertTrue(page.front.lies, "\(phone)")
            let buttonsEnd = 78 + page.todayHeight(of: Self.name, traits: traits) - 18
            XCTAssertLessThan(buttonsEnd, phone.height - 64, "\(phone)")
        }
    }

    @MainActor
    func testANameWithoutRoomOnOneLineMakesALowCardOneLineTaller() {
        let closed = metrics(CGSize(width: 678, height: 466), UIEdgeInsets(top: 134, left: 84, bottom: 34, right: 0))
        let short = closed.todayHeight(of: Self.name, traits: traits)
        let long = closed.todayHeight(of: "The Long Way Round the Moon and Back Again", traits: traits)
        XCTAssertGreaterThan(long, short)
        XCTAssertLessThan(long, short + 40)
    }

    @MainActor
    func testTodaysAlbumLiesAcrossTheFoldOfAnOpenDuo() throws {
        let page = metrics(Self.open.size, UIEdgeInsets(top: 100, left: 0, bottom: 34, right: Self.open.bar), fold: Self.open.fold)
        let fold = try XCTUnwrap(page.foldAcrossToday)
        XCTAssertEqual(fold.lowerBound + page.leading, Self.open.fold.lowerBound)
        XCTAssertEqual(fold.upperBound + page.leading, Self.open.fold.upperBound)
    }

    @MainActor
    func testTheFoldIsCountedFromTheRightWherePagesBeginThere() throws {
        let (width, span) = (Self.open.size.width, Self.open.fold)
        let mirrored = width - span.upperBound...width - span.lowerBound
        let page = metrics(Self.open.size, UIEdgeInsets(top: 100, left: 0, bottom: 34, right: Self.open.bar), fold: mirrored, isReversed: true)
        let fold = try XCTUnwrap(page.foldAcrossToday)
        XCTAssertEqual(width - (fold.lowerBound + page.leading), span.upperBound)
    }

    @MainActor
    func testNoFoldRunsDownACardThatStands() {
        let upright = metrics(CGSize(width: 669, height: 951), UIEdgeInsets(top: 100, left: 0, bottom: 34, right: 0), fold: 300...340)
        XCTAssertNil(upright.foldAcrossToday)
    }

    @MainActor
    func testTheNumberOfReviewsGivesWayBesideAScore() {
        let score = DiscoverScoreView()
        score.isFlat = true
        score.show(91, reviews: "11 reviews")
        let whole = score.fit(in: 500)
        XCTAssertLessThan(score.fit(in: whole - 1), whole)
        XCTAssertEqual(score.fit(in: whole), whole)
    }
}
