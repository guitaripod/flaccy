import MidgarCore
#if DEBUG && targetEnvironment(simulator)
import FlaccyCore
import Foundation

/// Plays the simulator's fictional album with a start and stop time on its first song, as a phone's catalog would
/// carry them, and logs PASS or FAIL per expectation: the song opens at its start, moves on to the next song at its
/// stop, Previous from the next song comes back to the start, and Previous early in a song restarts it at the start.
/// The catalog the watch had is put back afterwards. Launch with `--exercise-song-times`; read the app log afterwards.
@MainActor
enum WatchSongTimesExercise {

    static let launchArgument = "--exercise-song-times"

    private static var failures = 0

    static func runIfRequested(store: WatchLibraryStore, player: WatchAudioPlayer) {
        guard ProcessInfo.processInfo.arguments.contains(launchArgument) else { return }
        Task { await run(store: store, player: player) }
    }

    private static func run(store: WatchLibraryStore, player: WatchAudioPlayer) async {
        guard let album = store.albums.first(where: { $0.title == SampleContent.heroAlbum }), album.items.count >= 2,
              let first = album.items.first
        else {
            report("the fictional album is on the watch", false)
            return finish()
        }
        let kept = WatchCatalogStore.shared.catalog
        var times = kept.times
        times[SyncStem.of(first.relativePath)] = SongTimes(startMs: 10_000, stopMs: 14_000)
        WatchCatalogStore.shared.adopt(
            WatchCatalog(details: kept.details, levels: kept.levels, playlists: kept.playlists, times: times)
        )

        player.play(album.items, startingAt: 0)
        _ = await waitUntil(seconds: 5) { player.isPlaying }
        try? await Task.sleep(for: .seconds(1.5))
        report(
            String(format: "the song opens at its start and plays on from there (%.2f s)", player.currentTime),
            player.currentIndex == 0 && (10.5...12.5).contains(player.currentTime)
        )

        let started = Date()
        let movedOn = await waitUntil(seconds: 10) { player.currentIndex == 1 }
        let heard = Date().timeIntervalSince(started)
        report(String(format: "the next song starts at the stop, after %.1f s of the song", heard), movedOn && heard < 6)

        player.previous()
        try? await Task.sleep(for: .seconds(1.5))
        report(
            String(format: "Previous goes back to the song at its start (%.2f s)", player.currentTime),
            player.currentIndex == 0 && (10.5...12.5).contains(player.currentTime)
        )

        player.previous()
        try? await Task.sleep(for: .seconds(0.5))
        report(
            String(format: "Previous early in the song restarts it at its start (%.2f s)", player.currentTime),
            player.currentIndex == 0 && (9.9...11).contains(player.currentTime)
        )

        if player.isPlaying { player.togglePlayPause() }
        WatchCatalogStore.shared.adopt(kept)
        finish()
    }

    private static func finish() {
        MidgarLog.info(failures == 0 ? "SONG TIMES EXERCISE PASSED" : "SONG TIMES EXERCISE FAILED (\(failures))", category: .playback)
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
        MidgarLog.info("WatchSongTimesExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .playback)
    }
}
#endif
