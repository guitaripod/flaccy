import XCTest

/// The player's action row reorders on a hold and drag, and the person's
/// arrangement comes back on the next launch.
final class ActionRowUITests: XCTestCase {

    private enum ID {
        static let tabAlbums = "library.tab.albums"
        static let expand = "player.expand"
        static let shuffle = "player.action.shuffle"
        static let queue = "player.queue"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testAHoldAndDragMovesAControlAndTheOrderSurvivesRelaunch() throws {
        let app = openPlayer()
        let shuffle = app.buttons[ID.shuffle]
        let queue = app.buttons[ID.queue]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "Shuffle control is missing")
        XCTAssertTrue(queue.exists, "Queue control is missing")

        let source = shuffle.frame.minX < queue.frame.minX ? shuffle : queue
        let other = source === shuffle ? queue : shuffle
        dragToEnd(source, in: app, holdingFor: 0.8)

        XCTAssertGreaterThan(
            source.frame.minX, 300,
            "The held control did not move to the row's last slot"
        )

        dragToEnd(other, in: app, holdingFor: 0.2)
        XCTAssertGreaterThan(
            other.frame.minX, source.frame.minX,
            "A second drag in the same edit did not move the control"
        )
        let finalX = other.frame.minX

        app.terminate()
        let relaunched = openPlayer()
        let persisted = relaunched.buttons[other.identifier]
        XCTAssertTrue(persisted.waitForExistence(timeout: 10), "The saved control is missing after relaunch")
        XCTAssertEqual(
            persisted.frame.minX, finalX, accuracy: 2,
            "The row did not come back in the saved order"
        )
    }

    /// Turning the phone sideways and back must give the row its place again:
    /// after the landscape player and its own return, the queue still sits clear
    /// of the home indicator and answers the very first tap.
    @MainActor func testTheBottomRowAnswersAfterLandscapeAndBack() throws {
        let app = openPlayer()
        let queue = app.buttons[ID.queue]
        XCTAssertTrue(queue.waitForExistence(timeout: 20), "The queue control never appeared")
        let before = queue.frame
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        print("BOTTOM ROW portrait \(before) after turn \(queue.frame) window \(app.frame)")
        XCTAssertTrue(queue.isHittable, "The queue control reports itself unreachable after the turn")
        queue.tap()
        sleep(2)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing")).firstMatch.exists,
            "The queue did not open from a tap on the bottom row after the turn"
        )
    }

    /// A plain tap on the bottom row must reach the control under the finger in
    /// portrait, where the row sits over the home indicator's band and under the
    /// system's own bottom accessory: the queue opens and closes, and shuffle's
    /// value flips.
    @MainActor func testATapOnTheBottomRowReachesItsControl() throws {
        let app = XCUIApplication()
        app.launchArguments.append("--exercise-bottom-row")
        app.launch()
        let queue = app.buttons[ID.queue]
        guard queue.waitForExistence(timeout: 20) else {
            print("UI BEFORE QUEUE:\n\(app.debugDescription)")
            XCTFail("The queue control never appeared")
            return
        }
        XCTAssertTrue(queue.isHittable, "The queue control reports itself unreachable")
        queue.tap()
        sleep(2)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing")).firstMatch.exists,
            "The queue did not open from a tap on the bottom row"
        )
        queue.tap()
        sleep(2)

        let shuffle = app.buttons[ID.shuffle]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 5), "The shuffle control is missing")
        let before = shuffle.value as? String
        shuffle.tap()
        sleep(1)
        XCTAssertNotEqual(shuffle.value as? String, before, "Shuffle did not flip from a tap on the bottom row")
    }

    /// The person's own path into the player: tap the mini player, then a bottom
    /// control. The tap that opens the player must not leave anything above the
    /// row, and the row must answer the very first tap after the morph.
    @MainActor func testABottomControlAnswersAfterTheMiniPlayerOpensThePlayer() throws {
        let app = XCUIApplication()
        app.launch()
        let expand = app.buttons[ID.expand]
        guard expand.waitForExistence(timeout: 10) else {
            throw XCTSkip("No song is loaded, so there is no mini player to open")
        }
        expand.tap()
        let queue = app.buttons[ID.queue]
        guard queue.waitForExistence(timeout: 20) else {
            print("UI BEFORE QUEUE:\n\(app.debugDescription)")
            XCTFail("The queue control never appeared")
            return
        }
        XCTAssertTrue(queue.isHittable, "The queue control reports itself unreachable")
        queue.tap()
        sleep(2)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing")).firstMatch.exists,
            "The queue did not open from the first tap on the bottom row"
        )
    }

    /// A deliberate tap can rest on the glass longer than a quick tap and still
    /// be a tap: half a second on shuffle must flip it, not open the row's
    /// rearrange mode and swallow the touch.
    @MainActor func testAHalfSecondPressOnAControlStillActivatesIt() throws {
        let app = XCUIApplication()
        app.launchArguments.append("--exercise-bottom-row")
        app.launch()
        let shuffle = app.buttons[ID.shuffle]
        guard shuffle.waitForExistence(timeout: 20) else {
            print("UI BEFORE SHUFFLE:\n\(app.debugDescription)")
            XCTFail("The shuffle control never appeared")
            return
        }
        let before = shuffle.value as? String
        shuffle.press(forDuration: 0.5)
        sleep(1)
        XCTAssertNotEqual(shuffle.value as? String, before, "A half-second press was swallowed instead of flipping shuffle")
    }

    @MainActor private func dragToEnd(
        _ control: XCUIElement, in app: XCUIApplication, holdingFor seconds: TimeInterval
    ) {
        let start = control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(
            dx: 0.97, dy: control.frame.midY / app.frame.height
        ))
        start.press(forDuration: seconds, thenDragTo: end)
        sleep(2)
    }

    @MainActor private func openPlayer() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append("--seed-screenshots")
        app.launch()
        tap(app.tabBars.buttons.element(boundBy: 1), "Library tab", in: app)
        tap(app.buttons[ID.tabAlbums], "Albums segment", in: app)
        tap(app.staticTexts["Parallax Hours"].firstMatch, "album Parallax Hours", in: app)
        tap(app.staticTexts["Slow Machine"].firstMatch, "track Slow Machine", in: app)
        sleep(3)
        tap(app.buttons[ID.expand], "mini player", in: app)
        sleep(3)
        return app
    }

    @MainActor private func tap(_ element: XCUIElement, _ name: String, in app: XCUIApplication) {
        guard element.waitForExistence(timeout: 10) else {
            print("UI BEFORE \(name):\n\(app.debugDescription)")
            XCTFail("\(name) never appeared")
            return
        }
        element.tap()
        sleep(1)
    }
}
