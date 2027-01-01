#if DEBUG
import FlaccyEngine
import Foundation
import MidgarCore
import UIKit

/// Works the player without a remote, for a look at what only shows on a real Apple TV or over another app. `FLACCY_TV_DRIVE`
/// names the steps, one after another: `play:<title>`, `float`, `pose`, `window:<pause|play|skip>`, `seek:<seconds>`, `next`, `pause`, `lyrics`, `wait:<seconds>`.
/// With `--seed-screenshots` a simulator gets the invented library first.
enum TVDebugDrive {

    static func seedIfRequested() {
        #if targetEnvironment(simulator)
        ScreenshotSeeder.seedIfRequested()
        #endif
    }

    static func startIfRequested() {
        guard let steps = ProcessInfo.processInfo.environment["FLACCY_TV_DRIVE"] else { return }
        Task {
            while Library.shared.allTracks.isEmpty || TVRouter.shared.root?.view.window == nil { try? await Task.sleep(for: .milliseconds(200)) }
            for step in steps.split(separator: ",") {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                await take(parts[0], parts.count > 1 ? parts[1] : "")
                let player = AudioPlayer.shared
                MidgarLog.info("TV drive \(step): playing=\(player.isPlaying) at \(Int(player.currentTime)) s, floating=\(TVFloatingLyrics.shared.isOn), processor=\(processorTime.formatted(.number.precision(.fractionLength(1)))) s, drift=\(TVFloatingLyrics.shared.drift.formatted(.number.precision(.fractionLength(3))))", category: .playback)
            }
            MidgarLog.info("TV DRIVE FINISHED", category: .playback)
        }
    }

    /// How long the app has kept a processor core busy since its launch.
    private static var processorTime: Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func take(_ step: String, _ value: String) async {
        switch step {
        case "play":
            let tracks = Library.shared.allTracks
            TVPlay.start(tracks, at: tracks.firstIndex { $0.title == value } ?? 0, context: nil)
        case "float": TVFloatingLyrics.shared.toggle()
        case "pose": TVFloatingLyrics.shared.pose()
        case "window": TVFloatingLyrics.shared.pressWindow(value)
        case "seek": AudioPlayer.shared.seek(to: Double(value) ?? 0)
        case "next": AudioPlayer.shared.nextTrack()
        case "pause": TVPlayPause.press()
        case "lyrics": TVRouter.shared.openLyrics()
        case "wait": try? await Task.sleep(for: .seconds(Double(value) ?? 1))
        default: MidgarLog.error("TV drive does not know \(step)", category: .playback)
        }
    }
}
#endif
