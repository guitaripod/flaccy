import FlaccyResonance
import UIKit
import XCTest
@testable import flaccy

/// What lies on the player's water, and how it gets there and back: how a view is seen to have changed, and that it is in
/// front whenever something moves it.
nonisolated final class PlayerWaterTests: XCTestCase {

    @MainActor private func makeWater() async throws -> ResonanceWaterView {
        guard let water = await ResonanceWaterView.make() else { throw XCTSkip("no Metal here") }
        water.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        return water
    }

    @MainActor private func makeRow() -> (row: UIView, label: UILabel) {
        let row = UIView(frame: CGRect(x: 20, y: 400, width: 200, height: 40)), label = UILabel(frame: CGRect(x: 0, y: 0, width: 160, height: 40))
        label.text = "Harbor"
        row.addSubview(label)
        return (row, label)
    }

    @MainActor func testAPictureHoldsUntilSomethingOfTheViewChanges() async throws {
        let water = try await makeWater(), (row, label) = makeRow()
        water.addSubview(row)
        let first = WaterLook(of: WaterPiece(subject: row), on: water)
        XCTAssertEqual(WaterLook(of: WaterPiece(subject: row), on: water), first)
        let changes: [(String, () -> Void, () -> Void)] = [
            ("its words", { label.text = "Ferry" }, { label.text = "Harbor" }),
            ("their colour", { label.textColor = .systemPink }, { label.textColor = .label }),
            ("their font", { label.font = .boldSystemFont(ofSize: 30) }, { label.font = .systemFont(ofSize: 17) }),
            ("their strength", { label.alpha = 0.5 }, { label.alpha = 1 }),
            ("a part gone", { label.isHidden = true }, { label.isHidden = false }),
            ("their place in it", { label.frame.origin.x = 8 }, { label.frame.origin.x = 0 }),
        ]
        label.textColor = .label
        label.font = .systemFont(ofSize: 17)
        let settled = WaterLook(of: WaterPiece(subject: row), on: water)
        for (name, change, back) in changes {
            change()
            XCTAssertNotEqual(WaterLook(of: WaterPiece(subject: row), on: water), settled, name)
            back()
            XCTAssertEqual(WaterLook(of: WaterPiece(subject: row), on: water), settled, name)
        }
        XCTAssertNotEqual(WaterLook(of: WaterPiece(subject: row, without: [label]), on: water), settled)
    }

    /// The controls step down and come to rest looking as they did: their pictures are laid there and not drawn again.
    @MainActor func testAViewThatOnlyStandsSomewhereElseKeepsItsPicture() async throws {
        let water = try await makeWater(), (row, label) = makeRow()
        water.addSubview(row)
        let scale = water.screenScale, before = WaterLook(of: WaterPiece(subject: row), on: water)
        row.frame.origin = CGPoint(x: 26, y: 397)
        let way = try XCTUnwrap(before.way(to: WaterLook(of: WaterPiece(subject: row), on: water)))
        XCTAssertEqual(way.across, Int(6 * scale))
        XCTAssertEqual(way.down, Int(-3 * scale))
        row.frame.origin = CGPoint(x: 20 + 0.5 / scale, y: 400)
        XCTAssertNil(before.way(to: WaterLook(of: WaterPiece(subject: row), on: water)), "half a pixel away it looks different")
        row.frame.origin = CGPoint(x: 26, y: 397)
        label.text = "Ferry"
        XCTAssertNil(before.way(to: WaterLook(of: WaterPiece(subject: row), on: water)))
    }

    @MainActor func testOnlyWhatMovesAViewCountsAsMoving() async throws {
        let water = try await makeWater(), (row, label) = makeRow()
        water.addSubview(row)
        let hold = CABasicAnimation(keyPath: "zPosition"), slide = CABasicAnimation(keyPath: "position.x")
        for animation in [hold, slide] { animation.duration = 60 }
        row.layer.add(hold, forKey: WaterLook.holding)
        XCTAssertFalse(WaterLook(of: WaterPiece(subject: row), on: water).isMoving)
        label.layer.add(slide, forKey: "slide")
        XCTAssertTrue(WaterLook(of: WaterPiece(subject: row), on: water).isMoving)
        row.layer.add(slide, forKey: "slide")
        [row.layer, label.layer].forEach { $0.stopMoving() }
        XCTAssertEqual(row.layer.animationKeys(), [WaterLook.holding], "what holds the views in their place stays")
        XCTAssertFalse(WaterLook(of: WaterPiece(subject: row), on: water).isMoving)
    }

    @MainActor func testNothingIsDoneBeforeAllHasLainStill() async throws {
        var settled = 0
        let stillness = Stillness {
            settled += 1
            return nil
        }
        stillness.stir(for: 0.2)
        try await Task.sleep(for: .seconds(0.15))
        stillness.stir()
        XCTAssertEqual(settled, 0)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(settled, 1)
    }

    /// The water takes the views' place once they lie still, and they are in front again as soon as a finger lands.
    @MainActor func testTheViewsGoUnderTheWaterAndComeBackUnderAFinger() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), page = UIViewController(), water = try await makeWater(), (row, _) = makeRow()
        window.rootViewController = page
        window.isHidden = false
        page.view.addSubview(water)
        page.view.addSubview(row)
        water.lay(ResonanceLayout(size: SIMD2(300, 600), cover: ResonanceArea(centre: SIMD2(150, 160), half: SIMD2(120, 120))), over: 0)
        water.show(cover: nil, colours: [SIMD3(0.4, 0.2, 0.1)], over: 0)
        water.setOutOfSight(false)
        let part = WaterPart(.controls, host: row) { water } contents: { WaterPart.Contents(pieces: [WaterPiece(subject: row)]) }
        var isSunk = false
        part.onSink = { isSunk = $0 }
        part.stir()
        try await waitUntil { part.isLent }
        XCTAssertEqual(row.layer.zPosition, -1)
        part.makeWay()
        XCTAssertEqual(part.wait, 0, "the water has not taken them yet, so they are still in front")
        try await waitUntil { isSunk }
        part.hold(.finger)
        XCTAssertFalse(part.isLent)
        XCTAssertEqual(row.layer.zPosition, 0)
        part.stir()
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertFalse(part.isLent, "a finger is still on it")
        part.release(.finger)
        try await waitUntil { isSunk }
        part.makeWay()
        XCTAssertFalse(part.isLent)
        XCTAssertFalse(isSunk)
        XCTAssertGreaterThan(part.wait, 0, "what moves it now waits for the water to let go")
        XCTAssertLessThan(part.wait, 0.15)
        water.setOutOfSight(true)
        window.isHidden = true
    }

    /// Nobody sees the water under a closed player, and its frames are the largest thing the app holds.
    @MainActor func testTheWaterGivesItsFramesBackOnceNobodyHasLookedForAWhile() async throws {
        let water = try await makeWater()
        var isEmpty = false
        water.onEmpty = { isEmpty = true }
        XCTAssertTrue(water.subviews.isEmpty)
        water.setOutOfSight(false)
        XCTAssertEqual(water.subviews.count, 1)
        water.setOutOfSight(true)
        XCTAssertEqual(water.subviews.count, 1, "somebody may come right back")
        try await waitUntil(seconds: 6) { water.subviews.isEmpty }
        XCTAssertTrue(isEmpty)
        water.setOutOfSight(false)
        XCTAssertEqual(water.subviews.count, 1)
    }

    @MainActor func testNoEffectIsWornUntilSomebodyChoosesOne() {
        let key = "player.effect"
        let before = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: PlayerEffectSetting.didChange, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { changes += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        XCTAssertNil(PlayerEffectSetting.current)
        PlayerEffectSetting.choose(nil)
        XCTAssertEqual(changes, 0)
        PlayerEffectSetting.choose(.water)
        PlayerEffectSetting.choose(.water)
        XCTAssertEqual(PlayerEffectSetting.current, .water)
        XCTAssertEqual(changes, 1)
        PlayerEffectSetting.choose(nil)
        XCTAssertNil(PlayerEffectSetting.current)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(PlayerEffectSetting.makeChoices().count, PlayerEffect.allCases.count + 1)
    }

    @MainActor func testALongTitleSaysHowItRunsAndAShortOneDoesNot() {
        let title = MarqueeLabel(frame: CGRect(x: 0, y: 0, width: 120, height: 30))
        title.text = "The Night Ferry to the Outer Harbour and Back Again"
        title.layoutIfNeeded()
        XCTAssertEqual(title.run?.distance ?? 0, title.runner.intrinsicContentSize.width + 48, accuracy: 0.01)
        title.text = "Ferry"
        title.layoutIfNeeded()
        XCTAssertNil(title.run)
    }

    @MainActor func testTheScrubbersLineHasItsEdgesOnWholePixels() {
        let scrubber = ScrubberView(frame: CGRect(x: 0, y: 0, width: 311, height: 44))
        scrubber.setProgress(currentTime: 30, duration: 120)
        for isString in [false, true] {
            scrubber.isString = isString
            let edges = [scrubber.lineFrame.minY, scrubber.lineFrame.maxY].map { $0 * scrubber.traitCollection.displayScale }
            for edge in edges { XCTAssertEqual(edge, edge.rounded(), accuracy: 0.001) }
        }
        XCTAssertEqual(scrubber.lineFrame.height, ResonanceLine.width)
    }

    @MainActor private func waitUntil(seconds: Double = 5, _ isSo: () -> Bool) async throws {
        let end = CACurrentMediaTime() + seconds
        while !isSo(), CACurrentMediaTime() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isSo(), "waited \(seconds) s for it")
    }
}
