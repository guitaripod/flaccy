import XCTest

/// The lyrics timing menu names the correction in force while it stays open
/// between presses, and the button carries the correction once one is set.
final class LyricsTimingUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testTheOpenMenuAndTheButtonFollowEachNudge() throws {
        let app = XCUIApplication()
        app.launchArguments.append("--seed-screenshots")
        app.launchEnvironment["FLACCY_ROUTE"] = "lyrics"
        app.launch()

        let timing = app.buttons["Lyrics timing"]
        XCTAssertTrue(timing.waitForExistence(timeout: 20), "The timing button never appeared")
        timing.tap()
        resetIfNeeded(app)
        XCTAssertTrue(app.buttons["In sync"].waitForExistence(timeout: 5), "The menu does not say the lyrics are in sync")
        XCTAssertFalse(app.buttons["Reset Timing"].isEnabled, "Reset is offered while nothing is set")

        let later = app.buttons["Show Lyrics Later"]
        for _ in 0..<3 { later.tap() }
        XCTAssertTrue(
            app.buttons["Shown 0.3 sec later"].waitForExistence(timeout: 5),
            "The open menu did not follow three presses of Later:\n\(app.debugDescription)")

        let earlier = app.buttons["Show Lyrics Earlier"]
        for _ in 0..<5 { earlier.tap() }
        XCTAssertTrue(
            app.buttons["Shown 0.2 sec earlier"].waitForExistence(timeout: 5),
            "The open menu did not follow five presses of Earlier")
        XCTAssertTrue(app.buttons["Reset Timing"].isEnabled, "Reset is disabled while a correction is set")
        keepScreenshot(of: app, named: "Menu with a correction")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(timing.waitForExistence(timeout: 5), "The timing button left with the menu")
        XCTAssertEqual(timing.label, "Lyrics timing")
        XCTAssertEqual(timing.value as? String, "Shown 0.2 sec earlier", "The button does not carry the correction")
        keepScreenshot(of: app, named: "Button with a correction")

        timing.tap()
        resetIfNeeded(app)
        XCTAssertTrue(app.buttons["In sync"].waitForExistence(timeout: 5), "Reset did not bring the menu back in sync")
    }

    @MainActor private func keepScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Clears a correction left by an earlier run, with the menu open.
    @MainActor private func resetIfNeeded(_ app: XCUIApplication) {
        let reset = app.buttons["Reset Timing"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "The timing menu never opened")
        if reset.isEnabled { reset.tap() }
    }
}
