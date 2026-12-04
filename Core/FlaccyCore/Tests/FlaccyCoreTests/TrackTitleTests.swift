import XCTest
@testable import FlaccyCore

final class TrackTitleTests: XCTestCase {

    func testDisplayTitlesLoseOnlyARealTrackNumberPrefix() {
        let vectors: [(String, Int, String)] = [
            ("04 - Jesus Walks", 4, "Jesus Walks"),
            ("01. Dark Fantasy", 1, "Dark Fantasy"),
            ("07 - Jesus Walks", 7, "Jesus Walks"),
            ("(07) Song", 7, "Song"),
            ("A2 - Song", 1, "Song"),
            ("01 Rise of the Speedmen - We Don't Care", 1, "Rise of the Speedmen - We Don't Care"),
            ("Interviews  (Interlude)", 14, "Interviews (Interlude)"),
            ("99 Problems", 1, "99 Problems"),
            ("1979", 1, "1979"),
            ("7 Rings", 1, "7 Rings"),
            ("2. On", 3, "On"),
            ("1 Thing", 1, "1 Thing"),
            ("10 Song", 10, "10 Song"),
        ]
        for (raw, number, title) in vectors {
            XCTAssertEqual(TrackTitle.display(raw, trackNumber: number), title, raw)
        }
        XCTAssertEqual(TrackTitle.display("  Song  ", trackNumber: 0), "Song")
        XCTAssertEqual(TrackTitle.display("", trackNumber: 0), "")
    }

    func testWithoutTrackNumberKeepsNumbersThatAreTheTitle() {
        for title in ["99 Problems", "1979", "7 Rings", "2001", "Song", "04 - 05", "1234 - Song"] {
            XCTAssertEqual(TrackTitle.withoutTrackNumber(title), title, title)
        }
    }
}
