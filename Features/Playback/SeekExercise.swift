#if DEBUG
import CoreMedia
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Proves on a real device that a seek lands where the scrubber says. Plays the FLAC files in the app's tmp/seektest
/// folder (songs whose loudness varies show the most), and for each one seeks to its end, then to ten seconds before
/// it, and times how long the queue takes to move on. Launch with `--exercise-seek` (on a device after a bare `--`)
/// and read the app log for `SeekExercise`.
@MainActor
enum SeekExercise {

    static let launchArgument = "--exercise-seek"

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        Task { await run() }
    }

    private static func run() async {
        try? await Task.sleep(for: .seconds(3))
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("seektest", isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        report("test files present in \(folder.path)", !files.isEmpty)
        for file in files {
            for remaining in [0.0, 10] { await check(file, remaining: remaining) }
        }
        if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
        MidgarLog.info("SEEK EXERCISE FINISHED", category: .playback)
    }

    private static func check(_ file: URL, remaining: TimeInterval) async {
        let player = AudioPlayer.shared
        player.play([track(file), track(file)], startingAt: 0)
        guard await waitUntil(seconds: 10, { player.currentTime > 1 }) else {
            return report("\(file.lastPathComponent) plays", false)
        }
        let asked = Date()
        var landed: Date?
        player.seekSmooth(to: CMTime(seconds: player.duration - remaining, preferredTimescale: 600), tolerance: .zero) { _ in
            landed = Date()
        }
        _ = await waitUntil(seconds: 20) { landed != nil }
        let start = landed ?? Date()
        let advanced = await waitUntil(seconds: remaining + 40) { player.currentIndex == 1 }
        let took = Date().timeIntervalSince(start)
        report(
            "\(file.lastPathComponent) sought to \(Int(remaining)) s before its end in "
                + String(format: "%.2f s and went on for %.2f s", start.timeIntervalSince(asked), took),
            advanced && abs(took - remaining) < 1.5
        )
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private static func track(_ url: URL) -> Track {
        Track(
            fileURL: url, title: url.lastPathComponent, artist: "Seek Exercise", albumTitle: "Seek Exercise",
            albumArtist: nil, trackNumber: 1, duration: 60, artwork: nil, dbID: nil
        )
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        MidgarLog.info("SeekExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .playback)
    }
}
#endif
