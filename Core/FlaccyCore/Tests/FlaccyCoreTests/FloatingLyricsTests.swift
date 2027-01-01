import FlaccyCore
import XCTest

final class FloatingLyricsTests: XCTestCase {

    private let layout = FloatingLyricsLayout(heights: [100, 200, 100, 440, 100, 100, 100, 100])

    func testTheSungLineStaysWhole() {
        for index in layout.tops.indices {
            let top = layout.tops[index] - layout.offset(singing: index)
            XCTAssertGreaterThanOrEqual(top, FloatingLyricsLayout.edge(height: layout.height))
            XCTAssertLessThanOrEqual(top + layout.heights[index], layout.height)
        }
    }

    func testTheSungLineStaysWholeInAFlatWindow() {
        for height in [200.0, 300, 399, 400, 1000] {
            let tallest = FloatingLyricsLayout.tallest(height: height)
            let flat = FloatingLyricsLayout(heights: [tallest, 60, tallest], height: height)
            for index in flat.tops.indices {
                let top = flat.tops[index] - flat.offset(singing: index)
                XCTAssertGreaterThanOrEqual(top, 0)
                XCTAssertLessThanOrEqual(top + flat.heights[index], height)
            }
        }
    }

    func testTheNextLineIsInSightBeforeItIsSung() {
        for index in layout.tops.indices.dropLast() {
            let offset = layout.offset(singing: index)
            XCTAssertTrue(layout.visible(at: offset).contains(index + 1))
            XCTAssertGreaterThan(layout.strength(of: index + 1, sung: [index], primary: index, at: offset), 0.1)
        }
    }

    func testLinesOutOfThePictureAreNotDrawn() {
        XCTAssertGreaterThan(layout.visible(at: layout.offset(singing: 7)).lowerBound, 0)
        XCTAssertLessThan(layout.visible(at: layout.offset(singing: 0)).upperBound, 8)
        XCTAssertTrue(layout.visible(at: 100_000).isEmpty)
        XCTAssertTrue(FloatingLyricsLayout(heights: []).visible(at: 0).isEmpty)
    }

    func testMovesEndWhereTheyShould() {
        XCTAssertEqual(FloatingLyricsLayout.eased(0), 0)
        XCTAssertEqual(FloatingLyricsLayout.eased(1), 1)
        XCTAssertEqual(FloatingLyricsLayout.eased(7), 1)
    }

    /// Three lines after twenty seconds of music, which are line 0.
    private var song: FloatingLyricsTimeline {
        let lines = [(20.0, 24.0), (24, 30), (28, 34)].map { LyricsRawLine(start: $0.0, end: $0.1, text: "la") }
        return FloatingLyricsTimeline(document: .resolve(raw: lines))
    }

    func testALongBeginningShowsTheSongsName() {
        XCTAssertEqual(song.moment(at: 3).now, .card)
        XCTAssertEqual(song.moment(at: 15.9).now, .card)
        XCTAssertEqual(song.moment(at: 16.1).before, .card)
        XCTAssertEqual(song.moment(at: 18), .init(now: .words(primary: 0, sung: [0]), before: nil, share: 1))
    }

    func testALineMovesInWhenItIsSung() {
        let moving = song.moment(at: 24.2)
        XCTAssertEqual(moving.now, .words(primary: 2, sung: [2]))
        XCTAssertEqual(moving.before, .words(primary: 1, sung: [1]))
        XCTAssertEqual(moving.share, 0.2 / 0.45, accuracy: 0.001)
        XCTAssertNil(song.moment(at: 25).before)
    }

    func testAVoiceBesideAnotherGoesOutByItself() {
        XCTAssertEqual(song.moment(at: 29).now, .words(primary: 3, sung: [2, 3]))
        XCTAssertEqual(song.moment(at: 30.1).before, .words(primary: 3, sung: [2, 3]))
        XCTAssertEqual(song.moment(at: 31).now, .words(primary: 3, sung: [3]))
    }

    func testACorrectionMovesEveryLine() {
        var late = song
        late.offset = 2
        XCTAssertEqual(late.moment(at: 25).now, .words(primary: 1, sung: [1]))
        XCTAssertEqual(late.nextChange(after: 25), 26)
    }

    func testASongWithoutWordsStaysOnItsName() {
        XCTAssertEqual(FloatingLyricsTimeline().moment(at: 50), .init(now: .card, before: nil, share: 1))
        XCTAssertNil(FloatingLyricsTimeline().nextChange(after: 0))
        XCTAssertFalse(FloatingLyricsTimeline().sings)
    }

    func testNothingMovesBeforeTheNextChange() {
        var time = 0.0
        while let next = song.nextChange(after: time) {
            XCTAssertGreaterThan(next, time)
            let still = song.moment(at: max(next - 0.001, time))
            if next - time > FloatingLyricsTimeline.moves + 0.01 {
                XCTAssertFalse(still.moves)
                XCTAssertEqual(song.moment(at: time + FloatingLyricsTimeline.moves + 0.001).now, still.now)
            }
            time = next
        }
        XCTAssertEqual(time, 34)
    }

    func testItStaysAwayUntilItIsAskedFor() {
        var presence = FloatingLyricsPresence()
        presence.setWords(.timed)
        presence.setPlaying(true, now: 0)
        presence.setAway(true)
        XCTAssertFalse(presence.shows(now: 1))
        presence.open()
        XCTAssertTrue(presence.shows(now: 1))
        presence.setAway(false)
        presence.setWords(.none)
        presence.setPlaying(false, now: 2)
        XCTAssertTrue(presence.shows(now: 1000))
        presence.close()
        XCTAssertFalse(presence.shows(now: 1000))
    }

    func testItComesByItselfOnlyOverWordsWhileFlaccyIsAway() {
        var presence = FloatingLyricsPresence(opensWhenAway: true)
        presence.setAway(false)
        presence.setPlaying(true, now: 0)
        presence.setAway(true)
        XCTAssertFalse(presence.shows(now: 1))
        presence.setWords(.timed)
        XCTAssertTrue(presence.shows(now: 1))
        presence.setWords(.looking)
        XCTAssertTrue(presence.shows(now: 1))
        presence.setWords(.none)
        XCTAssertFalse(presence.shows(now: 1))
        presence.setWords(.timed)
        presence.setAway(false)
        XCTAssertFalse(presence.shows(now: 1))
    }

    func testAPauseSendsItAwayAndTheMusicBringsItBack() {
        var presence = FloatingLyricsPresence(opensWhenAway: true)
        presence.setAway(false)
        presence.setWords(.timed)
        presence.setAway(true)
        presence.setPlaying(false, now: 10)
        presence.setPlaying(false, now: 17)
        XCTAssertTrue(presence.shows(now: 17.9))
        XCTAssertFalse(presence.shows(now: 18))
        presence.setPlaying(true, now: 30)
        XCTAssertTrue(presence.shows(now: 30))
    }

    func testClosedByHandItDoesNotComeBackByItself() {
        var presence = FloatingLyricsPresence(opensWhenAway: true)
        presence.setAway(false)
        presence.setWords(.timed)
        presence.setPlaying(true, now: 0)
        presence.setAway(true)
        presence.close()
        presence.setAway(false)
        presence.setAway(true)
        XCTAssertFalse(presence.shows(now: 1))
        presence.open()
        presence.setAway(false)
        XCTAssertTrue(presence.shows(now: 1))
    }

    func testAnAppThatStartsBehindAnotherWasNotLeft() {
        var presence = FloatingLyricsPresence(opensWhenAway: true)
        presence.setWords(.timed)
        presence.setPlaying(true, now: 0)
        presence.setAway(true)
        XCTAssertFalse(presence.shows(now: 1))
        presence.setAway(false)
        presence.setAway(true)
        XCTAssertTrue(presence.shows(now: 1))
    }
}
