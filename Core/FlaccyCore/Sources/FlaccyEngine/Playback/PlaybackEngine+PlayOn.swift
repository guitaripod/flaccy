import AVFoundation
import FlaccyCore
import MidgarCore

extension PlaybackEngine {

    /// Why music another device moved here was not taken.
    public enum AdoptRefusal: Error, Sendable {
        /// Playback is locked on this device.
        case gated
        /// The device cannot play now, such as during a call.
        case busy
    }

    /// Takes the queue another device moved here exactly as it came (docs/server/PROTOCOL.md section 9.1): its order, since a
    /// shuffled queue arrives in its played order, its shuffle and repeat, and the song at `index` `position` seconds in, playing
    /// when `play`. Nothing here changes when it is refused.
    public func adoptQueue(
        _ tracks: [Track], startingAt index: Int, position: TimeInterval, play: Bool, shuffle: Bool, repeatMode: RepeatMode,
        context: PlaybackContext?
    ) throws(AdoptRefusal) {
        guard tracks.indices.contains(index) else { return }
        if playbackIsGated() { throw .gated }
        if play, host?.activateAudioSession() == false { throw .busy }
        host?.trackWillBeSkipped()
        stationSeedArtist = nil
        pendingQueueExhaustion = false
        playbackContext = context ?? Self.derivedContext(for: tracks)
        queueIdentity = UUID().uuidString
        originalQueue = tracks
        queue = tracks
        currentIndex = index
        shuffleEnabled = shuffle
        self.repeatMode = repeatMode
        rebuildPlayerPaused(at: position)
        lastKnownPlaybackPosition = position
        if let track = currentTrack { host?.artworkIsNeeded(for: track) }
        postOnMain(PlaybackEngine.trackDidChange)
        postOnMain(PlaybackEngine.queueDidChange)
        postOnMain(PlaybackEngine.shuffleRepeatDidChange)
        if play, let track = currentTrack {
            userPausedPlayback = false
            player?.play()
            applyPlaybackState(true)
            host?.trackDidStart(track)
            scheduleAutoplayContinuationIfNeeded()
        } else {
            postOnMain(PlaybackEngine.playbackStateDidChange)
        }
        MidgarLog.info(
            "Took a moved queue of \(tracks.count) songs at \(index), \(Int(position)) s in, \(play ? "playing" : "paused")",
            category: .playback
        )
    }

    /// Adds the rest of a moved queue behind what is already queued, in the order it came.
    public func appendAdopted(_ tracks: [Track]) {
        guard !tracks.isEmpty, !queue.isEmpty else { return }
        queue.append(contentsOf: tracks)
        originalQueue.append(contentsOf: tracks)
        resyncPreloadedItems()
        postOnMain(PlaybackEngine.queueDidChange)
    }

    /// Moves the playhead `seconds` forward, or back when negative, staying inside the song.
    public func skip(by seconds: TimeInterval) {
        guard currentTrack != nil else { return }
        seek(to: max(0, currentTime + seconds))
    }

    /// The tracks for library rows another device's songs resolved to, with their covers, in order; a missing row stays missing.
    public func tracks(from records: [TrackRecord?]) -> [Track?] {
        guard let host else { return records.map { _ in nil } }
        var artworkByAlbum: [String: PlatformImage?] = [:]
        return records.map { record in record.map { host.restoredTrack(from: $0, artworkByAlbum: &artworkByAlbum) } }
    }
}
