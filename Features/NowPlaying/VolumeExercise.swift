#if DEBUG && os(iOS)
import AVFoundation
import FlaccyCore
import MediaPlayer
import MidgarCore
import UIKit

/// Works the player's volume bar with a scripted finger and checks what this device then plays at. Launch with
/// `--exercise-volume` (on a device `FLACCY_ARGS`) and read the app log for `VOLUME EXERCISE PASSED`. On a real device it
/// moves the device's own volume, never above where it found it or a fifth, and puts it back; a simulator has none, so there only the
/// bar is checked. `FLACCY_VOLUME_HOLD=<0...1>` instead rests a finger on every volume bar at that level, for a picture.
@MainActor
enum VolumeExercise {

    static let launchArgument = "--exercise-volume"
    private static var failures = 0

    static func runIfRequested(player: PlayerContainerViewController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(player: player) }
    }

    /// Rests a finger on `bar` once its screen has settled, when a picture asks for it.
    static func holdIfRequested(_ bar: VolumeBar) {
        guard let level = ProcessInfo.processInfo.environment["FLACCY_VOLUME_HOLD"].flatMap(Double.init) else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard bar.window != nil else { return }
            bar.beginDrag(at: CGFloat(bar.level) * bar.bounds.width)
            bar.drag(to: CGFloat(level) * bar.bounds.width)
        }
    }

    private static func run(player: PlayerContainerViewController) async {
        try? AVAudioSession.sharedInstance().setActive(true)
        if !player.isExpanded { player.expand() }
        try? await Task.sleep(for: .seconds(1.5))
        let volume = player.debugNowPlayingController.volume
        let bar = volume.bar
        guard bar.window != nil, bar.isEnabled, bar.bounds.width > 0 else {
            report("the player shows a volume bar that works", false)
            return finish()
        }
        let found = bar.level
        report("the bar shows this device's volume (\(found), system \(systemLevel))", matches(found))
        let ceiling = max(found, 0.2)

        for part in [0.5, 0.2, 0.75] {
            await dragBar(bar, to: ceiling * part)
            await settles(at: ceiling * part, bar: bar, after: "a drag to \(Int(part * 100))% of where it was")
        }
        await dragBar(bar, to: -0.3)
        await settles(at: 0, bar: bar, after: "a pull past silence")
        volume.exerciseMutePress()
        try? await Task.sleep(for: .milliseconds(600))
        report("a press on the struck-through speaker brings sound back (\(bar.level))", bar.level > 0 && matches(bar.level))
        await dragBar(bar, to: ceiling * 0.5)
        volume.exerciseMutePress()
        await settles(at: 0, bar: bar, after: "mute")
        volume.exerciseMutePress()
        await settles(at: ceiling * 0.5, bar: bar, after: "unmute")
        await hearsAnother(bar)
        await dragBar(bar, to: found)
        await settles(at: found, bar: bar, after: "putting it back")
        finish()
    }

    /// Sets the level from outside the bar, as the side buttons do, and checks that the bar follows.
    private static func hearsAnother(_ bar: VolumeBar) async {
        #if !targetEnvironment(simulator)
        try? await Task.sleep(for: .seconds(1))
        let level = bar.level > 0.1 ? 0.05 : 0.15
        MPMusicPlayerController.applicationQueuePlayer.setValue(Float(level), forKey: "volume")
        await settles(at: level, bar: bar, after: "a change from elsewhere")
        #endif
    }

    /// Thirty moves in half a second, as a finger makes them.
    private static func dragBar(_ bar: VolumeBar, to level: Double) async {
        let start = CGFloat(bar.level) * bar.bounds.width
        let end = CGFloat(level) * bar.bounds.width
        bar.beginDrag(at: start)
        for step in 1...30 {
            bar.drag(to: start + (end - start) * CGFloat(step) / 30)
            try? await Task.sleep(for: .milliseconds(16))
        }
        bar.endDrag()
    }

    private static func settles(at level: Double, bar: VolumeBar, after event: String) async {
        try? await Task.sleep(for: .milliseconds(700))
        report(
            "\(event) leaves \(level.formatted(.number.precision(.fractionLength(3)))) (bar \(bar.level), system \(systemLevel))",
            abs(bar.level - level) < 0.01 && matches(level)
        )
    }

    private static var systemLevel: Float { AVAudioSession.sharedInstance().outputVolume }

    private static func matches(_ level: Double) -> Bool {
        #if targetEnvironment(simulator)
        true
        #else
        abs(Double(systemLevel) - level) < 0.03
        #endif
    }

    private static func report(_ name: String, _ passed: Bool) {
        if passed {
            MidgarLog.info("Volume exercise: \(name)", category: .ui)
        } else {
            failures += 1
            MidgarLog.error("Volume exercise: FAILED \(name)", category: .ui)
        }
    }

    private static func finish() {
        if failures == 0 {
            MidgarLog.info("VOLUME EXERCISE PASSED", category: .ui)
        } else {
            MidgarLog.error("VOLUME EXERCISE FAILED (\(failures))", category: .ui)
        }
    }
}
#endif
