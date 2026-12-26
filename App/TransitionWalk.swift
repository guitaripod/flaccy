#if DEBUG && os(iOS)
import FlaccyCore
import MidgarCore
import MidgarUI
import UIKit

/// Moves through the app the way a finger does, animated, and counts the frames of every move: tab to tab, a cover to
/// its album and back, an artist and back, the player up, its lyrics and queue, and down, Settings up and away, and a long
/// throw through Albums and Songs. `PerfWalkExercise` times screens at rest; this one times getting between them, so a
/// change to a transition is measured against itself on the same device and library.
///
/// Launch with `--exercise-transition-walk` (on a device `FLACCY_ARGS=--exercise-transition-walk`). `FLACCY_WALK_ROUNDS`
/// repeats it, since the first round also pays for first use. Each move logs one `TransitionWalk` line; the walk ends with
/// the CPU the app spends playing with the player docked and open, and `TRANSITION WALK PASSED`.
@MainActor
enum TransitionWalkExercise {

    static let launchArgument = "--exercise-transition-walk"

    static func runIfRequested(tabs: AppTabBarController, player: PlayerContainerViewController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(tabs: tabs, player: player) }
    }

    private static func run(tabs: AppTabBarController, player: PlayerContainerViewController) async {
        await waitForSettledLibrary()
        MidgarFrameWatch.shared.stop()
        MidgarFrameWatch.shared.start()
        MidgarLog.info("TransitionWalk: \(Library.shared.albums.count) albums, \(Library.shared.allTracks.count) tracks, \(UIScreen.main.maximumFramesPerSecond) Hz", category: .general)
        let rounds = ProcessInfo.processInfo.environment["FLACCY_WALK_ROUNDS"].flatMap(Int.init) ?? 2
        for round in 1...max(rounds, 1) {
            await walkTabs(tabs, round: round)
            await walkPages(tabs, round: round)
            await walkPlayer(player, round: round)
            await walkSettings(tabs, round: round)
            await throwLists(tabs, round: round)
        }
        await measurePlayback(player)
        MidgarLog.info("TRANSITION WALK PASSED", category: .general)
        MidgarFrameWatch.shared.stop()
    }

    private static func walkTabs(_ tabs: AppTabBarController, round: Int) async {
        for destination in [AppTabBarController.Destination.home, .library, .discover, .recap, .search, .library, .home] {
            await move("tab \(destination.rawValue)", round: round) { tabs.show(destination) }
        }
    }

    private static func walkPages(_ tabs: AppTabBarController, round: Int) async {
        let navigation = tabs.libraryNavigation
        tabs.show(.library)
        tabs.library.select(segment: .albums)
        await pause(0.8)
        for index in 0..<3 {
            await move("album \(index) open", round: round) { tap(tabs.library.collectionView, visible: index) }
            await move("album \(index) back", round: round) { navigation.popViewController(animated: true) }
        }
        tabs.library.select(segment: .artists)
        await pause(0.8)
        await move("artist open", round: round) { tap(tabs.library.collectionView, visible: 1) }
        await move("artist back", round: round) { navigation.popViewController(animated: true) }
        tabs.library.select(segment: .albums)
        await pause(0.4)
    }

    private static func walkPlayer(_ player: PlayerContainerViewController, round: Int) async {
        if AudioPlayer.shared.currentTrack == nil, let album = longestAlbum {
            AudioPlayer.shared.play(album.tracks, startingAt: 0)
            await pause(1)
        }
        if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
        await pause(0.5)
        await move("player open", round: round) { player.expand() }
        await move("player lyrics", round: round) { player.toggleCenterState(.lyrics) }
        await move("player queue", round: round) { player.toggleCenterState(.queue) }
        await move("player cover", round: round) { player.toggleCenterState(.queue) }
        await move("player close", round: round) { player.collapse() }
    }

    private static func walkSettings(_ tabs: AppTabBarController, round: Int) async {
        await move("settings open", round: round) {
            tabs.present(SettingsViewController.makePresented(library: tabs.library), animated: true)
        }
        await move("settings close", round: round) { tabs.dismiss(animated: true) }
    }

    private static func throwLists(_ tabs: AppTabBarController, round: Int) async {
        tabs.show(.library)
        for (segment, name) in [(LibraryViewModel.Segment.albums, "albums"), (.songs, "songs")] {
            tabs.library.select(segment: segment)
            await pause(0.8)
            await throwList(tabs.library.collectionView, named: name, round: round)
        }
        tabs.library.select(segment: .albums)
    }

    /// Scrolls a list down and back at a steady 3,000 points a second, a frame at a time, as a hard flick does.
    private static func throwList(_ list: UICollectionView, named name: String, round: Int) async {
        let top = -list.adjustedContentInset.top
        let bottom = max(top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
        MidgarFrameWatch.shared.report("before")
        let started = CACurrentMediaTime()
        while true {
            let travelled = CGFloat(CACurrentMediaTime() - started) * 3_000
            guard travelled < 9_000 else { break }
            let span = max(bottom - top, 1)
            let lap = travelled.truncatingRemainder(dividingBy: span * 2)
            list.contentOffset.y = top + (lap <= span ? lap : span * 2 - lap)
            await nextFrame()
        }
        MidgarFrameWatch.shared.report("TransitionWalk \(round) throw \(name)")
        list.setContentOffset(CGPoint(x: 0, y: top), animated: false)
        await pause(0.4)
    }

    /// Plays for a few seconds with the player docked and then open, and logs the share of one core the app used.
    private static func measurePlayback(_ player: PlayerContainerViewController) async {
        guard let album = longestAlbum else { return }
        AudioPlayer.shared.play(album.tracks, startingAt: 0)
        await pause(3)
        await logCPU("playing, docked")
        player.expand()
        await pause(3)
        await logCPU("playing, player open")
        player.collapse()
        if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
        await pause(1)
    }

    private static func logCPU(_ name: String) async {
        let seconds = 6.0
        let before = processorTime()
        await pause(seconds)
        let share = (processorTime() - before) / seconds * 100
        MidgarLog.info("TransitionWalk CPU, \(name): \(String(format: "%.1f", share)) % of one core", category: .general)
    }

    private static func processorTime() -> TimeInterval {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = TimeInterval(usage.ru_utime.tv_sec) + TimeInterval(usage.ru_utime.tv_usec) / 1_000_000
        let system = TimeInterval(usage.ru_stime.tv_sec) + TimeInterval(usage.ru_stime.tv_usec) / 1_000_000
        return user + system
    }

    private static var longestAlbum: Album? {
        Library.shared.albums.max { $0.tracks.reduce(0) { $0 + $1.duration } < $1.tracks.reduce(0) { $0 + $1.duration } }
    }

    /// Does `change`, waits for its animation to end, and logs the frames of that stretch and how long the call itself held
    /// the main thread.
    private static func move(_ name: String, round: Int, change: () -> Void) async {
        await nextFrame()
        MidgarFrameWatch.shared.report("before")
        let started = CACurrentMediaTime()
        change()
        let held = Int(((CACurrentMediaTime() - started) * 1000).rounded())
        await pause(0.9)
        MidgarFrameWatch.shared.report("TransitionWalk \(round) \(name) (call \(held) ms)")
    }

    /// Selects the nth item on screen through the list's own delegate, which is what a tap does.
    private static func tap(_ list: UICollectionView, visible index: Int) {
        let paths = list.indexPathsForVisibleItems.sorted()
        guard !paths.isEmpty else { return }
        let path = paths[min(index, paths.count - 1)]
        list.delegate?.collectionView?(list, didSelectItemAt: path)
    }

    private static func nextFrame() async {
        await withCheckedContinuation { continuation in
            let waiter = FrameWaiter { continuation.resume() }
            waiter.start()
        }
    }

    private static func waitForSettledLibrary() async {
        var quietTicks = 0
        for _ in 0..<120 {
            let busy = Library.shared.isLoading || Library.shared.albums.isEmpty
            quietTicks = busy ? 0 : quietTicks + 1
            if quietTicks >= 6 { return }
            await pause(0.5)
        }
        MidgarLog.error("TransitionWalk: the library never settled", category: .general)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// Calls back once, on the display's next frame.
@MainActor
private final class FrameWaiter: NSObject {
    private let done: () -> Void
    private var link: CADisplayLink?

    init(done: @escaping () -> Void) {
        self.done = done
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = MidgarFrameRate.follow.range()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        link?.invalidate()
        link = nil
        done()
    }
}
#endif
