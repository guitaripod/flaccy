import XCTest
@testable import flaccy

/// Behind the Song lands on the player or on the cards wherever a drag lets go inside the first screen, carries the
/// drag's own speed into the move with no jump at the hand-over, settles softly and soon, and a fling back toward the
/// top of the cards stops there instead of carrying on into the player.
nonisolated final class BehindTheSongSnapTests: XCTestCase {

    private let travel = 700.0

    func testASlowReleaseGoesToTheNearerRest() {
        XCTAssertEqual(landing(offset: 300, velocity: 0.05, proposed: 320), .spring(.player))
        XCTAssertEqual(landing(offset: 400, velocity: -0.05, proposed: 380), .spring(.notes))
    }

    func testAFlickGoesWhereItWasHeadingWhereverItLetGo() {
        XCTAssertEqual(landing(offset: 40, velocity: 0.5, proposed: 290), .spring(.notes))
        XCTAssertEqual(landing(offset: 660, velocity: -0.5, proposed: 410), .spring(.player))
    }

    func testAStrongSwipeUpStopsOnTheFirstCardInsteadOfFlyingPastIt() {
        XCTAssertEqual(landing(offset: 200, velocity: 4, proposed: 2200), .spring(.notes))
    }

    func testAFlingBackTowardTheTopOfTheCardsStopsThere() {
        XCTAssertEqual(landing(offset: 1800, velocity: -4, proposed: -200), .stopAtNotes)
        XCTAssertEqual(landing(offset: 1800, velocity: -1, proposed: 1300), .free)
        XCTAssertEqual(landing(offset: 1800, velocity: 1, proposed: 2300), .free)
    }

    func testAPullFromTheTopOfTheCardsCanStillReturnToThePlayer() {
        XCTAssertEqual(landing(offset: 560, velocity: -0.8, proposed: 160), .spring(.player))
    }

    func testARubberBandBelowThePlayerIsLeftToTheScrollView() {
        XCTAssertEqual(landing(offset: -12, velocity: -0.4, proposed: -60), .free)
    }

    func testTheSpringStartsWhereAndAsFastAsTheDragLetGo() {
        for (displacement, velocity) in [(-500.0, 1200.0), (300, -2500), (-650, 0), (20, -4000)] {
            let spring = BehindTheSongSpring(displacement: displacement, velocity: velocity)
            XCTAssertEqual(spring.displacement(at: 0), displacement, accuracy: 1e-9)
            XCTAssertEqual(spring.velocity(at: 0), velocity, accuracy: 1e-6)
            let step = 1e-6
            let measured = (spring.displacement(at: 0.2 + step) - spring.displacement(at: 0.2 - step)) / (2 * step)
            XCTAssertEqual(spring.velocity(at: 0.2), measured, accuracy: 0.01)
        }
    }

    func testTheSpringSettlesWithinASecondWithoutAVisibleBounce() {
        let cases: [(Double, Double)] = [(-700, 0), (700, 0), (-500, 300), (-500, 3000), (400, -3000), (-80, 600)]
        for (displacement, velocity) in cases {
            let spring = BehindTheSongSpring(displacement: displacement, velocity: velocity)
            let settled = stride(from: 0.0, through: 2, by: 1.0 / 120).first { spring.isSettled(at: $0) }
            XCTAssertNotNil(settled, "never settled from \(displacement) at \(velocity)")
            XCTAssertLessThan(settled ?? 9, 1.0, "slow to settle from \(displacement) at \(velocity)")
        }
        let still = BehindTheSongSpring(displacement: -700, velocity: 0)
        let overshoot = stride(from: 0.0, through: 2, by: 1.0 / 240).map { still.displacement(at: $0) }.max() ?? 0
        XCTAssertLessThan(overshoot, 7, "a still release overshoots the rest by more than 1%")
    }

    func testTheSpringLandsWithoutWobbling() {
        let cases: [(Double, Double)] = [(-700, 0), (-500, 1500), (400, -3000), (-5, -2000), (-5, -4000)]
        for (displacement, velocity) in cases {
            let spring = BehindTheSongSpring(displacement: displacement, velocity: velocity)
            let times = stride(from: 0.0, through: 2, by: 1.0 / 240).prefix { !spring.isSettled(at: $0) }
            let directions = times.map { spring.velocity(at: $0).sign }
            let reversals = zip(directions, directions.dropFirst()).filter { $0 != $1 }.count
            XCTAssertLessThanOrEqual(reversals, 2, "wobbles from \(displacement) at \(velocity)")
        }
    }

    func testAFlingCaughtAtTheTopOfTheCardsGivesLikeTheEndOfAList() {
        let caught = BehindTheSongSpring(displacement: -5, velocity: -2000)
        let dip = stride(from: 0.0, through: 1, by: 1.0 / 240).map { caught.displacement(at: $0) }.min() ?? 0
        XCTAssertGreaterThan(dip, -80, "the cards sink \(-dip) points past their top")
        XCTAssertLessThan(dip, -20, "the catch stops dead instead of giving")
    }

    private func landing(offset: Double, velocity: Double, proposed: Double) -> BehindTheSongLanding {
        BehindTheSongLanding.after(offset: offset, velocity: velocity, proposed: proposed, travel: travel)
    }
}
