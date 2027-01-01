import AVFoundation
import MidgarCore
import FlaccyCore

/// A player item that remembers the `Track.fileURL` it was built for, because the asset behind
/// a song on a server is a cached file or a resource-loader URL, never the track's own URL.
final class TrackPlayerItem: AVPlayerItem {

    let trackURL: URL
    var statusObservation: NSKeyValueObservation?
    var durationObservation: NSKeyValueObservation?
    /// Where the song starts, which the item seeks to once it can play unless something asked for another place first.
    var startTime: CMTime = .zero
    /// Where the person set the song to stop; invalid plays it to its end.
    var stopTime: CMTime = .invalid
    /// The place an item that took over mid-song is on its way to, reported as the time until its seek lands.
    var opensAt: TimeInterval?
    var seeksToStartWhenReady = false
    /// Set when the engine has dealt with this item failing, which AVFoundation reports in up to three ways.
    var hasFailed = false

    init(asset: AVAsset, trackURL: URL) {
        self.trackURL = trackURL
        super.init(asset: asset, automaticallyLoadedAssetKeys: nil)
    }
}

extension AVPlayerItem {

    var sourceTrackURL: URL? { (self as? TrackPlayerItem)?.trackURL }

    /// Where the song starts playing: its start time when the person set one, else its beginning.
    var songStartTime: CMTime { (self as? TrackPlayerItem)?.startTime ?? .zero }

    /// Plays from `position` instead of the song's start time, which a restore or a recovery asks for.
    func skipStartTime() {
        (self as? TrackPlayerItem)?.seeksToStartWhenReady = false
    }
}

extension PlaybackEngine {

    /// The single place an item is built, so the equalizer can attach its tap, and the song's own volume, to every one.
    /// A song on a server gets its asset from the host, which plays the cached file when it
    /// is complete and streams through a resource loader when it is not.
    func makePlayerItem(for track: Track) -> AVPlayerItem {
        let asset: AVAsset
        if RemoteTrackPath.isRemote(assetURL: track.fileURL), let host {
            asset = host.remoteAsset(for: track)
        } else {
            asset = SongAsset.file(at: track.fileURL)
        }
        let item = TrackPlayerItem(asset: asset, trackURL: track.fileURL)
        host?.attachEqualizer(to: item, for: track)
        applySongTimes(host?.songTimes(for: track), of: track, to: item)
        observeStatus(of: item)
        observeDuration(of: item)
        return item
    }

    /// Tells the UI as soon as an item's real duration becomes known, so a
    /// scrubber that opened with an unknown length starts working at once.
    private func observeDuration(of item: TrackPlayerItem) {
        item.durationObservation = item.observe(\.duration, options: [.new]) { [weak self] observed, _ in
            let seconds = CMTimeGetSeconds(observed.duration)
            guard seconds.isFinite, seconds > 0 else { return }
            DispatchQueue.main.async {
                self?.host?.playbackDidProgress()
                self?.postOnMain(PlaybackEngine.playbackProgressDidChange)
            }
        }
    }

    /// Makes `item` start and stop where the person set the song to; empty times play it whole.
    func applySongTimes(_ times: SongTimes?, of track: Track, to item: TrackPlayerItem) {
        let window = (times ?? SongTimes()).within(durationMs: Int(track.duration * 1000))
        item.stopTime = window.stopMs.map { CMTime(value: CMTimeValue($0), timescale: 1000) } ?? .invalid
        item.forwardPlaybackEndTime = item.stopTime
        let start = CMTime(value: CMTimeValue(window.startMs), timescale: 1000)
        let moved = item.startTime != start
        item.startTime = start
        if moved, item.status != .readyToPlay { item.seeksToStartWhenReady = window.startMs > 0 }
    }

    /// Where the playing item starts and stops, in seconds; nil stop plays it to its end.
    public var playingWindow: (start: TimeInterval, stop: TimeInterval?) {
        playingItem.map(Self.window) ?? (0, nil)
    }

    static func window(of item: AVPlayerItem) -> (start: TimeInterval, stop: TimeInterval?) {
        let stop = (item as? TrackPlayerItem)?.stopTime ?? .invalid
        return (CMTimeGetSeconds(item.songStartTime), stop.isValid ? CMTimeGetSeconds(stop) : nil)
    }

    /// Moves the playing and the waiting song to the start and stop times the person just set, so a stop takes
    /// effect at once; the playing song stays where it is rather than jumping to a new start.
    public func songTimesDidChange() {
        let held: [(AVPlayerItem?, Int?)] = [(playingItem, currentIndex), (preloadedItem, preloadedIndex)]
        for case let (item as TrackPlayerItem, index?) in held where queue.indices.contains(index) && queue[index].fileURL == item.trackURL {
            applySongTimes(host?.songTimes(for: queue[index]), of: queue[index], to: item)
        }
    }

    /// Takes an item to its song's start time once it can play, and tells the engine when it can no longer play,
    /// whether it is the one playing or the one waiting behind it. The seek happens on the thread that reports the
    /// status, before the item makes a sound.
    private func observeStatus(of item: TrackPlayerItem) {
        item.statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            if observed.status == .readyToPlay, let item = observed as? TrackPlayerItem, item.seeksToStartWhenReady {
                item.seeksToStartWhenReady = false
                if CMTimeCompare(item.currentTime(), item.startTime) < 0 {
                    item.seek(to: item.startTime, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
                }
            }
            if observed.status == .readyToPlay {
                DispatchQueue.main.async {
                    self?.host?.playbackDidProgress()
                    self?.postOnMain(PlaybackEngine.playbackProgressDidChange)
                }
            }
            guard observed.status == .failed else { return }
            DispatchQueue.main.async { self?.handleItemFailed(observed, error: observed.error) }
        }
    }

    /// A song that streams from a server may run out of bytes for a moment, so the player waits for more instead of
    /// pausing for good; a file on the device never waits, which keeps its start instant and its handover gapless.
    func applyStallPolicy() {
        guard let player else { return }
        let streams = (playingItem?.asset as? AVURLAsset).map { !$0.url.isFileURL } ?? false
        if player.automaticallyWaitsToMinimizeStalling != streams { player.automaticallyWaitsToMinimizeStalling = streams }
    }

    #if DEBUG
    /// `FLACCY_MUTED=1` in a debug launch's environment, for a measurement on a device in a room with people in it.
    private static let playsMuted = ProcessInfo.processInfo.environment["FLACCY_MUTED"] == "1"
    #endif

    func makeConfiguredPlayer(with item: AVPlayerItem) -> AVQueuePlayer {
        let player = AVQueuePlayer(items: [item])
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = sleepAtEndOfTrack ? .pause : .advance
        #if os(macOS) || os(tvOS)
        player.volume = volume
        #endif
        #if DEBUG
        player.isMuted = Self.playsMuted
        player.defaultRate = Float(1 / MidgarFilmPace.factor)
        #endif
        installTimeControlObservation(on: player)
        installCurrentItemObservation(on: player)
        return player
    }

    /// Single authoritative advance path: every change of the queue player's currentItem
    /// (auto-advance at item end, queue exhaustion, repeat-one restart) flows through here,
    /// with all comparisons done against live player state on the main queue so delayed
    /// delivery can never bind bookkeeping to an already-finished item.
    func installCurrentItemObservation(on player: AVQueuePlayer) {
        currentItemObservation = player.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.handleCurrentItemChanged() }
        }
    }

    /// Derives isPlaying from the player's timeControlStatus so system-initiated pauses (route loss, resource contention) keep app and lock-screen state in sync.
    func installTimeControlObservation(on player: AVQueuePlayer) {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let playing = observedPlayer.timeControlStatus != .paused
            DispatchQueue.main.async {
                guard let self, self.isPlaying != playing else { return }
                self.applyPlaybackState(playing)
            }
        }
    }

    func removePlayerObservers() {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
    }

    /// Opens the song at `index` and plays it. `run` holds the songs ahead of it that could not play.
    func loadTrack(at index: Int, after run: PlaybackFailureRun = PlaybackFailureRun()) {
        guard index >= 0, index < queue.count else { return }
        if playbackIsGated() { return }
        failureRun = run
        failPendingSmoothSeek()
        currentIndex = index
        userPausedPlayback = false
        pendingQueueExhaustion = false
        playingItemRecoveries = 0
        preloadedItemRecoveries = 0

        removePlayerObservers()

        let track = queue[index]
        let item = makePlayerItem(for: track)

        playingItem = item
        preloadedItem = nil
        preloadedIndex = nil

        if let player {
            player.removeAllItems()
            player.insert(item, after: nil)
        } else {
            player = makeConfiguredPlayer(with: item)
        }
        applyStallPolicy()

        preloadNextItem(after: index)
        scheduleAutoplayContinuationIfNeeded()

        host?.activateAudioSession()
        player?.play()
        isPlaying = true

        lastKnownPlaybackPosition = 0

        startTimeObserver()

        MidgarLog.info("Load track \(index): \(track.title) - \(track.artist)", category: .playback)
        host?.playbackStateDidUpdate()
        host?.trackDidStart(track)

        postOnMain(PlaybackEngine.trackDidChange)
        postOnMain(PlaybackEngine.playbackStateDidChange)
    }

    /// The queue position the player should be holding ready behind the current
    /// one, honouring repeat-one restarts and repeat-all wrapping.
    func preloadTargetIndex(after index: Int) -> Int? {
        let nextIndex: Int
        if repeatMode == .one {
            nextIndex = index
        } else if index + 1 < queue.count {
            nextIndex = index + 1
        } else if repeatMode == .all && !queue.isEmpty {
            nextIndex = 0
        } else {
            return nil
        }
        return queue.indices.contains(nextIndex) ? nextIndex : nil
    }

    func preloadNextItem(after index: Int) {
        guard let nextIndex = preloadTargetIndex(after: index) else { return }
        let nextItem = makePlayerItem(for: queue[nextIndex])
        if player?.canInsert(nextItem, after: player?.items().last) == true {
            player?.insert(nextItem, after: player?.items().last)
            preloadedItem = nextItem
            preloadedIndex = nextIndex
            MidgarLog.info("Preloaded index \(nextIndex) after \(index)", category: .playback)
        } else {
            MidgarLog.notice("canInsert returned false for track \(nextIndex): \(queue[nextIndex].title)", category: .playback)
        }
    }

    /// True when the item already sitting behind the current one is still the right
    /// one: same queue position, same file, and still the only item queued after it.
    func preloadedItemIsCurrent() -> Bool {
        guard let player, let preloadedItem, let preloadedIndex else { return false }
        guard preloadedIndex == preloadTargetIndex(after: currentIndex) else { return false }
        guard preloadedItem.sourceTrackURL == queue[preloadedIndex].fileURL else { return false }
        let queued = Array(player.items().dropFirst())
        return queued.count == 1 && queued[0] === preloadedItem
    }

    /// Drops every preloaded item after the current one and preloads again, so queue,
    /// shuffle, and repeat mutations can never leave stale audio in the player. A
    /// mutation that leaves the next track unchanged returns early instead: rebuilding
    /// a prerolled item throws away its buffered decoder, and an edit landing near a
    /// track boundary would then hand the transition a cold item and an audible gap.
    func resyncPreloadedItems() {
        guard let player, player.currentItem != nil else { return }
        if preloadedItemIsCurrent() { return }
        for item in player.items().dropFirst() {
            player.remove(item)
        }
        preloadedItem = nil
        preloadedIndex = nil
        preloadNextItem(after: currentIndex)
    }

    func startTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let position = self.currentTime
                self.failureRun.played(position - self.lastKnownPlaybackPosition)
                self.lastKnownPlaybackPosition = position
                self.host?.playbackDidProgress()
                self.postOnMain(PlaybackEngine.playbackProgressDidChange)
            }
        }
    }

    /// Rebuilds the player around the current queue index and leaves playback paused at the given position; shared by queue restore and media-services recovery.
    func rebuildPlayerPaused(at position: TimeInterval) {
        guard let track = currentTrack else { return }
        failPendingSmoothSeek()

        removePlayerObservers()

        let item = makePlayerItem(for: track)
        playingItem = item
        preloadedItem = nil
        preloadedIndex = nil
        if let player {
            player.removeAllItems()
            player.insert(item, after: nil)
        } else {
            player = makeConfiguredPlayer(with: item)
        }
        applyStallPolicy()
        preloadNextItem(after: currentIndex)
        player?.pause()
        isPlaying = false
        userPausedPlayback = true
        lastKnownPlaybackPosition = position

        if position > 0 {
            item.skipStartTime()
            let cmTime = CMTime(seconds: position, preferredTimescale: 600)
            player?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        startTimeObserver()
        host?.playbackStateDidUpdate()
    }
}
