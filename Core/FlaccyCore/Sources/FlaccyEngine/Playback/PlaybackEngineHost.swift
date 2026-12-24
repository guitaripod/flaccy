import AVFoundation
import Foundation
import FlaccyCore

public enum PlaybackFeedbackKind: Sendable {
    case light
    case medium
    case selection
}

/// Everything a continuation build needs, snapshotted on the main actor before
/// the work moves off it.
public struct ContinuationRequest: Sendable {
    public let pool: [Track]
    public let queued: [Track]
    public let existing: Set<URL>
    public let seedArtist: String?
    public let seedTrack: Track?

    public init(pool: [Track], queued: [Track], existing: Set<URL>, seedArtist: String?, seedTrack: Track?) {
        self.pool = pool
        self.queued = queued
        self.existing = existing
        self.seedArtist = seedArtist
        self.seedTrack = seedTrack
    }
}

public typealias ContinuationBuilder = @Sendable (ContinuationRequest) async -> [Track]

/// What the app supplies to the engine: the trial gate, the equalizer tap with the song's own volume, the
/// audio session, haptics, Now Playing and scrobbling hooks, and the library
/// facts the engine cannot know (root folder, artwork, track pool).
@MainActor
public protocol PlaybackEngineHost: AnyObject {
    var libraryRoot: URL { get }
    func isPlaybackGated() -> Bool
    func attachEqualizer(to item: AVPlayerItem, for track: Track)
    func remoteAsset(for track: Track) -> AVURLAsset
    /// Whether a song on a server is whole on this device, so `remoteAsset` would open its file rather than a stream.
    func isWholeOnDevice(_ track: Track) -> Bool
    /// Makes the app's audio session the active one. False when the system refuses it.
    @discardableResult
    func activateAudioSession() -> Bool
    /// The person's choice of what happens after another app took the sound.
    var interruptionResume: InterruptionResume { get }
    /// Another app took the sound while music was playing.
    func interruptionDidBegin()
    func playFeedback(_ kind: PlaybackFeedbackKind)
    func playbackStateDidUpdate()
    func trackDidStart(_ track: Track)
    /// `track` goes on from `position`, where it had stopped here or on another device, instead of from its beginning.
    func trackWasPutBack(_ track: Track, at position: TimeInterval)
    func trackWillBeSkipped()
    func trackDidFinishNaturally()
    func playbackDidProgress()
    func artworkIsNeeded(for track: Track)
    func restoredTrack(from record: TrackRecord, artworkByAlbum: inout [String: PlatformImage?]) -> Track
    func libraryTracks() -> [Track]
    /// Where the person set `track` to start and stop playing; nil plays it whole.
    func songTimes(for track: Track) -> SongTimes?
    /// `track` cannot play, for `error` as AVFoundation puts it, and the music moved on, or stopped. It is the `count`th
    /// such song with nothing heard in between.
    func songCouldNotPlay(_ track: Track, inARow count: Int, error: (any Error)?)
}

extension PlaybackEngineHost {

    public func trackWasPutBack(_ track: Track, at position: TimeInterval) {}

    public func songTimes(for track: Track) -> SongTimes? { nil }

    public func isWholeOnDevice(_ track: Track) -> Bool { false }

    public func songCouldNotPlay(_ track: Track, inARow count: Int, error: (any Error)?) {}
}
