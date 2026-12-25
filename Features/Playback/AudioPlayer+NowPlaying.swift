import Foundation
import MediaPlayer

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension AudioPlayer {

    /// The player the system's own controls show and drive. On a Mac that is the device Play On controls while it controls one,
    /// so the media keys, Control Center and the AirPods in someone's ears work what the window shows; an iPhone's lock screen
    /// belongs to the app that makes the sound, so there it is always this device's own.
    var shownBySystem: AudioPlaying {
        #if os(macOS)
        PlayOnService.shared.target == nil ? self : AudioPlayer.shared
        #else
        self
        #endif
    }

    #if os(macOS)
    /// Follows the device Play On controls, and hands the system's controls back to this Mac's own music when it lets go.
    func followControlledDevice() {
        for name in [PlayOnService.didChange, AudioPlayer.playbackStateDidChange, AudioPlayer.shuffleRepeatDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(controlledDeviceDidChange), name: name, object: nil)
        }
    }

    @objc private func controlledDeviceDidChange() {
        let controls = PlayOnService.shared.target != nil
        guard controls || systemShowsControlledDevice else { return }
        systemShowsControlledDevice = controls
        if let track = shownBySystem.currentTrack { ensureArtworkLoaded(for: track) }
        updateNowPlayingInfo()
    }
    #endif

    func artworkCacheKey(for track: Track) -> String {
        "\(track.albumTitle)\u{0}\(track.artist)"
    }

    /// Media-panel-sized art preferred, thumbnail as a stopgap so system Now
    /// Playing never has to wait for a large decode or sit empty after eviction.
    func resolveArtwork(for track: Track) -> PlatformImage? {
        track.artwork
            ?? AlbumArtworkCache.shared.nowPlayingArtwork(forAlbum: track.albumTitle, artist: track.artist)
            ?? AlbumArtworkCache.shared.thumbnail(forAlbum: track.albumTitle, artist: track.artist)
    }

    func ensureArtworkLoaded(for track: Track) {
        let key = artworkCacheKey(for: track)
        if nowPlayingArtworkKey != key {
            nowPlayingArtworkKey = key
            nowPlayingArtworkImage = nil
        }
        if let resolved = resolveArtwork(for: track) {
            nowPlayingArtworkImage = resolved
        }
        if AlbumArtworkCache.shared.nowPlayingArtwork(forAlbum: track.albumTitle, artist: track.artist) == nil {
            AlbumArtworkCache.shared.loadNowPlayingArtwork(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
                guard let self else { return }
                if let image, self.nowPlayingArtworkKey == key {
                    self.nowPlayingArtworkImage = image
                }
                self.updateNowPlayingInfo()
            }
        }
        if nowPlayingArtworkImage == nil {
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
                guard let self else { return }
                if let image, self.nowPlayingArtworkKey == key, self.nowPlayingArtworkImage == nil {
                    self.nowPlayingArtworkImage = image
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    func mediaItemArtwork(from image: PlatformImage) -> MPMediaItemArtwork {
        let bounds: CGSize
        #if canImport(UIKit)
        bounds = image.size.width > 0 && image.size.height > 0
            ? image.size
            : CGSize(width: 600, height: 600)
        #else
        bounds = image.size.width > 0 && image.size.height > 0
            ? image.size
            : NSSize(width: 600, height: 600)
        #endif
        return MPMediaItemArtwork(boundsSize: bounds) { @Sendable _ in image }
    }

    /// The system playbackState is derived here — the one sink every state
    /// transition already flows through — so paths that mutate `isPlaying`
    /// directly (loadTrack, auto-advance, queue exhaustion) can never leave
    /// the lock-screen / menu-bar Now Playing widget stale.
    func updateNowPlayingInfo() {
        guard !showPreviewInSystem() else { return }
        let center = MPNowPlayingInfoCenter.default()
        let shown = shownBySystem
        center.playbackState = shown.isPlaying ? .playing : .paused

        guard let track = shown.currentTrack else {
            nowPlayingArtworkImage = nil
            nowPlayingArtworkKey = nil
            center.nowPlayingInfo = nil
            syncRemoteCommandState()
            return
        }

        let key = artworkCacheKey(for: track)
        if nowPlayingArtworkKey != key {
            nowPlayingArtworkKey = key
            nowPlayingArtworkImage = nil
        }
        if let resolved = resolveArtwork(for: track) {
            nowPlayingArtworkImage = resolved
        }

        let reportedDuration = shown.duration > 0 ? shown.duration : track.duration
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPMediaItemPropertyPlaybackDuration: reportedDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: shown.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: shown.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: shown.currentIndex,
            MPNowPlayingInfoPropertyPlaybackQueueCount: shown.queue.count,
            MPMediaItemPropertyAlbumTrackNumber: track.trackNumber,
        ]

        if let image = nowPlayingArtworkImage {
            info[MPMediaItemPropertyArtwork] = mediaItemArtwork(from: image)
        } else if let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork] {
            // Keep whatever the system already has rather than blanking art on
            // a progress/pause refresh that lost the cache entry mid-flight.
            info[MPMediaItemPropertyArtwork] = existing
        }

        center.nowPlayingInfo = info
        syncRemoteCommandState()
    }
}
