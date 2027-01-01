import Testing

@testable import Flaccy

struct TVFloatingLyricsTests {

    @Test func onlyASkipInTheWindowMovesTheSong() {
        let start = ContinuousClock.now, later = start + .milliseconds(100)
        let last = FloatingLyrics.Place(at: start, video: 20, song: 20, plays: true)
        #expect(FloatingLyrics.Place(at: later, video: 30.1, song: 20.1, plays: true).hasOnlyVideoJumped(since: last))
        #expect(!FloatingLyrics.Place(at: later, video: 20.1, song: 50, plays: true).hasOnlyVideoJumped(since: last))
        #expect(!FloatingLyrics.Place(at: start + .seconds(5), video: 25, song: 25, plays: true).hasOnlyVideoJumped(since: last))
    }
}
