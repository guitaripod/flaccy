import Foundation

/// Why a song could not play, told apart by what the person can do about it.
public enum PlaybackFailure: CaseIterable, Sendable {
    /// Its file is no longer where it was: deleted, moved, or on a drive that is not connected.
    case missing
    /// Its file is there but damaged, or of a kind this device does not decode.
    case unreadable
    /// It streams from a server that did not send it.
    case unsent
}

/// The songs that failed to play one after another, with nothing heard in between. Mirrored in
/// `linux/shared/src/playback_failure.rs`.
///
/// A song that cannot play is left for the next one. A queue whose files are all gone (a drive pulled out, a folder
/// deleted) would be walked to its end that way, and round and round on repeat, so after ``limit`` songs the player
/// stops and goes back to where the run began, the place a later press on play should carry on from.
public struct PlaybackFailureRun: Equatable, Sendable {

    public struct Place: Equatable, Sendable {
        public let index: Int
        public let position: TimeInterval

        public init(index: Int, position: TimeInterval) {
            self.index = index
            self.position = position
        }
    }

    /// The songs in a row that may fail before the player stops trying.
    public static let limit = 20
    /// How much of a song has to be heard before the failures ahead of it are forgotten.
    public static let heardSeconds: TimeInterval = 1

    /// Where the music was when the run began; nil while nothing has failed.
    public private(set) var start: Place?
    public private(set) var count = 0
    private var heard: TimeInterval = 0

    public init() {}

    /// Counts the song at `index` as one that cannot play, `position` seconds in, and answers the index to try next, or
    /// nil when the player should stop.
    public mutating func songFailed(at index: Int, position: TimeInterval, queueCount: Int, repeatsAll: Bool) -> Int? {
        if start == nil { start = Place(index: index, position: position) }
        count += 1
        heard = 0
        guard count < min(Self.limit, queueCount) else { return nil }
        if index + 1 < queueCount { return index + 1 }
        return repeatsAll ? 0 : nil
    }

    /// Takes how far the playing song moved since the last look, and ends the run once enough of the song was heard. A
    /// longer jump is a seek, not music.
    public mutating func played(_ seconds: TimeInterval) {
        guard count > 0, seconds > 0, seconds < Self.heardSeconds else { return }
        heard += seconds
        if heard >= Self.heardSeconds { self = PlaybackFailureRun() }
    }
}
