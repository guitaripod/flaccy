import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore

extension DebugDrive {

    /// Poses a Play On household this Mac controls, opens Play On above the transport and captures the window with the
    /// popover on it as `flaccy-shot-play-on`; `--shot-play-on now-playing` opens it from Now Playing instead,
    /// and `--shot-play-on offer` captures the strip that offers the music another device plays.
    static func shootPlayOn(window: NSWindow?) async {
        let scene = value(after: "--shot-play-on")
        await PlayOnStage.pose(controlling: scene != "offer")
        if scene == "now-playing" {
            NowPlayingLayout.lyricsShown = false
            NowPlayingLayout.queueShown = false
            NowPlayingLayout.notesShown = false
            NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
        } else {
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil, userInfo: [SectionNotificationKey.section: SidebarSection.albums.rawValue]
            )
        }
        try? await Task.sleep(for: .seconds(3))
        reassertWindowSizeIfRequested(window)
        bringForward(window)
        let name = "flaccy-shot-play-on" + (scene.map { "-\($0)" } ?? "")
        if scene == "now-playing", let nowPlaying: NowPlayingViewController = findController(in: window?.contentViewController) {
            keepPopoverInside(window)
            nowPlaying.showPlayOn()
            try? await Task.sleep(for: .seconds(2))
            capture(window: window, popover: nowPlaying.playOnPopoverWindow, name: name)
            return
        }
        guard scene != "offer" else { return capture(window: window, name: name) }
        guard let transport: TransportBarViewController = findController(in: window?.contentViewController) else {
            MidgarLog.error("DebugDrive: no transport bar to open Play On from", category: .general)
            capture(window: window, name: name)
            return
        }
        transport.showPlayOn()
        try? await Task.sleep(for: .seconds(2))
        capture(window: window, popover: transport.playOnPopoverWindow, name: name)
    }

    /// Moves the window against its screen's trailing edge, so a popover from a button in its top corner is pushed back
    /// over the window instead of hanging past it, where a capture of the window cannot show it.
    private static func keepPopoverInside(_ window: NSWindow?) {
        guard let window, let screen = window.screen else { return }
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - window.frame.width, y: window.frame.minY))
    }

    /// Brings the app forward, so the window wears the title bar of the one in use, as it does when a person opens Play On.
    private static func bringForward(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
#endif
