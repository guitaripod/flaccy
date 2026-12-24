import XCTest
@testable import flaccy

nonisolated final class VolumeMotionTests: XCTestCase {

    private let drag = VolumeDrag(startLevel: 0.4, startX: 250, width: 300)

    func testATouchLeavesTheLevelWhereItWas() {
        XCTAssertEqual(drag.level(at: 250), 0.4)
        XCTAssertEqual(drag.stretch(at: 250), 0)
    }

    func testTheLevelMovesByAsFarAsTheFinger() {
        XCTAssertEqual(drag.level(at: 280), 0.5, accuracy: 0.000_1)
        XCTAssertEqual(drag.level(at: 190), 0.2, accuracy: 0.000_1)
    }

    func testAPullPastAnEndStretchesLessAndLessAndNeverPastItsLimit() {
        XCTAssertEqual(drag.level(at: 900), 1)
        XCTAssertEqual(drag.level(at: -900), 0)
        var before: CGFloat = 0
        var gain = CGFloat.infinity
        for x in stride(from: CGFloat(530), through: 2_530, by: 100) {
            let stretch = drag.stretch(at: x)
            XCTAssertGreaterThan(stretch, before)
            XCTAssertLessThan(stretch - before, gain)
            gain = stretch - before
            before = stretch
        }
        XCTAssertLessThan(before, VolumeDrag.longestStretch)
        XCTAssertGreaterThan(drag.stretch(at: -2_000), -VolumeDrag.longestStretch)
        XCTAssertLessThan(drag.stretch(at: 100), 0)
    }

    func testABarWithNoWidthKeepsItsLevel() {
        XCTAssertEqual(VolumeDrag(startLevel: 0.4, startX: 0, width: 0).level(at: 50), 0.4)
    }

    func testASlowDragFeelsEveryNotchOnceAndEachWallOnce() {
        var notches = VolumeNotches(at: 0)
        var felt: [VolumeNotches.Feel] = []
        for step in 1...1_000 {
            if let feel = notches.arrive(at: Double(step) / 1_000) { felt.append(feel) }
        }
        XCTAssertTrue((18...20).contains(felt.filter { $0 == .notch }.count))
        XCTAssertEqual(felt.filter { $0 == .full }.count, 1)
        XCTAssertNil(notches.arrive(at: 1))
        for step in stride(from: 999, through: 0, by: -1) {
            if let feel = notches.arrive(at: Double(step) / 1_000) { felt.append(feel) }
        }
        XCTAssertEqual(felt.filter { $0 == .silence }.count, 1)
    }

    func testAFingerTremblingBetweenTwoNotchesFeelsNoRattle() {
        var notches = VolumeNotches(at: 0.5)
        let felt = (0..<100).compactMap { notches.arrive(at: 0.525 + ($0.isMultiple(of: 2) ? 0.004 : -0.004)) }
        XCTAssertLessThanOrEqual(felt.count, 1)
    }

    func testTheSpringGetsThereAtAnyRefreshRateAndRests() {
        for rate in [60.0, 80, 120] {
            var spring = VolumeSpring(at: 8, stiffness: 460, damping: 25)
            spring.target = 28
            var highest: CGFloat = 0
            var frames = 0
            while !spring.settles(within: 0.05), frames < 1_000 {
                spring.advance(by: 1 / rate)
                highest = max(highest, spring.value)
                frames += 1
            }
            XCTAssertEqual(spring.value, 28)
            XCTAssertLessThan(Double(frames) / rate, 0.8)
            XCTAssertGreaterThan(highest, 28.5, "it bounces")
            XCTAssertLessThan(highest, 34, "and stays inside its row")
        }
    }

    func testAFrameThatComesLateIsNotAJump() {
        var late = VolumeSpring(at: 0, stiffness: 460, damping: 25)
        var onTime = late
        late.target = 1
        onTime.target = 1
        late.advance(by: 5)
        onTime.advance(by: VolumeSpring.longestFrame)
        XCTAssertEqual(late.value, onTime.value, accuracy: 0.000_1)
    }
}
