import XCTest
@testable import FlaccyCore

final class CoverChangeTests: XCTestCase {

    func testACoverConcernsEveryDiscAndEditionOfItsRelease() {
        let change = CoverChange(titles: ["Mellon Collie (Disc 2)"])
        for title in ["Mellon Collie", "Mellon Collie [Disc 1]", "Mellon Collie (Deluxe Edition)", "mellon collie"] {
            XCTAssertTrue(change.concerns(title), title)
        }
    }

    func testACoverConcernsNoOtherRelease() {
        let change = CoverChange(titles: ["Greatest Hits Vol. 1", "+"])
        for title in ["Greatest Hits Vol. 2", "Greatest Hits", "\u{F7}", ""] {
            XCTAssertFalse(change.concerns(title), title)
        }
    }

    func testAPlaylistsPictureConcernsThatPlaylistAlone() {
        let change = CoverChange(titles: [PlaylistCover.title(forPlaylist: 1)])
        XCTAssertTrue(change.concerns(PlaylistCover.title(forPlaylist: 1)))
        XCTAssertFalse(change.concerns(PlaylistCover.title(forPlaylist: 12)))
        XCTAssertFalse(change.concerns("Playlist"))
    }

    func testAChangeAnywhereConcernsEverything() {
        XCTAssertTrue(CoverChange.anywhere.concerns("Mellon Collie"))
        XCTAssertFalse(CoverChange(titles: []).concerns("Mellon Collie"))
    }
}
