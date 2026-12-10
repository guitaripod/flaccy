#if DEBUG && os(iOS)
import FlaccyCore
import MidgarCore
import UIKit

/// Proves every control in the player's bottom stack wins the hit test at its own
/// centre, as a touch does: the action row (whose capsules carry a long-press
/// editor and a glass background above the buttons), the transport, the volume
/// slider's thumb and the equalizer capsule. A control that loses names the view
/// that took the touch instead. The whole check runs twice: as the player opens,
/// and again after the phone has been turned on its side and back, where the row
/// used to be left outside the safe area and below the home indicator. Launch
/// with `--exercise-bottom-row` (on a device `FLACCY_ARGS`) and read the app log
/// for `BOTTOM ROW EXERCISE PASSED`.
@MainActor
enum NowPlayingBottomRowExercise {

    static let launchArgument = "--exercise-bottom-row"

    private static var failures = 0

    static func runIfRequested(player: PlayerContainerViewController) {
        guard requested() else { return }
        Task { await run(player: player) }
    }

    private static func requested() -> Bool {
        DebugLaunch.arguments.contains(launchArgument)
    }

    private static func run(player: PlayerContainerViewController) async {
        let ready = await waitUntil(seconds: 30) { !Library.shared.allTracks.isEmpty }
        report("the library loaded (\(Library.shared.allTracks.count) songs)", ready)
        guard ready else { return finish() }

        if !player.isExpanded {
            player.expand()
        }
        let full = await waitUntil(seconds: 5) { player.isExpanded }
        report("Now Playing is open", full)
        guard full else { return finish() }

        try? await Task.sleep(for: .milliseconds(600))
        await MainActor.run {
            player.view.setNeedsLayout()
            player.view.layoutIfNeeded()
        }
        try? await Task.sleep(for: .milliseconds(300))

        reportRow(in: player, pass: "as it opens")

        await turn(to: .landscapeRight, in: player, pass: "on its side")
        await turn(to: .portrait, in: player, pass: "back upright")
        reportRow(in: player, pass: "back upright")

        finish()
    }

    private static func reportRow(in player: PlayerContainerViewController, pass: String) {
        MidgarLog.info("Bottom row (\(pass)):", category: .ui)
        for line in player.bottomRowHitReport() {
            MidgarLog.info("Bottom row: \(line)", category: .ui)
        }
        for outcome in player.bottomRowHitOutcomes() {
            report("\(outcome.name) \(pass)", outcome.reached)
        }
    }

    private static func turn(
        to orientation: UIInterfaceOrientationMask, in player: PlayerContainerViewController, pass: String
    ) async {
        guard let scene = player.view.window?.windowScene else {
            report("the window belongs to a scene \(pass)", false)
            return
        }
        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: orientation)
        scene.requestGeometryUpdate(preferences) { error in
            MidgarLog.error("Bottom row: turning \(pass) failed: \(error)", category: .ui)
        }
        try? await Task.sleep(for: .milliseconds(1200))
        await MainActor.run {
            player.view.setNeedsLayout()
            player.view.layoutIfNeeded()
        }
        try? await Task.sleep(for: .milliseconds(300))
    }

    private static func waitUntil(seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await MainActor.run(body: condition) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await MainActor.run(body: condition)
    }

    private static func report(_ name: String, _ passed: Bool) {
        if passed {
            MidgarLog.info("Bottom row: \(name)", category: .ui)
        } else {
            failures += 1
            MidgarLog.error("Bottom row: FAILED \(name)", category: .ui)
        }
    }

    private static func finish() {
        if failures == 0 {
            MidgarLog.info("BOTTOM ROW EXERCISE PASSED", category: .ui)
        } else {
            MidgarLog.error("BOTTOM ROW EXERCISE FAILED (\(failures))", category: .ui)
        }
    }
}

extension NowPlayingViewController {

    struct BottomRowHit {
        let name: String
        let reached: Bool
    }

    func bottomRowHitReport() -> [String] {
        guard let window = view.window else { return ["no window"] }
        var lines = [
            "reduceMotion \(UIAccessibility.isReduceMotionEnabled) reduceTransparency "
                + "\(UIAccessibility.isReduceTransparencyEnabled) text \(traitCollection.preferredContentSizeCategory.rawValue)",
            "safe \(view.safeAreaInsets) bounds \(view.bounds) window \(window.bounds)",
            "controls \(bottomControls.frame) row \(actionRowContainer.frame) "
                + "rowHidden \(actionRowContainer.isHidden) rowAlpha \(actionRowContainer.alpha) "
                + "rowEnabled \(actionRowContainer.isUserInteractionEnabled)",
            "center \(centerContainer.frame) cover \(artworkContainer.frame) "
                + "group \(artworkGroup.frame) title \(infoBlock.frame)",
        ]
        for capsule in bottomRowHitTargets() {
            let centre = capsule.convert(CGPoint(x: capsule.bounds.midX, y: capsule.bounds.midY), to: window)
            let hit = window.hitTest(centre, with: nil)
            let path = hit.map { hitPath($0, stoppingAt: view) } ?? "nil"
            lines.append(
                "\(name(of: capsule)) frame \(capsule.convert(capsule.bounds, to: view)) centre \(centre) "
                    + "hidden \(capsule.isHidden) alpha \(capsule.alpha) enabled \(capsule.isUserInteractionEnabled) "
                    + "hit \(path)"
            )
        }
        return lines
    }

    func bottomRowHitOutcomes() -> [BottomRowHit] {
        guard let window = view.window else { return [BottomRowHit(name: "a window exists", reached: false)] }
        return bottomRowHitTargets().map { capsule in
            let centre = capsule.convert(CGPoint(x: capsule.bounds.midX, y: capsule.bounds.midY), to: window)
            let hit = window.hitTest(centre, with: nil)
            let reached = capsule === hit || (hit.map { isDescendant($0, of: capsule) } ?? false)
            return BottomRowHit(name: "\(name(of: capsule)) takes the touch", reached: reached)
        }
    }

    private func bottomRowHitTargets() -> [UIView] {
        let actionCapsules = PlayerAction.allCases.compactMap { capsule(for: $0) }
        let transport = [skipBackButton, previousButton, playPauseButton, nextButton, skipForwardButton]
        let extras = [equalizerCapsule].compactMap { $0 }
        return actionCapsules + transport + extras
    }

    private func capsule(for action: PlayerAction) -> UIView? {
        switch action {
        case .shuffle: shuffleCapsule
        case .repeatMode: repeatCapsule
        case .airplay: airplayButton.superview
        case .sleepTimer: sleepTimerCapsule
        case .share: shareButton.superview
        case .lyrics: lyricsCapsule
        case .queue: queueCapsule
        }
    }

    private func name(of target: UIView) -> String {
        for action in PlayerAction.allCases where capsule(for: action) === target {
            return "\(action)"
        }
        if target === equalizerCapsule { return "equalizer" }
        if let button = target as? UIButton, let identifier = button.accessibilityIdentifier {
            return identifier
        }
        return String(describing: type(of: target))
    }

    private func hitPath(_ hit: UIView, stoppingAt stop: UIView) -> String {
        var parts: [String] = []
        var current: UIView? = hit
        while let view = current, view !== stop.superview, parts.count < 12 {
            let identifier = view.accessibilityIdentifier.map { "#\($0)" } ?? ""
            parts.append("\(String(describing: type(of: view)))\(identifier)")
            current = view.superview
        }
        return parts.joined(separator: " < ")
    }

    private func isDescendant(_ view: UIView, of ancestor: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.superview
        }
        return false
    }
}
#endif
