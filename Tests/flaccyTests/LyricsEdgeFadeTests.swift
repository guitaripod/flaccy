import CoreGraphics
import XCTest
@testable import flaccy

nonisolated final class LyricsEdgeFadeTests: XCTestCase {

    private let page = CGSize(width: 375, height: 400)
    private let corner = CGRect(x: 230, y: 8, width: 129, height: 38)

    func testLinesComeAndGoAtTheTopAndTheFoot() {
        let fade = LyricsEdgeFade(size: page, buttons: nil)
        for x in [0.0, 180, 375] {
            XCTAssertEqual(fade.strength(at: CGPoint(x: x, y: 0)), 0)
            XCTAssertEqual(fade.strength(at: CGPoint(x: x, y: 12)), 0.5)
            XCTAssertEqual(fade.strength(at: CGPoint(x: x, y: 24)), 1)
            XCTAssertEqual(fade.strength(at: CGPoint(x: x, y: 376)), 1)
            XCTAssertEqual(fade.strength(at: CGPoint(x: x, y: 400)), 0)
        }
    }

    func testALineIsGoneBeforeItReachesTheButtons() {
        let fade = LyricsEdgeFade(size: page, buttons: corner)
        let line = corner.midY
        XCTAssertEqual(fade.strength(at: CGPoint(x: 28, y: line)), 1, "the line's beginning still reads")
        XCTAssertEqual(fade.strength(at: CGPoint(x: corner.minX - 33, y: line)), 1)
        XCTAssertEqual(fade.strength(at: CGPoint(x: corner.minX - 16, y: line)), 0.5)
        for x in [corner.minX, corner.midX, corner.maxX] {
            XCTAssertEqual(fade.strength(at: CGPoint(x: x, y: line)), 0)
        }
    }

    func testUntimedWordsBeginBelowTheButtonsAtFullStrength() {
        let fade = LyricsEdgeFade(size: page, buttons: corner)
        XCTAssertEqual(fade.strength(at: CGPoint(x: corner.midX, y: 64)), 1, "the text view's inset")
    }

    func testAFootTooCloseToTheTopNeverMakesTheWordsStrongerThanTheyAre() {
        let fade = LyricsEdgeFade(size: CGSize(width: 300, height: 30), buttons: corner)
        for y in stride(from: 0.0, through: 30, by: 1) {
            XCTAssertTrue((0...1).contains(fade.strength(at: CGPoint(x: 20, y: y))))
        }
    }

    func testThePictureStandsUprightAndIsSmall() throws {
        let mask = try XCTUnwrap(LyricsEdgeFade(size: page, buttons: corner).mask())
        XCTAssertEqual(mask.width, 94)
        XCTAssertEqual(mask.height, 100)
        let pixels = try XCTUnwrap(mask.dataProvider?.data as Data?)
        func opacity(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
            pixels[(Int(y / page.height * 100) * 94 + Int(x / page.width * 94)) * 4 + 3]
        }
        XCTAssertEqual(opacity(corner.midX, corner.midY), 0)
        XCTAssertEqual(opacity(corner.midX, page.height - corner.midY), 255)
        XCTAssertEqual(opacity(28, corner.midY), 255)
        XCTAssertLessThan(opacity(28, 1), 10)
    }

    func testAPageWithoutASizeHasNoPicture() {
        XCTAssertNil(LyricsEdgeFade(size: .zero, buttons: nil).mask())
    }
}
