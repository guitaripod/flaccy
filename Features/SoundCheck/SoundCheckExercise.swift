import MidgarCore
#if DEBUG
import AVFoundation
import FlaccyCore
import FlaccyEngine
import Foundation

/// Measures real songs from the device's own library and proves Sound Check end to end: every song gets a loudness
/// or reads as silent, a second measurement of the same file agrees exactly, the measurement is kept in the library
/// database, turning Sound Check on hands an item the song's own volume plus its level and turning it off takes the
/// level away again. Logs how long each song took against its length. Sound Check is left as it was found. Launch
/// with `--exercise-sound-check` (on a device `FLACCY_ARGS`) and read the app log for `SOUND CHECK EXERCISE PASSED`.
@MainActor
enum SoundCheckExercise {

    static let launchArgument = "--exercise-sound-check"
    private static var failures = 0

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument)
                || ProcessInfo.processInfo.environment["FLACCY_ARGS"]?.contains(launchArgument) == true
        else { return }
        Task { await run() }
    }

    private static func run() async {
        let ready = await waitUntil(seconds: 60) { !Library.shared.allTracks.isEmpty && !Library.shared.isLoading }
        report("the library loaded (\(Library.shared.allTracks.count) songs)", ready)
        let local = Library.shared.allTracks.filter { $0.remoteSong == nil && FileManager.default.fileExists(atPath: $0.fileURL.path) }
        guard ready, !local.isEmpty else {
            report("a song on this device", false)
            return finish()
        }
        let step = max(local.count / 6, 1)
        let picks = stride(from: 0, to: local.count, by: step).prefix(6).map { local[$0] }
        let store = SoundCheckStore.shared
        var measured: [(Track, SoundCheckMeasurement)] = []
        var seconds = 0.0
        var audio = 0.0
        for track in picks {
            let started = Date()
            let result = await store.measureNow(track)
            let took = Date().timeIntervalSince(started)
            seconds += took
            audio += track.duration
            guard let result else {
                report("\(track.title) could be measured", false)
                continue
            }
            let sane = result.lufs.map { $0 > -70 && $0 < 3 } ?? true
            report(
                "\(track.title) [\(track.codec ?? "?") \(track.sampleRate ?? 0) Hz]: \(result.lufs.map { String(format: "%.2f", $0) } ?? "silent") LUFS, peak \(String(format: "%.3f", result.peak)), level \(result.tenths), \(Int(took * 1000)) ms for \(Int(track.duration)) s",
                sane && result.peak <= 4
            )
            measured.append((track, result))
        }
        if audio > 0 {
            MidgarLog.info("SoundCheckExercise: measured \(Int(audio)) s of music in \(String(format: "%.1f", seconds)) s, \(Int(audio / max(seconds, 0.001)))x real time", category: .playback)
        }
        guard let (first, firstResult) = measured.first else { return finish() }

        let again = await store.measureNow(first)
        report("measuring \(first.title) again agrees", again?.lufs == firstResult.lufs && again?.peak == firstResult.peak)
        let kept = (try? DatabaseManager.shared.soundCheckMeasurements())?[store.key(for: first)]
        report("the measurement is kept in the library database", kept == firstResult)

        let wasOn = store.isOn
        guard let songKey = SongVolumeStore.shared.key(for: first) else {
            report("\(first.title) has a song key", false)
            return finish()
        }
        let own = SongVolumeStore.shared.level(for: first)
        let item = AVPlayerItem(url: first.fileURL)
        store.setOn(false)
        EqualizerEngine.shared.attach(to: item, songKey: songKey, songGain: own, soundCheck: store.tenths(for: first))
        report("with Sound Check off the item runs the song's own volume (\(own))", EqualizerEngine.shared.appliedLevels(songKey: songKey).contains(own))
        store.setOn(true)
        let combined = SoundCheck.combined(songGain: own, soundCheck: firstResult.tenths)
        report(
            "turning Sound Check on moves the item to \(combined)",
            EqualizerEngine.shared.appliedLevels(songKey: songKey).allSatisfy { $0 == combined } && store.tenths(for: first) == firstResult.tenths
        )
        store.setOn(false)
        report("turning it off takes the level away", EqualizerEngine.shared.appliedLevels(songKey: songKey).allSatisfy { $0 == own })
        store.setOn(wasOn)
        withExtendedLifetime(item) {}
        finish()
    }

    private static func finish() {
        MidgarLog.info(
            failures == 0 ? "SOUND CHECK EXERCISE PASSED" : "SOUND CHECK EXERCISE FAILED (\(failures))", category: .playback
        )
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        if !passed { failures += 1 }
        MidgarLog.info("SoundCheckExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .playback)
    }
}
#endif
