import AVFoundation
import MidgarCore
import FlaccyCore

/// The platform-neutral playback engine: queue, shuffle and repeat, the
/// AVQueuePlayer and its preloaded next item for gapless advance, sleep
/// timer, queue persistence and autoplay continuation. Everything that
/// touches the app (Now Playing, remote commands, the trial gate, scrobbling,
/// the equalizer, haptics, library artwork) goes through `PlaybackEngineHost`.
@MainActor
public final class PlaybackEngine {

    public static let playbackStateDidChange = Notification.Name("com.midgarcorp.flaccy.PlaybackStateDidChange")
    public static let trackDidChange = Notification.Name("com.midgarcorp.flaccy.TrackDidChange")
    public static let playbackProgressDidChange = Notification.Name("com.midgarcorp.flaccy.PlaybackProgressDidChange")
    public static let shuffleRepeatDidChange = Notification.Name("com.midgarcorp.flaccy.ShuffleRepeatDidChange")
    public static let queueDidChange = Notification.Name("com.midgarcorp.flaccy.QueueDidChange")
    public static let sleepTimerDidUpdate = Notification.Name("com.midgarcorp.flaccy.SleepTimerDidUpdate")
    /// Posted once a launch's queue restore has finished, whether or not it
    /// found anything to put back.
    public static let queueRestoreDidFinish = Notification.Name("com.midgarcorp.flaccy.QueueRestoreDidFinish")

    var player: AVQueuePlayer?
    var volumeGlide: Task<Void, Never>?
    var timeObserver: Any?
    var timeControlObservation: NSKeyValueObservation?
    var currentItemObservation: NSKeyValueObservation?
    var playingItem: AVPlayerItem?
    var preloadedItem: AVPlayerItem?
    var preloadedIndex: Int?
    var pendingSmoothSeek: PendingSmoothSeek?
    var pendingSmoothSeekTask: Task<Void, Never>?
    var smoothSeekSerial = 0
    static let smoothSeekRetryDelay: Duration = .milliseconds(50)
    /// How often the playing song was built again after failing, and the preloaded one behind it; both start over
    /// with every new song.
    var playingItemRecoveries = 0
    var preloadedItemRecoveries = 0
    /// The songs that could not play since one was last heard, and the file the first of them was to play from.
    var failureRun = PlaybackFailureRun()
    var failureRunStart: URL?

    var sleepTimer: Timer?
    public internal(set) var sleepTimerRemaining: TimeInterval?
    public internal(set) var sleepAtEndOfTrack = false

    var originalQueue: [Track] = []
    var lastKnownPlaybackPosition: TimeInterval = 0
    /// True while the queue a previous launch saved is being read back, the
    /// window in which an empty queue only means it is not back yet.
    public internal(set) var isRestoringQueue: Bool = false
    var wasPlayingBeforeInterruption = false
    var userPausedPlayback = false {
        didSet {
            if userPausedPlayback { wasPlayingBeforeInterruption = false }
        }
    }

    public internal(set) var queue: [Track] = [] {
        didSet { queueRevision &+= 1 }
    }
    /// Names the queue for Play On: a new one whenever the queue is replaced or reshuffled, so another device's command for an
    /// entry of the old order is refused instead of landing on a different song.
    public internal(set) var queueIdentity = UUID().uuidString
    /// Counts the edits of the queue, for Play On to tell another device its queue changed.
    public internal(set) var queueRevision: Int64 = 0
    public internal(set) var currentIndex: Int = 0
    public internal(set) var isPlaying: Bool = false {
        didSet {
            if isPlaying { wasPlayingBeforeInterruption = false }
        }
    }
    public internal(set) var shuffleEnabled: Bool = false
    public internal(set) var repeatMode: RepeatMode = .off
    public internal(set) var playbackContext: PlaybackContext = .anonymousQueue
    public internal(set) var queueSavedAt: Date?

    let autoplayDefaultsKey = "flaccy.autoplaySimilarWhenQueueEnds"
    var stationSeedArtist: String?
    var autoplayContinuationInFlight = false
    /// How many tracks from the end the similar-music continuation starts building.
    /// A station pass scans the whole library and reads play counts, so on a large
    /// library two tracks of runway can expire before the queue drains — and the
    /// exhaustion fallback only runs once the audio has already stopped.
    static let autoplayContinuationLookahead = 3
    var pendingQueueExhaustion = false
    /// Runs while the rest of a moved queue is on its way, and gives up on it after a while.
    var restOfMovedQueue: Task<Void, Never>?

    public weak var host: (any PlaybackEngineHost)?

    public var continuationBuilder: ContinuationBuilder = { _ in [] }

    /// When enabled, an exhausted queue is extended with a similar-artist / most-played
    /// continuation instead of stopping, so music never just ends. Persisted; default on.
    public var autoplaySimilarWhenQueueEnds: Bool {
        get { UserDefaults.standard.object(forKey: autoplayDefaultsKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: autoplayDefaultsKey)
            MidgarLog.info("Autoplay similar when queue ends set to \(newValue)", category: .playback)
        }
    }

    public var currentTrack: Track? {
        guard !queue.isEmpty, currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    /// Reads off `playingItem` rather than the queue player so the value never
    /// jumps to the preloaded next item during the auto-advance window, where
    /// `player.currentItem` has already switched but bookkeeping hasn't. A song that failed stays at the second it had
    /// reached, whatever its item says now.
    public var currentTime: TimeInterval {
        if playingItemHasFailed { return lastKnownPlaybackPosition }
        guard let item = playingItem ?? player?.currentItem else { return 0 }
        if let opensAt = (item as? TrackPlayerItem)?.opensAt { return opensAt }
        let t = CMTimeGetSeconds(item.currentTime())
        return t.isFinite && t >= 0 ? t : 0
    }

    /// Anchored to `playingItem` for the same auto-advance-race reason as
    /// `currentTime`, and falls back to the track's metadata duration while the
    /// asset is still loading (an unresolved AVPlayerItem reports indefinite),
    /// so the timeline never shows a stale or zero total.
    public var duration: TimeInterval {
        if let item = playingItem ?? player?.currentItem {
            let d = CMTimeGetSeconds(item.duration)
            if d.isFinite, d > 0 { return d }
        }
        return currentTrack?.duration ?? 0
    }

    public init() {
        registerPlayerItemObservers()
        #if canImport(UIKit)
        registerAudioSessionObservers()
        #endif
    }

    /// Registers the item handlers. AVPlayerItem may post these on another thread, so both handlers are `nonisolated`
    /// and hop to the main queue before touching the engine.
    private func registerPlayerItemObservers() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleItemFailedToPlayToEnd(_:)), name: .AVPlayerItemFailedToPlayToEndTime, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleItemDidPlayToEnd(_:)), name: .AVPlayerItemDidPlayToEndTime, object: nil
        )
    }

    func applyPlaybackState(_ playing: Bool) {
        isPlaying = playing
        host?.playbackStateDidUpdate()
        postOnMain(PlaybackEngine.playbackStateDidChange)
    }

    /// Delivers every state notification on the main thread. AVFoundation
    /// delivers KVO and seek/end callbacks on internal CoreMedia queues, so a
    /// synchronous post from there would call AppKit observers (menu bar,
    /// transport, now playing) off the main thread and crash.
    func postOnMain(_ name: Notification.Name) {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: nil)
            }
        }
    }

    func playbackIsGated() -> Bool {
        host?.isPlaybackGated() ?? false
    }

    public func play(_ tracks: [Track], startingAt index: Int) {
        play(tracks, startingAt: index, stationSeed: nil)
    }

    public func play(_ tracks: [Track], startingAt index: Int, context: PlaybackContext?) {
        play(tracks, startingAt: index, stationSeed: nil, context: context)
    }

    /// Starts `tracks` at `index`, then moves `offset` seconds into that song,
    /// which is how a playlist picks up where it was left.
    public func play(_ tracks: [Track], startingAt index: Int, offset: TimeInterval, context: PlaybackContext?) {
        play(tracks, startingAt: index, stationSeed: nil, context: context)
        guard offset > 0, queue.indices.contains(index) else { return }
        seek(to: offset)
        if let track = currentTrack { host?.trackWasPutBack(track, at: offset) }
    }

    /// Every queue replacement flows through here so the autoplay-continuation
    /// seed is deterministically set for stations and cleared for ordinary
    /// plays, never leaking a stale station artist into unrelated listening.
    /// A queue started without a named context is named by its contents.
    public func play(_ tracks: [Track], startingAt index: Int, stationSeed: String?, context: PlaybackContext? = nil) {
        guard !tracks.isEmpty, index >= 0, index < tracks.count else { return }
        if playbackIsGated() { return }
        stationSeedArtist = stationSeed
        playbackContext = context ?? Self.derivedContext(for: tracks)
        host?.trackWillBeSkipped()
        queueIdentity = UUID().uuidString
        originalQueue = tracks
        if shuffleEnabled {
            let currentTrack = tracks[index]
            var remaining = tracks
            remaining.remove(at: index)
            remaining = historyAwareShuffle(remaining)
            queue = [currentTrack] + remaining
            currentIndex = 0
        } else {
            queue = tracks
            currentIndex = index
        }
        host?.playFeedback(.medium)
        loadTrack(at: currentIndex)
        postOnMain(PlaybackEngine.queueDidChange)
    }

    public func togglePlayPause() {
        wasPlayingBeforeInterruption = false
        guard let player else {
            if playbackIsGated() { return }
            if queue.indices.contains(currentIndex) {
                host?.playFeedback(.light)
                loadTrack(at: currentIndex)
            }
            return
        }
        host?.playFeedback(.light)
        if !isPlaying, playbackIsGated() { return }
        if !isPlaying, playingItemHasFailed {
            playFailedSong()
            return
        }
        if !isPlaying, player.currentItem == nil, queue.indices.contains(currentIndex) {
            loadTrack(at: currentIndex)
            return
        }
        if isPlaying {
            userPausedPlayback = true
            player.pause()
        } else {
            userPausedPlayback = false
            host?.activateAudioSession()
            player.play()
        }
        applyPlaybackState(!isPlaying)
    }

    public func nextTrack() {
        host?.trackWillBeSkipped()
        guard currentIndex + 1 < queue.count else {
            if repeatMode == .all && !queue.isEmpty {
                host?.playFeedback(.selection)
                loadTrack(at: 0)
            } else {
                userPausedPlayback = true
                player?.pause()
                applyPlaybackState(false)
            }
            return
        }
        host?.playFeedback(.selection)
        loadTrack(at: currentIndex + 1)
    }

    public func previousTrack() {
        let start = playingItem?.songStartTime ?? .zero
        if currentTime > CMTimeGetSeconds(start) + 3 {
            host?.playFeedback(.selection)
            startOver(from: start)
            return
        }
        host?.trackWillBeSkipped()
        guard currentIndex > 0 else {
            startOver(from: start)
            return
        }
        host?.playFeedback(.selection)
        loadTrack(at: currentIndex - 1)
    }

    /// Goes back to where the playing song begins. One that failed has no item left that could move, so its place does,
    /// which is where the next press on play carries on from.
    private func startOver(from start: CMTime) {
        guard !playingItemHasFailed else {
            lastKnownPlaybackPosition = CMTimeGetSeconds(start)
            host?.playbackStateDidUpdate()
            postOnMain(PlaybackEngine.playbackProgressDidChange)
            return
        }
        player?.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.host?.playbackStateDidUpdate()
                self?.postOnMain(PlaybackEngine.playbackProgressDidChange)
            }
        }
    }

    public func seek(to time: TimeInterval) {
        let cmTime = CMTime(seconds: time, preferredTimescale: 600)
        seekSmooth(to: cmTime, tolerance: .zero) { _ in }
    }

    public func seekSmooth(to time: CMTime, tolerance: CMTime, completion: @escaping @MainActor (Bool) -> Void) {
        smoothSeekSerial += 1
        let serial = smoothSeekSerial
        failPendingSmoothSeek()
        let target = CMTime(seconds: clampedSeekTarget(CMTimeGetSeconds(time)), preferredTimescale: 600)
        if playingItemHasFailed {
            lastKnownPlaybackPosition = CMTimeGetSeconds(target)
            postOnMain(PlaybackEngine.playbackProgressDidChange)
            Task { @MainActor in completion(true) }
            return
        }
        adoptWholeFile(openingAt: target)
        guard let player, let expectedItem = playingItem else {
            MidgarLog.notice("seekSmooth dropped: no playing item", category: .playback)
            Task { @MainActor in completion(false) }
            return
        }
        if player.currentItem === expectedItem {
            performSmoothSeek(
                serial: serial, player: player, target: target, tolerance: tolerance, completion: completion
            )
            return
        }
        MidgarLog.notice("seekSmooth deferred until the playing item is current", category: .playback)
        pendingSmoothSeek = PendingSmoothSeek(
            serial: serial, item: expectedItem, target: target, tolerance: tolerance,
            completion: completion, retry: SeekRetryState()
        )
        schedulePendingSmoothSeek()
    }

    private func performSmoothSeek(
        serial: Int, player: AVQueuePlayer, target: CMTime, tolerance: CMTime,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        MidgarLog.debug(
            "seekSmooth start serial=\(serial) target=\(CMTimeGetSeconds(target))", category: .playback
        )
        let item = player.currentItem
        if let item { prepare(item, forSeekTo: target) }
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            Task { @MainActor in
                if self?.smoothSeekSerial == serial { (item as? TrackPlayerItem)?.opensAt = nil }
                if finished {
                    self?.host?.playbackStateDidUpdate()
                    self?.postOnMain(PlaybackEngine.playbackProgressDidChange)
                }
                MidgarLog.debug(
                    "seekSmooth finished serial=\(serial) finished=\(finished)", category: .playback
                )
                completion(finished)
            }
        }
    }

    private func schedulePendingSmoothSeek() {
        pendingSmoothSeekTask?.cancel()
        guard let pending = pendingSmoothSeek else { return }
        let fallback = pending.completion
        pendingSmoothSeekTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.smoothSeekRetryDelay)
                guard !Task.isCancelled else { return }
                guard let self else {
                    fallback(false)
                    return
                }
                guard var pending = self.pendingSmoothSeek else {
                    self.pendingSmoothSeekTask = nil
                    return
                }
                if self.playingItem !== pending.item {
                    self.pendingSmoothSeek = nil
                    self.pendingSmoothSeekTask = nil
                    MidgarLog.notice("seekSmooth dropped: playing item changed", category: .playback)
                    pending.completion(false)
                    return
                }
                if let player = self.player, player.currentItem === pending.item {
                    self.pendingSmoothSeek = nil
                    self.pendingSmoothSeekTask = nil
                    self.performSmoothSeek(
                        serial: pending.serial, player: player, target: pending.target,
                        tolerance: pending.tolerance, completion: pending.completion
                    )
                    return
                }
                guard pending.retry.nextAttempt() else {
                    self.pendingSmoothSeek = nil
                    self.pendingSmoothSeekTask = nil
                    MidgarLog.notice(
                        "seekSmooth dropped: playing item never became current", category: .playback
                    )
                    pending.completion(false)
                    return
                }
            }
        }
    }

    func failPendingSmoothSeek() {
        pendingSmoothSeekTask?.cancel()
        pendingSmoothSeekTask = nil
        guard let pending = pendingSmoothSeek else { return }
        pendingSmoothSeek = nil
        MidgarLog.notice("seekSmooth cancelled serial=\(pending.serial)", category: .playback)
        Task { @MainActor in pending.completion(false) }
    }

    func flushPendingSmoothSeekIfReady() {
        guard let pending = pendingSmoothSeek else { return }
        guard let player else { return }
        if player.currentItem === pending.item {
            pendingSmoothSeekTask?.cancel()
            pendingSmoothSeekTask = nil
            pendingSmoothSeek = nil
            performSmoothSeek(
                serial: pending.serial, player: player, target: pending.target,
                tolerance: pending.tolerance, completion: pending.completion
            )
            return
        }
        if playingItem !== pending.item {
            pendingSmoothSeekTask?.cancel()
            pendingSmoothSeekTask = nil
            pendingSmoothSeek = nil
            MidgarLog.notice("seekSmooth dropped: playing item changed", category: .playback)
            pending.completion(false)
        }
    }

    /// Keeps every seek inside the real item bounds, stopping a hair short of
    /// the end so a scrub released at 100% plays out naturally instead of
    /// slamming item-end and force-advancing the queue mid-gesture.
    func clampedSeekTarget(_ time: TimeInterval) -> TimeInterval {
        let total = duration
        guard total > 0 else { return max(0, time) }
        return min(max(0, time), max(0, total - Self.seekEndMargin))
    }
}
