import AVFoundation
import FlaccyCore

/// What is heard and when, for a picture that moves with the music.
extension PlaybackEngine {

    /// The clock of the song that plays, which says what second of it is heard at any moment. Nil while there is no song, or
    /// one that cannot play yet.
    public var playingTimebase: CMTimebase? {
        playingItemHasFailed ? nil : playingItem?.timebase
    }

    /// The song that starts by itself the moment this one ends, with where it starts and stops in seconds. Nil when the music
    /// ends with this one.
    public var upcoming: (track: Track, start: TimeInterval, stop: TimeInterval?)? {
        guard !sleepAtEndOfTrack, let preloadedItem, let preloadedIndex, queue.indices.contains(preloadedIndex) else { return nil }
        let window = Self.window(of: preloadedItem)
        return (queue[preloadedIndex], window.start, window.stop)
    }
}
