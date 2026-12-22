import XCTest

/// A song by two artists on an album filed under the first of them leads from the iPhone player to that album and to
/// its artist, from the menu and from its title.
final class SongToAlbumUITests: XCTestCase {

    private enum ID {
        static let tabAlbums = "library.tab.albums"
        static let expand = "player.expand"
        static let more = "nowplaying.more"
        static let title = "nowplaying.title"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testTheMenuAndTheTitleOfASongByTwoArtistsOpenItsAlbumAndItsArtist() throws {
        let app = openPlayer()

        choose("Go to Album", in: app)
        assertOnAlbum(in: app, "Go to Album did not open the album")

        expandPlayer(in: app)
        choose("Go to Artist", in: app)
        XCTAssertTrue(app.buttons[ID.expand].waitForExistence(timeout: 10), "Go to Artist did not put the player away")
        XCTAssertTrue(app.staticTexts["Meridian Wolde & Marisol Vane"].firstMatch.waitForExistence(timeout: 10), "Go to Artist did not open the artist")
        XCTAssertTrue(app.staticTexts["Parallax Hours"].firstMatch.waitForExistence(timeout: 10), "The artist's page is missing the album the song is on")

        expandPlayer(in: app)
        app.descendants(matching: .any)[ID.title].firstMatch.tap()
        assertOnAlbum(in: app, "A tap on the song's title did not open the album")
    }

    @MainActor private func choose(_ item: String, in app: XCUIApplication) {
        let more = app.buttons[ID.more]
        XCTAssertTrue(more.waitForExistence(timeout: 10), "The More button is missing")
        more.tap()
        let action = app.buttons[item].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "The menu does not offer \(item)")
        action.tap()
        sleep(2)
    }

    /// The player is away and the page under it lists the album's songs.
    @MainActor private func assertOnAlbum(in app: XCUIApplication, _ message: String) {
        XCTAssertTrue(app.buttons[ID.expand].waitForExistence(timeout: 10), "\(message): the player stayed open")
        XCTAssertTrue(app.staticTexts["Parallax Hours"].firstMatch.waitForExistence(timeout: 10), message)
        XCTAssertTrue(app.staticTexts["Slow Machine"].firstMatch.waitForExistence(timeout: 10), "\(message): its songs are missing")
        XCTAssertFalse(app.buttons[ID.tabAlbums].isHittable, "\(message): the Library shows instead")
    }

    @MainActor private func openPlayer() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--seed-screenshots", "--seed-collaboration"]
        app.launch()
        tap(app.tabBars.buttons.element(boundBy: 1), "Library tab")
        tap(app.buttons[ID.tabAlbums], "Albums segment")
        let album = app.staticTexts["Parallax Hours"].firstMatch
        for _ in 0..<8 where !(album.exists && album.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        tap(album, "album Parallax Hours")
        tap(app.staticTexts["Slow Machine"].firstMatch, "track Slow Machine")
        app.tabBars.buttons.element(boundBy: 0).tap()
        sleep(2)
        expandPlayer(in: app)
        return app
    }

    @MainActor private func expandPlayer(in app: XCUIApplication) {
        tap(app.buttons[ID.expand], "mini player")
        sleep(2)
    }

    @MainActor private func tap(_ element: XCUIElement, _ name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(name) never appeared")
        element.tap()
        sleep(1)
    }
}
