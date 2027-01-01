#if DEBUG
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import UIKit

/// Works the player without a remote, for a look at what only shows on a real Apple TV or over another app. `FLACCY_TV_DRIVE`
/// names the steps, one after another: `play:<title>`, `float`, `pose`, `window:<pause|play|skip>`, `seek:<seconds>`, `next`, `pause`, `lyrics`, `player`, `close`, `wait:<seconds>`.
/// `FLACCY_TV_JOIN` holds the link `flaccy-server enroll` prints, and joins that server before the first step.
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
            await joinIfRequested()
            while Library.shared.allTracks.isEmpty || TVRouter.shared.root?.view.window == nil { try? await Task.sleep(for: .milliseconds(200)) }
            for step in steps.split(separator: ",") {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                await take(parts[0], parts.count > 1 ? parts[1] : "")
                let player = AudioPlayer.shared
                MidgarLog.info("TV drive \(step): playing=\(player.isPlaying) at \(Int(player.currentTime)) s, floating=\(TVFloatingLyrics.shared.isOn), processor=\(processorTime.formatted(.number.precision(.fractionLength(1)))) s, drift=\(TVFloatingLyrics.shared.drift.formatted(.number.precision(.fractionLength(3)))), video \(video)", category: .playback)
            }
            MidgarLog.info("TV DRIVE FINISHED", category: .playback)
        }
    }

    private static func joinIfRequested() async {
        guard let text = ProcessInfo.processInfo.environment["FLACCY_TV_JOIN"], let link = FlaccyServerLink(text: text) else { return }
        do {
            _ = try await ServerSyncService.engine.connect(link: link, deviceName: ServerSyncService.deviceName)
        } catch {
            MidgarLog.error("TV drive could not join the server: \(error.localizedDescription)", category: .playback)
        }
    }

    /// What the music video is at: whether it is up, how far from the music, and what came over the network for it.
    private static var video: String {
        #if FLACCY_MUSIC_VIDEO
        let video = TVMusicVideo.shared
        let drift = video.drift.map { $0.formatted(.number.precision(.fractionLength(3))) } ?? "none"
        return "up=\(video.isPictureUp) staged=\(video.isOnStage) drift=\(drift) fetched=\(video.fetchedBytes / 1_000_000) MB"
        #else
        return "none"
        #endif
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
        case "player": TVRouter.shared.openPlayer()
        case "close": TVRouter.shared.root?.presentedViewController?.dismiss(animated: true)
        case "wait": try? await Task.sleep(for: .seconds(Double(value) ?? 1))
        default: MidgarLog.error("TV drive does not know \(step)", category: .playback)
        }
    }
}
#endif
