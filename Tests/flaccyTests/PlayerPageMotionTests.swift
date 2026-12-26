import XCTest
@testable import flaccy

/// The controls step out of the way of lyrics and the queue in one unbroken move, and what follows from a page's size
/// stays sensible at any size.
nonisolated final class PlayerPageMotionTests: XCTestCase {

    func testEachLevelShowsWhatItIsFor() {
        let full = PlayerPageMotion.look(at: PlayerPageMotion.Level.full.place)
        XCTAssertEqual(full, .init(rows: 1, skips: 1, toggles: 0, controls: 1, headerPlay: 0))
        let slim = PlayerPageMotion.look(at: PlayerPageMotion.Level.slim.place)
        XCTAssertEqual(slim, .init(rows: 0, skips: 0, toggles: 1, controls: 1, headerPlay: 0))
        let hidden = PlayerPageMotion.look(at: PlayerPageMotion.Level.hidden.place)
        XCTAssertEqual(hidden, .init(rows: 0, skips: 0, toggles: 1, controls: 0, headerPlay: 1))
    }

    func testThePlaceOfTheSkipButtonsIsNeverHeldByTwo() {
        for step in 0...100 {
            let look = PlayerPageMotion.look(at: CGFloat(step) / 100)
            XCTAssertLessThanOrEqual(look.skips * look.toggles, 0.05, "both read at \(step)%")
        }
    }

    func testTheControlsGoDownWithoutAJumpAndStopAtTheirEnds() {
        var last = PlayerPageMotion.drop(at: 0, slim: 150, hidden: 340)
        XCTAssertEqual(last, 0)
        for step in 1...200 {
            let drop = PlayerPageMotion.drop(at: CGFloat(step) / 100, slim: 150, hidden: 340)
            XCTAssertGreaterThan(drop, last)
            XCTAssertLessThan(drop - last, 3)
            last = drop
        }
        XCTAssertEqual(PlayerPageMotion.drop(at: 1, slim: 150, hidden: 340), 150)
        XCTAssertEqual(PlayerPageMotion.drop(at: 2, slim: 150, hidden: 340), 340)
        XCTAssertEqual(PlayerPageMotion.drop(at: 5, slim: 150, hidden: 340), 340)
        XCTAssertGreaterThan(PlayerPageMotion.drop(at: -40, slim: 150, hidden: 340), -36)
    }

    func testLyricsGrowWithThePageAndStaySingable() {
        XCTAssertEqual(PlayerPageMotion.lyricSize(pageWidth: 0), 24)
        XCTAssertEqual(PlayerPageMotion.lyricSize(pageWidth: 320), 24)
        XCTAssertEqual(PlayerPageMotion.lyricSize(pageWidth: 402), 28)
        XCTAssertEqual(PlayerPageMotion.lyricSize(pageWidth: 696), 36)
        var last: CGFloat = 0
        for width in stride(from: CGFloat(200), through: 1400, by: 10) {
            let size = PlayerPageMotion.lyricSize(pageWidth: width)
            XCTAssertTrue((24...36).contains(size) && size >= last)
            last = size
        }
    }

    func testUpNextCanRestAtTheTopHoweverShortItIs() {
        XCTAssertEqual(PlayerPageMotion.queueFoot(page: 700, upNext: 124, covered: 190), 576)
        XCTAssertEqual(PlayerPageMotion.queueFoot(page: 700, upNext: 5000, covered: 190), 190)
    }

    func testTheCoverFliesFromPlaceToPlace() {
        let middle = CGRect(x: 28, y: 90, width: 346, height: 346), header = CGRect(x: 28, y: 90, width: 44, height: 44)
        XCTAssertEqual(PlayerPageMotion.between(middle, header, 0), middle)
        XCTAssertEqual(PlayerPageMotion.between(middle, header, 1), header)
        XCTAssertEqual(PlayerPageMotion.between(middle, header, 0.5).width, 195)
    }

    func testRowsMakeRoomForACarriedSong() {
        func shown(_ start: Int, _ place: Int) -> [Int] {
            (0..<5).map { QueueRowCarrier.source(of: $0, carrying: start, to: place) }
        }
        XCTAssertEqual(shown(1, 1), [0, 1, 2, 3, 4])
        XCTAssertEqual(shown(1, 3), [0, 2, 3, 1, 4])
        XCTAssertEqual(shown(4, 0), [4, 0, 1, 2, 3])
        for start in 0..<5 {
            for place in 0..<5 {
                var moved = Array(0..<5)
                moved.insert(moved.remove(at: start), at: place)
                XCTAssertEqual(shown(start, place), moved)
            }
        }
    }

    @MainActor func testAMoveLandsOnceWhereItWasLetGo() {
        var landed: [Bool] = []
        var drawn: [CGFloat] = []
        let move = SwipeMove(distance: 200, byFinger: true) { drawn.append($0) } landed: { landed.append($0) }
        move.follow(50)
        XCTAssertEqual(drawn.last, 0.25)
        move.release(velocity: 900)
        XCTAssertEqual(drawn.last, 1)
        move.landAtOnce()
        move.landAtOnce()
        move.follow(10)
        XCTAssertEqual(landed, [true])
        XCTAssertTrue(move.isOver)
    }

    @MainActor func testAGlidingMoveCaughtAgainGoesOnFromWhereItWas() {
        var landed: [Bool] = []
        var drawn: CGFloat = 0
        let move = SwipeMove(distance: 100, byFinger: false) { drawn = $0 } landed: { landed.append($0) }
        move.glide(finishes: true)
        move.grasp(at: 0.6)
        XCTAssertEqual(drawn, 0.6)
        move.follow(-20)
        XCTAssertEqual(drawn, 0.4, accuracy: 0.0001)
        move.release(velocity: -700)
        XCTAssertEqual(drawn, 0)
        move.landAtOnce()
        XCTAssertEqual(landed, [false])
    }
}
