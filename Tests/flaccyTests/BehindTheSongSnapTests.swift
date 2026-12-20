import XCTest
@testable import flaccy

/// Behind the Song comes to rest on the player or on the cards wherever a drag lets go inside the first screen, rides
/// the scroll view's own deceleration whenever the release was already heading there, glides only from a standstill or
/// a reversal, and leaves the scroll entirely alone among the cards and in the rubber band.
nonisolated final class BehindTheSongSnapTests: XCTestCase {

    private let travel = 700.0

    func testASlowReleaseGoesToTheSideItsDecelerationMostlyReaches() {
        XCTAssertEqual(landing(offset: 300, velocity: 0.1, proposed: 320), BehindTheSongLanding(rest: .player, motion: .glide))
        XCTAssertEqual(landing(offset: 400, velocity: 0.1, proposed: 420), BehindTheSongLanding(rest: .notes, motion: .decelerate))
        XCTAssertEqual(landing(offset: 400, velocity: -0.1, proposed: 380), BehindTheSongLanding(rest: .notes, motion: .glide))
    }

    func testAFlickGoesWhereItWasHeadingOnItsOwnMomentum() {
        XCTAssertEqual(landing(offset: 40, velocity: 0.5, proposed: 290), BehindTheSongLanding(rest: .notes, motion: .decelerate))
        XCTAssertEqual(landing(offset: 660, velocity: -0.5, proposed: 410), BehindTheSongLanding(rest: .player, motion: .decelerate))
    }

    func testAReleaseHeldStillGlides() {
        XCTAssertEqual(landing(offset: 500, velocity: 0, proposed: 500), BehindTheSongLanding(rest: .notes, motion: .glide))
        XCTAssertEqual(landing(offset: 200, velocity: 0, proposed: 200), BehindTheSongLanding(rest: .player, motion: .glide))
    }

    func testAStrongSwipeUpDeceleratesOntoTheFirstCardInsteadOfFlyingPastIt() {
        XCTAssertEqual(landing(offset: 200, velocity: 4, proposed: 2200), BehindTheSongLanding(rest: .notes, motion: .decelerate))
    }

    func testAFlingBackFromDeepInTheCardsDeceleratesToTheirTop() {
        XCTAssertEqual(landing(offset: 1800, velocity: -4, proposed: -200), BehindTheSongLanding(rest: .notes, motion: .decelerate))
        XCTAssertEqual(landing(offset: 1800, velocity: -1, proposed: 1300), nil)
        XCTAssertEqual(landing(offset: 1800, velocity: 1, proposed: 2300), nil)
    }

    func testAFlingFromTheTopOfTheCardsIntoThemIsLeftAlone() {
        XCTAssertEqual(landing(offset: 700, velocity: 2, proposed: 1900), nil)
    }

    func testAPullFromTheTopOfTheCardsCanStillReturnToThePlayer() {
        XCTAssertEqual(landing(offset: 560, velocity: -0.8, proposed: 160), BehindTheSongLanding(rest: .player, motion: .decelerate))
        XCTAssertEqual(landing(offset: 700, velocity: -0.8, proposed: 300), BehindTheSongLanding(rest: .player, motion: .decelerate))
    }

    func testARubberBandBelowThePlayerIsLeftToTheScrollView() {
        XCTAssertEqual(landing(offset: -12, velocity: -0.4, proposed: -60), nil)
    }

    func testEveryReleaseInsideTheFirstScreenEndsOnARest() {
        for offset in stride(from: 1.0, to: travel, by: 37) {
            for velocity in stride(from: -3.0, through: 3.0, by: 0.25) {
                let proposed = offset + velocity * 325
                let result = landing(offset: offset, velocity: velocity, proposed: proposed)
                XCTAssertNotNil(result, "offset \(offset) velocity \(velocity) was left between the player and the cards")
                guard let result, result.motion == .decelerate else { continue }
                let target = result.rest == .notes ? travel : 0
                XCTAssertGreaterThan((target - offset) * velocity, 0, "offset \(offset) velocity \(velocity) decelerates against its own motion")
            }
        }
    }

    private func landing(offset: Double, velocity: Double, proposed: Double) -> BehindTheSongLanding? {
        BehindTheSongLanding.after(offset: offset, velocity: velocity, proposed: proposed, travel: travel)
    }
}
