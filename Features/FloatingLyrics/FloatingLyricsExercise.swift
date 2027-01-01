#if DEBUG
import FlaccyEngine
import Foundation
import MidgarCore
import UIKit

/// Proves on a real device that the lyrics float, as no simulator can. Plays the library's first song with timed lyrics
/// (`FLACCY_FLOAT_SONG=<title>` names one), floats and closes them, then waits twice for someone to open another app and come
/// back: with "Open When I Leave Flaccy" off, when nothing may open, and with it on. Launch with `--exercise-floating-lyrics`
/// (on a device `FLACCY_ARGS=--exercise-floating-lyrics`), move to another app and back whenever the log says LEAVE and RETURN,
/// and read the app log for `FloatingLyricsExercise`.
@MainActor
enum FloatingLyricsExercise {

    private static let floating = FloatingLyrics.shared
    private static var failures = 0

    static func runIfRequested() {
        guard DebugLaunch.arguments.contains("--exercise-floating-lyrics") else { return }
        Task { await run() }
    }

    private static func run() async {
        try? await Task.sleep(for: .seconds(3))
        let player = AudioPlayer.shared
        let tracks = Library.shared.allTracks
        let wanted = ProcessInfo.processInfo.environment["FLACCY_FLOAT_SONG"]
        guard let index = tracks.firstIndex(where: { wanted == nil || $0.title == wanted }) else { return report("there is a song to play", false) }
        let opened = FloatingLyricsSetting.opensWhenLeaving
        FloatingLyricsSetting.opensWhenLeaving = false
        player.play(tracks, startingAt: index)
        report("the song plays", await waitUntil(seconds: 10) { player.currentTime > 1 })
        report("nothing floats unasked", !floating.isOn)
        floating.toggle()
        try? await Task.sleep(for: .seconds(5))
        report("the words float when asked", floating.isOn && floating.isInSight)
        report("they keep to the music, off by \(floating.drift) s", abs(floating.drift) < 0.15)
        report("the music goes on", player.isPlaying)
        floating.toggle()
        try? await Task.sleep(for: .seconds(2))
        report("they close when asked and the music goes on", !floating.isOn && player.isPlaying)
        await leave("with the setting off nothing opens", opens: false)
        let quiet = await share()
        FloatingLyricsSetting.opensWhenLeaving = true
        let waiting = await share()
        report("waiting to float takes \(waiting) % of a core where playing alone takes \(quiet) %", waiting - quiet < 5)
        await leave("with the setting on they open by themselves", opens: true)
        FloatingLyricsSetting.opensWhenLeaving = opened
        floating.host?.openLyricsPage()
        try? await Task.sleep(for: .seconds(6))
        if player.isPlaying { player.togglePlayPause() }
        MidgarLog.info("FLOATING LYRICS EXERCISE \(failures == 0 ? "PASSED" : "FAILED")", category: .playback)
    }

    private static func leave(_ expectation: String, opens: Bool) async {
        MidgarLog.info("FloatingLyricsExercise LEAVE", category: .playback)
        guard await waitUntil(seconds: 90, { UIApplication.shared.applicationState == .background }) else { return report("someone leaves", false) }
        try? await Task.sleep(for: .seconds(4))
        report(expectation, floating.isOn == opens && floating.isInSight == opens)
        report("the music goes on while away", AudioPlayer.shared.isPlaying)
        if opens { report("away they keep to the music, off by \(floating.drift) s", abs(floating.drift) < 0.15) }
        MidgarLog.info("FloatingLyricsExercise RETURN", category: .playback)
        guard await waitUntil(seconds: 90, { UIApplication.shared.applicationState == .active }) else { return report("someone returns", false) }
        try? await Task.sleep(for: .seconds(3))
        report("back in Flaccy nothing floats and the music goes on", !floating.isOn && AudioPlayer.shared.isPlaying)
    }

    /// How much of a processor core the app takes over ten seconds, in percent.
    private static func share() async -> Int {
        try? await Task.sleep(for: .seconds(2))
        let before = busy
        try? await Task.sleep(for: .seconds(10))
        return Int((busy - before) * 10)
    }

    /// How long the app has kept a processor core busy since its launch.
    private static var busy: Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        if !passed { failures += 1 }
        MidgarLog.info("FloatingLyricsExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .playback)
    }
}
#endif
