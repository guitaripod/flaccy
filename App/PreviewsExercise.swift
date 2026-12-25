#if DEBUG && os(iOS)
import FlaccyCore
import MediaPlayer
import MidgarCore
import UIKit

/// Plays today's album as previews and works them from everywhere a person may be: the card stays up on every tab and on a
/// page above one, the lock screen shows the song, and pause, going on, the next one and stop all do what they say.
///
/// Launch with `--exercise-previews` (on a device `FLACCY_ARGS=--exercise-previews`). `FLACCY_PREVIEW_STEP` holds each step
/// for that many seconds for a capture. It logs `PREVIEWS EXERCISE PASSED`.
@MainActor
enum PreviewsExercise {

    static let launchArgument = "--exercise-previews"
    private static var failures: [String] = []
    private static let step = ProcessInfo.processInfo.environment["FLACCY_PREVIEW_STEP"].flatMap(Double.init) ?? 0.8

    static func runIfRequested(window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(window, tabs, player) }
    }

    private static func run(_ window: UIWindow, _ tabs: AppTabBarController, _ player: PlayerContainerViewController) async {
        try? await Task.sleep(for: .seconds(3))
        let queued = AudioPlayer.local.currentTrack?.fileURL
        tabs.show(.discover)
        DiscoverStore.shared.open()
        await DiscoverStore.shared.settle()
        await until { tabs.discover.demoCanHearToday }
        tabs.discover.demoHearToday()
        await until { PreviewPlayer.shared.progress > 0 }
        await stand("playing on Discover")
        check(isCardUp(in: window), "the card is up on Discover")
        check(!AudioPlayer.local.isPlaying, "the queue is silent")
        check(shownBySystem == PreviewPlayer.shared.current?.title, "the lock screen names the song")
        for (place, name) in [(AppTabBarController.Destination.home, "Home"), (.library, "Library"), (.recap, "Recap"), (.search, "Search")] {
            tabs.show(place)
            await stand("playing on \(name)")
            check(isCardUp(in: window) && PreviewPlayer.shared.isPlaying, "the card is up on \(name)")
        }
        await workTheCard(in: window)
        player.expand()
        await stand("under the player")
        player.collapse()
        await stand("the player down again")
        check(isCardUp(in: window), "the card is up after the player went down")
        press("preview.stop", in: window)
        await stand("stopped")
        check(PreviewPlayer.shared.current == nil && !isCardUp(in: window), "stop takes the clip and its card away")
        check(AudioPlayer.local.currentTrack?.fileURL == queued, "the queue is where it was")
        check(shownBySystem == AudioPlayer.local.currentTrack?.title, "the lock screen names the queue's song again")
        MidgarLog.info(failures.isEmpty ? "PREVIEWS EXERCISE PASSED" : "PREVIEWS EXERCISE FAILED: \(failures.joined(separator: "; "))", category: .general)
    }

    private static func workTheCard(in window: UIWindow) async {
        press("preview.pause", in: window)
        await stand("paused")
        check(!PreviewPlayer.shared.isPlaying && isCardUp(in: window), "pause keeps the card")
        let paused = PreviewPlayer.shared.currentTime
        press("preview.pause", in: window)
        await until { PreviewPlayer.shared.currentTime > paused }
        check(PreviewPlayer.shared.isPlaying && PreviewPlayer.shared.currentTime > paused, "it goes on where it was")
        let first = PreviewPlayer.shared.currentKey
        press("preview.next", in: window)
        await until { PreviewPlayer.shared.progress > 0 }
        await stand("the next song")
        check(PreviewPlayer.shared.currentKey != first && PreviewPlayer.shared.isPlaying, "next plays another song")
        check(shownBySystem == PreviewPlayer.shared.current?.title, "the lock screen names the next song")
    }

    private static var shownBySystem: String? {
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String
    }

    private static func isCardUp(in window: UIWindow) -> Bool {
        guard let card = view("preview.card", under: window), !card.isHidden, card.alpha > 0.9 else { return false }
        return window.bounds.contains(card.convert(card.bounds, to: window))
    }

    /// Presses a button of the card where a finger would, so one that lies under something else fails.
    private static func press(_ identifier: String, in window: UIWindow) {
        guard let button = view(identifier, under: window) as? UIButton else { return check(false, "\(identifier) is there") }
        let middle = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
        check(window.hitTest(middle, with: nil)?.isDescendant(of: button) == true, "\(identifier) can be reached")
        button.sendActions(for: .touchUpInside)
    }

    private static func view(_ identifier: String, under view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        return view.subviews.lazy.compactMap { Self.view(identifier, under: $0) }.first
    }

    private static func check(_ holds: Bool, _ what: String) {
        MidgarLog.info("Previews: \(holds ? "PASS" : "FAIL") \(what)", category: .general)
        if !holds { failures.append(what) }
    }

    private static func stand(_ name: String) async {
        MidgarLog.info("Previews: at \(name)", category: .general)
        try? await Task.sleep(for: .seconds(max(step, 0.8)))
    }

    private static func until(_ holds: () -> Bool) async {
        for _ in 0..<100 where !holds() { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
#endif
