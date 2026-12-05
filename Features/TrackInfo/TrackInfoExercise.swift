import MidgarCore
#if DEBUG
import FlaccyCore
import FlaccyEngine
import Foundation
import MediaPlayer

/// Drives Get Info over the device's own library and proves the whole path: a song's new title and number reach
/// the library, the queue, Now Playing and the system's Now Playing info at once, with the album queued and paused so
/// nothing sounds; a fresh read of the file's tags leaves them standing; an album's year and genre land on the album;
/// Revert brings the file's details back; a start and stop time reach the player, a fresh start of the song lands on
/// its start, and clearing them plays it whole again. Every change is undone before it finishes. Launch with
/// `--exercise-track-info` (on a device `FLACCY_ARGS`) and read the app log for `TRACK INFO EXERCISE PASSED`.
@MainActor
enum TrackInfoExercise {

    static let launchArgument = "--exercise-track-info"
    private static var failures = 0

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument)
                || ProcessInfo.processInfo.environment["FLACCY_ARGS"]?.contains(launchArgument) == true
        else { return }
        Task { await run() }
    }

    private static func run() async {
        let ready = await waitUntil(seconds: 60) { !Library.shared.albums.isEmpty && !Library.shared.isLoading }
        report("the library loaded (\(Library.shared.allTracks.count) songs)", ready)
        guard ready,
              let album = Library.shared.albums.first(where: { $0.tracks.count >= 2 && $0.tracks.allSatisfy { $0.remoteSong == nil } }),
              let song = album.tracks.first
        else {
            report("an album of two or more songs on this device", false)
            return finish()
        }
        AudioPlayer.shared.play(album.tracks, startingAt: 0)
        _ = await waitUntil(seconds: 5) { AudioPlayer.shared.currentTrack?.fileURL == song.fileURL }
        if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
        let originalTitle = song.title
        let originalNumber = song.trackNumber
        let editedTitle = "\(originalTitle) (Get Info)"

        await editSong(song, title: editedTitle, number: 99)
        let edited = Library.shared.allTracks.first { $0.fileURL == song.fileURL }
        report("the library shows the new title and number", edited?.title == editedTitle && edited?.trackNumber == 99)
        report("the queue's playing song took the new title", AudioPlayer.shared.currentTrack?.title == editedTitle)
        let systemTitle = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String
        report("the system Now Playing title is \(systemTitle ?? "nil")", systemTitle == editedTitle)

        await rereadTags(of: song)
        let afterRescan = Library.shared.allTracks.first { $0.fileURL == song.fileURL }
        report("a fresh read of the file's tags leaves the edit standing", afterRescan?.title == editedTitle)

        await editAlbum(album)

        if let current = Library.shared.allTracks.first(where: { $0.fileURL == song.fileURL }) {
            do {
                let session = try await TrackInfoService.open(tracks: [current])
                report("the song is marked as edited by hand", session.editedFields.contains(.title))
                try await TrackInfoService.revert(session)
            } catch {
                report("revert: \(error.localizedDescription)", false)
            }
        }
        let reverted = Library.shared.allTracks.first { $0.fileURL == song.fileURL }
        report(
            "Revert brings back \u{201C}\(originalTitle)\u{201D} \(originalNumber)",
            reverted?.title == originalTitle && reverted?.trackNumber == originalNumber
        )
        report("the playing song went back too", AudioPlayer.shared.currentTrack?.title == originalTitle)
        if let current = Library.shared.allTracks.first(where: { $0.fileURL == song.fileURL }), current.duration >= 45 {
            await exerciseTimes(of: current, queue: Library.shared.albums.first { $0.id == album.id }?.tracks ?? album.tracks)
        } else {
            report("a song of 45 seconds or more for start and stop times", false)
        }
        finish()
    }

    /// Sets the song to start at 0:10 and stop at 0:30, proves the playing item follows at once and a fresh start
    /// lands on 0:10 while paused, then clears both.
    private static func exerciseTimes(of song: Track, queue: [Track]) async {
        guard let engine = (AudioPlayer.shared as? AudioPlayer)?.engine else { return }
        do {
            var session = try await TrackInfoService.open(tracks: [song])
            session.form.startTime = "0:10"
            session.form.stopTime = "0:30"
            report("the sheet takes 0:10 to 0:30 (problem: \(String(describing: session.form.problem)))", session.form.canSave)
            try await TrackInfoService.save(session)
            report("the song keeps its times", SongTimesStore.shared.times(for: song) == SongTimes(startMs: 10_000, stopMs: 30_000))
            report("the playing item stops at \(engine.playingWindow.stop.map { "\($0)" } ?? "the end")", engine.playingWindow.stop == 30)

            AudioPlayer.shared.play(queue, startingAt: queue.firstIndex { $0.fileURL == song.fileURL } ?? 0)
            if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
            let landed = await waitUntil(seconds: 5) { AudioPlayer.shared.currentTime >= 9.9 }
            report(String(format: "a fresh start lands on the start time (%.2f s)", AudioPlayer.shared.currentTime), landed)
            if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }

            var clear = try await TrackInfoService.open(tracks: [song])
            report("the sheet shows 0:10 and 0:30", clear.form.startTime == "0:10" && clear.form.stopTime == "0:30")
            clear.form.startTime = ""
            clear.form.stopTime = ""
            try await TrackInfoService.save(clear)
            report("clearing both plays the song whole", SongTimesStore.shared.times(for: song).isEmpty && engine.playingWindow.stop == nil)
        } catch {
            report("start and stop: \(error.localizedDescription)", false)
        }
    }

    private static func editSong(_ song: Track, title: String, number: Int) async {
        do {
            var session = try await TrackInfoService.open(tracks: [song])
            session.form.title = title
            session.form.trackNumber = String(number)
            report("the sheet can save (problem: \(String(describing: session.form.problem)))", session.form.canSave)
            try await TrackInfoService.save(session)
        } catch {
            report("save: \(error.localizedDescription)", false)
        }
    }

    private static func rereadTags(of song: Track) async {
        guard song.remoteSong == nil else { return }
        let path = LibraryPaths.relativePath(of: song.fileURL)
        let read = await AudioMetadataReader.read(from: song.fileURL)
        let refresh = TrackMetadataRefresh(
            title: read.title ?? song.title, artist: read.artist ?? song.artist, albumTitle: read.albumTitle ?? song.albumTitle,
            albumArtist: read.albumArtist, trackNumber: read.trackNumber, duration: read.duration, artworkData: nil,
            codec: read.codec, bitDepth: read.bitDepth, sampleRate: read.sampleRate, channels: read.channels
        )
        _ = try? DatabaseManager.shared.refreshMetadata(relativePath: path, with: refresh)
        await Library.shared.reloadFromDatabase()
    }

    private static func editAlbum(_ album: Album) async {
        let originalYear = album.year
        let originalGenre = album.genre
        do {
            var session = try await TrackInfoService.open(tracks: album.tracks, album: album)
            session.form.year = "1999"
            session.form.genre = "Get Info Exercise"
            try await TrackInfoService.save(session)
            let saved = TrackInfoService.album(holdingMostOf: album.tracks)
            report("the album shows year \(saved?.year ?? "nil") and genre \(saved?.genre ?? "nil")",
                   saved?.year == "1999" && saved?.genre == "Get Info Exercise")

            guard let saved else { return }
            var restore = try await TrackInfoService.open(tracks: saved.tracks, album: saved)
            restore.form.year = originalYear ?? ""
            restore.form.genre = originalGenre ?? ""
            try await TrackInfoService.save(restore)
            let back = TrackInfoService.album(holdingMostOf: album.tracks)
            report("the album's year and genre went back", back?.year == originalYear && back?.genre == originalGenre)
        } catch {
            report("album edit: \(error.localizedDescription)", false)
        }
    }

    private static func finish() {
        if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
        MidgarLog.info(failures == 0 ? "TRACK INFO EXERCISE PASSED" : "TRACK INFO EXERCISE FAILED (\(failures))", category: .content)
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
        MidgarLog.info("TrackInfoExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .content)
    }
}
#endif
