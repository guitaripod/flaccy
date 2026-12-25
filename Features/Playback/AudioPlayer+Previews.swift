import FlaccyCore
import Foundation
import MediaPlayer
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A preview in the system's own controls: while half a minute of a song is on, the lock screen, Control Center, the media
/// keys and the headphones show and work that, and the queue again once it has stopped.
extension AudioPlayer {

    /// How many pixels wide the system is given a preview's cover.
    private static let previewCover = 600

    /// Shows the clip that is on, and answers whether there is one.
    func showPreviewInSystem() -> Bool {
        let previews = PreviewPlayer.shared
        guard let clip = previews.current else {
            previewCover = nil
            return false
        }
        let center = MPNowPlayingInfoCenter.default()
        center.playbackState = previews.isPlaying ? .playing : .paused
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: clip.title,
            MPMediaItemPropertyArtist: [String(localized: "Preview"), clip.artist].joinedByDots(),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: previews.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: previews.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let album = clip.album { info[MPMediaItemPropertyAlbumTitle] = album.title }
        if previews.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = previews.duration }
        if let cover = cover(of: clip) { info[MPMediaItemPropertyArtwork] = mediaItemArtwork(from: cover) }
        center.nowPlayingInfo = info
        syncPreviewCommands()
        return true
    }

    /// The clip's cover once it is in hand; until then it is brought in and the system told again.
    private func cover(of clip: PreviewPlayer.Clip) -> PlatformImage? {
        guard let art = clip.album?.art, !art.isEmpty else { return nil }
        if let previewCover, previewCover.art == art { return previewCover.image }
        previewCover = (art, nil)
        Task { [weak self] in
            guard let image = await DiscoverCovers.shared.cover(art, pixels: Self.previewCover), let self, previewCover?.art == art else { return }
            previewCover = (art, PlatformImage(cover: image))
            updateNowPlayingInfo()
        }
        return nil
    }

    private func syncPreviewCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = PreviewPlayer.shared.hasNext
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.likeCommand.isEnabled = false
        center.likeCommand.isActive = false
    }
}

extension PlatformImage {

    /// A cover of Discover's as the platform's own picture, a pixel to a point.
    convenience init(cover: CGImage) {
        #if os(macOS)
        self.init(cgImage: cover, size: NSSize(width: cover.width, height: cover.height))
        #else
        self.init(cgImage: cover)
        #endif
    }
}
