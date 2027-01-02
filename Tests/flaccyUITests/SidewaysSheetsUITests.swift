import XCTest

/// Every sheet without a button of its own to close it can be left with the phone held sideways, where the system would
/// otherwise stretch it over the whole screen and take its swipe away.
final class SidewaysSheetsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor func testTheEqualizerClosesFromItsButton() throws {
        let app = open("equalizer", sideways: true)
        let close = app.buttons["equalizer.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "The equalizer stayed open")
    }

    @MainActor func testTheEqualizerFollowsThePhoneThereAndBack() throws {
        let app = open("equalizer", sideways: false)
        let close = app.buttons["equalizer.close"], presets = app.buttons["equalizer.allPresets"]
        let mode = app.segmentedControls.firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 20))
        XCTAssertFalse(close.exists, "Upright the grabber is the way out")
        let upright = mode.frame
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(presets.isHittable, "The presets are not beside the curve")
        keepPicture(of: app, named: "sideways")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(mode.frame, upright, "The page did not come back as it was")
        keepPicture(of: app, named: "upright")
    }

    @MainActor func testTheEqualizerIsSwipedAway() throws {
        try swipeAway("equalizer", showing: "equalizer.close")
    }

    @MainActor func testSongVolumeIsSwipedAway() throws {
        try swipeAway("song-volume", showing: "songVolume.slider")
    }

    @MainActor func testPlayerEffectsAreSwipedAway() throws {
        try swipeAway("player-effects", showing: "playerEffects.sheet")
    }

    @MainActor func testPlayerBackgroundIsSwipedAway() throws {
        try swipeAway("now-playing-background", showing: "playerBackdrop.sheet")
    }

    @MainActor func testPlayOnIsSwipedAway() throws {
        try swipeAway("play-on", showing: "playOn.sheet")
    }

    /// Pulls the sheet down from below the strip at the top of a small phone where the system opens Notification Center.
    @MainActor private func swipeAway(_ route: String, showing identifier: String) throws {
        let app = open(route, sideways: true)
        let sheet = app.descendants(matching: .any)[identifier].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "\(route) did not open")
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.2))
        top.press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.95)),
            withVelocity: .fast, thenHoldForDuration: 0
        )
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "\(route) cannot be swiped away sideways")
    }

    @MainActor private func open(_ route: String, sideways: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = sideways ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--seed-screenshots"]
        app.launchEnvironment = ["FLACCY_ROUTE": route, "FLACCY_MUTED": "1"]
        app.launch()
        return app
    }

    @MainActor private func keepPicture(of app: XCUIApplication, named name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
