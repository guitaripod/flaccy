import AVFoundation
import Foundation
import MidgarCore

/// Plays half a minute of songs the library does not have. The queue is paused and otherwise left alone, and the player
/// stops by itself after the last clip.
final class PreviewPlayer {

    /// Half a minute of a song and the name whoever asks for it knows it by.
    struct Clip: Hashable, Sendable {
        let key: String
        let url: URL
    }

    static let shared = PreviewPlayer()

    /// Posted when a clip starts, gives way to the next one or stops.
    static let didChange = Notification.Name("PreviewPlayerDidChange")

    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var waiting: [Clip] = []
    private(set) var currentKey: String?

    private init() {
        NotificationCenter.default.addObserver(forName: AudioPlayer.playbackStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if AudioPlayer.local.isPlaying { PreviewPlayer.shared.stop() }
            }
        }
    }

    func toggle(key: String, url: URL) {
        if currentKey == key {
            stop()
        } else {
            play([Clip(key: key, url: url)])
        }
    }

    /// Plays `clips` one after the other in place of whatever clip was on.
    func play(_ clips: [Clip]) {
        letGo()
        waiting = clips
        if AudioPlayer.local.isPlaying { AudioPlayer.local.togglePlayPause() }
        playNext()
    }

    func stop() {
        guard currentKey != nil else { return }
        letGo()
        changed()
    }

    /// How much of the clip has been heard, from 0 to 1.
    var progress: Double {
        guard let item = player?.currentItem, item.duration.isNumeric, item.duration.seconds > 0 else { return 0 }
        return min(max(item.currentTime().seconds / item.duration.seconds, 0), 1)
    }

    private func playNext() {
        endObserver.map(NotificationCenter.default.removeObserver)
        endObserver = nil
        guard !waiting.isEmpty else { return stop() }
        let clip = waiting.removeFirst()
        let item = AVPlayerItem(url: clip.url)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playNext() }
        }
        let player = player ?? AVPlayer()
        player.replaceCurrentItem(with: item)
        self.player = player
        currentKey = clip.key
        player.play()
        changed()
        MidgarLog.info("Preview started: \(clip.key)", category: .playback)
    }

    private func letGo() {
        endObserver.map(NotificationCenter.default.removeObserver)
        endObserver = nil
        waiting = []
        player?.pause()
        player = nil
        currentKey = nil
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
