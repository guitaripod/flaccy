import XCTest
@testable import FlaccyCore

final class TileRowTests: XCTestCase {

    private let sizes: [(wanted: Double, gap: Double)] = [(140, 20), (150, 22), (170, 22), (184, 20), (208, 20), (260, 20)]
    private let widths = stride(from: 300.0, through: 2600, by: 7)

    func testARowIsFilledFromEndToEnd() {
        for size in sizes {
            for width in widths {
                let row = TileRow(width: width, wanted: size.wanted, gap: size.gap, least: 120)
                let taken = Double(row.columns) * row.side + Double(row.columns - 1) * size.gap
                XCTAssertEqual(taken + row.leftover, width, "\(size.wanted) in \(width)")
                XCTAssertLessThan(row.leftover, Double(row.columns), "\(size.wanted) in \(width)")
                XCTAssertEqual(row.side, row.side.rounded())
            }
        }
    }

    func testATileStaysNearTheWidthItShouldHave() {
        for size in sizes {
            for width in widths {
                let row = TileRow(width: width, wanted: size.wanted, gap: size.gap, least: 120)
                XCTAssertGreaterThanOrEqual(row.side, 120)
                guard row.columns > 1 else { continue }
                XCTAssertLessThan(row.side, size.wanted * 1.5, "\(size.wanted) in \(width)")
            }
        }
    }

    func testAWiderPageNeverHoldsFewerTiles() {
        for size in sizes {
            let columns = widths.map { TileRow(width: $0, wanted: size.wanted, gap: size.gap, least: 120).columns }
            XCTAssertEqual(columns, columns.sorted())
        }
    }

    func testTheMacWindowsPeopleHave() {
        XCTAssertEqual(TileRow(width: 378, wanted: 184, gap: 20, least: 120), .init(width: 378.6, wanted: 184, gap: 20, least: 120))
        let besideTheQueue = TileRow(width: 378, wanted: 184, gap: 20, least: 120)
        XCTAssertEqual([Double(besideTheQueue.columns), besideTheQueue.side, besideTheQueue.leftover], [2, 179, 0])
        let usual = TileRow(width: 894, wanted: 184, gap: 20, least: 120)
        XCTAssertEqual([Double(usual.columns), usual.side, usual.leftover], [4, 208, 2])
    }

    func testARowTooShortForTwoHoldsOne() {
        XCTAssertEqual(TileRow(width: 200, wanted: 150, gap: 22, least: 120).columns, 1)
        XCTAssertEqual(TileRow(width: 90, wanted: 150, gap: 22, least: 120).side, 90)
        XCTAssertEqual(TileRow(width: 0, wanted: 150, gap: 22, least: 120).side, 1)
    }
}
