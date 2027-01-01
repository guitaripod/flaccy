import CoreGraphics
import FlaccyCore
import Testing

@testable import Flaccy

struct TVFloatingLyricsTests {

    private let layout = TVFloatingLayout(heights: [100, 200, 100, 440, 100, 100, 100, 100])

    @Test func theSungLineStaysWhole() {
        for index in layout.tops.indices {
            let top = layout.tops[index] - layout.offset(singing: index)
            #expect(top >= TVFloatingLayout.edge)
            #expect(top + layout.heights[index] <= TVFloatingLayout.size.height)
        }
    }

    @Test func theNextLineIsInSightBeforeItIsSung() {
        for index in layout.tops.indices.dropLast() {
            let offset = layout.offset(singing: index)
            #expect(layout.visible(at: offset).contains(index + 1))
            #expect(layout.strength(of: index + 1, sung: [index], primary: index, at: offset) > 0.1)
        }
    }

    @Test func linesOutOfThePictureAreNotDrawn() {
        #expect(layout.visible(at: layout.offset(singing: 7)).lowerBound > 0)
        #expect(layout.visible(at: layout.offset(singing: 0)).upperBound < 8)
        #expect(layout.visible(at: 100_000).isEmpty)
        #expect(TVFloatingLayout(heights: []).visible(at: 0).isEmpty)
    }

    /// Three lines after twenty seconds of music, which are line 0.
    private var film: TVFloatingFilm {
        let lines = [(20.0, 24.0), (24, 30), (28, 34)].map { LyricsRawLine(start: $0.0, end: $0.1, text: "la") }
        return TVFloatingFilm(id: 1, title: "Song", artist: "Singer", lights: [], document: .resolve(raw: lines))
    }

    @Test func aLongBeginningShowsTheSongsName() {
        #expect(film.moment(at: 3).now == .card)
        #expect(film.moment(at: 15.9).now == .card)
        #expect(film.moment(at: 16.1).before == .card)
        #expect(film.moment(at: 18) == .init(now: .words(primary: 0, sung: [0]), before: nil, share: 1))
    }

    @Test func aLineMovesInWhenItIsSung() {
        let moving = film.moment(at: 24.2)
        #expect(moving.now == .words(primary: 2, sung: [2]))
        #expect(moving.before == .words(primary: 1, sung: [1]))
        #expect(moving.share > 0.3 && moving.share < 0.6)
        #expect(film.moment(at: 25).before == nil)
    }

    @Test func aVoiceBesideAnotherGoesOutByItself() {
        #expect(film.moment(at: 29).now == .words(primary: 3, sung: [2, 3]))
        #expect(film.moment(at: 30.1).before == .words(primary: 3, sung: [2, 3]))
        #expect(film.moment(at: 31).now == .words(primary: 3, sung: [3]))
    }

    @Test func aCorrectionMovesEveryLine() {
        var late = film
        late.offset = 2
        #expect(late.moment(at: 25).now == .words(primary: 1, sung: [1]))
    }

    @Test func aSongWithoutWordsStaysOnItsName() {
        #expect(TVFloatingFilm(id: 1, title: "", artist: "", lights: []).moment(at: 50) == .init(now: .card, before: nil, share: 1))
    }

    @Test func onlyASkipInTheWindowMovesTheSong() {
        let start = ContinuousClock.now, later = start + .milliseconds(100)
        let last = TVFloatingLyrics.Place(at: start, video: 20, song: 20, plays: true)
        #expect(TVFloatingLyrics.Place(at: later, video: 30.1, song: 20.1, plays: true).hasOnlyVideoJumped(since: last))
        #expect(!TVFloatingLyrics.Place(at: later, video: 20.1, song: 50, plays: true).hasOnlyVideoJumped(since: last))
        #expect(!TVFloatingLyrics.Place(at: start + .seconds(5), video: 25, song: 25, plays: true).hasOnlyVideoJumped(since: last))
    }

    @Test func movesEndWhereTheyShould() {
        #expect(TVFloatingLayout.eased(0) == 0)
        #expect(TVFloatingLayout.eased(1) == 1)
        #expect(TVFloatingLayout.eased(7) == 1)
    }
}
