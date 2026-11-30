import XCTest

@testable import FlaccyCore

final class PlaylistShareTests: XCTestCase {

    private func entry(_ title: String, seconds: Double = 200) -> PlaylistShare.Entry {
        PlaylistShare.Entry(title: title, artist: "Artist", seconds: seconds, path: "Album/\(title).flac")
    }

    func testTheListCarriesTheNameTheSummaryAndANumberedSongOnEachLine() {
        let text = PlaylistShare.text(name: "Night Drive", entries: [entry("A"), entry("B", seconds: 220)])
        XCTAssertEqual(text, "Night Drive\n2 songs · 7 min\n\n1. A — Artist\n2. B — Artist")
    }

    func testAnEmptyPlaylistStillNamesItself() {
        XCTAssertEqual(PlaylistShare.text(name: "Empty", entries: []), "Empty\n0 songs\n")
        XCTAssertEqual(PlaylistShare.summary([]), "0 songs")
    }

    func testTheSpanReadsAsPeopleSayIt() {
        XCTAssertEqual(PlaylistShare.span(30), "1 min")
        XCTAssertEqual(PlaylistShare.span(3_600), "1 h 0 min")
        XCTAssertEqual(PlaylistShare.span(7_920), "2 h 12 min")
    }

    func testTheM3uCarriesTheLengthAndTheCreditBeforeEachPath() {
        let m3u = PlaylistShare.m3u(entries: [entry("A", seconds: 200.4), entry("B", seconds: 0)])
        XCTAssertEqual(
            m3u,
            "#EXTM3U\n#EXTINF:200,Artist - A\nAlbum/A.flac\n#EXTINF:0,Artist - B\nAlbum/B.flac\n"
        )
    }

    func testANameAFileSystemDislikesIsMadeSafe() {
        XCTAssertEqual(PlaylistShare.fileName(name: "AC/DC: Live?", kind: "m3u"), "AC-DC- Live-.m3u")
        XCTAssertEqual(PlaylistShare.fileName(name: "   ", kind: "m3u"), "Playlist.m3u")
    }
}
