import XCTest
@testable import flaccy

nonisolated final class MorphSpringTests: XCTestCase {

    private func spring(from: CGFloat = 0, to: CGFloat = 1, velocity: CGFloat = 0) -> MorphSpring {
        MorphSpring(from: from, to: to, velocity: velocity, stiffness: 240, damping: 28)
    }

    private func position(after time: TimeInterval, frames: Int, velocity: CGFloat = 0) -> CGFloat {
        var spring = spring(velocity: velocity)
        for _ in 0..<frames { spring.advance(by: time / Double(frames)) }
        return spring.position
    }

    func testEveryRefreshRateLandsOnTheSameCurve() {
        for time in stride(from: 0.05, through: 0.5, by: 0.05) {
            let sixty = position(after: time, frames: Int((time * 60).rounded()), velocity: 4)
            let hundredTwenty = position(after: time, frames: Int((time * 120).rounded()), velocity: 4)
            XCTAssertEqual(sixty, hundredTwenty, accuracy: 0.000_001)
        }
    }

    func testItStartsWhereTheFingerLeftAndAtItsSpeed() {
        var moving = spring(from: 0.4, velocity: 3)
        XCTAssertEqual(moving.position, 0.4, accuracy: 0.000_001)
        moving.advance(by: 0.000_1)
        XCTAssertEqual((moving.position - 0.4) / 0.000_1, 3, accuracy: 0.05)
    }

    func testItSettlesBothWaysInAboutFourTenthsOfASecond() {
        for (from, to) in [(CGFloat(0), CGFloat(1)), (1, 0)] {
            var moving = spring(from: from, to: to)
            var frames = 0
            while !moving.isSettled, frames < 240 {
                moving.advance(by: 1.0 / 120)
                frames += 1
            }
            XCTAssertLessThanOrEqual(frames, 50)
            XCTAssertEqual(moving.position, to, accuracy: 0.002)
        }
    }

    func testAFlickAwayFromTheTargetIsNotOverBeforeItComesBack() {
        var moving = spring(from: 0.3, to: 0, velocity: 6)
        moving.advance(by: 1.0 / 60)
        XCTAssertGreaterThan(moving.position, 0.3)
        XCTAssertFalse(moving.isSettled)
    }

    func testALateFrameDoesNotJumpAhead() {
        var late = spring()
        late.advance(by: 0.4)
        var onTime = spring()
        onTime.advance(by: MorphSpring.longestStep)
        XCTAssertEqual(late, onTime)
    }
}
