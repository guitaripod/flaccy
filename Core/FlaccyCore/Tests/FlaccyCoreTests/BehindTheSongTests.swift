import XCTest
@testable import FlaccyCore

final class BehindTheSongTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testEveryCardShowsWhenThereIsSomethingToSay() {
        let inputs = BehindTheSongInputs(hasLyrics: true, hasSoundPath: true, artist: "Meridian Wolde", upNextCount: 3)
        XCTAssertEqual(BehindTheSong.cards(inputs), [.lyrics, .you, .sound, .artist, .credits, .upNext])
    }

    func testCardsWithNothingToSayStayAway() {
        let inputs = BehindTheSongInputs(hasLyrics: false, hasSoundPath: false, artist: "  ", upNextCount: 0)
        XCTAssertEqual(BehindTheSong.cards(inputs), [.you, .credits])
    }

    func testCreditsNameEveryKnownFactInOrder() {
        let facts = SongCreditFacts(
            artist: " Meridian Wolde ", album: "Parallax Hours", albumArtist: "Various Artists",
            trackNumber: 3, trackCount: 11, discNumber: 2, discCount: 2, year: 2023, genre: "Progressive",
            codec: "flac", bitDepth: 24, sampleRate: 96_000, channels: 2, bytes: 61_000_000, seconds: 371,
            server: "arch"
        )
        XCTAssertEqual(BehindTheSong.credits(facts), [
            CreditLine(.performer, .text("Meridian Wolde")),
            CreditLine(.albumArtist, .text("Various Artists")),
            CreditLine(.album, .text("Parallax Hours")),
            CreditLine(.track, .position(3, of: 11)),
            CreditLine(.disc, .position(2, of: 2)),
            CreditLine(.released, .year(2023)),
            CreditLine(.genre, .text("Progressive")),
            CreditLine(.file, .file(codec: "FLAC", bitDepth: 24, sampleRate: 96_000, channels: 2)),
            CreditLine(.size, .bytes(61_000_000)),
            CreditLine(.length, .seconds(371)),
            CreditLine(.source, .text("arch")),
        ])
    }

    func testCreditsLeaveOutWhatTheLibraryDoesNotKnow() {
        let facts = SongCreditFacts(
            artist: "Virelle", album: "", albumArtist: "virelle", trackNumber: 0, discNumber: 1, discCount: 1,
            year: 12, genre: " ", codec: nil, bytes: 0, seconds: 0
        )
        XCTAssertEqual(BehindTheSong.credits(facts), [CreditLine(.performer, .text("Virelle"))])
    }

    func testATotalSmallerThanThePositionIsDropped() {
        let facts = SongCreditFacts(artist: "A", album: "B", trackNumber: 14, trackCount: 12, discNumber: 3, discCount: nil)
        XCTAssertEqual(BehindTheSong.credits(facts), [
            CreditLine(.performer, .text("A")),
            CreditLine(.album, .text("B")),
            CreditLine(.track, .position(14, of: nil)),
            CreditLine(.disc, .position(3, of: nil)),
        ])
    }

    func testUnknownFileDetailsStayUnknown() {
        let facts = SongCreditFacts(artist: "A", album: "", codec: "mp3", bitDepth: 0, sampleRate: 44_100, channels: 0)
        XCTAssertEqual(BehindTheSong.credits(facts).last, CreditLine(.file, .file(codec: "MP3", bitDepth: nil, sampleRate: 44_100, channels: nil)))
    }

    func testKilohertzKeepsOneDecimal() {
        XCTAssertEqual(BehindTheSong.kilohertz(44_100), 44.1)
        XCTAssertEqual(BehindTheSong.kilohertz(96_000), 96)
        XCTAssertEqual(BehindTheSong.kilohertz(352_800), 352.8)
        XCTAssertEqual(BehindTheSong.kilohertz(22_050), 22.1)
    }

    func testTallyCountsEveryPlayButDatesOnlyRealOnes() {
        let plays = [
            SongPlay(timestamp: 900_000_000, duration: 0),
            SongPlay(timestamp: 1_546_300_800, duration: 200),
            SongPlay(timestamp: 1_609_459_200, duration: 0),
            SongPlay(timestamp: 1_640_995_200, duration: 210),
        ]
        let listening = SongListening.tally(plays, throughYear: 2023, calendar: utc)
        XCTAssertEqual(listening.plays, 4)
        XCTAssertEqual(listening.firstTimestamp, 1_546_300_800)
        XCTAssertEqual(listening.lastTimestamp, 1_640_995_200)
        XCTAssertEqual(listening.measuredSeconds, 410)
        XCTAssertEqual(listening.unmeasuredPlays, 2)
        XCTAssertEqual(listening.years.map(\.year), [2019, 2020, 2021, 2022, 2023])
        XCTAssertEqual(listening.years.map(\.plays), [1, 0, 1, 1, 0])
        XCTAssertEqual(listening.seconds(length: 300), 1010)
        XCTAssertEqual(listening.seconds(length: 0), 410 + 2 * ArtistListening.fallbackPlaySeconds)
        XCTAssertEqual(listening.timeline(limit: 2).map(\.year), [2022, 2023])
        XCTAssertEqual(listening.peakYear?.year, 2022)
    }

    func testAnUndatedHistoryHasNoTimeline() {
        let listening = SongListening.tally([SongPlay(timestamp: 0, duration: 0)], throughYear: 2026, calendar: utc)
        XCTAssertEqual(listening.plays, 1)
        XCTAssertNil(listening.firstTimestamp)
        XCTAssertTrue(listening.years.isEmpty)
        XCTAssertNil(listening.daysSinceFirst(now: Date()))
    }

    func testStandingPrefersTheWholeHistoryThenTheArtist() {
        XCTAssertEqual(SongListening().standing, .firstListen)
        XCTAssertEqual(SongListening(plays: 80, rank: 1).standing, .mostPlayed(plays: 80))
        XCTAssertEqual(SongListening(plays: 40, rankInArtist: 1, artistSongsPlayed: 9, rank: 12).standing, .ranked(rank: 12, plays: 40))
        XCTAssertEqual(SongListening(plays: 9, rankInArtist: 1, artistSongsPlayed: 4, rank: 101).standing, .artistFavorite(plays: 9))
        XCTAssertEqual(SongListening(plays: 3, rankInArtist: 1, artistSongsPlayed: 1, rank: 400).standing, .played(plays: 3))
        XCTAssertEqual(SongListening(plays: 3, rankInArtist: 2, artistSongsPlayed: 5, rank: nil).standing, .played(plays: 3))
    }

    func testDaysSinceTheFirstPlay() {
        let listening = SongListening(plays: 1, firstTimestamp: 1_700_000_000)
        XCTAssertEqual(listening.daysSinceFirst(now: Date(timeIntervalSince1970: 1_700_000_000 + 86_400 * 10 + 5)), 10)
        XCTAssertEqual(listening.daysSinceFirst(now: Date(timeIntervalSince1970: 1_600_000_000)), 0)
    }

    private func line(_ start: Double, _ end: Double, _ text: String, interlude: Bool = false) -> LyricsLine {
        LyricsLine(start: start, end: end, text: text, words: [], kind: interlude ? .interlude : .text, background: false)
    }

    private var song: LyricsDocument {
        LyricsDocument(lines: [
            line(5, 9, "First light"),
            line(9, 13, "Over the water"),
            line(13, 20, "", interlude: true),
            line(20, 24, "  "),
            line(24, 28, "Hold the line"),
            line(28, 32, "Carry me home"),
            line(32, 36, "Last word"),
        ])
    }

    func testTheLyricsWindowOpensOnTheFirstLineBeforeTheSongReachesIt() {
        let window = BehindTheSong.lyricsWindow(song, at: 1)
        XCTAssertEqual(window.lines, ["First light", "Over the water", "Hold the line", "Carry me home"])
        XCTAssertNil(window.current)
        XCTAssertEqual(window.position, -1)
        XCTAssertEqual((0..<4).map(window.isLit), [true, false, false, false])
    }

    func testTheLyricsWindowKeepsOneLineBeforeTheOneBeingSung() {
        let first = BehindTheSong.lyricsWindow(song, at: 6)
        XCTAssertEqual(first.lines.first, "First light")
        XCTAssertEqual(first.current, 0)
        let third = BehindTheSong.lyricsWindow(song, at: 25)
        XCTAssertEqual(third.lines, ["Over the water", "Hold the line", "Carry me home", "Last word"])
        XCTAssertEqual(third.current, 1)
        XCTAssertEqual(third.position, 2)
    }

    func testTheLyricsWindowHoldsTheLastSungLineThroughABreak() {
        let window = BehindTheSong.lyricsWindow(song, at: 15)
        XCTAssertEqual(window.position, 1)
        XCTAssertEqual(window.lines.first, "First light")
        XCTAssertEqual(window.current, 1)
    }

    func testTheLyricsWindowShrinksAtTheEnd() {
        let window = BehindTheSong.lyricsWindow(song, at: 40)
        XCTAssertEqual(window.lines, ["Carry me home", "Last word"])
        XCTAssertEqual(window.current, 1)
    }

    func testLyricsWithoutTimingShowTheirOpeningLinesAllLit() {
        let document = LyricsDocument(plain: "Line one\n\n  Line two \nLine three\nLine four\nLine five")
        let window = BehindTheSong.lyricsWindow(document, at: 30)
        XCTAssertEqual(window.lines, ["Line one", "Line two", "Line three", "Line four"])
        XCTAssertNil(window.current)
        XCTAssertTrue((0..<4).allSatisfy(window.isLit))
    }

    func testTheYearChartKeepsSixSlotsUntilTheYearsNeedMore() {
        XCTAssertEqual(BehindTheSong.yearChartSlots(forYears: 2), 6)
        XCTAssertEqual(BehindTheSong.yearChartSlots(forYears: 6), 6)
        XCTAssertEqual(BehindTheSong.yearChartSlots(forYears: 9), 9)
    }
}
