import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Keeps the playing playlist's place on disk and, when the playlist syncs,
/// on Flaccy Server: which song, how far into it, and whether it is playing.
/// Written at once on a track, play/pause or queue change and every ten
/// seconds of listening, so another device can pick the playlist up close to
/// where this one left it.
@MainActor
final class PlaylistPlayheadRecorder {

    static let shared = PlaylistPlayheadRecorder()

    private static let writeInterval: TimeInterval = 10

    private var observing = false
    private var playlistID: Int64?
    private var trackFileURL: String?
    private var lastOffset: TimeInterval = 0
    private var lastPlaying = false

    private init() {}

    func start() {
        guard !observing else { return }
        observing = true
        for name in [
            PlaybackEngine.trackDidChange, PlaybackEngine.playbackStateDidChange,
            PlaybackEngine.queueDidChange, PlaybackEngine.playbackProgressDidChange,
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.notePlayback() }
            }
        }
    }

    private func notePlayback() {
        let player = AudioPlayer.shared
        guard player.playbackContext.kind == .playlist,
              let id = Int64(player.playbackContext.id),
              let track = player.currentTrack else {
            playlistID = nil
            trackFileURL = nil
            return
        }
        let relative = LibraryPaths.relativePath(of: track.fileURL)
        let offset = player.currentTime
        let playing = player.isPlaying
        let sameSong = playlistID == id && trackFileURL == relative
        let moved = abs(offset - lastOffset) >= Self.writeInterval
        guard !sameSong || playing != lastPlaying || moved else { return }
        playlistID = id
        trackFileURL = relative
        lastOffset = offset
        lastPlaying = playing
        let device = ServerSyncService.deviceName
        Task.detached(priority: .utility) {
            do {
                try DatabaseManager.shared.recordPlaylistPlayhead(
                    playlistId: id, trackFileURL: relative, offsetSeconds: offset, playing: playing, device: device
                )
            } catch {
                MidgarLog.error("A playlist playhead was not written: \(error.localizedDescription)", category: .database)
            }
        }
    }
}
