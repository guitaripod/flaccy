#if canImport(CoreMedia)
import CoreMedia
#endif
import Foundation

/// A song as the water needs to know it.
public struct ResonanceSong: Sendable, Equatable {
    /// What the song is told from another by.
    public let name: String
    /// Its file on this device, or nil when there is none to read, as while it streams.
    public let file: URL?
    /// Where it starts and stops, in seconds of the file; a nil end is not known.
    public let begins: Double
    public let ends: Double?

    public init(name: String, file: URL?, begins: Double = 0, ends: Double? = nil) {
        self.name = name
        self.file = file
        self.begins = begins
        self.ends = ends
    }
}

/// What plays, what follows it, and the clock that says where in the song a moment is.
public struct ResonanceScore: Sendable {
    public var song: ResonanceSong
    public var next: ResonanceSong?
    public var clock: any ResonanceClock

    public init(song: ResonanceSong, next: ResonanceSong? = nil, clock: any ResonanceClock) {
        self.song = song
        self.next = next
        self.clock = clock
    }
}

/// Says what is heard when. It is asked from the drawing thread, once a frame.
public protocol ResonanceClock: Sendable {
    /// The second of the song that is heard at `moment` on the display's clock (`CACurrentMediaTime`), or nil while the
    /// song stands still.
    func second(at moment: Double) -> Double?
    /// How many columns the clock may be off without the song having jumped.
    var looseness: Int { get }
}

#if canImport(CoreMedia)
/// The clock of the song the player plays, which is the one a film's pictures would be shown by: the water is as well in step
/// with the sound as those are, whatever it is played on.
public struct ResonanceTimebaseClock: ResonanceClock, @unchecked Sendable {
    private let timebase: CMTimebase
    public let looseness = 2

    public init(_ timebase: CMTimebase) {
        self.timebase = timebase
    }

    public func second(at moment: Double) -> Double? {
        guard CMTimebaseGetEffectiveRate(timebase) > 0 else { return nil }
        let asked = CMTime(seconds: moment, preferredTimescale: 1_000_000_000)
        let second = CMSyncConvertTime(asked, from: CMClockGetHostTimeClock(), to: timebase).seconds
        return second.isFinite ? second : nil
    }
}
#endif

/// A clock that runs on from a place reported now and then, for a song another device plays.
public struct ResonanceReportedClock: ResonanceClock, Equatable {
    public let second: Double
    public let moment: Double
    public let isRunning: Bool
    public let looseness = 18

    public init(second: Double, moment: Double, isRunning: Bool) {
        self.second = second
        self.moment = moment
        self.isRunning = isRunning
    }

    public func second(at moment: Double) -> Double? {
        isRunning ? second + moment - self.moment : nil
    }
}
