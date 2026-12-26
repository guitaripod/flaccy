import XCTest

/// Lyrics and the queue in the iPhone player, driven the way a person drives them: swipes that turn between them, pulls
/// that bring the cover back, the handle that raises the rest of the controls, the controls that leave running words
/// alone, and the header that changes the song.
final class PlayerPagesUITests: XCTestCase {

    private enum ID {
        static let artwork = "nowplaying.artwork"
        static let header = "nowplaying.compactHeader"
        static let headerPlay = "nowplaying.compactHeader.playPause"
        static let lyrics = "nowplaying.lyrics"
        static let queue = "nowplaying.queue"
        static let toLyrics = "nowplaying.page.lyrics"
        static let toQueue = "nowplaying.page.queue"
        static let handle = "nowplaying.controls.handle"
        static let volume = "nowplaying.volume"
        static let openLyrics = "player.lyrics"
        static let openQueue = "player.queue"
        static let expand = "player.expand"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testSwipesTurnBetweenLyricsAndTheQueueAndBackToTheCover() throws {
        let app = openPlayer()
        tap(ID.openLyrics, in: app)
        assertShows(ID.lyrics, in: app, "The Lyrics button did not bring the lyrics")
        XCTAssertTrue(waitUntilHittable(element(ID.toQueue, in: app)), "Queue is out of the thumb's reach under the lyrics")
        XCTAssertFalse(element(ID.volume, in: app).isHittable, "The volume still takes room from the lyrics")

        swipe(ID.lyrics, from: 0.85, by: -260, in: app)
        assertShows(ID.queue, in: app, "A swipe to the left did not turn to the queue")

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 240, dy: 0)), withVelocity: 700, thenHoldForDuration: 0.2)
        assertShows(ID.lyrics, in: app, "A swipe from the edge did not turn back to the lyrics")

        swipe(ID.lyrics, from: 0.2, by: 240, in: app)
        assertOnCover(in: app, "A swipe to the right did not bring the cover back")
    }

    @MainActor func testAShortSwipeFallsBackAndQuickOnesNeverLoseTheirPlace() throws {
        let app = openPlayer()
        tap(ID.openLyrics, in: app)
        assertShows(ID.lyrics, in: app, "The lyrics never came")
        swipe(ID.lyrics, from: 0.8, by: -50, in: app)
        assertShows(ID.lyrics, in: app, "A short swipe held still did not fall back to the lyrics")

        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.45))
        for _ in 0..<4 {
            middle.press(forDuration: 0.02, thenDragTo: middle.withOffset(CGVector(dx: -220, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
            edge.press(forDuration: 0.02, thenDragTo: edge.withOffset(CGVector(dx: 220, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        assertShows(ID.lyrics, in: app, "Quick swipes back and forth ended somewhere else")
        tap(ID.toQueue, in: app)
        assertShows(ID.queue, in: app, "The Queue button no longer answers after quick swipes")
        tap(ID.toQueue, in: app)
        assertOnCover(in: app, "The lit Queue button did not bring the cover back")
    }

    @MainActor func testAPullFromTheTopOfTheQueueBringsTheCoverBackAndTheHeaderPutsThePlayerAway() throws {
        let app = openPlayer()
        tap(ID.openQueue, in: app)
        assertShows(ID.queue, in: app, "The Queue button did not bring the queue")
        element(ID.queue, in: app).swipeDown()
        let start = element(ID.queue, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 240)), withVelocity: 600, thenHoldForDuration: 0.4)
        assertOnCover(in: app, "A pull from the top of the queue did not bring the cover back")
        XCTAssertFalse(app.buttons[ID.expand].isHittable, "The pull put the player away instead")

        tap(ID.openQueue, in: app)
        assertShows(ID.queue, in: app, "The queue did not open a second time")
        let header = element(ID.header, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        header.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.expand]), "A drag down on the header no longer puts the player away")
    }

    @MainActor func testTheHandleRaisesEveryControlAndADragPutsThemAwayAgain() throws {
        let app = openPlayer()
        tap(ID.openQueue, in: app)
        let handle = element(ID.handle, in: app)
        XCTAssertTrue(waitUntilHittable(handle), "The controls have no handle under the queue")
        handle.tap()
        XCTAssertTrue(waitUntilHittable(element(ID.volume, in: app)), "The handle did not raise the volume")
        XCTAssertTrue(element(ID.openQueue, in: app).isHittable, "The handle did not raise the action row")

        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: 160)), withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(waitUntilGone(element(ID.volume, in: app)), "A drag down did not put the controls away")
        assertShows(ID.queue, in: app, "The drag on the controls left the queue")

        let low = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        low.press(forDuration: 0.05, thenDragTo: low.withOffset(CGVector(dx: 0, dy: -160)), withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(waitUntilHittable(element(ID.volume, in: app)), "A drag up did not raise the controls")
    }

    @MainActor func testTheControlsLeaveRunningWordsAloneUntilATouch() throws {
        let app = openPlayer()
        tap(ID.openLyrics, in: app)
        assertShows(ID.lyrics, in: app, "The lyrics never came")
        XCTAssertTrue(waitUntilGone(element(ID.toQueue, in: app), timeout: 12), "The controls never left the words the screen")
        XCTAssertTrue(waitUntilHittable(element(ID.headerPlay, in: app)), "The header has no pause while the controls are away")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).tap()
        XCTAssertTrue(waitUntilHittable(element(ID.toQueue, in: app)), "A touch did not bring the controls back")
        assertShows(ID.lyrics, in: app, "The touch that woke the controls did something else too")

        app.buttons["Pause"].firstMatch.tap()
        sleep(6)
        XCTAssertTrue(element(ID.toQueue, in: app).isHittable, "The controls left a paused song")
    }

    @MainActor func testASwipeOnTheHeaderChangesTheSong() throws {
        let app = openPlayer()
        tap(ID.openQueue, in: app)
        let header = element(ID.header, in: app)
        XCTAssertTrue(waitUntilHittable(header))
        let before = header.label
        swipe(ID.header, from: 0.7, by: -180, in: app)
        sleep(1)
        XCTAssertNotEqual(header.label, before, "A swipe on the header did not change the song")
        assertShows(ID.queue, in: app, "The swipe on the header left the queue")
    }

    @MainActor func testTheQueuesRowsKeepTheirOwnSwipes() throws {
        let app = openPlayer()
        tap(ID.openQueue, in: app)
        assertShows(ID.queue, in: app, "The queue never came")
        let row = element(ID.queue, in: app).cells.element(boundBy: 3)
        XCTAssertTrue(waitUntilHittable(row))
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)), withVelocity: 400, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Remove"].firstMatch.waitForExistence(timeout: 4), "A row no longer offers Remove")
        assertShows(ID.queue, in: app, "A swipe on a row turned the page")
    }

    @MainActor func testTheGripCarriesASongPastTheOnesBelowIt() throws {
        let app = openPlayer()
        tap(ID.openQueue, in: app)
        assertShows(ID.queue, in: app, "The queue never came")
        let rows = element(ID.queue, in: app).cells.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.width > 100 }
        let songs = rows.map(\.label)
        XCTAssertGreaterThan(songs.count, 3)
        let lift = rows[0].frame.height * 2
        let grip = rows[0].coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5))
        grip.press(forDuration: 0.2, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: lift)), withVelocity: 200, thenHoldForDuration: 0.4)
        sleep(1)
        let after = element(ID.queue, in: app).cells.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.width > 100 }.map(\.label)
        XCTAssertEqual(Array(after.prefix(3)), [songs[1], songs[2], songs[0]], "The grip did not carry the song two places down: \(songs) became \(after)")
    }

    @MainActor private func openPlayer() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append("--seed-screenshots")
        app.launchEnvironment["FLACCY_ROUTE"] = "now-playing"
        app.launchEnvironment["FLACCY_PLAYING"] = "1"
        app.launch()
        XCTAssertTrue(waitUntilHittable(element(ID.openLyrics, in: app), timeout: 25), "The player never opened")
        sleep(2)
        return app
    }

    @MainActor private func swipe(_ identifier: String, from share: CGFloat, by distance: CGFloat, in app: XCUIApplication) {
        let start = element(identifier, in: app).coordinate(withNormalizedOffset: CGVector(dx: share, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)), withVelocity: 600, thenHoldForDuration: 0.3)
    }

    @MainActor private func assertShows(_ identifier: String, in app: XCUIApplication, _ message: String) {
        let page = element(identifier, in: app)
        XCTAssertTrue(waitUntilHittable(page), message)
        XCTAssertTrue(waitUntilHittable(element(ID.header, in: app)), "\(message): the compact header is missing")
        XCTAssertEqual(page.frame.midX, app.frame.midX, accuracy: 2, "\(message): the page rests off its place")
        let other = element(identifier == ID.lyrics ? ID.queue : ID.lyrics, in: app)
        XCTAssertTrue(waitUntilGone(other), "\(message): the other page stayed")
    }

    @MainActor private func assertOnCover(in app: XCUIApplication, _ message: String) {
        XCTAssertTrue(waitUntilHittable(element(ID.artwork, in: app)), message)
        XCTAssertTrue(waitUntilGone(element(ID.header, in: app)), "\(message): the compact header stayed")
        XCTAssertTrue(waitUntilHittable(element(ID.openLyrics, in: app)), "\(message): the action row did not come back")
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func tap(_ identifier: String, in app: XCUIApplication) {
        let control = element(identifier, in: app)
        XCTAssertTrue(waitUntilHittable(control), "\(identifier) cannot be reached")
        control.tap()
    }

    /// Whether a control stands on the screen. One that is on its way out has no point to be tapped at, and asking it for
    /// one fails the test.
    @MainActor private func isOnScreen(_ element: XCUIElement) -> Bool {
        guard element.exists, let frame = try? element.snapshot().frame, !frame.isEmpty else { return false }
        return UIScreen.main.bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    @MainActor private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 6) -> Bool {
        wait(timeout) { self.isOnScreen(element) && element.isHittable }
    }

    @MainActor private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 6) -> Bool {
        wait(timeout) { !element.exists || !element.isHittable }
    }

    @MainActor private func wait(_ timeout: TimeInterval, until holds: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if holds() { return true }
            usleep(150_000)
        }
        return false
    }
}
