#if DEBUG && os(iOS)
import FlaccyCore
import MidgarCore
import MidgarUI
import UIKit

/// Browses Discover the way a thumb does and counts the frames: the page thrown down and back, its first shelves thrown
/// sideways, and the wall of everything thrown down. The first round also pays for first use, which is what a person meets,
/// so its lines count as much as the second's.
///
/// Launch with `--exercise-discover-scroll` (on a device `FLACCY_ARGS=--exercise-discover-scroll`). `FLACCY_WALK_ROUNDS`
/// repeats it. Each stretch logs one `Frame watch, DiscoverScroll` line and one `DiscoverScroll work` line with how long the
/// main thread was busy at a time, since a screen that asks for 60 frames hides what one that asks for 120 stumbles over; it
/// ends with `DISCOVER SCROLL PASSED`.
@MainActor
enum DiscoverScrollExercise {

    static let launchArgument = "--exercise-discover-scroll"
    /// How fast a page and a shelf are thrown, in points a second.
    private static let pageSpeed: CGFloat = 2_600
    private static let shelfSpeed: CGFloat = 1_400

    static func runIfRequested(tabs: AppTabBarController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(tabs) }
    }

    private static func run(_ tabs: AppTabBarController) async {
        await pause(3)
        tabs.show(.discover)
        MidgarFrameWatch.shared.stop()
        MidgarFrameWatch.shared.start()
        DiscoverStore.shared.open()
        await DiscoverStore.shared.settle()
        await pause(2.5)
        MidgarFrameWatch.shared.report("DiscoverScroll arrival")
        MidgarLog.info("DiscoverScroll: \(UIScreen.main.maximumFramesPerSecond) Hz", category: .general)
        let rounds = ProcessInfo.processInfo.environment["FLACCY_WALK_ROUNDS"].flatMap(Int.init) ?? 2
        for round in 1...max(rounds, 1) {
            await browsePage(tabs, round: round)
            await browseWall(tabs, round: round)
        }
        MidgarLog.info("DISCOVER SCROLL PASSED", category: .general)
        MidgarFrameWatch.shared.stop()
    }

    private static func browsePage(_ tabs: AppTabBarController, round: Int) async {
        let page = tabs.discover.demoList
        await sweep(page, down: true, at: pageSpeed, named: "\(round) page down")
        await sweep(page, down: false, at: pageSpeed, named: "\(round) page up")
        page.setContentOffset(CGPoint(x: 0, y: min(page.contentSize.height / 3, 1_400)), animated: false)
        await pause(0.8)
        for (place, shelf) in shelves(in: page).prefix(3).enumerated() {
            await sweep(shelf, down: true, at: shelfSpeed, named: "\(round) shelf \(place)")
        }
        page.setContentOffset(CGPoint(x: 0, y: -page.adjustedContentInset.top), animated: false)
        await pause(0.4)
    }

    private static func browseWall(_ tabs: AppTabBarController, round: Int) async {
        let wall = DiscoverWallViewController(.everything)
        tabs.discoverNavigation.pushViewController(wall, animated: false)
        await pause(1.5)
        MidgarFrameWatch.shared.report("DiscoverScroll \(round) wall opens")
        if let list = tallest(under: wall.view) { await sweep(list, down: true, at: pageSpeed, named: "\(round) wall down", most: 14_000) }
        tabs.discoverNavigation.popViewController(animated: false)
        await pause(0.6)
    }

    /// The shelves on screen from the top.
    private static func shelves(in page: UICollectionView) -> [UIScrollView] {
        page.visibleCells.compactMap { $0 as? DiscoverShelfPlace }.sorted { $0.frame.minY < $1.frame.minY }.compactMap { $0.shelf?.demoRow }
    }

    private static func tallest(under view: UIView) -> UIScrollView? {
        if let list = view as? UICollectionView { return list }
        return view.subviews.lazy.compactMap(tallest).first
    }

    /// Moves a list from one end to the other at a steady pace, a frame at a time, and counts the frames of it.
    private static func sweep(_ list: UIScrollView, down: Bool, at speed: CGFloat, named name: String, most: CGFloat = .greatestFiniteMagnitude) async {
        MidgarFrameWatch.shared.report("DiscoverScroll rest")
        let work = MainThreadWork()
        let isSideways = list.contentSize.width > list.bounds.width + 1
        let first = isSideways ? 0 : -list.adjustedContentInset.top
        let started = CACurrentMediaTime()
        while true {
            let whole = isSideways ? list.contentSize.width - list.bounds.width : list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
            let length = min(max(whole - first, 0), most)
            let gone = min(CGFloat(CACurrentMediaTime() - started) * speed, length)
            let place = first + (down ? gone : length - gone)
            if isSideways { list.contentOffset.x = place } else { list.contentOffset.y = place }
            guard gone < length else { break }
            await nextFrame()
        }
        MidgarFrameWatch.shared.report("DiscoverScroll \(name)")
        MidgarLog.info("DiscoverScroll work, \(name): \(work.end())", category: .general)
        await pause(0.4)
    }

    private static func nextFrame() async {
        await withCheckedContinuation { continuation in
            FrameWaiter { continuation.resume() }.start()
        }
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// How long the main thread works at a time, from waking up to going back to sleep with its drawing handed over.
    private final class MainThreadWork {
        private var spells: [Double] = []
        private var woke: CFTimeInterval = 0
        private var observer: CFRunLoopObserver?

        init() {
            let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
            observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, .max) { [weak self] _, activity in
                MainActor.assumeIsolated { self?.note(activity) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        private func note(_ activity: CFRunLoopActivity) {
            let now = CACurrentMediaTime()
            if activity == .afterWaiting {
                woke = now
            } else if woke > 0 {
                spells.append((now - woke) * 1_000)
            }
        }

        /// Stops, and says how the spells were: the longest, and how many were over a frame of 120 and of 60 a second.
        func end() -> String {
            observer.map { CFRunLoopRemoveObserver(CFRunLoopGetMain(), $0, .commonModes) }
            let longest = spells.sorted(by: >).prefix(5).map { String(Int($0.rounded())) }.joined(separator: " ")
            return "\(Int(spells.reduce(0, +))) ms in all, longest \(longest) ms, \(spells.count { $0 > 8.3 }) over 8 ms, \(spells.count { $0 > 16.7 }) over 16 ms"
        }
    }

    /// Calls back once, with the screen's next frame.
    private final class FrameWaiter: NSObject {
        private let done: () -> Void

        init(_ done: @escaping () -> Void) {
            self.done = done
        }

        func start() {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = MidgarFrameRate.follow.range()
            link.add(to: .main, forMode: .common)
        }

        @objc private func tick(_ link: CADisplayLink) {
            link.invalidate()
            done()
        }
    }
}
#endif
