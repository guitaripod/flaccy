import XCTest

/// Behind the Song under the iPhone player, driven by the gestures a person uses: a swipe up from the artwork
/// brings the cards over the player and pins the bar, the bar's back button returns to the player, a pull down
/// at rest still puts the player away, the More button opens the cards from the controls, and a drag or a flick
/// either way lands on the player or the cards, never part way.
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

    @MainActor func testADragLandsOnWhicheverSideItMostlyReachedBothWays() throws {
        let app = openPlayer()
        drag(in: app, from: 0.5, to: 0.25, hold: true)
        assertOnPlayer(in: app, "A short drag up held still did not fall back to the player")

        drag(in: app, from: 0.5, to: 0.02, hold: true)
        assertOnNotes(in: app, "A long drag up held still did not land on the cards")

        drag(in: app, from: 0.3, to: 0.55, hold: true)
        assertOnNotes(in: app, "A short pull down held still did not settle back on the cards")

        drag(in: app, from: 0.2, to: 0.75, hold: true)
        assertOnPlayer(in: app, "A long pull down held still did not land on the player")
    }

    @MainActor func testAQuickFlickGoesWhereItWasHeadingBothWays() throws {
        let app = openPlayer()
        drag(in: app, from: 0.5, to: 0.38, hold: false)
        assertOnNotes(in: app, "A short quick flick up did not carry on to the cards")

        drag(in: app, from: 0.3, to: 0.42, hold: false)
        assertOnPlayer(in: app, "A short quick flick down did not carry on to the player")
    }

    @MainActor func testADragWhileTheCardsAreStillMovingTakesHoldOfThem() throws {
        let app = openPlayer()
        drag(in: app, from: 0.5, to: 0.02, hold: true)
        assertOnNotes(in: app, "A long drag up held still did not land on the cards")
        app.buttons[ID.back].tap()
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        from.press(forDuration: 0.01, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)),
                   withVelocity: 900, thenHoldForDuration: 0.4)
        sleep(2)
        assertOnNotes(in: app, "A drag begun while the cards went down did not bring them back up")
    }

    @MainActor func testAFlingBackFromDeepInTheCardsStopsAtTheirTop() throws {
        let app = openPlayer()
        drag(in: app, from: 0.5, to: 0.02, hold: true)
        assertOnNotes(in: app, "A long drag up held still did not land on the cards")
        app.swipeUp(velocity: .slow)
        sleep(2)
        XCTAssertLessThan(card(ID.lyrics, in: app).frame.minY, 0, "The cards did not scroll past the first one")

        app.swipeDown(velocity: .fast)
        sleep(2)
        assertOnNotes(in: app, "A fling back from deep in the cards carried on past their top")
    }

    /// A vertical drag over the player between two heights, as fractions of the screen; `hold` keeps the finger still
    /// at the end so it lets go with no speed, and without it the drag is a quick flick.
    @MainActor private func drag(in app: XCUIApplication, from start: CGFloat, to end: CGFloat, hold: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: end))
        if hold {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 600, thenHoldForDuration: 0.6)
        } else {
            from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
        sleep(2)
    }

    /// The cards are at rest with the first one just under the pinned bar and the section's title, not hanging part way.
    @MainActor private func assertOnNotes(in app: XCUIApplication, _ message: String) {
        let back = app.buttons[ID.back]
        XCTAssertTrue(waitUntilHittable(back), message)
        let gap = card(ID.lyrics, in: app).frame.minY - back.frame.maxY
        XCTAssertTrue((0...64).contains(gap), "\(message): the first card rests \(gap) points under the bar")
    }

    /// The player is at rest with every card below the screen.
    @MainActor private func assertOnPlayer(in app: XCUIApplication, _ message: String) {
        XCTAssertTrue(waitUntilGone(app.buttons[ID.back]), message)
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.collapse]), message)
        let top = card(ID.lyrics, in: app).frame.minY
        XCTAssertGreaterThanOrEqual(top, app.frame.height - 1, "\(message): the first card shows at \(top)")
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
