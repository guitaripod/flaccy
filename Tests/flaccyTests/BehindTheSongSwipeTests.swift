import XCTest
@testable import flaccy

/// A drag between the cover and Behind the Song ends where a flick was heading, or on whichever side a slow release
/// mostly reached, and the spring that finishes it leaves at the finger's own speed.
nonisolated final class BehindTheSongSwipeTests: XCTestCase {

    func testASlowReleaseGoesToTheSideTheDragMostlyReached() {
        XCTAssertFalse(BehindTheSongSwipe.finishes(progress: 0.3, velocity: 40))
        XCTAssertTrue(BehindTheSongSwipe.finishes(progress: 0.6, velocity: -40))
        XCTAssertTrue(BehindTheSongSwipe.finishes(progress: 0.5, velocity: 0))
        XCTAssertFalse(BehindTheSongSwipe.finishes(progress: 0.49, velocity: 0))
    }

    func testAFlickGoesWhereItWasHeadingFromAnywhere() {
        XCTAssertTrue(BehindTheSongSwipe.finishes(progress: 0.05, velocity: 400))
        XCTAssertFalse(BehindTheSongSwipe.finishes(progress: 0.95, velocity: -400))
        XCTAssertTrue(BehindTheSongSwipe.finishes(progress: 0, velocity: BehindTheSongSwipe.flick))
        XCTAssertFalse(BehindTheSongSwipe.finishes(progress: 1, velocity: -BehindTheSongSwipe.flick))
    }

    func testAFingerThatRestedBeforeLettingGoLetsGoAtNoSpeed() {
        XCTAssertEqual(BehindTheSongSwipe.releaseVelocity(900, restedFor: 0.5), 0)
        XCTAssertEqual(BehindTheSongSwipe.releaseVelocity(-900, restedFor: 0.2), 0)
        XCTAssertEqual(BehindTheSongSwipe.releaseVelocity(900, restedFor: 0.016), 900)
        XCTAssertFalse(BehindTheSongSwipe.finishes(progress: 0.2, velocity: BehindTheSongSwipe.releaseVelocity(900, restedFor: 0.5)))
    }

    func testTheSpringLeavesAtTheFingersSpeed() {
        let velocity = BehindTheSongSwipe.springVelocity(progress: 0.5, velocity: 900, distance: 200, finishes: true)
        XCTAssertEqual(velocity, 9, accuracy: 0.0001)
        let back = BehindTheSongSwipe.springVelocity(progress: 0.25, velocity: -500, distance: 200, finishes: false)
        XCTAssertEqual(back, 10, accuracy: 0.0001)
    }

    func testAReleaseHeadingTheOtherWayStartsTheSpringFromRest() {
        XCTAssertEqual(BehindTheSongSwipe.springVelocity(progress: 0.7, velocity: -100, distance: 200, finishes: true), 0)
        XCTAssertEqual(BehindTheSongSwipe.springVelocity(progress: 0.3, velocity: 100, distance: 200, finishes: false), 0)
    }

    func testTheSpringSpeedStaysFiniteAtTheEnds() {
        XCTAssertEqual(BehindTheSongSwipe.springVelocity(progress: 1, velocity: 3000, distance: 200, finishes: true), 0)
        XCTAssertEqual(BehindTheSongSwipe.springVelocity(progress: 0.996, velocity: 30000, distance: 200, finishes: true), 0)
        XCTAssertEqual(BehindTheSongSwipe.springVelocity(progress: 0.9, velocity: 30000, distance: 200, finishes: true), 40)
    }

    func testASpeedThePanCouldNotMeasureLetsGoAtNoSpeedAndTheSpringStaysFinite() {
        for unmeasured in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(BehindTheSongSwipe.releaseVelocity(unmeasured, restedFor: 0.01), 0)
            for finishes in [true, false] {
                let spring = BehindTheSongSwipe.springVelocity(progress: 0.4, velocity: unmeasured, distance: 200, finishes: finishes)
                XCTAssertTrue(spring.isFinite && (0...40).contains(spring), "\(unmeasured) \(finishes) gave \(spring)")
            }
        }
        XCTAssertFalse(BehindTheSongSwipe.finishes(progress: 0.2, velocity: BehindTheSongSwipe.releaseVelocity(.nan, restedFor: 0)))
    }

    func testTheRestOfTheMoveNeverSnaps() {
        XCTAssertEqual(BehindTheSongSwipe.durationFactor(progress: 0, finishes: true), 1)
        XCTAssertEqual(BehindTheSongSwipe.durationFactor(progress: 0.95, finishes: true), 0.45)
        XCTAssertEqual(BehindTheSongSwipe.durationFactor(progress: 0.4, finishes: false), 0.45)
        XCTAssertEqual(BehindTheSongSwipe.durationFactor(progress: 0.3, finishes: true), 0.7, accuracy: 0.0001)
    }

    func testTheEndsShowOnlyTheCoverOrOnlyTheNotes() {
        XCTAssertEqual(BehindTheSongSwipe.look(notes: 0), .init(cover: 1, controls: 1, header: 0, notes: 0, settled: 0))
        XCTAssertEqual(BehindTheSongSwipe.look(notes: 1), .init(cover: 0, controls: 0, header: 1, notes: 1, settled: 1))
        XCTAssertEqual(BehindTheSongSwipe.look(notes: -0.4), BehindTheSongSwipe.look(notes: 0))
        XCTAssertEqual(BehindTheSongSwipe.look(notes: 1.6), BehindTheSongSwipe.look(notes: 1))
    }

    func testTheControlsAndCoverLeaveBeforeTheNotesAreInAndTheHeaderComesLast() {
        let steps = stride(from: 0.0, through: 1.0, by: 0.01).map { BehindTheSongSwipe.look(notes: $0) }
        for (before, after) in zip(steps, steps.dropFirst()) {
            XCTAssertLessThanOrEqual(after.cover, before.cover)
            XCTAssertLessThanOrEqual(after.controls, before.controls)
            XCTAssertGreaterThanOrEqual(after.notes, before.notes)
            XCTAssertGreaterThanOrEqual(after.header, before.header)
        }
        XCTAssertEqual(BehindTheSongSwipe.look(notes: 0.45).cover, 0)
        XCTAssertEqual(BehindTheSongSwipe.look(notes: 0.35).controls, 0)
        XCTAssertEqual(BehindTheSongSwipe.look(notes: 0.75).notes, 1)
        XCTAssertLessThan(BehindTheSongSwipe.look(notes: 0.55).header, 0.01)
        for step in 0...100 {
            let look = BehindTheSongSwipe.look(notes: Double(step) / 100)
            XCTAssertLessThanOrEqual(min(look.cover, look.notes), 0.25, "Cover and notes read through each other at \(step)%")
        }
    }

    func testBetweenTheEndsEverythingMovesExactlyWithTheFinger() {
        for step in 0...20 {
            let notes = Double(step) / 20
            XCTAssertEqual(BehindTheSongSwipe.lift(notes: notes, distance: 180), notes * 180, accuracy: 0.0001)
        }
    }

    func testPastEitherEndTheMoveGivesEverMoreSlowly() {
        let distance = 180.0
        var previous = BehindTheSongSwipe.lift(notes: 1, distance: distance)
        for step in 1...40 {
            let lift = BehindTheSongSwipe.lift(notes: 1 + Double(step) * 0.1, distance: distance)
            XCTAssertGreaterThan(lift, previous)
            XCTAssertLessThan(lift - distance, 90)
            previous = lift
        }
        XCTAssertLessThan(BehindTheSongSwipe.lift(notes: -0.5, distance: distance), 0)
        XCTAssertGreaterThan(BehindTheSongSwipe.lift(notes: -0.5, distance: distance), -90)
        XCTAssertLessThan(BehindTheSongSwipe.stretch(20), 20)
        XCTAssertEqual(BehindTheSongSwipe.stretch(0), 0)
    }
}
