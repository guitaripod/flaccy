import XCTest

/// The Play On sheet with a posed household, driven the way a hand does: the cover thrown at a device or carried onto it sends
/// the music there, a cover let go of anywhere else goes back, and music on another device is controlled from its own card.
final class PlayOnSheetUITests: XCTestCase {

    private enum ID {
        static let sheet = "playOn.sheet"
        static let cover = "playOn.cover"
        static let mac = "playOn.device.stage-mac"
        static let studio = "playOn.device.stage-studio"
        static let this = "playOn.device.this"
        static let controlStudio = "playOn.control.stage-studio"
        static let letGo = "playOn.letGo"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testACoverThrownAtADeviceSendsTheMusicThere() throws {
        let app = openSheet(hand: "here")
        let cover = middle(of: ID.cover, in: app)
        let studio = middle(of: ID.studio, in: app)
        let way = CGVector(dx: studio.screenPoint.x - cover.screenPoint.x, dy: studio.screenPoint.y - cover.screenPoint.y)
        cover.press(
            forDuration: 0.05, thenDragTo: cover.withOffset(CGVector(dx: way.dx * 0.45, dy: way.dy * 0.45)), withVelocity: 1_400,
            thenHoldForDuration: 0
        )
        assertSent(to: "Studio", in: app)
    }

    @MainActor func testACoverCarriedOntoADeviceSendsTheMusicThere() throws {
        let app = openSheet(hand: "here")
        middle(of: ID.cover, in: app).press(
            forDuration: 0.05, thenDragTo: middle(of: ID.mac, in: app), withVelocity: .slow, thenHoldForDuration: 0.4
        )
        assertSent(to: "MacBook Pro", in: app)
    }

    @MainActor func testACoverLetGoElsewhereGoesBackAndTheSheetStaysOpen() throws {
        let app = openSheet(hand: "here")
        let cover = middle(of: ID.cover, in: app)
        cover.press(forDuration: 0.05, thenDragTo: cover.withOffset(CGVector(dx: 60, dy: 70)), withVelocity: .slow, thenHoldForDuration: 0.4)
        cover.press(forDuration: 0.05, thenDragTo: cover.withOffset(CGVector(dx: 90, dy: -40)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertFalse(app.staticTexts["Playing on Studio"].waitForExistence(timeout: 2))
        XCTAssertTrue(element(ID.studio, in: app).isHittable, "The sheet closed under a cover that was put back")
    }

    @MainActor func testATapSendsTheMusic() throws {
        let app = openSheet(hand: "here")
        element(ID.studio, in: app).tap()
        assertSent(to: "Studio", in: app)
    }

    @MainActor func testMusicOnAnotherDeviceIsControlledFromItsCardAndLetGo() throws {
        let app = openSheet(hand: "there")
        XCTAssertTrue(element(ID.this, in: app).exists, "This device is not among the places the music can go")
        element(ID.sheet, in: app).swipeUp(velocity: .slow)
        element(ID.sheet, in: app).swipeUp()
        element(ID.controlStudio, in: app).tap()
        XCTAssertTrue(element(ID.sheet, in: app).waitForNonExistence(timeout: 5), "The sheet stayed after a device was taken")
        XCTAssertTrue(line("Playing on Studio", in: app).waitForExistence(timeout: 5), "The player does not show the device taken")
        line("Playing on Studio", in: app).tap()
        element(ID.letGo, in: app).tap()
        XCTAssertTrue(line("Playing on Studio", in: app).waitForNonExistence(timeout: 5), "The device was not let go")
    }

    @MainActor private func openSheet(hand: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--seed-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["FLACCY_ROUTE": "play-on", "FLACCY_PLAY_ON_HAND": hand]
        app.launch()
        XCTAssertTrue(element(ID.cover, in: app).waitForExistence(timeout: 60), "The Play On sheet never opened")
        XCTAssertTrue(element(ID.studio, in: app).waitForExistence(timeout: 10), "The posed devices never came")
        Thread.sleep(forTimeInterval: 1)
        return app
    }

    @MainActor private func assertSent(to device: String, in app: XCUIApplication) {
        XCTAssertTrue(element(ID.sheet, in: app).waitForNonExistence(timeout: 6), "The sheet stayed after the music was sent")
        XCTAssertTrue(line("on \(device)", in: app).waitForExistence(timeout: 5), "The player does not show \(device)")
    }

    @MainActor private func line(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func middle(of id: String, in app: XCUIApplication) -> XCUICoordinate {
        element(id, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }
}
