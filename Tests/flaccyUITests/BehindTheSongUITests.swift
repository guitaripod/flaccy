import XCTest

/// Behind the Song in the iPhone player, driven by the gestures a person uses: a swipe up on the cover lifts it away and
/// brings the notes into its place, a short slow swipe falls back while a quick flick carries on, the notes scroll
/// under the finger, a pull down from their top or a tap on the compact header brings the cover back without putting
/// the player away, and the More button opens them from the controls.
final class BehindTheSongUITests: XCTestCase {

    private enum ID {
        static let tabAlbums = "library.tab.albums"
        static let expand = "player.expand"
        static let header = "nowplaying.compactHeader"
        static let artwork = "nowplaying.artwork"
        static let notes = "nowplaying.behindTheSong"
        static let lyrics = "behindTheSong.lyrics"
        static let you = "behindTheSong.you"
        static let more = "nowplaying.more"
        static let collapse = "player.collapse"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testASwipeUpOnTheCoverOpensTheNotesAndTheHeaderBringsTheCoverBack() throws {
        let app = openPlayer()
        assertOnCover(in: app, "The notes showed before they were asked for")

        swipeCover(in: app, by: 170, quick: false)
        assertOnNotes(in: app, "A long swipe up on the cover did not bring the notes")
        XCTAssertTrue(element(ID.you, in: app).exists, "You and This Song is missing for a song with plays")

        element(ID.header, in: app).tap()
        assertOnCover(in: app, "The compact header did not bring the cover back")
    }

    @MainActor func testAShortSlowSwipeFallsBackAndAQuickFlickCarriesOn() throws {
        let app = openPlayer()
        swipeCover(in: app, by: 40, quick: false)
        assertOnCover(in: app, "A short swipe held still did not fall back to the cover")

        swipeCover(in: app, by: 60, quick: true)
        assertOnNotes(in: app, "A short quick flick up did not carry on to the notes")
    }

    @MainActor func testTheNotesScrollExactlyWithTheFinger() throws {
        let app = openPlayer()
        swipeCover(in: app, by: 170, quick: false)
        assertOnNotes(in: app, "The notes never came")

        let lyrics = element(ID.lyrics, in: app)
        let before = lyrics.frame.minY
        let start = element(ID.notes, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)),
                    withVelocity: 300, thenHoldForDuration: 0.6)
        sleep(1)
        let moved = before - lyrics.frame.minY
        XCTAssertEqual(moved, 150, accuracy: 16, "The notes moved \(moved) points under a 150 point drag")
    }

    @MainActor func testAPullDownFromTheTopOfTheNotesBringsTheCoverBackAndKeepsThePlayer() throws {
        let app = openPlayer()
        swipeCover(in: app, by: 170, quick: false)
        assertOnNotes(in: app, "The notes never came")

        let start = element(ID.notes, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 180)),
                    withVelocity: 600, thenHoldForDuration: 0.5)
        sleep(1)
        assertOnCover(in: app, "A pull down from the top of the notes did not bring the cover back")
        XCTAssertFalse(app.buttons[ID.expand].isHittable, "The pull put the player away instead")

        let cover = element(ID.artwork, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        cover.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.expand]), "A pull down on the cover no longer puts the player away")
    }

    /// Swipes up and pulls back as fast as a person tries a new gesture, short and long, quick and held, some pulls
    /// heading back up before letting go: whatever the moves were doing when the next began, the notes always end
    /// settled and answer the header, a pull and a swipe again.
    @MainActor func testRapidBackAndForthNeverLeavesTheNotesStuck() throws {
        let app = openPlayer()
        let frame = element(ID.artwork, in: app).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let cover = origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.75))
        let top = origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.3))
        for round in 0..<6 {
            cover.press(forDuration: 0.02, thenDragTo: cover.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .fast, thenHoldForDuration: 0)
            switch round % 3 {
            case 0:
                top.press(forDuration: 0.02, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 160)), withVelocity: .fast, thenHoldForDuration: 0)
            case 1:
                top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 40)), withVelocity: 300, thenHoldForDuration: 0.3)
            default:
                let down = top.withOffset(CGVector(dx: 0, dy: 140))
                top.press(forDuration: 0.05, thenDragTo: down, withVelocity: 900, thenHoldForDuration: 0)
                down.press(forDuration: 0.02, thenDragTo: top.withOffset(CGVector(dx: 0, dy: -60)), withVelocity: .fast, thenHoldForDuration: 0)
            }
        }
        sleep(2)
        if element(ID.header, in: app).isHittable { tap(element(ID.header, in: app), "compact header", in: app) }
        assertOnCover(in: app, "After a burst of swipes and pulls the header could not bring the cover back")
        swipeCover(in: app, by: 170, quick: false)
        assertOnNotes(in: app, "After a burst of swipes and pulls the cover no longer opens the notes")
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 180)), withVelocity: 600, thenHoldForDuration: 0.5)
        assertOnCover(in: app, "After a burst of swipes and pulls a pull from the notes' top no longer brings the cover back")
    }

    /// The grabber puts the player away over the notes, and the player opens again on notes that still answer.
    @MainActor func testTheNotesStillAnswerAfterTheGrabberPutsThePlayerAway() throws {
        let app = openPlayer()
        swipeCover(in: app, by: 170, quick: false)
        assertOnNotes(in: app, "The notes never came")
        tap(element(ID.collapse, in: app), "grabber", in: app)
        XCTAssertTrue(waitUntilHittable(app.buttons[ID.expand]), "The grabber did not put the player away")
        tap(app.buttons[ID.expand], "mini player", in: app)
        assertOnNotes(in: app, "The player opened again somewhere other than the notes")
        tap(element(ID.header, in: app), "compact header", in: app)
        assertOnCover(in: app, "After the player opened again the header could not bring the cover back")
    }

    @MainActor func testTheMoreButtonOpensBehindTheSong() throws {
        let app = openPlayer()
        let more = app.buttons[ID.more]
        XCTAssertTrue(waitUntilHittable(more), "The More button is missing beside the heart")
        more.tap()
        let item = app.buttons["Behind the Song"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The More menu does not offer Behind the Song")
        item.tap()
        assertOnNotes(in: app, "The menu item did not bring the notes")
    }

    /// A swipe up that starts low on the cover and travels `distance` points; a quick one lets go at speed, a slow
    /// one holds still before letting go.
    @MainActor private func swipeCover(in app: XCUIApplication, by distance: CGFloat, quick: Bool) {
        let start = element(ID.artwork, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = start.withOffset(CGVector(dx: 0, dy: -distance))
        if quick {
            start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        } else {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 400, thenHoldForDuration: 0.5)
        }
        sleep(1)
    }

    /// The notes are settled in the middle of the player: the compact header in the cover's place and the first card
    /// under it.
    @MainActor private func assertOnNotes(in app: XCUIApplication, _ message: String) {
        let header = element(ID.header, in: app)
        XCTAssertTrue(waitUntilHittable(header), message)
        let lyrics = element(ID.lyrics, in: app)
        XCTAssertTrue(waitUntilHittable(lyrics), "\(message): the lyrics card cannot be reached")
        let gap = lyrics.frame.minY - header.frame.maxY
        XCTAssertTrue((0...64).contains(gap), "\(message): the first card rests \(gap) points under the header")
    }

    /// The cover is back in place with no compact header and no notes.
    @MainActor private func assertOnCover(in app: XCUIApplication, _ message: String) {
        XCTAssertTrue(waitUntilHittable(element(ID.artwork, in: app)), message)
        XCTAssertTrue(waitUntilGone(element(ID.header, in: app)), "\(message): the compact header stayed")
        XCTAssertTrue(waitUntilGone(element(ID.lyrics, in: app)), "\(message): the notes stayed")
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

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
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
