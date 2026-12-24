import FlaccyCore
import XCTest

/// Mirrors the tests in `linux/shared/src/song_times.rs`.
final class SongTimesTests: XCTestCase {

    func testTypedTimesReadAsMilliseconds() {
        XCTAssertEqual(SongTimes.parse("1:05"), 65_000)
        XCTAssertEqual(SongTimes.parse(" 0:30.5 "), 30_500)
        XCTAssertEqual(SongTimes.parse("1:02:03"), 3_723_000)
        XCTAssertEqual(SongTimes.parse("45"), 45_000)
        XCTAssertEqual(SongTimes.parse("2,25"), 2_250)
        XCTAssertEqual(SongTimes.parse("3:5"), 185_000)
        for bad in ["", "1:60", "a", "1::2", "1:", ":30", "1.2:30", "1:30.", "-5", "25:00:00"] {
            XCTAssertNil(SongTimes.parse(bad), bad)
        }
    }

    func testTypedTimesReadInTheDigitsAndSignsOfAnyKeyboard() {
        XCTAssertEqual(SongTimes.parse("\u{0661}:\u{0660}\u{0665}"), 65_000)
        XCTAssertEqual(SongTimes.parse("\u{0660}:\u{0663}\u{0660}\u{066B}\u{0665}"), 30_500)
        XCTAssertEqual(SongTimes.parse("\u{06F0}:\u{06F3}\u{06F0}\u{060C}\u{06F5}"), 30_500)
        XCTAssertEqual(SongTimes.parse("\u{FF11}\u{FF1A}\u{FF10}\u{FF15}\u{FF0E}\u{FF15}"), 65_500)
        XCTAssertEqual(SongTimes.parse("\u{0E51}:\u{0E50}\u{0E55}"), 65_000)
        XCTAssertEqual(SongTimes.parse("\u{200F} 0:30\u{200F}"), 30_000)
        for bad in ["\u{2161}:30", "\u{00BD}", "0:3\u{00B2}", "1\u{066C}5", "\u{0661}:\u{0666}\u{0660}"] {
            XCTAssertNil(SongTimes.parse(bad), bad)
        }
    }

    func testLabelsShowTenthsOnlyWhenSet() {
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(SongTimes.label(ms: 0, locale: english), "0:00")
        XCTAssertEqual(SongTimes.label(ms: 65_000, locale: english), "1:05")
        XCTAssertEqual(SongTimes.label(ms: 30_550, locale: english), "0:30.5")
        XCTAssertEqual(SongTimes.parse(SongTimes.label(ms: 754_300)), 754_300)
    }

    /// The comma is the reader's; in Arabic, whose own decimal sign goes with its own digits, the point stays.
    func testLabelsWriteTheDecimalCommaOfTheReader() {
        XCTAssertEqual(SongTimes.label(ms: 30_550, locale: Locale(identifier: "de_DE")), "0:30,5")
        XCTAssertEqual(SongTimes.label(ms: 30_550, locale: Locale(identifier: "ja_JP")), "0:30.5")
        XCTAssertEqual(SongTimes.label(ms: 30_550, locale: Locale(identifier: "ar_EG")), "0:30.5")
        XCTAssertEqual(SongTimes.parse(SongTimes.label(ms: 754_300, locale: Locale(identifier: "de_DE"))), 754_300)
    }

    func testDocumentsRoundTripAndRefuseNonsense() {
        let times = SongTimes(startMs: 12_000, stopMs: 200_500)
        XCTAssertEqual(times.json, .object(["v": .int(1), "start": .int(12_000), "stop": .int(200_500)]))
        XCTAssertEqual(SongTimes(json: times.json), times)
        XCTAssertEqual(SongTimes(json: .object(["start": .int(5_000), "stop": .null])), SongTimes(startMs: 5_000))
        XCTAssertNil(SongTimes(json: .object(["start": .int(5_000), "stop": .int(5_500)])))
        XCTAssertNil(SongTimes(json: .object(["start": .int(-1)])))
        XCTAssertNil(SongTimes(json: .object(["stop": .string("3:00")])))
        XCTAssertNil(SongTimes(json: .string("x")))
        XCTAssertEqual(SongTimes.scalarKey(songKey: "ab"), "pref/times/ab")
    }

    func testTimesOutsideTheSongPlayItWhole() {
        XCTAssertEqual(SongTimes(startMs: 10_000, stopMs: 300_000).within(durationMs: 200_000), SongTimes(startMs: 10_000))
        XCTAssertEqual(SongTimes(startMs: 250_000).within(durationMs: 200_000), SongTimes())
        XCTAssertEqual(SongTimes(startMs: 250_000).within(durationMs: 0), SongTimes(startMs: 250_000))
    }

    private func form(times: SongTimes = SongTimes(), durationMs: Int = 200_000) -> TrackInfoForm {
        let song = TrackInfoValues(title: "Song", artist: "Artist", albumTitle: "Album", albumArtist: nil, trackNumber: 1, discNumber: nil)
        return TrackInfoForm(songs: [song], year: nil, genre: nil, times: times, durationMs: durationMs)
    }

    func testTheFormSavesTypedTimesAndOnlyWhenTheyChange() {
        var sheet = form(times: SongTimes(startMs: 30_000))
        XCTAssertEqual(sheet.startTime, "0:30")
        XCTAssertEqual(sheet.stopTime, "")
        sheet.startTime = "0:30"
        XCTAssertFalse(sheet.hasChanges)
        sheet.stopTime = "3:00"
        XCTAssertEqual(sheet.timesChange, SongTimes(startMs: 30_000, stopMs: 180_000))
        XCTAssertTrue(sheet.canSave)
        XCTAssertTrue(sheet.edit.isEmpty)
        sheet.startTime = ""
        sheet.stopTime = "3:20"
        XCTAssertEqual(sheet.timesChange, SongTimes(), "a stop at the song's end and an empty start play it whole")
    }

    func testTheFormNamesWhatIsWrongWithATime() {
        var sheet = form()
        sheet.startTime = "abc"
        XCTAssertEqual(sheet.problem, .badStart)
        sheet.startTime = "3:30"
        XCTAssertEqual(sheet.problem, .startPastEnd)
        sheet.startTime = "1:00"
        sheet.stopTime = "4:00"
        XCTAssertEqual(sheet.problem, .stopPastEnd)
        sheet.stopTime = "1:00.5"
        XCTAssertEqual(sheet.problem, .tooShort)
        sheet.stopTime = "x"
        XCTAssertEqual(sheet.problem, .badStop)
        sheet.stopTime = "2:00"
        XCTAssertNil(sheet.problem)
    }

    func testSeveralSongsNeverChangeTimes() {
        let song = TrackInfoValues(title: "Song", artist: "Artist", albumTitle: "Album", albumArtist: nil, trackNumber: 1, discNumber: nil)
        var sheet = TrackInfoForm(songs: [song, song], year: nil, genre: nil)
        sheet.startTime = "0:10"
        XCTAssertNil(sheet.timesChange)
        XCTAssertNil(sheet.problem)
    }
}
