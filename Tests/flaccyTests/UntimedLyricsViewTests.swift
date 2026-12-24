import XCTest
@testable import flaccy

nonisolated final class UntimedLyricsViewTests: XCTestCase {

    @MainActor
    func testTheNextSongIsShownFromItsBeginning() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 500))
        let page = UntimedLyricsView()
        page.frame = window.bounds
        window.addSubview(page)
        window.isHidden = false
        let song = (1...60).map { "Line \($0) of a song about paper boats" }.joined(separator: "\n")
        page.show(song)
        page.layoutIfNeeded()
        let top = page.contentOffset.y
        XCTAssertEqual(top, -page.adjustedContentInset.top)
        page.setContentOffset(CGPoint(x: 0, y: 700), animated: false)
        page.layoutIfNeeded()
        XCTAssertEqual(page.contentOffset.y, 700)
        page.show(song.replacingOccurrences(of: "paper boats", with: "tin rooftops"))
        page.layoutIfNeeded()
        XCTAssertEqual(page.contentOffset.y, top)
    }
}
