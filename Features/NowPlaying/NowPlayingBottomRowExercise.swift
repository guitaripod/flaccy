#if DEBUG && os(iOS)
import FlaccyCore
import MidgarCore
import UIKit

/// Proves every control in the player's bottom stack wins the hit test at its own
/// centre, as a touch does: the action row (whose capsules carry a long-press
/// editor and a glass background above the buttons), the transport, the volume
/// bar, the equalizer capsule and the scrubber. A control that loses
/// names the view that took the touch instead. The whole check runs twice: as
/// the player opens, and again after the phone has been turned on its side and
/// back, where the row used to be left outside the safe area and below the home
/// indicator. It also drives a scrub through playing, paused, unknown duration,
/// late duration resolution and a track change mid-scrub, verifying every seek
/// reaches the engine. Launch with `--exercise-bottom-row` or `--exercise-scrub`
/// (on a device `FLACCY_ARGS`) and read the app log for
/// `BOTTOM ROW EXERCISE PASSED` and `SCRUB EXERCISE PASSED`.
@MainActor
enum NowPlayingBottomRowExercise {

    static let launchArgument = "--exercise-bottom-row"
    static let scrubLaunchArgument = "--exercise-scrub"

    private static var failures = 0
    private static var scrubFailures = 0

    static func runIfRequested(player: PlayerContainerViewController) {
        guard requested() else { return }
        Task { await run(player: player) }
    }

    private static func requested() -> Bool {
        let arguments = DebugLaunch.arguments
        return arguments.contains(launchArgument) || arguments.contains(scrubLaunchArgument)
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
        reportScrubberHit(in: player, pass: "portrait")
        await runScrubBehaviors(player: player)

        await turn(to: .landscapeRight, in: player, pass: "on its side")
        reportRow(in: player, pass: "on its side")
        reportScrubberHit(in: player, pass: "on its side")
        await turn(to: .portrait, in: player, pass: "back upright")
        reportRow(in: player, pass: "back upright")
        reportScrubberHit(in: player, pass: "back upright")

        finish()
    }

    private static func runScrubBehaviors(player: PlayerContainerViewController) async {
        let npc = player.debugNowPlayingController
        let scrubber = npc.scrubber
        let wasPlaying = AudioPlayer.shared.isPlaying
        let loaded = await prepareQueue()
        reportScrub("a playable queue is loaded", loaded)
        guard loaded else { return }

        let durationReady = await waitUntil(seconds: 5) { scrubber.duration > 0 }
        reportScrub("the scrubber receives a duration", durationReady)
        guard durationReady else { return }

        if !AudioPlayer.shared.isPlaying {
            AudioPlayer.shared.togglePlayPause()
        }
        let playing = await waitUntil(seconds: 3) { AudioPlayer.shared.isPlaying }
        reportScrub("playback is running for the playing scrub", playing)

        let playingRequests = npc.debugScrubSeekRequests
        let playingCompletions = npc.debugScrubSeekCompletions
        await MainActor.run {
            scrubber.exerciseBeginScrub(atFraction: 0.25)
            scrubber.exerciseMoveScrub(toFraction: 0.6)
            scrubber.exerciseEndScrub()
        }
        let playingCompleted = await waitUntil(seconds: 2) {
            npc.debugScrubSeekCompletions > playingCompletions
        }
        reportScrub(
            "scrub while playing requests and completes a seek",
            playingCompleted && npc.debugScrubSeekRequests > playingRequests && !scrubber.isScrubbing
        )

        if AudioPlayer.shared.isPlaying {
            AudioPlayer.shared.togglePlayPause()
        }
        let paused = await waitUntil(seconds: 3) { !AudioPlayer.shared.isPlaying }
        reportScrub("playback pauses for the paused scrub", paused)

        let pausedCompletions = npc.debugScrubSeekCompletions
        await MainActor.run {
            scrubber.exerciseBeginScrub(atFraction: 0.2)
            scrubber.exerciseMoveScrub(toFraction: 0.4)
            scrubber.exerciseEndScrub()
        }
        let pausedCompleted = await waitUntil(seconds: 2) {
            npc.debugScrubSeekCompletions > pausedCompletions
        }
        reportScrub(
            "scrub while paused requests and completes a seek",
            pausedCompleted && !scrubber.isScrubbing
        )

        let zeroState = await MainActor.run { () -> (consistent: Bool, activated: Bool, requested: Bool, completions: Int) in
            let realDuration = max(scrubber.duration, AudioPlayer.shared.duration)
            let requestsBefore = npc.debugScrubSeekRequests
            let completionsBefore = npc.debugScrubSeekCompletions
            scrubber.setProgress(currentTime: 0, duration: 0)
            scrubber.exerciseBeginScrub(atFraction: 0.5)
            scrubber.exerciseMoveScrub(toFraction: 0.7)
            let latched = scrubber.isScrubbing
            scrubber.exerciseEndScrub()
            let released = !scrubber.isScrubbing
            let consistent = latched && released && scrubber.duration == 0
                && npc.debugScrubSeekRequests == requestsBefore && !npc.isSeeking
            scrubber.setProgress(currentTime: 0, duration: realDuration)
            scrubber.exerciseBeginScrub(atFraction: 0.5)
            scrubber.exerciseMoveScrub(toFraction: 0.7)
            scrubber.setProgress(currentTime: 0, duration: realDuration)
            let active = scrubber.duration > 0 && scrubber.isScrubbing
            let requestsBeforeEnd = npc.debugScrubSeekRequests
            scrubber.exerciseMoveScrub(toFraction: 0.3)
            scrubber.exerciseEndScrub()
            let requested = npc.debugScrubSeekRequests > requestsBeforeEnd && !scrubber.isScrubbing
            scrubber.setProgress(currentTime: AudioPlayer.shared.currentTime, duration: realDuration)
            return (consistent, active && requested, requested, completionsBefore)
        }
        let lateCompleted = await waitUntil(seconds: 2) {
            npc.debugScrubSeekCompletions > zeroState.completions
        }
        reportScrub("zero duration scrub stays consistent and does not seek", zeroState.consistent)
        reportScrub(
            "scrub latched before duration resolves activates when duration arrives",
            zeroState.activated && lateCompleted
        )

        await prepareQueueForChange()
        let oldTrack = AudioPlayer.shared.currentTrack
        let began = await MainActor.run { () -> Bool in
            scrubber.exerciseBeginScrub(atFraction: 0.35)
            scrubber.exerciseMoveScrub(toFraction: 0.7)
            let scrubbing = scrubber.isScrubbing
            AudioPlayer.shared.nextTrack()
            return scrubbing
        }
        let aborted = await waitUntil(seconds: 3) {
            !scrubber.isScrubbing && !npc.isSeeking && AudioPlayer.shared.currentTrack != oldTrack
        }
        reportScrub("a track change mid-scrub aborts the scrub and clears seeking", began && aborted)
        reportScrub("scrub state is released after the exercise", !scrubber.isScrubbing && !npc.isSeeking)

        if !wasPlaying, AudioPlayer.shared.isPlaying {
            AudioPlayer.shared.togglePlayPause()
        }
    }

    private static func prepareQueue() async -> Bool {
        let player = AudioPlayer.shared
        if player.queue.count >= 2, player.currentTrack != nil { return true }
        let playable = Library.shared.allTracks.filter { $0.duration > 0 }
        let chosen = playable.count >= 2 ? Array(playable.prefix(2)) : Array(Library.shared.allTracks.prefix(2))
        guard !chosen.isEmpty else { return false }
        player.play(chosen, startingAt: 0)
        return await waitUntil(seconds: 5) { player.currentTrack != nil }
    }

    private static func prepareQueueForChange() async {
        let player = AudioPlayer.shared
        if player.queue.count >= 2 { return }
        if let next = Library.shared.allTracks.first(where: { $0.fileURL != player.currentTrack?.fileURL }) {
            player.insertNext(next)
        }
    }

    private static func reportScrubberHit(in player: PlayerContainerViewController, pass: String) {
        let npc = player.debugNowPlayingController
        let scrubber = npc.scrubber
        guard let window = npc.view.window else {
            reportScrub("scrubber hit test \(pass) has a window", false)
            return
        }
        let centre = scrubber.convert(CGPoint(x: scrubber.bounds.midX, y: scrubber.bounds.midY), to: window)
        let hit = window.hitTest(centre, with: nil)
        let reached = hit === scrubber || (hit.map { isDescendant($0, of: scrubber) } ?? false)
        let heightKept = scrubber.bounds.height >= 43.5
        MidgarLog.info(
            "Scrub exercise: scrubber \(pass) frame \(scrubber.convert(scrubber.bounds, to: npc.view)) "
                + "height \(scrubber.bounds.height) duration \(scrubber.duration) centre \(centre) hit \(hitPath(hit, stoppingAt: scrubber))",
            category: .ui
        )
        reportScrub("scrubber takes the touch at its centre \(pass)", reached)
        reportScrub("scrubber keeps its 44pt height \(pass)", heightKept)
    }

    private static func hitPath(_ hit: UIView?, stoppingAt root: UIView) -> String {
        guard let hit else { return "nil" }
        var parts: [String] = []
        var current: UIView? = hit
        while let view = current, view !== root.superview, parts.count < 12 {
            parts.append(String(describing: type(of: view)))
            current = view.superview
        }
        return parts.joined(separator: " < ")
    }

    private static func isDescendant(_ view: UIView, of ancestor: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.superview
        }
        return false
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

    private static func reportScrub(_ name: String, _ passed: Bool) {
        if passed {
            MidgarLog.info("Scrub exercise: \(name)", category: .ui)
        } else {
            scrubFailures += 1
            MidgarLog.error("Scrub exercise: FAILED \(name)", category: .ui)
        }
    }

    private static func finish() {
        if failures == 0 {
            MidgarLog.info("BOTTOM ROW EXERCISE PASSED", category: .ui)
        } else {
            MidgarLog.error("BOTTOM ROW EXERCISE FAILED (\(failures))", category: .ui)
        }
        if scrubFailures == 0 {
            MidgarLog.info("SCRUB EXERCISE PASSED", category: .ui)
        } else {
            MidgarLog.error("SCRUB EXERCISE FAILED (\(scrubFailures))", category: .ui)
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
        let extras = [volume.bar, equalizerCapsule, scrubber].compactMap { $0 }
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
        if target === scrubber { return "scrubber" }
        if target === volume.bar { return "volume" }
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
