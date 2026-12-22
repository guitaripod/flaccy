import Combine
import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Where Now Playing reads covers from: the shared cache, or a stand-in under test.
protocol NowPlayingArtworkSource: AnyObject {
    func artwork(forAlbum title: String, artist: String) -> PlatformImage?
    func thumbnail(forAlbum title: String, artist: String) -> PlatformImage?
    func loadArtwork(forAlbum title: String, artist: String, completion: @escaping (PlatformImage?) -> Void)
}

extension AlbumArtworkCache: NowPlayingArtworkSource {}

final class NowPlayingViewModel {

    struct State {
        let title: String
        let artist: String
        let albumTitle: String
        let artistAlbum: String
        let artwork: PlatformImage?
        let isPlaying: Bool
        let currentTime: TimeInterval
        let duration: TimeInterval
        let currentTimeFormatted: String
        let remainingTimeFormatted: String
    }

    /// Lightweight per-tick payload so the 4×/sec progress cadence never rebuilds
    /// the full `State` (artwork cache lookups + string joins) — only the
    /// scrubber and time labels move on a tick.
    struct Progress {
        let currentTime: TimeInterval
        let duration: TimeInterval
        let currentTimeFormatted: String
        let remainingTimeFormatted: String
    }

    private let audioPlayer: AudioPlaying
    private let artworkCache: NowPlayingArtworkSource
    private var loadingArtworkKey: String?
    /// The album whose cover was asked for and does not exist. Without it a song that has no cover asked again from the
    /// answer to its own question, for as long as it played: a database read, a state and a layout pass each time round,
    /// which iOS ended Flaccy for as runaway CPU use.
    private var coverlessArtworkKey: String?

    let statePublisher = PassthroughSubject<State, Never>()
    let progressPublisher = PassthroughSubject<Progress, Never>()

    init(audioPlayer: AudioPlaying = AudioPlayer.shared, artworkCache: NowPlayingArtworkSource = AlbumArtworkCache.shared) {
        self.audioPlayer = audioPlayer
        self.artworkCache = artworkCache

        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged), name: AudioPlayer.trackDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged), name: AudioPlayer.playbackStateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(progressChanged), name: AudioPlayer.playbackProgressDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(artworkChanged(_:)), name: AlbumArtworkCache.didChangeNotification, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var currentState: State { buildState() }

    var currentProgress: Progress { buildProgress() }

    func togglePlayPause() {
        audioPlayer.togglePlayPause()
    }

    func nextTrack() {
        audioPlayer.nextTrack()
    }

    func previousTrack() {
        audioPlayer.previousTrack()
    }

    func seek(to time: TimeInterval) {
        audioPlayer.seek(to: time)
    }

    private func buildState() -> State {
        let track = audioPlayer.currentTrack
        let current = audioPlayer.currentTime
        let total = audioPlayer.duration
        let remaining = max(0, total - current)

        var artwork: PlatformImage?
        if let track {
            let full = track.artwork
                ?? artworkCache.artwork(forAlbum: track.albumTitle, artist: track.artist)
            artwork = full
                ?? artworkCache.thumbnail(forAlbum: track.albumTitle, artist: track.artist)
            if full == nil { loadArtwork(of: track) }
        }

        return State(
            title: track?.title ?? "",
            artist: track?.artist ?? "",
            albumTitle: track?.albumTitle ?? "",
            artistAlbum: [track?.artist, track?.albumTitle]
                .compactMap { $0 }
                .joined(separator: " — "),
            artwork: artwork,
            isPlaying: audioPlayer.isPlaying,
            currentTime: current,
            duration: total,
            currentTimeFormatted: formatTime(current),
            remainingTimeFormatted: "-\(formatTime(remaining))"
        )
    }

    /// Asks for the playing song's cover once. A cover that arrives redraws the state; one that does not exist is
    /// remembered until another album plays or a cover changes.
    private func loadArtwork(of track: Track) {
        let key = "\(track.albumTitle)\0\(track.artist)"
        guard key != loadingArtworkKey, key != coverlessArtworkKey else { return }
        loadingArtworkKey = key
        coverlessArtworkKey = nil
        artworkCache.loadArtwork(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
            guard let self, loadingArtworkKey == key else { return }
            loadingArtworkKey = nil
            guard image != nil else {
                coverlessArtworkKey = key
                return
            }
            stateChanged()
        }
    }

    private func buildProgress() -> Progress {
        let current = audioPlayer.currentTime
        let total = audioPlayer.duration
        let remaining = max(0, total - current)
        return Progress(
            currentTime: current,
            duration: total,
            currentTimeFormatted: formatTime(current),
            remainingTimeFormatted: "-\(formatTime(remaining))"
        )
    }

    private func formatTime(_ time: TimeInterval) -> String {
        let total = Int(time)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @objc private func stateChanged() {
        statePublisher.send(buildState())
    }

    @objc private func artworkChanged(_ notification: Notification) {
        guard let track = audioPlayer.currentTrack, CoverChange(notification).concerns(track.albumTitle) else { return }
        coverlessArtworkKey = nil
        stateChanged()
    }

    @objc private func progressChanged() {
        progressPublisher.send(buildProgress())
    }
}
