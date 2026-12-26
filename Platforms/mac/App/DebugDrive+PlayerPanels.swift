#if DEBUG
import AppKit
import MidgarCore

extension DebugDrive {

    /// The player as `--shot-player <state>` photographs it: `cover`, `lyrics`, `queue`, `both`, `notes`, `all`, or
    /// `rest`, the lyrics once the controls have left the screen to them. `--deep` plays from the middle of an album,
    /// `--untimed` words nobody timed, `--swap` puts the panels on each other's side.
    static func drivePlayer(_ state: String, window: NSWindow?) async -> String {
        NowPlayingLayout.lyricsShown = ["lyrics", "both", "all", "rest"].contains(state)
        NowPlayingLayout.queueShown = ["queue", "both", "all"].contains(state)
        NowPlayingLayout.notesShown = ["notes", "all"].contains(state)
        NowPlayingLayout.swapSides = CommandLine.arguments.contains("--swap")
        if CommandLine.arguments.contains("--deep") {
            startDeepPlayback()
        } else {
            let untimed = CommandLine.arguments.contains("--untimed")
            startHeroPlayback(of: untimed ? ScreenshotSeeder.untimedTrack : ScreenshotSeeder.heroTrack, at: 46)
        }
        try? await Task.sleep(for: .seconds(2))
        NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
        try? await Task.sleep(for: .seconds(state == "rest" ? 7 : 2))
        if state != "rest", let player: NowPlayingViewController = findController(in: window?.contentViewController) {
            player.wakeChrome()
            try? await Task.sleep(for: .milliseconds(600))
        }
        return "flaccy-shot-player-\(state)"
    }

    /// Opens and closes the player's panels over the demo library, one after the other and together, and times the main
    /// thread through each: how long the press itself held it, and the longest it went without coming back to its run
    /// loop until the move was over. Then it swipes them. Launch with `--exercise-player-panels`; logs a line a move and
    /// `PLAYER PANELS PASSED` when no press took longer than 16 ms, nothing after it longer than 34 ms and every swipe did
    /// what it should.
    static func exercisePlayerPanels(window: NSWindow?) async {
        NowPlayingLayout.lyricsShown = false
        NowPlayingLayout.queueShown = false
        NowPlayingLayout.notesShown = false
        try? await Task.sleep(for: .seconds(4))
        startHeroPlayback(at: 46)
        try? await Task.sleep(for: .seconds(2))
        NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
        try? await Task.sleep(for: .seconds(2))
        guard let player: NowPlayingViewController = findController(in: window?.contentViewController) else {
            MidgarLog.error("PLAYER PANELS FAILED: the player did not open", category: .performance)
            return
        }
        let walk: [NowPlayingViewController.Panel] = [.lyrics, .queue, .lyrics, .lyrics, .queue, .lyrics, .queue, .queue]
        let watch = RunLoopWatch()
        var presses: [Double] = [], gaps: [Double] = []
        for round in 0..<3 {
            for panel in walk {
                watch.begin()
                let pressed = CACurrentMediaTime()
                player.togglePanel(panel)
                let press = (CACurrentMediaTime() - pressed) * 1_000
                try? await Task.sleep(for: .milliseconds(700))
                let gap = watch.end() * 1_000
                presses.append(press)
                gaps.append(gap)
                MidgarLog.info(String(format: "Player panels round \(round) \(panel): press %.1f ms, longest gap %.1f ms", press, gap), category: .performance)
            }
        }
        let missed = await swipePlayer(player)
        let worst = (press: presses.max() ?? 0, gap: gaps.max() ?? 0)
        let passed = worst.press <= 16 && worst.gap <= 34 && missed.isEmpty
        MidgarLog.info(
            String(
                format: "PLAYER PANELS \(passed ? "PASSED" : "FAILED"): press worst %.1f ms median %.1f ms, gap worst %.1f ms median %.1f ms, swipes \(missed.isEmpty ? "right" : "wrong at " + missed.joined(separator: ", "))",
                worst.press, presses.sorted()[presses.count / 2], worst.gap, gaps.sorted()[gaps.count / 2]
            ),
            category: .performance
        )
    }

    /// Two fingers over the player, as the trackpad would send them: each open panel off by its own side, a short pull
    /// that lets go again, a scroll down a list, and the next song over the cover. Names every one that did not do that.
    private static func swipePlayer(_ player: NowPlayingViewController) async -> [String] {
        var missed: [String] = []
        for panel in [NowPlayingViewController.Panel.lyrics, .queue] {
            player.setPanel(panel, open: true)
            try? await Task.sleep(for: .milliseconds(700))
            let column = player.column(of: panel)
            let out: CGFloat = player.stage.isLeading(column) == (player.stage.userInterfaceLayoutDirection == .leftToRight) ? -1 : 1
            await swipe(player, over: column, by: CGVector(dx: 0, dy: -200))
            if !player.isOpen(panel) { missed.append("\(panel) scrolled") }
            await swipe(player, over: column, by: CGVector(dx: out * 30, dy: 0), rests: true)
            if !player.isOpen(panel) { missed.append("\(panel) pulled a little") }
            await swipe(player, over: column, by: CGVector(dx: out * 260, dy: 0))
            if player.isOpen(panel) { missed.append("\(panel) swiped off") }
        }
        let song = AudioPlayer.shared.currentTrack?.fileURL
        await swipe(player, over: player.stage.parts.cover, by: CGVector(dx: -260, dy: 0))
        if AudioPlayer.shared.currentTrack?.fileURL == song { missed.append("next song") }
        return missed
    }

    private static func swipe(_ player: NowPlayingViewController, over part: NSView, by way: CGVector, rests: Bool = false) async {
        let steps = 20
        let place = part.convert(NSPoint(x: part.bounds.midX, y: part.bounds.midY), to: nil)
        for step in 0...steps + 1 {
            let phase: CGScrollPhase = step == 0 ? .began : step > steps ? .ended : .changed
            let share = phase == .changed ? 1 / CGFloat(steps) : 0
            if let event = scroll(at: place, by: CGVector(dx: way.dx * share, dy: way.dy * share), phase: phase) {
                _ = player.stageSwiped(event)
            }
            try? await Task.sleep(for: .milliseconds(rests && step == steps ? 200 : 8))
        }
        try? await Task.sleep(for: .milliseconds(700))
    }

    /// A trackpad event no window has claimed gives its place on the screen, so the place in the window is handed over as one.
    private static func scroll(at place: NSPoint, by way: CGVector, phase: CGScrollPhase) -> NSEvent? {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
            wheel1: Int32(way.dy.rounded()), wheel2: Int32(way.dx.rounded()), wheel3: 0
        ) else { return nil }
        event.location = CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.height ?? 0) - place.y)
        event.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        return NSEvent(cgEvent: event)
    }
}

/// The longest the main run loop went between two turns, which is the longest nothing could be drawn or answered. A
/// timer, because a display link stops for an app that is not in front.
@MainActor
private final class RunLoopWatch {

    private var timer: Timer?
    private var last: CFTimeInterval = 0
    private var longest: CFTimeInterval = 0

    func begin() {
        last = CACurrentMediaTime()
        longest = 0
        let timer = Timer(timeInterval: 1.0 / 250, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.turn() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() -> CFTimeInterval {
        turn()
        timer?.invalidate()
        timer = nil
        return longest
    }

    private func turn() {
        let now = CACurrentMediaTime()
        longest = max(longest, now - last)
        last = now
    }
}
#endif
