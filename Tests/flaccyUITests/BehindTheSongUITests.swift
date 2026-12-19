import XCTest

/// Behind the Song under the iPhone player, driven by the gestures a person uses: a swipe up from the artwork
/// brings the cards over the player and pins the bar, the bar's back button returns to the player, a pull down
/// at rest still puts the player away, and the More button opens the cards from the controls.
final class BehindTheSongUITests: XCTestCase {

    private enum ID {
        static let tabAlbums = "library.tab.albums"
        static let expand = "player.expand"
        static let collapse = "player.collapse"
        static let back = "behindTheSong.back"
        static let lyrics = "behindTheSong.lyrics"
        static let you = "behindTheSong.you"
        static let more = "nowplaying.more"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testASwipeUpBringsTheCardsAndBackReturnsToThePlayer() throws {
        let app = openPlayer()
        let back = app.buttons[ID.back]
        XCTAssertFalse(back.exists && back.isHittable, "The pinned bar shows before the cards were asked for")

        swipeUpFromArtwork(in: app)
        XCTAssertTrue(waitUntilHittable(back), "A swipe up from the artwork did not pin the bar")
        XCTAssertTrue(waitUntilHittable(card(ID.lyrics, in: app)), "The lyrics card is not under the bar")
        XCTAssertTrue(card(ID.you, in: app).exists, "You and This Song is missing for a song with plays")

        back.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.collapse]), "Back did not return to the player")
        XCTAssertTrue(waitUntilGone(back), "The pinned bar stayed after Back")
    }

    @MainActor func testAPullDownAtRestStillPutsThePlayerAway() throws {
        let app = openPlayer()
        swipeUpFromArtwork(in: app)
        let back = app.buttons[ID.back]
        XCTAssertTrue(waitUntilHittable(back), "The cards never came up")
        back.tap()
        XCTAssertTrue(waitUntilGone(back), "The cards did not go back down")

        let artwork = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        artwork.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.expand]), "A pull down at rest no longer collapses the player")
    }

    @MainActor func testTheMoreButtonOpensBehindTheSong() throws {
        let app = openPlayer()
        let more = app.buttons[ID.more]
        XCTAssertTrue(waitUntilHittable(more), "The More button is missing beside the heart")
        more.tap()
        let item = app.buttons["Behind the Song"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The More menu does not offer Behind the Song")
        item.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.back]), "The menu item did not bring the cards up")
    }

    @MainActor private func openPlayer() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append("--seed-screenshots")
        app.launch()
        tap(app.tabBars.buttons.element(boundBy: 1), "Library tab", in: app)
        tap(app.buttons[ID.tabAlbums], "Albums segment", in: app)
        let album = app.staticTexts["Parallax Hours"].firstMatch
        scrollUntilHittable(album, in: app)
        tap(album, "album Parallax Hours", in: app)
        tap(app.staticTexts["Slow Machine"].firstMatch, "track Slow Machine", in: app)
        sleep(3)
        tap(app.buttons[ID.expand], "mini player", in: app)
        sleep(3)
        return app
    }

    /// Swipes the library up a screen at a time until `element` can be tapped, since an album sits wherever the
    /// library's order and the Recently Played row put it.
    @MainActor private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
    }

    /// A deliberate upward drag that starts on the artwork, the way a thumb reaches for the cards.
    @MainActor private func swipeUpFromArtwork(in app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
    }

    @MainActor private func card(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            usleep(200_000)
        }
        return false
    }

    @MainActor private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element.exists || !element.isHittable { return true }
            usleep(200_000)
        }
        return false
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
