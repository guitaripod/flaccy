#if DEBUG
import AppKit
import MidgarCore

extension DebugDrive {

    /// Floats the lyrics of a song that plays and photographs the window as it opens, with its buttons, small, tall and with
    /// hardly any ground, then opens it the way it comes by itself. Every setting and the window's place are put back after.
    static func driveFloatingLyrics() async {
        let (opens, ground) = (FloatingLyricsSetting.opensWhenLeaving, FloatingLyricsSetting.ground)
        defer {
            FloatingLyricsSetting.opensWhenLeaving = opens
            FloatingLyricsSetting.ground = ground
        }
        let floating = MacFloatingLyrics.shared
        FloatingLyricsSetting.opensWhenLeaving = false
        startHeroPlayback()
        try? await Task.sleep(for: .seconds(2))
        sayFloating("nothing floats unasked", !floating.isOn)
        await leaveFlaccy(floating)
        floating.toggle()
        try? await Task.sleep(for: .seconds(3))
        guard floating.isOn, let panel = NSApp.windows.compactMap({ $0 as? MacFloatingLyricsPanel }).first(where: \.isVisible) else {
            return sayFloating("the window opens when asked", false)
        }
        sayFloating("the window opens when asked", true)
        sayFloating("it takes no keyboard", !panel.isKeyWindow && !panel.canBecomeKey)
        let place = panel.frame
        capture(window: panel, name: "flaccy-shot-floating-lyrics")
        panel.lyrics.showBar(true)
        try? await Task.sleep(for: .milliseconds(400))
        capture(window: panel, name: "flaccy-shot-floating-lyrics-buttons")
        panel.lyrics.showBar(false)
        for (name, size) in [("small", NSSize(width: 240, height: 70)), ("tall", NSSize(width: 420, height: 420))] {
            panel.setFrame(NSRect(origin: place.origin, size: size), display: true)
            try? await Task.sleep(for: .milliseconds(600))
            capture(window: panel, name: "flaccy-shot-floating-lyrics-\(name)")
        }
        panel.setFrame(place, display: true)
        FloatingLyricsSetting.ground = 0.15
        try? await Task.sleep(for: .milliseconds(600))
        capture(window: panel, name: "flaccy-shot-floating-lyrics-bare")
        FloatingLyricsSetting.ground = ground
        floating.toggle()
        sayFloating("the window closes when asked", !floating.isOn && !panel.isVisible)
        FloatingLyricsSetting.opensWhenLeaving = true
        try? await Task.sleep(for: .seconds(2))
        sayFloating("closed by hand, it stays closed", !floating.isOn)
        MidgarLog.info("FLOATING LYRICS DRILL FINISHED", category: .ui)
    }

    /// Hides Flaccy and brings it back, with "Open When I Leave Flaccy" off and on.
    private static func leaveFlaccy(_ floating: MacFloatingLyrics) async {
        for opens in [false, true] {
            FloatingLyricsSetting.opensWhenLeaving = opens
            NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(for: .seconds(2))
            sayFloating("in Flaccy nothing floats by itself, active \(NSApp.isActive), setting \(opens)", !floating.isOn)
            NSApp.hide(nil)
            try? await Task.sleep(for: .seconds(2))
            let isInSight = NSApp.windows.contains { $0 is MacFloatingLyricsPanel && $0.isVisible }
            sayFloating("with Flaccy hidden the words float only when the setting is on, setting \(opens)", floating.isOn == opens && isInSight == opens)
            NSApp.unhide(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(for: .seconds(1))
        sayFloating("back in Flaccy they are gone", !floating.isOn)
        FloatingLyricsSetting.opensWhenLeaving = false
    }

    private static func sayFloating(_ expectation: String, _ passed: Bool) {
        MidgarLog.info("FloatingLyricsDrill \(passed ? "PASS" : "FAIL"): \(expectation)", category: .ui)
    }
}
#endif
