import XCTest
@testable import flaccy

nonisolated final class NameLineTests: XCTestCase {

    private func share(_ line: CGFloat, artist: CGFloat, album: CGFloat, artistFirst: Bool = false) -> NameLine {
        NameLine.share(line, dash: 20, artist: artist, album: album, artistFirst: artistFirst)
    }

    func testNamesThatFitTakeWhatTheyWant() {
        XCTAssertEqual(share(320, artist: 120, album: 150), NameLine(artist: 120, showsAlbum: true))
        XCTAssertEqual(share(320, artist: 120, album: 180), NameLine(artist: 120, showsAlbum: true))
    }

    func testTheAlbumGivesWayFirst() {
        XCTAssertEqual(share(320, artist: 160, album: 400), NameLine(artist: 160, showsAlbum: true))
        XCTAssertEqual(share(320, artist: 400, album: 400), NameLine(artist: 180, showsAlbum: true))
    }

    func testALongArtistTakesWhatAShortAlbumLeaves() {
        XCTAssertEqual(share(320, artist: 400, album: 40), NameLine(artist: 260, showsAlbum: true))
    }

    func testAtTheLargestTextSizesTheArtistIsReadBeforeTheAlbum() {
        XCTAssertEqual(share(290, artist: 246, album: 260, artistFirst: true), NameLine(artist: 246, showsAlbum: false))
        XCTAssertEqual(share(290, artist: 500, album: 260, artistFirst: true), NameLine(artist: 290, showsAlbum: false))
        XCTAssertEqual(share(290, artist: 150, album: 260, artistFirst: true), NameLine(artist: 150, showsAlbum: true))
    }

    func testAnArtistAloneTakesTheDashesRoomToo() {
        XCTAssertEqual(share(290, artist: 280, album: 260, artistFirst: true), NameLine(artist: 280, showsAlbum: false))
    }

    func testALineTooNarrowForAnythingIsNeverNegative() {
        XCTAssertEqual(share(0, artist: 100, album: 100), NameLine(artist: 0, showsAlbum: false))
    }
}
