import XCTest

/// Presses every button of the watch app on whichever case the simulator is, and checks what each one did.
/// The music, the phone and the devices are invented; nothing here needs a paired phone.
@MainActor
final class WatchButtonsUITests: XCTestCase {

    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testPlayerControls() {
        launch("--shot-play", "Machine", "--shot-shuffle", "--hold-volume")
        assertShows("Slow Machine")
        press("Pause", expecting: "Play")
        press("Play", expecting: "Pause")
        press("Next")
        assertShows("Ghost Harbor")
        press("Previous")
        assertShows("Slow Machine")

        assertCycles("Shuffle", through: ["On", "Off"])
        assertCycles("Repeat", through: ["All", "One", "Off"])

        let volume = app.otherElements["Volume"]
        let before = volume.value as? String
        XCUIDevice.shared.rotateDigitalCrown(delta: -0.3)
        let turned = expectation(for: NSPredicate(format: "value != %@", before ?? ""), evaluatedWith: volume)
        XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 8), .completed, "The crown did not reach the volume")
    }

    func testScrubberMovesThePlayhead() {
        launch("--shot-play", "Machine", "--shot-shuffle")
        press("Pause", expecting: "Play")
        assertScrubs()
    }

    func testQueue() {
        launch("--shot-play", "Machine", "--shot-shuffle")
        press("Up Next")
        let second = row("Slow Descent")
        reveal(second)
        second.tap()
        assertShows("Slow Descent")
        press("Up Next")
        let clear = app.buttons["Clear Up Next"]
        reveal(clear)
        clear.tap()
        XCTAssertTrue(app.staticTexts["Nothing Up Next"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        assertShows("Slow Descent")
    }

    func testAlbumPage() {
        launch("--shot-album", "Parallax", "--shot-shuffle")
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Play"].isHittable, "Play is not in sight before scrolling")
        XCTAssertTrue(app.buttons["Shuffle"].isHittable, "Shuffle is not in sight before scrolling")
        press("Play", expecting: "Pause")
        assertShows("Cirrus")
        goBack()
        press("Shuffle", expecting: "Pause")
        goBack()
        press("Play", expecting: "Pause")
        assertShows("Cirrus")
        XCTAssertEqual(app.buttons["Shuffle"].value as? String, "Off", "Play left Shuffle on")
        goBack()
        for button in ["Play Next", "Add to Queue"] {
            reveal(app.buttons[button])
            app.buttons[button].tap()
        }
        reveal(app.buttons["Remove from Watch"])
        app.buttons["Remove from Watch"].tap()
        XCTAssertTrue(app.staticTexts["Remove “Parallax Hours”?"].waitForExistence(timeout: 10))
    }

    func testRemovingAnAlbum() {
        launch("--shot-album", "Lantern", "--shot-shuffle", "--reseed")
        let remove = app.buttons["Remove from Watch"]
        reveal(remove)
        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove “Lantern Year”?"].waitForExistence(timeout: 10))
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Remove from Watch'")).allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(confirm, app.debugDescription)
        confirm?.tap()
        XCTAssertTrue(row("Shuffle All").waitForExistence(timeout: 10), "Removing did not lead back to the library\n\(app.debugDescription)")
    }

    func testLibraryRows() {
        launch("--shot-page-library", "--shot-shuffle", "--sample-phone")
        press("Shuffle All", expecting: "Pause")
        goBack()
        open("Artists")
        open("Ashgrove")
        open("Lantern Year", expecting: app.buttons["Play"])
        goBack(3)
        open("Genres")
        open("Folk", expecting: app.buttons["Lantern Year"])
        goBack(2)
        open("Playlists")
        open("Night Drive Home", expecting: app.buttons["Play"])
        press("Play", expecting: "Pause")
        goBack(3)
        press("Now Playing", expecting: "Pause")
    }

    func testContinueAndScrubbingARestoredSong() {
        launch("--shot-play", "Machine", "--shot-seek", "74", "--shot-shuffle")
        press("Pause", expecting: "Play")
        launch()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Shuffle All"].isHittable)
        press("Resume", expecting: "Pause")
        press("Pause", expecting: "Play")

        launch("--shot-page-library")
        press("Now Playing", expecting: "Play")
        assertScrubs()
        press("Play", expecting: "Pause")
    }

    func testShuffleAll() {
        launch("--shot-shuffle")
        press("Shuffle All", expecting: "Pause")
    }

    func testDevices() {
        launch("--shot-devices", "--shot-has-devices")
        open("MacBook Pro", expecting: app.buttons["Pause"])
        press("Pause", expecting: "Play")
        press("Play", expecting: "Pause")
        assertScrubs()
        app.buttons["Play On…"].tap()
        let studio = app.buttons["Studio"]
        XCTAssertTrue(studio.waitForExistence(timeout: 10))
        studio.tap()
        XCTAssertTrue(app.buttons["Studio"].waitForExistence(timeout: 10), "Moving the music did not lead back to the devices")
    }

    func testDiscover() {
        launch("--shot-discover", "--sample-phone", "--shot-shuffle")
        let add = app.buttons["Add to Wantlist"]
        reveal(add)
        add.tap()
        XCTAssertTrue(app.buttons["Remove from Wantlist"].waitForExistence(timeout: 10))
        app.buttons["Remove from Wantlist"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        let trending = row("Halogen")
        reveal(trending)
        trending.tap()
        reveal(add)
    }

    func testStorageAndTheFirstLibraryCard() {
        launch("--shot-storage", "--shot-shuffle")
        let remove = app.buttons["Remove All Music"]
        reveal(remove)
        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove all music?"].waitForExistence(timeout: 10))

        app.launchArguments = ["-watch.debutShown", "NO", "--shot-page-library", "--shot-shuffle"]
        app.launch()
        let done = app.buttons["Take me to my music"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        done.tap()
        XCTAssertTrue(row("Shuffle All").waitForExistence(timeout: 10))
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-watch.debutShown", "YES"] + arguments
        app.launch()
    }

    private func press(_ name: String, expecting next: String? = nil, line: UInt = #line) {
        let button = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ", ")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "No button \(name)\n\(app.debugDescription)", line: line)
        XCTAssertTrue(button.isHittable, "\(name) cannot be pressed", line: line)
        button.tap()
        guard let next else { return }
        XCTAssertTrue(app.buttons[next].firstMatch.waitForExistence(timeout: 10), "\(name) did not lead to \(next)", line: line)
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func open(_ title: String, expecting element: XCUIElement? = nil, line: UInt = #line) {
        let row = row(title)
        reveal(row, line: line)
        row.tap()
        guard let element else { return }
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(title) did not open", line: line)
    }

    /// Turns the crown a little at a time, back by less when it went past, until `element` can be pressed. A row that is
    /// not even laid out is looked for downwards first, then back up. A turn of less than half a row snaps back, so a turn
    /// that moved nothing is made longer.
    private func reveal(_ element: XCUIElement, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 3)
        var turn = 0.25
        var last: Place?
        var lastTop: CGFloat?
        var unseen = 0
        for _ in 0..<24 {
            var next = place(of: element)
            if !element.exists {
                unseen += 1
                next = unseen > 7 ? .above : .below
            }
            guard let next else { return }
            let top = element.exists ? element.frame.minY : nil
            if let last, last != next { turn = max(0.06, turn * 0.6) } else if top != nil, top == lastTop { turn *= 1.5 }
            last = next
            lastTop = top
            XCUIDevice.shared.rotateDigitalCrown(delta: next == .below ? turn : -turn, velocity: 2)
        }
        XCTFail("\(element) is not on this screen\n\(app.debugDescription)", line: line)
    }

    private enum Place { case above, below }

    /// Which way `element` lies, or nothing once it stands clear of the title and of the foot of the glass.
    private func place(of element: XCUIElement) -> Place? {
        guard element.exists else { return .below }
        let middle = element.frame.midY / app.frame.height
        if middle < 0.3 { return .above }
        return middle > 0.92 || !element.isHittable ? .below : nil
    }

    private func goBack(_ times: Int = 1) {
        for _ in 0..<times {
            app.navigationBars.buttons.firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    private func assertShows(_ title: String, line: UInt = #line) {
        let words = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 15), "\(title) is not on screen", line: line)
    }

    private func assertCycles(_ name: String, through values: [String], line: UInt = #line) {
        let button = app.buttons[name]
        for value in values {
            button.tap()
            let settled = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: button)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 8), .completed, "\(name) did not turn to \(value)", line: line)
        }
    }

    private func assertScrubs(line: UInt = #line) {
        let scrubber = app.otherElements["Playback position"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 10), line: line)
        let before = scrubber.value as? String
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        let moved = expectation(for: NSPredicate(format: "value != %@ AND value BEGINSWITH '3:'", before ?? ""), evaluatedWith: scrubber)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 8), .completed, "The playhead stayed at \(before ?? "nothing")", line: line)
    }
}
