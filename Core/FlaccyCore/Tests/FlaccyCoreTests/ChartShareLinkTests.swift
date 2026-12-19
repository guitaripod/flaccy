import XCTest
@testable import FlaccyCore

final class ChartShareLinkTests: XCTestCase {

    private let golden = ChartShareLink.Chart(kind: .albums, span: .month, entries: [
        .init(title: "Blue Lines", artist: "Massive Attack", plays: 42),
        .init(title: "Mezzanine", artist: "Massive Attack", plays: 7),
        .init(title: "Dummy", artist: "Portishead", plays: 3),
    ])

    func testTheGoldenChartEncodesToTheCodeEveryClientAndTheWorkerAgreeOn() {
        XCTAssertEqual(
            ChartShareLink.code(for: golden),
            "MWxtCkJsdWUgTGluZXMJTWFzc2l2ZSBBdHRhY2sJNDIKTWV6emFuaW5lCU1hc3NpdmUgQXR0YWNrCTcKRHVtbXkJUG9ydGlzaGVhZAkz"
        )
        XCTAssertEqual(
            ChartShareLink.url(for: golden)?.absoluteString,
            "https://flaccy.midgarcorp.cc/c/MWxtCkJsdWUgTGluZXMJTWFzc2l2ZSBBdHRhY2sJNDIKTWV6emFuaW5lCU1hc3NpdmUgQXR0YWNrCTcKRHVtbXkJUG9ydGlzaGVhZAkz"
        )
    }

    func testAnArtistChartCarriesNoSecondColumnAndAUnicodeNameRoundTrips() {
        let chart = ChartShareLink.Chart(kind: .artists, span: .allTime, entries: [
            .init(title: "Sigur Rós", artist: "ignored", plays: 1_234),
            .init(title: "坂本龍一", plays: 99),
        ])
        let code = ChartShareLink.code(for: chart)
        XCTAssertEqual(code, "MWFvClNpZ3VyIFLDs3MJCTEyMzQK5Z2C5pys6b6N5LiACQk5OQ")
        XCTAssertEqual(code.flatMap(ChartShareLink.chart(fromCode:)), ChartShareLink.Chart(kind: .artists, span: .allTime, entries: [
            .init(title: "Sigur Rós", plays: 1_234),
            .init(title: "坂本龍一", plays: 99),
        ]))
    }

    func testFieldsLoseTheirBreaksAndTabsAndStopAtSixtyFourScalars() {
        XCTAssertEqual(ChartShareLink.field("  A\tB\nC\r  "), "A B C")
        XCTAssertEqual(ChartShareLink.field(String(repeating: "é", count: 80)).unicodeScalars.count, 64)
        XCTAssertEqual(ChartShareLink.field(String(repeating: "a", count: 63) + " b"), String(repeating: "a", count: 63))
    }

    func testOnlyTenEntriesTravelAndBlankOrNegativeOnesAreCleanedUp() {
        let entries = (1...14).map { ChartShareLink.Entry(title: $0 == 2 ? "   " : "Song \($0)", artist: "A", plays: $0 == 3 ? -5 : $0) }
        let chart = ChartShareLink.chart(fromCode: ChartShareLink.code(for: .init(kind: .tracks, span: .week, entries: entries))!)!
        XCTAssertEqual(chart.entries.count, 10)
        XCTAssertEqual(chart.entries.first?.title, "Song 1")
        XCTAssertEqual(chart.entries[1].title, "Song 3")
        XCTAssertEqual(chart.entries[1].plays, 0)
        XCTAssertNil(ChartShareLink.code(for: .init(kind: .tracks, span: .week, entries: [.init(title: " ", plays: 1)])))
    }

    func testABrokenOrForeignCodeIsRefused() {
        XCTAssertNil(ChartShareLink.chart(fromCode: ""))
        XCTAssertNil(ChartShareLink.chart(fromCode: "MWxt"))
        XCTAssertNil(ChartShareLink.chart(fromCode: "a+b/"))
        XCTAssertNil(ChartShareLink.chart(fromCode: Data("2lm\nA\tB\t1".utf8).base64EncodedString()))
        XCTAssertNil(ChartShareLink.chart(fromCode: Data("1lm\nA\tB".utf8).base64EncodedString()))
        XCTAssertNil(ChartShareLink.chart(fromCode: Data("1lm\nA\tB\t99999999".utf8).base64EncodedString()))
    }
}
