import AVFoundation
import FlaccyCore
import FlaccyEngine
import Foundation

/// The player every screen drives: this device's own, or, while Play On controls another device, that device. The screens then
/// show its song, queue, playhead, shuffle, repeat, sleep timer and volume and work its controls, and what the person starts
/// plays there. What belongs to this device alone (its files, saved queue, scrobbles and settings) always goes to its own player.
final class PlayOnRoutedPlayer: AudioPlaying {

    private let local: AudioPlayer

    init(local: AudioPlayer) {
        self.local = local
    }

    private var service: PlayOnService { .shared }
    private var remote: Bool { service.target != nil }

    var queue: [Track] { remote ? service.remoteQueue : local.queue }
    var currentIndex: Int { remote ? 0 : local.currentIndex }
    var isPlaying: Bool { remote ? service.remotePlaying : local.isPlaying }
    var isRestoringQueue: Bool { remote ? false : local.isRestoringQueue }
    var currentTrack: Track? { remote ? service.remoteCurrentTrack : local.currentTrack }
    var currentTime: TimeInterval { remote ? TimeInterval(service.remotePositionMs) / 1000 : local.currentTime }
    var duration: TimeInterval { remote ? TimeInterval(service.remoteDurationMs) / 1000 : local.duration }
    var shuffleEnabled: Bool { remote ? service.remoteShuffle : local.shuffleEnabled }
    var repeatMode: RepeatMode { remote ? service.remoteRepeat.mode : local.repeatMode }

    var autoplaySimilarWhenQueueEnds: Bool {
        get { local.autoplaySimilarWhenQueueEnds }
        set { local.autoplaySimilarWhenQueueEnds = newValue }
    }

    var interruptionResume: InterruptionResume {
        get { local.interruptionResume }
        set { local.interruptionResume = newValue }
    }

    func startStation(seedArtist: String) { local.startStation(seedArtist: seedArtist) }
    func startStation(seedTrack: Track) { local.startStation(seedTrack: seedTrack) }
    func playLibraryRadio() { local.playLibraryRadio() }
    func playCrateDig() { local.playCrateDig() }

    var playbackContext: PlaybackContext {
        guard remote else { return local.playbackContext }
        return service.remoteDevice?.now?.context.flatMap { context in
            context.playbackContext ?? PlaybackContext(kind: .album, id: "playon", title: context.title, subtitle: "")
        } ?? .anonymousQueue
    }

    var resumePoint: ResumePoint? { local.resumePoint }

    func play(_ tracks: [Track], startingAt index: Int) {
        play(tracks, startingAt: index, context: nil)
    }

    func play(_ tracks: [Track], startingAt index: Int, context: PlaybackContext?) {
        play(tracks, startingAt: index, offset: 0, context: context)
    }

    func play(_ tracks: [Track], startingAt index: Int, offset: TimeInterval, context: PlaybackContext?) {
        guard service.playsElsewhere(tracks, startingAt: index, offset: offset, context: context) else {
            return offset > 0
                ? local.play(tracks, startingAt: index, offset: offset, context: context)
                : local.play(tracks, startingAt: index, context: context)
        }
        if let context { RecentContextStore.shared.record(context) }
    }

    func togglePlayPause() {
        guard remote else { return local.togglePlayPause() }
        service.ask(service.remotePlaying ? .pause : .play, feedback: .light)
    }

    func nextTrack() {
        guard remote else { return local.nextTrack() }
        service.ask(.next, feedback: .selection)
    }

    func previousTrack() {
        guard remote else { return local.previousTrack() }
        service.ask(.previous, feedback: .selection)
    }

    func seek(to time: TimeInterval) {
        guard remote else { return local.seek(to: time) }
        service.seekRemote(to: time)
    }

    func seekSmooth(to time: CMTime, tolerance: CMTime, completion: @escaping @MainActor (Bool) -> Void) {
        guard remote else { return local.seekSmooth(to: time, tolerance: tolerance, completion: completion) }
        let seconds = CMTimeGetSeconds(time)
        service.seekRemote(to: seconds.isFinite ? seconds : 0)
        completion(true)
    }

    func toggleShuffle() {
        guard remote else { return local.toggleShuffle() }
        service.ask(.shuffle(on: !service.remoteShuffle), feedback: .light)
    }

    func cycleRepeatMode() {
        guard remote else { return local.cycleRepeatMode() }
        service.ask(.repeatMode(PlayOn.Repeat(service.remoteRepeat.mode.next)), feedback: .light)
    }

    func clearUpNext() {
        guard remote else { return local.clearUpNext() }
        service.ask(.clearUpNext, feedback: .medium)
    }

    func jumpToIndex(_ index: Int) {
        guard remote else { return local.jumpToIndex(index) }
        guard index > 0 else { return }
        service.ask(.jump(index: service.remoteIndex(for: index), queueId: service.remoteQueueId), feedback: .selection)
    }

    func removeFromQueue(at index: Int) {
        guard remote else { return local.removeFromQueue(at: index) }
        guard index > 0 else { return }
        service.ask(.remove(index: service.remoteIndex(for: index), queueId: service.remoteQueueId), feedback: .light)
    }

    func moveInQueue(from sourceIndex: Int, to destinationIndex: Int) {
        guard remote else { return local.moveInQueue(from: sourceIndex, to: destinationIndex) }
        guard sourceIndex > 0, destinationIndex > 0, sourceIndex != destinationIndex else { return }
        service.ask(.move(
            from: service.remoteIndex(for: sourceIndex), to: service.remoteIndex(for: destinationIndex), queueId: service.remoteQueueId
        ))
    }

    func insertNext(_ track: Track) {
        guard !service.queuesElsewhere([track], place: .next) else { return }
        local.insertNext(track)
    }

    func addToQueue(_ track: Track) {
        guard !service.queuesElsewhere([track], place: .last) else { return }
        local.addToQueue(track)
    }

    func handleDeletedTracks(_ urls: Set<URL>) { local.handleDeletedTracks(urls) }
    func replaceMovedTracks(_ replacements: [URL: Track]) { local.replaceMovedTracks(replacements) }
    func adoptEditedTracks(_ replacements: [URL: Track]) { local.adoptEditedTracks(replacements) }
    func songTimesDidChange() { local.songTimesDidChange() }
    var trackURLsInUse: [URL] { local.trackURLsInUse }

    #if os(macOS) || os(tvOS)
    var volume: Float {
        get { remote ? Float(service.remoteVolume ?? 0) : local.volume }
        set {
            guard remote else { return local.volume = newValue }
            service.setRemoteVolume(Double(newValue))
        }
    }
    #endif

    var sleepTimerRemaining: TimeInterval? { remote ? service.remoteSleepRemaining : local.sleepTimerRemaining }
    var sleepAtEndOfTrack: Bool { remote ? service.remoteSleep == .endOfSong : local.sleepAtEndOfTrack }

    func setSleepTimer(minutes: Int) {
        guard remote else { return local.setSleepTimer(minutes: minutes) }
        service.ask(.sleep(.minutes(Int64(minutes))), feedback: .light)
    }

    func setSleepTimerEndOfTrack() {
        guard remote else { return local.setSleepTimerEndOfTrack() }
        service.ask(.sleep(.endOfSong), feedback: .light)
    }

    func cancelSleepTimer() {
        guard remote else { return local.cancelSleepTimer() }
        service.ask(.sleep(.cancel), feedback: .light)
    }

    func saveQueueState() { local.saveQueueState() }
    func restoreQueueState() { local.restoreQueueState() }
    func retryPendingScrobbles() async { await local.retryPendingScrobbles() }
}
