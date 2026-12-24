@testable import FlaccyCore
import XCTest

/// What the plan and the way here change about Discover's page. What stands where in every size of window is held to the
/// Linux client's own answer by `DiscoverGoldenTests`.
final class DiscoverFrontPageTests: XCTestCase {

    private typealias Block = Discover.FrontPage.Block

    private let small = Discover.Front(width: 900, height: 700)
    private let large = Discover.Front(width: 1_920, height: 1_000)

    private func shelf(_ kind: Discover.ShelfKind, _ cards: Int = 6) -> Discover.Shelf {
        Discover.Shelf(kind: kind, cards: (0..<cards).map { Discover.Card(album: $0) }, doors: [])
    }

    private func page(_ kinds: [Discover.ShelfKind], isOpen: Bool = true, isWhole: Bool = true, isKnown: Bool = true, isOld: Bool = false, hasToday: Bool = true) -> Discover.FrontPage {
        var page = Discover.Page()
        page.today = hasToday ? Discover.Pick(album: 0, because: nil, score: 1) : nil
        page.shelves = kinds.map { shelf($0) }
        return Discover.FrontPage(page: page, criticsYear: 2026, isWhole: isWhole, isKnown: isKnown, isOld: isOld, isOpen: isOpen)
    }

    func testAnEndedTrialPutsOneCardWhereThePersonalShelvesWere() {
        let kinds: [Discover.ShelfKind] = [.forYou, .fromYours, .trending, .because(3), .missing, .gems]
        XCTAssertEqual(page(kinds, isOpen: false).blocks(on: small), [.today, .chips, .locked, .shelf(.trending), .shelf(.gems), .browse, .sources])
        XCTAssertEqual(page([.trending], isOpen: false).blocks(on: small), [.today, .chips, .shelf(.trending), .browse, .sources])
    }

    func testAPersonalShelfNeverReachesTheStageOfAnEndedTrial() {
        let open = page([.forYou, .fromYours, .notable, .missing], isOpen: false)
        XCTAssertEqual(open.stage(on: Discover.Front(width: 3_560, height: 1_900)).map(\.kind), [.notable])
    }

    func testTooLittleMusicIsSaidOnceTheCatalogueIsHere() {
        XCTAssertEqual(page([], isKnown: false, hasToday: false).blocks(on: small), [.chips, .unknown, .browse, .sources])
        XCTAssertEqual(page([], isWhole: false, isKnown: false, isOld: true, hasToday: false).blocks(on: small), [.notice, .waiting, .chips, .browse, .sources])
    }

    func testTheStageTakesItsShelvesOffThePage() {
        let shown = page([.forYou, .trending, .soon, .missing, .gems])
        XCTAssertEqual(shown.stage(on: large).map(\.kind), [.trending, .soon])
        XCTAssertEqual(shown.lines(on: large), [[.today], [.chips], [.shelf(.forYou), .shelf(.missing)], [.shelf(.gems)], [.browse], [.sources]])
        XCTAssertTrue(shown.stage(on: small).isEmpty)
        XCTAssertTrue(shown.lines(on: small).allSatisfy { $0.count == 1 })
    }

    func testShelvesShareALineWithoutAGapOrAnOverlap() {
        for (width, height) in [(1_920.0, 1_000.0), (3_560.0, 1_900.0)] {
            let front = Discover.Front(width: width, height: height)
            for count in 1...front.lanes {
                let lanes = (0..<count).map { front.lane($0, of: count, width: width, leading: 32, trailing: 32) }
                XCTAssertEqual(lanes[0].start, 0)
                XCTAssertEqual(lanes[0].leading, 32)
                XCTAssertEqual(lanes[count - 1].start + lanes[count - 1].width, width, accuracy: 0.001)
                XCTAssertEqual(lanes[count - 1].trailing, 32)
                for (one, next) in zip(lanes, lanes.dropFirst()) {
                    XCTAssertEqual(one.start + one.width, next.start, accuracy: 0.001)
                    XCTAssertEqual(one.width - one.leading - one.trailing, front.lane(), accuracy: 0.001)
                }
            }
        }
    }

    func testWithoutAnAlbumOfTheDayNothingIsPutBesideIt() {
        let shown = page([.trending, .soon], hasToday: false)
        XCTAssertTrue(shown.stage(on: large).isEmpty)
        XCTAssertEqual(shown.lines(on: large), [[.chips], [.shelf(.trending), .shelf(.soon)], [.browse], [.sources]])
    }
}
