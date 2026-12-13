import XCTest

/// Walks the build TestFlight installs, not the one Xcode builds: it asks TestFlight for the newest Flaccy, then
/// drives that app by bundle id through the 2.3.0 paths (Get Info on a song and an album, start and stop times,
/// Genres, a new smart playlist, Sound Check, Signal Path, Recap and Year in Music), saving a screenshot and the
/// element tree at every stop, and puts back every detail it edits. It only runs when `FLACCY_TESTFLIGHT_RUN` is set
/// in the .xctestrun. The runner installs the development app first and the walk then installs TestFlight's over it;
/// `FLACCY_SKIP_INSTALL` walks whatever the runner installed (a development build with fixes not yet on TestFlight),
/// `FLACCY_INSTALL_ONLY` only puts the TestFlight build back, and `FLACCY_TFRUN_ORIGINAL_YEAR` names the year to
/// restore on the first song when an interrupted walk left its own year there.
final class TestFlightRunThroughUITests: XCTestCase {

    @MainActor private var flaccy: XCUIApplication { XCUIApplication(bundleIdentifier: "com.midgarcorp.flaccy") }
    @MainActor private var testFlight: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.TestFlight") }
    @MainActor private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    private var findings: [String] = []
    private var step = 0

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard ProcessInfo.processInfo.environment["FLACCY_TESTFLIGHT_RUN"] != nil else {
            throw XCTSkip("Runs only from the TestFlight run-through xctestrun")
        }
    }

    @MainActor func testTheTestFlightBuildThroughEveryNewPath() throws {
        installFromTestFlight()
        if ProcessInfo.processInfo.environment["FLACCY_INSTALL_ONLY"] != nil { return }
        XCUIDevice.shared.orientation = .portrait
        flaccy.launch()
        clearOverlays()
        capture("home")
        songGetInfo()
        albumGetInfo()
        genres()
        smartPlaylist()
        settings()
        recap()
        let report = findings.isEmpty ? "no findings" : findings.joined(separator: "\n")
        add(XCTAttachment(string: report).named("findings", keep: true))
        XCTAssertTrue(findings.isEmpty, report)
    }

    @MainActor private func installFromTestFlight() {
        if ProcessInfo.processInfo.environment["FLACCY_SKIP_INSTALL"] != nil { return }
        testFlight.launch()
        let row = testFlight.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Flaccy'")).firstMatch
        guard row.waitForExistence(timeout: 30) else { return note("TestFlight shows no Flaccy row") }
        capture("testflight list", app: testFlight)
        row.tap()
        capture("testflight flaccy", app: testFlight)
        let install = firstButton(in: testFlight, labeled: ["INSTALL", "Install", "UPDATE", "Update"], timeout: 10)
        if let install {
            install.tap()
            if let confirm = firstButton(in: testFlight, labeled: ["Install", "Continue"], timeout: 5) { confirm.tap() }
            if let confirm = firstButton(in: springboard, labeled: ["Install"], timeout: 3) { confirm.tap() }
        }
        let open = firstButton(in: testFlight, labeled: ["OPEN", "Open"], timeout: 600)
        capture("testflight installed", app: testFlight)
        if open == nil { note("TestFlight never offered Open") }
    }

    @MainActor private func songGetInfo() {
        openLibrary(segment: "Songs")
        capture("songs")
        guard openGetInfo(on: flaccy.collectionViews.cells.firstMatch) else { return note("Get Info did not open from a song") }
        capture("get info song")
        let cell = flaccy.staticTexts[value(of: "trackInfo.title")].firstMatch
        let originalTrack = value(of: "trackInfo.track")
        let originalYear = ProcessInfo.processInfo.environment["FLACCY_TFRUN_ORIGINAL_YEAR"] ?? value(of: "trackInfo.year")
        replace("trackInfo.track", with: "42")
        replace("trackInfo.year", with: "1999")
        replace("trackInfo.start", with: "0:12")
        replace("trackInfo.stop", with: "0:36")
        capture("get info song edited")
        tap(flaccy.buttons["trackInfo.save"], "Save")
        guard openGetInfo(on: cell) else { return note("Get Info did not reopen") }
        capture("get info song reopened")
        if value(of: "trackInfo.track") != "42" { note("The track number did not stick: \(value(of: "trackInfo.track"))") }
        if value(of: "trackInfo.year") != "1999" { note("The year did not stick: \(value(of: "trackInfo.year"))") }
        if value(of: "trackInfo.start") != "0:12" { note("Start did not stick: \(value(of: "trackInfo.start"))") }
        if value(of: "trackInfo.stop") != "0:36" { note("Stop did not stick: \(value(of: "trackInfo.stop"))") }
        revertSongTags()
        guard openGetInfo(on: cell) else { return note("Get Info did not open after the revert") }
        capture("get info song after revert")
        if value(of: "trackInfo.track") != originalTrack { note("Revert left track \(value(of: "trackInfo.track")), not \(originalTrack)") }
        replace("trackInfo.year", with: originalYear)
        replace("trackInfo.start", with: "")
        replace("trackInfo.stop", with: "")
        capture("get info song restoring")
        tap(flaccy.buttons["trackInfo.save"], "Save after restoring")
        guard openGetInfo(on: cell) else { return note("Get Info did not open after restoring") }
        capture("get info song restored")
        if value(of: "trackInfo.year") != originalYear { note("The year came back as \(value(of: "trackInfo.year")), not \(originalYear)") }
        if !value(of: "trackInfo.start").isEmpty { note("Clearing left a start: \(value(of: "trackInfo.start"))") }
        if !value(of: "trackInfo.stop").isEmpty { note("Clearing left a stop: \(value(of: "trackInfo.stop"))") }
        dismissSheet()
    }

    /// Undoes the song's tag edits with the Revert row, which only appears while a tag (not the album's year or the
    /// song's start and stop) is set by hand, and closes the sheet once it is confirmed.
    @MainActor private func revertSongTags() {
        let revert = flaccy.cells["trackInfo.revert"]
        scrollTo(revert, in: flaccy.tables["trackInfo.table"])
        guard revert.exists && revert.isHittable else {
            note("Get Info offers no Revert after a tag edit")
            return dismissSheet()
        }
        revert.tap()
        capture("get info revert asked")
        confirmDestructive()
        if !flaccy.tables["trackInfo.table"].waitForNonExistence(timeout: 6) { note("Revert did not close the sheet") }
    }

    @MainActor private func albumGetInfo() {
        openLibrary(segment: "Albums")
        capture("albums")
        let album = flaccy.collectionViews.cells.firstMatch
        guard openGetInfo(on: album) else { return note("Get Info did not open from an album") }
        capture("get info album")
        dismissSheet()
    }

    @MainActor private func genres() {
        openLibrary(segment: "Genres")
        capture("genres")
        let genre = flaccy.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'library.genre.'")).firstMatch
        guard genre.waitForExistence(timeout: 5) else { return note("Genres shows no genre") }
        genre.tap()
        if !flaccy.otherElements["genre.page"].waitForExistence(timeout: 5)
            && !flaccy.buttons["genre.play"].waitForExistence(timeout: 2) {
            note("A genre did not open its page")
        }
        capture("genre page")
        goBack()
    }

    @MainActor private func smartPlaylist() {
        openLibrary(segment: "Playlists")
        capture("playlists")
        tap(flaccy.buttons["library.addPlaylist"], "Add playlist")
        let item = flaccy.buttons["New Smart Playlist…"].firstMatch
        guard item.waitForExistence(timeout: 5) else { return note("The add menu has no New Smart Playlist") }
        item.tap()
        let name = flaccy.textFields["smartPlaylist.name"].firstMatch
        guard name.waitForExistence(timeout: 5) else { return note("The smart playlist editor did not open") }
        capture("smart editor")
        name.tap()
        name.typeText("TF Run Through")
        let ruleText = flaccy.textFields["smartPlaylist.rule1.text"].firstMatch
        if ruleText.waitForExistence(timeout: 3) {
            ruleText.tap()
            ruleText.typeText("a")
        } else {
            note("The smart playlist's first rule has no text field")
        }
        capture("smart editor filled")
        tap(flaccy.buttons["smartPlaylist.save"].firstMatch, "Create")
        let play = flaccy.buttons["smartPlaylist.play"].firstMatch
        if !play.waitForExistence(timeout: 8) { note("Creating a smart playlist did not open it") }
        let size = flaccy.staticTexts["smartPlaylist.size"].firstMatch
        let opened = Date()
        while size.label.trimmingCharacters(in: .whitespaces).isEmpty && Date().timeIntervalSince(opened) < 5 {
            usleep(200_000)
        }
        if size.label.trimmingCharacters(in: .whitespaces).isEmpty { note("The new smart playlist showed no songs within 5 s") }
        capture("smart playlist")
        let more = flaccy.buttons["smartPlaylist.more"].firstMatch
        if more.waitForExistence(timeout: 3) {
            more.tap()
            let delete = flaccy.buttons["Delete Smart Playlist…"].firstMatch
            if delete.waitForExistence(timeout: 3) {
                delete.tap()
                capture("smart delete asked")
                confirmDestructive()
            } else {
                note("The smart playlist menu has no Delete")
            }
        }
        capture("playlists after delete")
        if flaccy.staticTexts["TF Run Through"].exists { note("The test smart playlist is still listed") }
    }

    @MainActor private func settings() {
        openTab("Home")
        tap(flaccy.buttons["home.settings"].firstMatch, "Settings")
        let table = flaccy.tables["settings.table"].firstMatch
        guard table.waitForExistence(timeout: 5) else { return note("Settings did not open") }
        capture("settings")
        let soundPage = flaccy.cells.staticTexts["Sound"].firstMatch
        if soundPage.waitForExistence(timeout: 3) { soundPage.tap() } else { note("Settings has no Sound page") }
        let page = flaccy.tables.firstMatch
        let soundCheck = flaccy.cells["settings.row.soundCheck"].firstMatch
        scrollTo(soundCheck, in: page)
        capture("settings sound")
        let toggle = flaccy.switches["settings.soundCheck.switch"].firstMatch
        if toggle.exists {
            let before = toggle.value as? String
            toggle.tap()
            capture("sound check toggled")
            if (toggle.value as? String) == before { note("Sound Check did not toggle") }
            toggle.tap()
            if (toggle.value as? String) != before {
                toggle.tap()
                if (toggle.value as? String) != before { note("Sound Check did not go back to \(before ?? "its setting")") }
            }
        } else if soundCheck.exists {
            soundCheck.tap()
            capture("sound check page")
            goBack()
        } else {
            note("Settings has no Sound Check row")
        }
        let signal = flaccy.descendants(matching: .any)["settings.signalPath"].firstMatch
        scrollTo(signal, in: page)
        capture("signal path")
        if !signal.exists { note("The Sound page shows no Signal Path") }
        goBack()
        dismissSheet()
    }

    @MainActor private func recap() {
        openTab("Recap")
        sleep(3)
        capture("recap")
        let year = flaccy.navigationBars.buttons["Year in Music"].firstMatch
        guard year.waitForExistence(timeout: 5) else { return note("Recap has no Year in Music button") }
        year.tap()
        sleep(3)
        capture("year in music 1")
        let pages = flaccy.pageIndicators.firstMatch
        var seen: Set<String> = [pages.value as? String ?? ""]
        for page in 2...6 {
            flaccy.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.45)).tap()
            sleep(2)
            capture("year in music \(page)")
            seen.insert(pages.value as? String ?? "")
        }
        if seen.count < 6 { note("Tapping the right edge of Year in Music reached \(seen.count) of 6 cards") }
        tap(flaccy.buttons["yearInMusic.close"].firstMatch, "Close Year in Music")
    }

    @MainActor private func openLibrary(segment: String) {
        openTab("Library")
        let control = flaccy.segmentedControls.buttons[segment].firstMatch
        if control.waitForExistence(timeout: 5) { control.tap() } else { note("Library has no \(segment) segment") }
        sleep(1)
    }

    @MainActor private func openTab(_ name: String) {
        dismissSheet()
        let tab = flaccy.tabBars.buttons[name].firstMatch
        if tab.waitForExistence(timeout: 5) {
            tab.tap()
            tab.tap()
        } else {
            note("No \(name) tab")
        }
    }

    @MainActor private func openGetInfo(on element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 5) else { return false }
        element.press(forDuration: 1.2)
        let item = flaccy.buttons["Get Info"].firstMatch
        guard item.waitForExistence(timeout: 4) else {
            capture("context menu without get info")
            flaccy.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
            return false
        }
        item.tap()
        return flaccy.tables["trackInfo.table"].waitForExistence(timeout: 6)
    }

    @MainActor private func value(of identifier: String) -> String {
        let field = flaccy.textFields[identifier].firstMatch
        scrollTo(field, in: flaccy.tables["trackInfo.table"])
        guard field.exists else { return "<missing>" }
        let text = field.value as? String ?? ""
        return text == field.placeholderValue ? "" : text
    }

    @MainActor private func replace(_ identifier: String, with text: String) {
        let field = flaccy.textFields[identifier].firstMatch
        scrollTo(field, in: flaccy.tables["trackInfo.table"])
        guard field.exists && field.isHittable else { return note("Get Info has no reachable \(identifier)") }
        field.tap()
        let clear = field.buttons["Clear text"].firstMatch
        if clear.waitForExistence(timeout: 1) { clear.tap() }
        if !text.isEmpty { field.typeText(text) }
    }

    /// Swipes `container` toward `element` until it can be tapped, up when it sits below the visible area and down
    /// when above, so a field the sheet has scrolled past is found again.
    @MainActor private func scrollTo(_ element: XCUIElement, in container: XCUIElement) {
        var tries = 0
        while container.exists && tries < 10 && !(element.exists && element.isHittable) {
            if element.exists && element.frame.midY < container.frame.midY {
                container.swipeDown(velocity: .slow)
            } else {
                container.swipeUp(velocity: .slow)
            }
            tries += 1
        }
    }

    @MainActor private func confirmDestructive() {
        let sheet = flaccy.sheets.firstMatch
        if sheet.waitForExistence(timeout: 3) {
            let buttons = sheet.buttons.allElementsBoundByIndex.filter { $0.label != "Cancel" }
            buttons.first?.tap()
            return
        }
        let alert = flaccy.alerts.firstMatch
        if alert.waitForExistence(timeout: 2) {
            alert.buttons.allElementsBoundByIndex.last?.tap()
        }
    }

    @MainActor private func dismissSheet() {
        for label in ["Cancel", "Done", "Close"] {
            let button = flaccy.navigationBars.buttons[label].firstMatch
            if button.exists && button.isHittable {
                button.tap()
                if flaccy.sheets.firstMatch.waitForExistence(timeout: 2) {
                    flaccy.sheets.buttons.allElementsBoundByIndex.first { $0.label != "Keep Editing" }?.tap()
                }
                return
            }
        }
    }

    @MainActor private func goBack() {
        let back = flaccy.navigationBars.buttons.element(boundBy: 0)
        if back.exists && back.isHittable { back.tap() }
    }

    @MainActor private func clearOverlays() {
        sleep(3)
        for identifier in ["showcase.continue", "welcome.notNow", "library.runwayBanner.dismiss"] {
            let button = flaccy.buttons[identifier].firstMatch
            if button.exists && button.isHittable { button.tap() }
        }
        for label in ["Not Now", "Allow", "OK", "Continue"] {
            let alertButton = springboard.alerts.buttons[label].firstMatch
            if alertButton.exists { alertButton.tap() }
        }
    }

    @MainActor private func tap(_ element: XCUIElement, _ name: String) {
        if element.waitForExistence(timeout: 5) && element.isHittable {
            element.tap()
        } else {
            note("\(name) was not there to tap")
        }
    }

    @MainActor private func firstButton(in app: XCUIApplication, labeled labels: [String], timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for label in labels {
                for candidate in [app.buttons[label].firstMatch, app.staticTexts[label].firstMatch]
                where candidate.exists && candidate.isHittable {
                    return candidate
                }
            }
            usleep(500_000)
        } while Date() < deadline
        return nil
    }

    @MainActor private func capture(_ name: String, app: XCUIApplication? = nil) {
        step += 1
        let label = String(format: "%02d %@", step, name)
        add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()).named(label, keep: true))
        add(XCTAttachment(string: (app ?? flaccy).debugDescription).named("\(label) tree", keep: true))
    }

    private func note(_ finding: String) {
        findings.append(finding)
    }
}

private extension XCTAttachment {

    func named(_ name: String, keep: Bool) -> XCTAttachment {
        self.name = name
        if keep { lifetime = .keepAlways }
        return self
    }
}
