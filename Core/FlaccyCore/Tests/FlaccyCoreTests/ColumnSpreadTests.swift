import XCTest
@testable import FlaccyCore

final class ColumnSpreadTests: XCTestCase {

    private let songs = [
        ColumnSpread.Column(natural: 260, least: 180),
        ColumnSpread.Column(natural: 160, least: 120),
        ColumnSpread.Column(natural: 180, least: 130),
    ]

    func testTheNaturalWidthsStandWhereTheyFitExactly() {
        XCTAssertEqual(ColumnSpread.widths(of: songs, filling: 600), [260, 160, 180])
    }

    func testMoreRoomGoesToEveryColumnInProportion() {
        XCTAssertEqual(ColumnSpread.widths(of: songs, filling: 900), [390, 240, 270])
    }

    func testLessRoomIsTakenFromEveryColumnByWhatItCanGive() {
        XCTAssertEqual(ColumnSpread.widths(of: songs, filling: 515), [220, 140, 155])
    }

    func testTheRoomIsFilledToThePointWhateverItsWidth() {
        for room in stride(from: 430.0, through: 2400, by: 7.3) {
            let widths = ColumnSpread.widths(of: songs, filling: room)
            XCTAssertEqual(widths.reduce(0, +), room.rounded(.down), "at \(room)")
            XCTAssertTrue(zip(widths, songs).allSatisfy { $0 >= $1.least }, "at \(room)")
        }
    }

    func testBelowTheLeastWidthsTheTableScrollsInstead() {
        XCTAssertEqual(ColumnSpread.widths(of: songs, filling: 300), [180, 120, 130])
        XCTAssertEqual(ColumnSpread.widths(of: songs, filling: -40), [180, 120, 130])
    }

    func testAColumnThatCannotGiveKeepsItsWidth() {
        let stiff = [ColumnSpread.Column(natural: 100, least: 140), ColumnSpread.Column(natural: 100, least: 50)]
        XCTAssertEqual(ColumnSpread.widths(of: stiff, filling: 170), [100, 70])
        XCTAssertEqual(ColumnSpread.widths(of: [ColumnSpread.Column(natural: 100, least: 100)], filling: 40), [100])
    }

    func testNoColumnsNeedNoWidth() {
        XCTAssertEqual(ColumnSpread.widths(of: [], filling: 500), [])
    }
}
