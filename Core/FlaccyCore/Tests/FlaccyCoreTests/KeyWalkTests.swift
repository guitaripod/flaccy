import CoreGraphics
import XCTest
@testable import FlaccyCore

/// A page as Discover lays it out in a big window, with y growing upwards as in a window: a tall card, two lists of rows
/// beside it, and two lines of shelves below, the first with two shelves on it.
final class KeyWalkTests: XCTestCase {

    private let card = CGRect(x: 24, y: 500, width: 800, height: 480)
    private let first = KeyWalkTests.rows(at: 848)
    private let second = KeyWalkTests.rows(at: 1240)
    private let left = CGRect(x: 0, y: 200, width: 800, height: 220)
    private let right = CGRect(x: 800, y: 200, width: 800, height: 220)
    private let link = CGRect(x: 1500, y: 430, width: 60, height: 20)
    private let last = CGRect(x: 0, y: -100, width: 1600, height: 220)

    private static func rows(at x: CGFloat) -> [CGRect] {
        (0..<6).map { CGRect(x: x, y: 872 - CGFloat($0) * 64, width: 368, height: 64) }
    }

    private var page: [CGRect] { [card] + first + second + [left, right, link, last] }

    private func go(_ step: KeyWalk.Step, from here: CGRect) -> CGRect? {
        KeyWalk.next(step, from: here, among: page.filter { $0 != here }).map { page.filter { $0 != here }[$0] }
    }

    func testFromACardToTheFirstRowBesideIt() {
        XCTAssertEqual(go(.right, from: card), first[0])
    }

    func testFromARowToTheOneBesideIt() {
        XCTAssertEqual(go(.right, from: first[3]), second[3])
        XCTAssertEqual(go(.left, from: second[3]), first[3])
        XCTAssertEqual(go(.left, from: first[3]), card)
    }

    func testDownAndUpAList() {
        XCTAssertEqual(go(.down, from: first[2]), first[3])
        XCTAssertEqual(go(.up, from: first[2]), first[1])
        XCTAssertNil(go(.up, from: first[0]))
    }

    func testDownToTheShelfUnderIt() {
        XCTAssertEqual(go(.down, from: card), left)
        XCTAssertEqual(go(.down, from: first[5]), right)
    }

    func testAFewSmallAlbumsOfAShelfFindTheirWay() {
        let album = CGRect(x: 24, y: 210, width: 160, height: 200)
        XCTAssertEqual(KeyWalk.next(.up, from: album, among: [card, link]), 0)
        XCTAssertEqual(KeyWalk.next(.down, from: album, among: [link, last]), 1)
    }

    func testTheWayToAllOfAShelfIsAboveItsEnd() {
        let album = CGRect(x: 1480, y: 210, width: 100, height: 200)
        XCTAssertEqual(KeyWalk.next(.up, from: album, among: [card, link] + second), 1)
    }

    func testSidewaysOnlyToWhatStandsBeside() {
        XCTAssertNil(go(.left, from: card))
        XCTAssertNil(KeyWalk.next(.right, from: left, among: [card, last, link]))
        XCTAssertEqual(KeyWalk.next(.right, from: left, among: [card, last, right]), 2)
    }

    func testAnEmptyPageLeadsNowhere() {
        for step in KeyWalk.Step.allCases { XCTAssertNil(KeyWalk.next(step, from: card, among: [])) }
    }
}
