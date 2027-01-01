#if DEBUG && os(iOS)
import Darwin
import FlaccyResonance
import MidgarCore
import MidgarStage
import MidgarUI
import QuartzCore
import UIKit

/// Plays a song in the open player with the still colours behind it and then with the water, and says what either costs:
/// the processor's time for every second that passes, the longest the main thread kept the display waiting, how evenly the
/// water's frames came, the app's memory and how warm the device is. With either it also pauses, turns to the lyrics and the
/// queue, seeks and goes on to the next song, and last it closes the player. Logs `PLAYER WATER PASSED` when the main thread
/// never kept the display waiting long enough to be felt while a song simply played, and no more than one in a thousand of
/// the water's frames came late.
///
/// Launch with `--exercise-player-water` (on a device `FLACCY_ARGS=--exercise-player-water`) over what is queued, or over the
/// album `FLACCY_WATER_ALBUM` names. `FLACCY_WATER_SECONDS` is how long each part plays (30). `FLACCY_MUTED=1` keeps the
/// room quiet, which the water does not mind. With `FLACCY_WATER=on` or `off` it only plays on, for a trace, or for a film
/// of what `FLACCY_WATER_DRILL` names: `handover` lays a finger on the player and lifts it again, `pages` goes through its
/// pages and the sizes of its controls, `turn` turns the phone on its side and back, `memory` closes it and opens it again
/// while the log says what the app holds, and `film` leaves it to whoever films it and logs every second where the song is,
/// so that its sound can be laid under the picture.
@MainActor
enum PlayerWaterExercise {

    static let launchArgument = "--exercise-player-water"

    private static let environment = ProcessInfo.processInfo.environment
    /// One late frame in so many is nothing anybody sees, and the system drops that many by itself.
    private static let framesToALateOne = 1_000

    static func runIfRequested(player: PlayerContainerViewController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(player: player) }
    }

    private static func run(player: PlayerContainerViewController) async {
        guard await startMusic() else {
            MidgarLog.info("PLAYER WATER SKIPPED: nothing to play", category: .performance)
            return
        }
        player.expand()
        if let drill = environment["FLACCY_WATER_DRILL"] { return await run(drill, in: player) }
        guard environment["FLACCY_WATER"] == nil else { return }
        await compare(player)
    }

    private static func compare(_ player: PlayerContainerViewController) async {
        let seconds = environment["FLACCY_WATER_SECONDS"].flatMap(Double.init) ?? 30
        await pause(4)
        MidgarFrameWatch.shared.stop()
        MidgarFrameWatch.shared.start()
        var waits: [CFTimeInterval] = [], pacing = MidgarStagePacing()
        for isOn in [false, true] {
            PlayerEffectSetting.pose(isOn ? .water : nil)
            await pause(3)
            let name = isOn ? "water" : "still colours"
            _ = player.debugNowPlayingController.backdropView.water?.takePacing()
            waits.append(await measure(name, for: seconds))
            if let counted = player.debugNowPlayingController.backdropView.water?.takePacing() { pacing = counted }
            MidgarFrameWatch.shared.report("Player water, \(name), playing")
            await walk(player.debugNowPlayingController, named: name)
        }
        MidgarFrameWatch.shared.stop()
        player.collapse()
        await pause(6)
        MidgarLog.info("Player water, closed: \(footprint()) MB", category: .performance)
        PlayerEffectSetting.endPose()
        let isEven = pacing.frames > 0 && pacing.lateFrames * framesToALateOne <= pacing.frames
        let passed = isEven && waits.allSatisfy { $0 < MidgarFrameTally.noticeableWait }
        MidgarLog.info(
            "PLAYER WATER \(passed ? "PASSED" : "FAILED"): \(String(format: "%.1f", pacing.framesPerSecond)) frames a second, \(pacing.lateFrames) of "
                + "\(pacing.frames) late, longest waits \(waits.map { Int(($0 * 1000).rounded()) }) ms",
            category: .performance
        )
    }

    /// Does what a person does in the player, and logs the frames that came late after each step.
    private static func walk(_ screen: NowPlayingViewController, named name: String) async {
        let player = AudioPlayer.shared
        let steps: [(String, Double, () -> Void)] = [
            ("pausing", 3, { player.togglePlayPause() }),
            ("playing on", 2, { player.togglePlayPause() }),
            ("lyrics", 2, { screen.setCenterState(.lyrics) }),
            ("queue", 2, { screen.setCenterState(.queue) }),
            ("cover", 2, { screen.setCenterState(.artwork) }),
            ("seeking", 2, { player.seek(to: player.duration / 2) }),
            ("next song", 3, { player.nextTrack() }),
        ]
        for (step, seconds, act) in steps {
            act()
            await pause(seconds)
            MidgarFrameWatch.shared.report("Player water, \(name), \(step)")
        }
    }

    /// Moves the player about for a film, which is looked at for frames in which a part of it is gone or there twice.
    private static func run(_ drill: String, in player: PlayerContainerViewController) async {
        let screen = player.debugNowPlayingController
        await pause(3)
        switch drill {
        case "handover":
            for isPlaying in [true, false] {
                if !isPlaying {
                    AudioPlayer.shared.togglePlayPause()
                    await pause(3.5)
                }
                for _ in 0..<12 {
                    [screen.coverPart, screen.controlsPart].forEach { $0.hold(.finger) }
                    await pause(0.25)
                    [screen.coverPart, screen.controlsPart].forEach { $0.release(.finger) }
                    await pause(0.55)
                }
            }
        case "pages":
            screen.setCenterState(.lyrics)
            await pause(2)
            for _ in 0..<8 {
                screen.setControlsLevel(screen.controlsLevel == .full ? .slim : .full)
                await pause(1.4)
            }
            for state: NowPlayingViewController.CenterState in [.queue, .artwork, .lyrics, .artwork] {
                screen.setCenterState(state)
                await pause(1.6)
            }
        case "turn":
            for way in [UIInterfaceOrientationMask.landscapeRight, .portrait, .landscapeRight, .portrait] {
                player.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: way))
                await pause(5)
            }
        case "memory":
            for second in 0..<45 {
                if second == 6 { player.collapse() }
                if second == 14 { player.expand() }
                MidgarLog.info("Player water memory \(second * 2) s: \(footprint()) MB, app \(UIApplication.shared.applicationState.rawValue)", category: .performance)
                await pause(2)
            }
        case "film":
            while !Task.isCancelled {
                tellWhereTheSongIs(screen)
                await pause(1)
            }
        default:
            return MidgarLog.error("No player water drill is called \(drill)", category: .performance)
        }
        MidgarLog.info("Player water drill \(drill) done", category: .performance)
    }

    /// Logs the second of the song the water shows now, beside the time of day, which is what a film is stamped with.
    private static func tellWhereTheSongIs(_ screen: NowPlayingViewController) {
        let moment = CACurrentMediaTime(), time = Date().timeIntervalSince1970
        guard let second = screen.backdropView.water?.second(at: moment) else { return }
        MidgarLog.info("Player water film: second \(String(format: "%.3f", second)) at \(String(format: "%.3f", time))", category: .performance)
    }

    /// Lets the song play and logs what the part cost; returns the longest wait of the main thread.
    private static func measure(_ name: String, for seconds: Double) async -> CFTimeInterval {
        let recorder = FrameGapRecorder { false }
        recorder.start()
        let began = CACurrentMediaTime(), spent = processorTime()
        await pause(seconds)
        let passed = CACurrentMediaTime() - began, used = processorTime() - spent
        let longest = recorder.gaps(after: began).map(\.length).max() ?? 0
        recorder.stop()
        MidgarLog.info(
            "Player water, \(name): processor \(String(format: "%.1f", used / passed * 1000)) ms a second over \(Int(passed.rounded())) s, "
                + "longest wait \(String(format: "%.1f", longest * 1000)) ms, \(footprint()) MB, heat \(ProcessInfo.processInfo.thermalState.rawValue)",
            category: .performance
        )
        return longest
    }

    /// The seconds the app has kept the processor busy so far, on all its threads.
    private static func processorTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// The memory the system holds the app to account for, in megabytes.
    private nonisolated static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private static func startMusic() async -> Bool {
        for _ in 0..<120 where Library.shared.isLoading || Library.shared.albums.isEmpty { await pause(0.5) }
        let wanted = environment["FLACCY_WATER_ALBUM"]
        if let album = Library.shared.albums.first(where: { $0.title == wanted }) {
            AudioPlayer.shared.play(album.tracks + Library.shared.allTracks.filter { $0.albumTitle != album.title }, startingAt: 0)
        } else if AudioPlayer.shared.currentTrack != nil, !AudioPlayer.shared.isPlaying {
            AudioPlayer.shared.togglePlayPause()
        }
        await pause(1)
        return AudioPlayer.shared.isPlaying
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}
#endif
