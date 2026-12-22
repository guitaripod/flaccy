import AVFoundation
import MidgarCore
import FlaccyCore

/// Keeps a seek true to the sound. A file opens with precise timing (`SongAsset`), but a stream cannot, since a precise
/// seek would wait for every byte up to its place, so a stream's seeks are guesses until its file is whole.
extension PlaybackEngine {

    static let seekEndMargin: TimeInterval = 0.25

    /// Before a seek, trades a stream whose song has since arrived whole for its file, which seeks to the right place.
    /// The song waiting behind it stays ready.
    func adoptWholeFile(openingAt target: CMTime) {
        guard let player, let track = currentTrack, let streamed = playingItem, player.currentItem === streamed,
              let asset = streamed.asset as? AVURLAsset, !asset.url.isFileURL, host?.isWholeOnDevice(track) == true
        else { return }
        let item = makePlayerItem(for: track)
        guard player.canInsert(item, after: streamed) else { return }
        item.skipStartTime()
        (item as? TrackPlayerItem)?.opensAt = CMTimeGetSeconds(target)
        let resumes = isPlaying
        playingItem = item
        player.insert(item, after: streamed)
        player.remove(streamed)
        applyStallPolicy()
        if resumes { player.play() }
        MidgarLog.info("Seek moved index \(currentIndex) from its stream to its whole file", category: .playback)
    }

    /// Ends the song by the clock after a seek to its very end, where a guessed place would play on past it, and gives
    /// the item back its own stop after a seek to anywhere else.
    func prepare(_ item: AVPlayerItem, forSeekTo target: CMTime) {
        guard let item = item as? TrackPlayerItem else { return }
        if item.opensAt != nil { item.opensAt = CMTimeGetSeconds(target) }
        let length = CMTimeGetSeconds(item.duration)
        let landsOnEnd = length.isFinite && CMTimeGetSeconds(target) >= length - Self.seekEndMargin - 0.01
        let end = !item.stopTime.isValid && landsOnEnd ? item.duration : item.stopTime
        if item.forwardPlaybackEndTime != end { item.forwardPlaybackEndTime = end }
    }
}
