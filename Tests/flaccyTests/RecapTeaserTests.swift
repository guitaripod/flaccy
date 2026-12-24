import XCTest
@testable import flaccy

/// What a recap reminder says under its title.
nonisolated final class RecapTeaserTests: XCTestCase {

    private let general = "Seven days of listening, wrapped up and ready."

    private func leader(plays: Int) -> ChartArtist {
        ChartArtist(rank: 1, name: "Meridian Wolde", playCount: plays)
    }

    func testNamesTheArtistWithTheirOwnPlays() {
        XCTAssertEqual(
            RecapTeaser.body(leader: leader(plays: 12), fallback: general),
            "Meridian Wolde has been on repeat \u{2014} 12 plays and counting. See your recap."
        )
    }

    func testTwoPlaysAreNoRepeat() {
        XCTAssertEqual(RecapTeaser.body(leader: leader(plays: 2), fallback: general), general)
    }

    func testTheYearIsNotGroupedLikeANumber() {
        XCTAssertEqual(RecapTeaser.yearlyTitle(2026), "Your 2026 Year in Music is here \u{2728}")
    }

    func testAQuietWeekSaysSomethingGeneral() {
        XCTAssertEqual(RecapTeaser.body(leader: nil, fallback: general), general)
    }
}
