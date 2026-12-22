import Foundation
import Testing
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/smart_playlist.rs`: the same songs, rules and expected keys.
struct SmartPlaylistTests {

    static let now: Int64 = 1_800_000_000
    static let day: Int64 = 86_400

    static func song(
        _ key: String, title: String = "Song", artist: String = "Artist", album: String = "Album", albumArtist: String? = nil,
        genre: String? = nil, year: Int? = nil, plays: Int = 0, duration: Double = 200, addedDaysAgo: Int64 = 100,
        playedDaysAgo: Int64? = nil, loved: Bool = false, lossless: Bool = false, disc: Int? = nil, track: Int = 1
    ) -> SmartSong {
        SmartSong(
            key: key, title: title, artist: artist, album: album, albumArtist: albumArtist, genre: genre, year: year,
            plays: plays, duration: duration, dateAdded: now - addedDaysAgo * day,
            lastPlayed: playedDaysAgo.map { now - $0 * day }, loved: loved, lossless: lossless, disc: disc, track: track
        )
    }

    static let library: [SmartSong] = [
        song("a", title: "Halo", artist: "Beyoncé", album: "I Am", genre: "Pop", year: 2008, plays: 12, duration: 261,
             addedDaysAgo: 3, playedDaysAgo: 1, loved: true, lossless: true, track: 2),
        song("b", title: "Hoppípolla", artist: "Sigur Ro\u{301}s", album: "Takk", genre: "Post-Rock", year: 2005, plays: 4,
             duration: 271, addedDaysAgo: 40, playedDaysAgo: 20, lossless: true, track: 4),
        song("c", title: "Glósóli", artist: "Sigur Rós", album: "Takk", genre: "Post-Rock", year: 2005, plays: 4, duration: 375,
             addedDaysAgo: 40, track: 3),
        song("d", title: "Teardrop", artist: "Massive Attack", album: "Mezzanine", albumArtist: "Massive Attack", genre: "Trip Hop",
             year: 1998, plays: 30, duration: 330, addedDaysAgo: 400, playedDaysAgo: 200, loved: true, disc: 1, track: 3),
        song("e", title: "Unknown", artist: "Nobody", album: "Demos", plays: 0, duration: 95, addedDaysAgo: 1),
    ]

    static func keys(_ rules: SmartPlaylistRules) -> [String] {
        rules.songs(from: library, now: now).map(\.key)
    }

    @Test func textFoldsCaseAndAccentsEitherWayTheyAreWritten() {
        #expect(Self.keys(.init(conditions: [.init(field: .artist, op: .contains, text: "beyonce")])) == ["a"])
        #expect(Self.keys(.init(conditions: [.init(field: .artist, op: .is, text: "  SIGUR ROS ")])) == ["c", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .title, op: .beginsWith, text: "hopp")])) == ["b"])
        #expect(Self.keys(.init(conditions: [.init(field: .title, op: .endsWith, text: "SOLI")])) == ["c"])
        #expect(Self.keys(.init(conditions: [.init(field: .genre, op: .doesNotContain, text: "rock")])) == ["a", "d", "e"])
        #expect(Self.keys(.init(conditions: [.init(field: .genre, op: .is, text: "")])) == ["e"])
        #expect(Self.keys(.init(conditions: [.init(field: .albumArtist, op: .isNot, text: "massive attack")])) == ["a", "e", "c", "b"])
    }

    @Test func allNeedsEveryRuleAndAnyNeedsOne() {
        let loved = SmartCondition(field: .loved, op: .isTrue)
        let lossless = SmartCondition(field: .lossless, op: .isTrue)
        #expect(Self.keys(.init(match: .all, conditions: [loved, lossless])) == ["a"])
        #expect(Self.keys(.init(match: .any, conditions: [loved, lossless])) == ["a", "d", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .lossless, op: .isFalse)])) == ["d", "e", "c"])
        #expect(Self.keys(.init()).count == 5)
    }

    @Test func numbersCompareAndASongWithoutAYearOnlyPassesIsNot() {
        #expect(Self.keys(.init(conditions: [.init(field: .year, op: .between, number: 2006, upper: 1998)])) == ["d", "c", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .year, op: .isNot, number: 2005)])) == ["a", "d", "e"])
        #expect(Self.keys(.init(conditions: [.init(field: .year, op: .lessThan, number: 3000)])) == ["a", "d", "c", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .plays, op: .greaterThan, number: 4)])) == ["a", "d"])
        #expect(Self.keys(.init(conditions: [.init(field: .plays, op: .is, number: 4)])) == ["c", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .duration, op: .greaterThan, number: 5)])) == ["d", "c"])
    }

    @Test func datesCountBackFromNowAndANeverPlayedSongIsNotRecent() {
        #expect(Self.keys(.init(conditions: [.init(field: .dateAdded, op: .inTheLast, number: 1, unit: .weeks)])) == ["a", "e"])
        #expect(Self.keys(.init(conditions: [.init(field: .dateAdded, op: .inTheLast, number: 2, unit: .months)])) == ["a", "e", "c", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .lastPlayed, op: .inTheLast, number: 30, unit: .days)])) == ["a", "b"])
        #expect(Self.keys(.init(conditions: [.init(field: .lastPlayed, op: .notInTheLast, number: 30, unit: .days)])) == ["d", "e", "c"])
    }

    @Test func aLimitKeepsTheSongsItsOrderPicksInThatOrder() {
        let mostPlayed = SmartPlaylistRules(limit: .init(count: 3, unit: .songs, by: .mostPlayed))
        #expect(Self.keys(mostPlayed) == ["d", "a", "b"])
        let recent = SmartPlaylistRules(limit: .init(count: 10, unit: .songs, by: .recentlyPlayed))
        #expect(Self.keys(recent) == ["a", "b", "d", "c", "e"])
        let stale = SmartPlaylistRules(limit: .init(count: 10, unit: .songs, by: .leastRecentlyPlayed))
        #expect(Self.keys(stale) == ["c", "e", "d", "b", "a"])
        let added = SmartPlaylistRules(limit: .init(count: 2, unit: .songs, by: .recentlyAdded))
        #expect(Self.keys(added) == ["e", "a"])
        let titles = SmartPlaylistRules(limit: .init(count: 10, unit: .songs, by: .title))
        #expect(Self.keys(titles) == ["c", "a", "b", "d", "e"])
        let albums = SmartPlaylistRules(limit: .init(count: 10, unit: .songs, by: .album))
        #expect(Self.keys(albums) == ["e", "a", "d", "c", "b"])
        let artists = SmartPlaylistRules(limit: .init(count: 10, unit: .songs, by: .artist))
        #expect(Self.keys(artists) == ["a", "d", "e", "c", "b"])
    }

    @Test func aTimeLimitStopsAtTheFirstSongThatDoesNotFit() {
        let tenMinutes = SmartPlaylistRules(limit: .init(count: 10, unit: .minutes, by: .mostPlayed))
        #expect(Self.keys(tenMinutes) == ["d", "a"])
        let oneHour = SmartPlaylistRules(limit: .init(count: 1, unit: .hours, by: .leastPlayed))
        #expect(Self.keys(oneHour) == ["e", "b", "c", "a", "d"])
    }

    @Test func aRandomLimitIsFixedByItsSeed() {
        let first = SmartPlaylistRules(limit: .init(count: 5, unit: .songs, by: .random), seed: 42)
        #expect(Self.keys(first) == Self.keys(first))
        #expect(Self.keys(first) == ["a", "e", "c", "d", "b"])
        let other = SmartPlaylistRules(limit: .init(count: 5, unit: .songs, by: .random), seed: 7)
        #expect(Self.keys(other) == ["d", "b", "c", "e", "a"])
        #expect(SmartRandom.rank("a", seed: 42) == 3_630_054_059_982_681_624)
    }

    @Test func rulesRoundTripThroughTheStoredJSON() {
        let json = #"{"conditions":[{"field":"year","number":1990,"op":"between","upper":1999},{"field":"lastPlayed","number":2,"op":"notInTheLast","unit":"weeks"}],"limit":{"by":"mostPlayed","count":25,"unit":"songs"},"match":"any","seed":99}"#
        let rules = SmartPlaylistRules.decoded(json)
        #expect(rules == SmartPlaylistRules(
            match: .any,
            conditions: [
                .init(field: .year, op: .between, number: 1990, upper: 1999),
                .init(field: .lastPlayed, op: .notInTheLast, number: 2, unit: .weeks),
            ],
            limit: .init(count: 25, unit: .songs, by: .mostPlayed),
            seed: 99
        ))
        #expect(rules.map { SmartPlaylistRules.decoded($0.encoded()) } == rules)
        #expect(SmartPlaylistRules.decoded("{\"match\":\"some\"}") == nil)
    }

    @Test func yearTextReadsItsFirstFourDigits() {
        #expect(SmartSong.year(fromText: "1999") == 1999)
        #expect(SmartSong.year(fromText: " 1977-05-25") == 1977)
        #expect(SmartSong.year(fromText: "99") == nil)
        #expect(SmartSong.year(fromText: "c. 1990") == nil)
        #expect(SmartSong.year(fromText: nil) == nil)
    }

    @Test func aNewFormStartsWithOneArtistRuleAndNeedsANameAndText() {
        var form = SmartPlaylistForm()
        #expect(form.rows.count == 1)
        #expect(form.rows[0].field == .artist && form.rows[0].op == .contains)
        #expect(form.problem == .missingName)
        form.name = "  Mine "
        #expect(form.problem == .missingText(row: 0))
        form.setText("Bjork", row: form.rows[0].id)
        #expect(form.problem == nil)
        form.removeRow(id: form.rows[0].id)
        #expect(form.rows.count == 1)
        #expect(form.cleanedName == "Mine")
    }

    @Test func changingAFieldToAnotherKindStartsTheRuleOver() {
        var form = SmartPlaylistForm(name: "x")
        let id = form.rows[0].id
        form.setText("Bjork", row: id)
        form.setField(.album, row: id)
        #expect(form.rows[0].text == "Bjork" && form.rows[0].op == .contains)
        form.setField(.year, row: id)
        #expect(form.rows[0].text == "" && form.rows[0].op == .is && form.rows[0].shows == .number)
        #expect(form.problem == .badNumber(row: 0))
        form.setOperator(.between, row: id)
        form.setNumber("１９９０", row: id)
        #expect(form.problem == .badNumber(row: 0))
        form.setUpper("1999", row: id)
        #expect(form.problem == nil)
        form.setOperator(.inTheLast, row: id)
        #expect(form.rows[0].op == .between)
        form.setField(.loved, row: id)
        #expect(form.rows[0].op == .isTrue && form.rows[0].shows == .nothing)
        let added = form.addRow()
        #expect(form.rows.last?.id == added && form.rows.last?.field == .loved)
        form.setField(.dateAdded, row: added)
        form.setNumber("2", row: added)
        form.setUnit(.weeks, row: added)
        #expect(form.rules(newSeed: 1)?.conditions == [
            .init(field: .loved, op: .isTrue),
            .init(field: .dateAdded, op: .inTheLast, number: 2, unit: .weeks),
        ])
    }

    @Test func aLimitNeedsACountAndARandomOneKeepsItsSeedUntilTheLimitOrRulesChange() {
        let stored = SmartPlaylistRules(
            conditions: [.init(field: .loved, op: .isTrue)], limit: .init(count: 25, unit: .songs, by: .random), seed: 5
        )
        var form = SmartPlaylistForm(name: "Loved", rules: stored)
        #expect(form.limited && form.limitCount == "25" && form.limitBy == .random)
        form.name = "Loved songs"
        #expect(form.rules(newSeed: 9)?.seed == 5)
        form.limitCount = "0"
        #expect(form.problem == .badLimit)
        form.limitCount = "30"
        #expect(form.rules(newSeed: 9)?.seed == 9)
        form.limited = false
        form.limitCount = ""
        #expect(form.problem == nil)
        #expect(form.rules(newSeed: 9)?.limit == nil)
        #expect(SmartPlaylistForm().rules(newSeed: 3) == nil)
    }
}

/// A whole library's worth of songs, the size Flaccy holds on a real phone, works out without a wait a person sees: a
/// smart playlist opens with its songs instead of an empty page. The budget is for an unoptimised test build; folding
/// text inside every sort comparison took 2.4 s here (1.3 s optimised, over 5 s on an iPhone Air), the fold done once
/// per text takes about 0.1 s (12 ms optimised).
struct SmartPlaylistSpeedTests {

    static let library: [SmartSong] = (0..<11_000).map { index in
        let artists = ["Röyksopp", "Sigur Rós", "Massive Attack", "Beyoncé", "Pearl Jam", "坂本龍一", "Avicii", "  The Weeknd "]
        return SmartPlaylistTests.song(
            "song/\(index).flac", title: "Track \(index % 97) Ångström", artist: artists[index % artists.count],
            album: "Album \(index / 12)", albumArtist: index % 5 == 0 ? "Various Artists" : nil, track: index % 12 + 1
        )
    }

    @Test func plainTextFoldsTheSameAsTheFullFoldWould() {
        var generator = SystemRandomNumberGenerator()
        let alphabet = Array(" \t\n\r\u{0B}\u{0C}AZaz09!~-'()&/.,ÉéÅøß坂\u{301}\u{A0}\u{85}")
        for _ in 0..<5_000 {
            let text = String((0..<Int.random(in: 0...12, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! })
            #expect(SmartText.fold(text) == Self.slowFold(text), "\(text.debugDescription)")
        }
    }

    /// The fold as it reads in prose: trimmed of Unicode white space, combining accents dropped, letters folded and
    /// lowercased one scalar at a time.
    private static func slowFold(_ text: String) -> String {
        var out = ""
        for scalar in SmartText.trimmed(text).unicodeScalars where !(0x300...0x36F).contains(scalar.value) {
            let character = Character(scalar)
            let plain = ["É": "e", "é": "e", "Å": "a", "ø": "o", "ß": "ss"][character]
            out += plain ?? String(scalar).lowercased()
        }
        return out
    }

    @Test func elevenThousandSongsWorkOutWithoutAVisibleWait() {
        let rules = SmartPlaylistRules(conditions: [.init(field: .artist, op: .contains, text: "a")])
        let library = Self.library
        var fastest = Double.infinity
        for _ in 0..<5 {
            let began = Self.threadSeconds()
            let songs = rules.songs(from: library, now: SmartPlaylistTests.now)
            fastest = min(fastest, Self.threadSeconds() - began)
            #expect(songs.count == 4_125)
        }
        #expect(fastest < 0.25, "took \(fastest) s")
    }

    /// The processor time this thread has used, which other work on a busy machine does not add to the way it adds to
    /// a clock on the wall.
    private static func threadSeconds() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
    }
}
