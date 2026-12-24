import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// How today's album is laid out on a page that is low or folded, and how tall a card and a line are at every text size.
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

    private static let textSizes: [UIContentSizeCategory] = [
        .extraSmall, .large, .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraExtraExtraLarge,
    ]

    /// How tall a view is that has to stand in `width` for a reader of this text size, and how tall it was said to be.
    @MainActor
    private func heights(
        of view: UIView, in width: CGFloat, for size: UIContentSizeCategory, said: (UITraitCollection) -> CGFloat, dressed: () -> Void
    ) -> (needed: CGFloat, said: CGFloat) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.traitOverrides.preferredContentSizeCategory = size
        window.addSubview(view)
        window.layoutIfNeeded()
        dressed()
        let room = CGSize(width: width, height: 0)
        let needed = view.systemLayoutSizeFitting(room, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        return (needed, said(window.traitCollection))
    }

    private static func look(_ title: String, _ credit: String) -> DiscoverCardLook {
        DiscoverCardLook(unlisted: Discover.Album(id: "Q1", title: title, credit: credit, date: "1971-06-15", score: 91), at: .none)
    }

    private static let short = look("Eaves", "Rook")
    private static let long = look("The Long Way Round the Moon and Back Again", "Rex Calloway and His Orchestra of Nightriders")

    /// A shelf is laid out before any of its cards is drawn, so a card may never need more than it was said to.
    @MainActor
    func testACardIsNeverTallerThanItsShelfWasToldAndFillsItWithLongNames() {
        for size in Self.textSizes {
            for look in [Self.short, Self.long] {
                let card = DiscoverCardView()
                let height = heights(of: card, in: 148, for: size, said: { DiscoverCardView.height(side: 148, traits: $0) }) { card.show(look, side: 148) }
                XCTAssertLessThanOrEqual(height.needed, height.said + 0.5, "\(size.rawValue)")
                if look == Self.long { XCTAssertGreaterThan(height.needed, height.said - 4, "\(size.rawValue)") }
            }
        }
    }

    /// A line of the search is as tall as it was said to be, and grows only where a name goes on at the accessibility sizes.
    @MainActor
    func testALineGrowsOnlyWithANameThatGoesOn() {
        for size in Self.textSizes {
            for look in [Self.short, Self.long] {
                let row = DiscoverRowView()
                let height = heights(of: row, in: 340, for: size, said: DiscoverRowView.height) { row.show(look, lead: .nothing) }
                if look == Self.long, size.isAccessibilityCategory {
                    XCTAssertGreaterThan(height.needed, height.said + 10, "\(size.rawValue)")
                } else {
                    XCTAssertEqual(height.needed, height.said, accuracy: 0.5, "\(size.rawValue)")
                }
            }
        }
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
