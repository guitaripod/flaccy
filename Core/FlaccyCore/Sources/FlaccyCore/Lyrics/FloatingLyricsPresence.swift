import Foundation

/// Whether the floating lyrics are on show. They come when they are asked for, and by themselves only for a person who switched
/// that on, over a song that has words to follow, while Flaccy is out of sight and the music plays. Mirrored in Rust as
/// `linux/shared/src/lyrics/floating.rs`.
public struct FloatingLyricsPresence: Equatable, Sendable {

    /// What is known of the playing song's words.
    public enum Words: Equatable, Sendable {
        /// Still being looked for, which leaves everything as it was.
        case looking
        case timed
        case none
    }

    /// How long the music may pause before a window that came by itself goes.
    public static let patience: TimeInterval = 8

    /// The person's setting: open when Flaccy is left.
    public var opensWhenAway: Bool
    public private(set) var isAway = false
    /// Flaccy was in front once: an app that is still starting is out of sight too, and nobody left it.
    private var wasHere = false
    private var wasOpened = false
    /// Closed by hand, which keeps it from coming back by itself until it is opened by hand again.
    private var wasClosed = false
    private var hasWords = false
    private var silentSince: TimeInterval?

    public init(opensWhenAway: Bool = false) {
        self.opensWhenAway = opensWhenAway
    }

    public mutating func open() {
        wasOpened = true
        wasClosed = false
    }

    public mutating func close() {
        wasOpened = false
        wasClosed = true
    }

    public mutating func setAway(_ away: Bool) {
        wasHere = wasHere || !away
        isAway = away && wasHere
    }

    public mutating func setWords(_ words: Words) {
        guard words != .looking else { return }
        hasWords = words == .timed
    }

    /// Notes at `now`, in seconds of any clock, whether the music plays.
    public mutating func setPlaying(_ plays: Bool, now: TimeInterval) {
        silentSince = plays ? nil : silentSince ?? now
    }

    /// Whether the window is there because nobody asked for it this time.
    public var cameByItself: Bool { !wasOpened }

    public func shows(now: TimeInterval) -> Bool {
        if wasOpened { return true }
        let isHeard = silentSince.map { now - $0 < Self.patience } ?? true
        return opensWhenAway && isAway && !wasClosed && hasWords && isHeard
    }
}
