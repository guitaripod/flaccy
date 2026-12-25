import AVFoundation
import FlaccyCore

extension AudioPlayer {

    var queue: [Track] { engine.queue }
    var currentIndex: Int { engine.currentIndex }
    var isPlaying: Bool { engine.isPlaying }
    var isRestoringQueue: Bool { engine.isRestoringQueue }
    var currentTrack: Track? { engine.currentTrack }
    var currentTime: TimeInterval { engine.currentTime }
    var duration: TimeInterval { engine.duration }
    var shuffleEnabled: Bool { engine.shuffleEnabled }
    var repeatMode: RepeatMode { engine.repeatMode }
    var sleepTimerRemaining: TimeInterval? { engine.sleepTimerRemaining }
    var sleepAtEndOfTrack: Bool { engine.sleepAtEndOfTrack }

    var autoplaySimilarWhenQueueEnds: Bool {
        get { engine.autoplaySimilarWhenQueueEnds }
        set { engine.autoplaySimilarWhenQueueEnds = newValue }
    }

    #if os(macOS) || os(tvOS)
    var volume: Float {
        get { engine.volume }
        set { engine.volume = newValue }
    }
    #endif

    var playbackContext: PlaybackContext { engine.playbackContext }
    var resumePoint: ResumePoint? { engine.resumePoint }

    func play(_ tracks: [Track], startingAt index: Int) { play(tracks, startingAt: index, context: nil) }

    /// Starts `tracks`, naming the queue after `context` (or its contents) and
    /// remembering it for Jump Back In.
    func play(_ tracks: [Track], startingAt index: Int, context: PlaybackContext?) {
        engine.play(tracks, startingAt: index, context: context)
        guard engine.queue.count == tracks.count else { return }
        RecentContextStore.shared.record(engine.playbackContext)
    }

    /// Starts `tracks` where a playlist was left: at `index`, `offset` seconds in.
    func play(_ tracks: [Track], startingAt index: Int, offset: TimeInterval, context: PlaybackContext?) {
        engine.play(tracks, startingAt: index, offset: offset, context: context)
        guard engine.queue.count == tracks.count else { return }
        RecentContextStore.shared.record(engine.playbackContext)
    }
    func togglePlayPause() { engine.togglePlayPause() }
    func nextTrack() { engine.nextTrack() }
    func previousTrack() { engine.previousTrack() }
    func seek(to time: TimeInterval) { engine.seek(to: time) }

    func seekSmooth(to time: CMTime, tolerance: CMTime, completion: @escaping @MainActor (Bool) -> Void) {
        engine.seekSmooth(to: time, tolerance: tolerance, completion: completion)
    }

    func toggleShuffle() { engine.toggleShuffle() }
    func cycleRepeatMode() { engine.cycleRepeatMode() }
    func clearUpNext() { engine.clearUpNext() }
    func jumpToIndex(_ index: Int) { engine.jumpToIndex(index) }
    func removeFromQueue(at index: Int) { engine.removeFromQueue(at: index) }
    func handleDeletedTracks(_ urls: Set<URL>) { engine.handleDeletedTracks(urls) }
    func replaceMovedTracks(_ replacements: [URL: Track]) { engine.replaceTracks(replacements) }

    /// Puts the details a Get Info save wrote into the queued copies of those songs, and when the playing song is
    /// one of them, into Now Playing, the lock screen and every view that shows the playing song.
    func adoptEditedTracks(_ replacements: [URL: Track]) {
        let playingWasEdited = currentTrack.map { replacements[$0.fileURL] != nil } ?? false
        engine.replaceTracks(replacements)
        guard playingWasEdited else { return }
        updateNowPlayingInfo()
        NotificationCenter.default.post(name: AudioPlayer.trackDidChange, object: nil)
    }
    func songTimesDidChange() { engine.songTimesDidChange() }
    var trackURLsInUse: [URL] { engine.trackURLsInUse }

    func moveInQueue(from sourceIndex: Int, to destinationIndex: Int) {
        engine.moveInQueue(from: sourceIndex, to: destinationIndex)
    }

    func insertNext(_ track: Track) { engine.insertNext(track) }
    func addToQueue(_ track: Track) { engine.addToQueue(track) }
    func setSleepTimer(minutes: Int) { engine.setSleepTimer(minutes: minutes) }
    func setSleepTimerEndOfTrack() { engine.setSleepTimerEndOfTrack() }
    func cancelSleepTimer() { engine.cancelSleepTimer() }
    func saveQueueState() { engine.saveQueueState() }
    func restoreQueueState() { engine.restoreQueueState() }
}
