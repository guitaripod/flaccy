import AVFoundation
import MidgarCore
import FlaccyCore

/// What the engine does when an item can no longer play.
///
/// A song that streams from a server fails when the network does, which says nothing about the song, so it is built
/// again from where it stopped a few times; a file on the device gets one more try, since the failure can be the
/// system's. A song that still cannot play is left for the next one, and a run of them stops where it began
/// (`PlaybackFailureRun`). While nobody is listening nothing moves: a song that fails while paused, as one restored at
/// launch whose file is gone, stays where it is until play is pressed.
extension PlaybackEngine {

    /// How many times a song in a file is built again after failing.
    static let fileRecoveries = 1

    /// Whether music should be sounding: nobody paused it and no other app holds the sound.
    var wantsToPlay: Bool { !userPausedPlayback && !isAwaitingInterruptionEnd }

    /// Whether the playing song has failed, which `reloadPlayingItem(at:)` or another song puts right.
    var playingItemHasFailed: Bool {
        guard let playingItem else { return false }
        return playingItem.status == .failed || (playingItem as? TrackPlayerItem)?.hasFailed == true
    }

    /// Whether the player has moved on from a song that never opened. It drops a song that fails, at times before the
    /// item itself says that it did; one that played to its end was ready to play.
    var playingItemNeverOpened: Bool { playingItem?.status == .unknown }

    func handleItemFailed(_ item: AVPlayerItem, error: (any Error)?) {
        if item === playingItem {
            recoverPlayingItem(from: error)
        } else if item === preloadedItem {
            recoverPreloadedItem(item, reason: Self.describe(error))
        }
    }

    /// Answers a failure of the playing song once, however many ways AVFoundation reports it.
    func recoverPlayingItem(from error: (any Error)?) {
        guard let item = playingItem as? TrackPlayerItem, !item.hasFailed, let track = currentTrack else { return }
        item.hasFailed = true
        let reason = Self.describe(error)
        guard wantsToPlay, !Self.isMediaServicesReset(error) else {
            MidgarLog.notice("Item at index \(currentIndex) failed with nothing playing (\(reason)); it waits for play", category: .playback)
            return
        }
        let recoveries = RemoteTrackPath.isRemote(assetURL: track.fileURL) ? RemoteFetchRetry.itemRecoveries : Self.fileRecoveries
        guard playingItemRecoveries < recoveries else {
            MidgarLog.error("Item at index \(currentIndex) cannot play (\(reason))", category: .playback)
            leaveFailedSong(track, error: error)
            return
        }
        playingItemRecoveries += 1
        let position = lastKnownPlaybackPosition
        MidgarLog.notice(
            "Item at index \(currentIndex) failed (\(reason)); building it again at \(Int(position)) s, attempt \(playingItemRecoveries)",
            category: .playback
        )
        reloadPlayingItem(at: position)
    }

    /// Goes on from a song that cannot play to the next one, or stops where the run of such songs began.
    private func leaveFailedSong(_ track: Track, error: (any Error)?) {
        host?.trackWillBeSkipped()
        var run = failureRun
        let next = run.songFailed(
            at: currentIndex, position: lastKnownPlaybackPosition, queueCount: queue.count, repeatsAll: repeatMode == .all
        )
        if run.count == 1 { failureRunStart = track.fileURL }
        host?.songCouldNotPlay(track, inARow: run.count, error: error)
        if let next { loadTrack(at: next, after: run) }
        if playingItemHasFailed { stop(after: run) }
    }

    /// Pauses on the song the run of failures began with, at the second it had reached, so that pressing play once the
    /// drive is back or the server is up carries on from there.
    private func stop(after run: PlaybackFailureRun) {
        failureRun = PlaybackFailureRun()
        var position = lastKnownPlaybackPosition
        if let start = run.start, queue.indices.contains(start.index), queue[start.index].fileURL == failureRunStart {
            currentIndex = start.index
            position = start.position
        }
        MidgarLog.notice("Stopped at index \(currentIndex) after \(run.count) songs in a row could not play", category: .playback)
        rebuildPlayerPaused(at: position)
        if let track = currentTrack {
            host?.trackWasPutBack(track, at: position)
            host?.artworkIsNeeded(for: track)
        }
        postOnMain(PlaybackEngine.trackDidChange)
        postOnMain(PlaybackEngine.playbackStateDidChange)
    }

    /// Tries a song that failed while nothing was playing again, from where it stopped, now that someone wants it.
    func playFailedSong() {
        playingItemRecoveries = 0
        userPausedPlayback = false
        wasPlayingBeforeInterruption = false
        reloadPlayingItem(at: lastKnownPlaybackPosition)
        applyPlaybackState(true)
    }

    /// Builds the playing song's item again and carries on from `position`, playing if music should be sounding.
    func reloadPlayingItem(at position: TimeInterval) {
        guard let player, let track = currentTrack else { return }
        removePlayerObservers()
        let item = makePlayerItem(for: track)
        playingItem = item
        preloadedItem = nil
        preloadedIndex = nil
        player.removeAllItems()
        player.insert(item, after: nil)
        applyStallPolicy()
        preloadNextItem(after: currentIndex)
        if position > 0 {
            item.skipStartTime()
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if wantsToPlay {
            host?.activateAudioSession()
            player.play()
        }
        startTimeObserver()
        host?.playbackStateDidUpdate()
    }

    /// Replaces a preloaded item that failed while it waited, after a pause that grows with each attempt, so the
    /// change of song finds an item that can play.
    func recoverPreloadedItem(_ item: AVPlayerItem, reason: String) {
        guard preloadedItemRecoveries < RemoteFetchRetry.itemRecoveries else {
            MidgarLog.notice("Preloaded item failed again (\(reason)); it is loaded afresh when its turn comes", category: .playback)
            return
        }
        preloadedItemRecoveries += 1
        let attempt = preloadedItemRecoveries
        MidgarLog.notice("Preloaded item failed (\(reason)); preloading it again, attempt \(attempt)", category: .playback)
        DispatchQueue.main.asyncAfter(deadline: .now() + RemoteFetchRetry.preloadDelay(attempt: attempt)) { [weak self] in
            guard let self, let player = self.player, item === self.preloadedItem else { return }
            player.remove(item)
            self.preloadedItem = nil
            self.preloadedIndex = nil
            self.preloadNextItem(after: self.currentIndex)
        }
    }

    /// iOS restarting its media services fails every item there is. `handleMediaServicesReset()` builds the player again
    /// at the same song, so the song is not to blame. The Mac sends no such notice, so there it is a failure like others.
    private static func isMediaServicesReset(_ error: (any Error)?) -> Bool {
        #if canImport(UIKit)
        return (error as? AVError)?.code == .mediaServicesWereReset
        #else
        return false
        #endif
    }

    /// The system's sentence with the codes behind it, which tell failures apart where the sentence is the same for all.
    private static func describe(_ error: (any Error)?) -> String {
        guard let error else { return "unknown" }
        let codes = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
            .prefix(4).map { "\($0.domain) \($0.code)" }
        return "\(error.localizedDescription) [\(codes.joined(separator: ", "))]"
    }
}
