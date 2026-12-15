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
                let outcome = try await TrackInfoService.revert(session)
                report("the song's tags revert without failures", outcome.tagFailures.isEmpty)
                if let comments = flacComments(of: song) {
                    let expectedTitle: String? = originalTitle.isEmpty ? nil : originalTitle
                    let expectedNumber: String? = originalNumber > 0 ? String(originalNumber) : nil
                    report(
                        "the file's tags show the original title and number again",
                        comments["TITLE"]?.first == expectedTitle && comments["TRACKNUMBER"]?.first == expectedNumber
                    )
                }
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
        let longest = Library.shared.albums
            .flatMap { album in album.tracks.filter { $0.remoteSong == nil }.map { (song: $0, album: album) } }
            .max { $0.song.duration < $1.song.duration }
        if let longest, longest.song.duration >= 8 {
            await exerciseTimes(of: longest.song, queue: longest.album.tracks)
        } else {
            report("a song of 8 seconds or more for start and stop times (longest \(longest?.song.duration ?? 0) s)", false)
        }
        finish()
    }

    /// Sets the song to start a fifth of the way in and stop at three fifths, in whole seconds, proves the playing
    /// item follows at once and a fresh start lands on the start while paused, then clears both.
    private static func exerciseTimes(of song: Track, queue: [Track]) async {
        guard let engine = (AudioPlayer.shared as? AudioPlayer)?.engine else { return }
        let start = Int(song.duration / 5)
        let stop = Int(song.duration * 3 / 5)
        let startLabel = SongTimes.label(ms: start * 1000)
        let stopLabel = SongTimes.label(ms: stop * 1000)
        let index = queue.firstIndex { $0.fileURL == song.fileURL } ?? 0
        AudioPlayer.shared.play(queue, startingAt: index)
        _ = await waitUntil(seconds: 5) { AudioPlayer.shared.currentTrack?.fileURL == song.fileURL }
        if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
        do {
            var session = try await TrackInfoService.open(tracks: [song])
            session.form.startTime = startLabel
            session.form.stopTime = stopLabel
            report(
                "the sheet takes \(startLabel) to \(stopLabel) (problem: \(String(describing: session.form.problem)))",
                session.form.canSave
            )
            try await TrackInfoService.save(session)
            report(
                "the song keeps its times",
                SongTimesStore.shared.times(for: song) == SongTimes(startMs: start * 1000, stopMs: stop * 1000)
            )
            report(
                "the playing item stops at \(engine.playingWindow.stop.map { "\($0)" } ?? "the end")",
                engine.playingWindow.stop == TimeInterval(stop)
            )

            AudioPlayer.shared.play(queue, startingAt: index)
            if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
            let landed = await waitUntil(seconds: 5) { AudioPlayer.shared.currentTime >= Double(start) - 0.1 }
            report(String(format: "a fresh start lands on the start time (%.2f s)", AudioPlayer.shared.currentTime), landed)
            if AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }

            var clear = try await TrackInfoService.open(tracks: [song])
            report(
                "the sheet shows \(startLabel) and \(stopLabel)",
                clear.form.startTime == startLabel && clear.form.stopTime == stopLabel
            )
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
            let outcome = try await TrackInfoService.save(session)
            report("the song's tags update without failures", outcome.tagFailures.isEmpty)
            if let comments = flacComments(of: song) {
                report(
                    "the file's tags carry the new title and number",
                    comments["TITLE"]?.first == title && comments["TRACKNUMBER"]?.first == String(number)
                )
            }
        } catch {
            report("save: \(error.localizedDescription)", false)
        }
    }

    private static func flacComments(of track: Track) -> [String: [String]]? {
        guard let data = try? Data(contentsOf: track.fileURL), data.starts(with: Array("fLaC".utf8)) else {
            return nil
        }
        return FlacTag.comments(in: data)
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
            let outcome = try await TrackInfoService.save(session)
            report("the album edit's tags update without failures", outcome.tagFailures.isEmpty)
            let saved = TrackInfoService.album(holdingMostOf: album.tracks)
            report("the album shows year \(saved?.year ?? "nil") and genre \(saved?.genre ?? "nil")",
                   saved?.year == "1999" && saved?.genre == "Get Info Exercise")

            guard let saved else { return }
            var restore = try await TrackInfoService.open(tracks: saved.tracks, album: saved)
            restore.form.year = originalYear ?? ""
            restore.form.genre = originalGenre ?? ""
            let restored = try await TrackInfoService.save(restore)
            report("restoring the album's tags updates without failures", restored.tagFailures.isEmpty)
            let back = TrackInfoService.album(holdingMostOf: album.tracks)
            report(
                "the album's year and genre went back to \(originalYear ?? "none") and \(originalGenre ?? "none")"
                    + " (now \(back?.year ?? "none") and \(back?.genre ?? "none"))",
                back?.year == originalYear && back?.genre == originalGenre
            )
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
