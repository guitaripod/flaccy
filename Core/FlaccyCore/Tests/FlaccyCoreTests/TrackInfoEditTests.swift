import XCTest
@testable import FlaccyCore

final class TrackInfoEditTests: XCTestCase {

    private let song = TrackInfoValues(
        title: "Intro", artist: "M83", albumTitle: "Hurry Up, We're Dreaming", albumArtist: nil, trackNumber: 1, discNumber: nil
    )

    func testCleanedTextFoldsLineBreaksControlsAndSpaces() {
        XCTAssertEqual(TrackInfoRules.cleanedText("  Midnight\n\tCity \u{0007} "), "Midnight City")
        XCTAssertEqual(TrackInfoRules.cleanedText("a   b"), "a b")
        XCTAssertEqual(TrackInfoRules.cleanedText(" \n "), "")
        XCTAssertEqual(TrackInfoRules.cleanedText("Sigur Rós\u{00A0}"), "Sigur Rós")
        XCTAssertEqual(TrackInfoRules.cleanedText("Family 👨\u{200D}👩\u{200D}👧"), "Family 👨\u{200D}👩\u{200D}👧")
    }

    func testCleanedTextCutsAtTheLimit() {
        let long = String(repeating: "a", count: 600)
        XCTAssertEqual(TrackInfoRules.cleanedText(long).count, TrackInfoRules.maxTextLength)
        let spaced = String(repeating: "a", count: 499) + " b"
        XCTAssertEqual(TrackInfoRules.cleanedText(spaced), String(repeating: "a", count: 499))
    }

    func testNumbers() {
        XCTAssertEqual(TrackInfoRules.number(fromText: ""), .none)
        XCTAssertEqual(TrackInfoRules.number(fromText: " 7 "), .value(7))
        XCTAssertEqual(TrackInfoRules.number(fromText: "07/12"), .value(7))
        XCTAssertEqual(TrackInfoRules.number(fromText: "٧"), .value(7))
        XCTAssertEqual(TrackInfoRules.number(fromText: "１２"), .value(12))
        XCTAssertEqual(TrackInfoRules.number(fromText: "Ⅻ"), .invalid)
        XCTAssertEqual(TrackInfoRules.number(fromText: "½"), .invalid)
        XCTAssertEqual(TrackInfoRules.number(fromText: "²"), .invalid)
        XCTAssertEqual(TrackInfoRules.number(fromText: "0"), .invalid)
        XCTAssertEqual(TrackInfoRules.number(fromText: "1000"), .invalid)
        XCTAssertEqual(TrackInfoRules.number(fromText: "7a"), .invalid)
        XCTAssertEqual(TrackInfoRules.number(fromText: "-3"), .invalid)
        XCTAssertEqual(TrackInfoRules.numberText(0), "")
        XCTAssertEqual(TrackInfoRules.numberText(nil), "")
        XCTAssertEqual(TrackInfoRules.numberText(12), "12")
    }

    func testYears() {
        XCTAssertEqual(TrackInfoRules.year(fromText: ""), .none)
        XCTAssertEqual(TrackInfoRules.year(fromText: "1977"), .value("1977"))
        XCTAssertEqual(TrackInfoRules.year(fromText: "1977-05-25"), .value("1977"))
        XCTAssertEqual(TrackInfoRules.year(fromText: "۱۹۷۷"), .value("1977"))
        XCTAssertEqual(TrackInfoRules.year(fromText: "1977-\u{301}05-25"), .value("1977"))
        XCTAssertEqual(TrackInfoRules.year(fromText: "197\u{301}7"), .invalid)
        XCTAssertEqual(TrackInfoRules.year(fromText: "77"), .invalid)
        XCTAssertEqual(TrackInfoRules.year(fromText: "19777"), .invalid)
        XCTAssertEqual(TrackInfoRules.year(fromText: "0999"), .invalid)
        XCTAssertEqual(TrackInfoRules.year(fromText: "Summer"), .invalid)
    }

    func testSharedValue() {
        XCTAssertEqual(TrackInfoRules.shared(["a", "a"]), "a")
        XCTAssertNil(TrackInfoRules.shared(["a", "b"]))
        XCTAssertNil(TrackInfoRules.shared([String]()))
    }

    func testEditBetweenNamesOnlyChangedFields() {
        var edited = song
        edited.title = "Intro (feat. Zola Jesus)"
        edited.discNumber = 1
        let edit = TrackInfoEdit.between(song, edited)
        XCTAssertEqual(edit.fields, [.title, .discNumber])
        XCTAssertEqual(edit.applied(to: song), edited)
    }

    func testFieldBitsNeverChange() {
        XCTAssertEqual(TrackInfoField.title.rawValue, 1)
        XCTAssertEqual(TrackInfoField.artist.rawValue, 2)
        XCTAssertEqual(TrackInfoField.albumTitle.rawValue, 4)
        XCTAssertEqual(TrackInfoField.albumArtist.rawValue, 8)
        XCTAssertEqual(TrackInfoField.trackNumber.rawValue, 16)
        XCTAssertEqual(TrackInfoField.discNumber.rawValue, 32)
        XCTAssertEqual(TrackInfoField.all.rawValue, 63)
    }

    func testUntouchedFormSavesNothing() {
        let form = TrackInfoForm(songs: [song], year: "2011", genre: "Electronic")
        XCTAssertEqual(form.title, "Intro")
        XCTAssertEqual(form.trackNumber, "1")
        XCTAssertEqual(form.discNumber, "")
        XCTAssertEqual(form.albumArtist, "")
        XCTAssertFalse(form.hasChanges)
        XCTAssertFalse(form.canSave)
    }

    func testTypingTheSameValueBackSavesNothing() {
        var form = TrackInfoForm(songs: [song], year: "2011", genre: nil)
        form.title = "Intro "
        form.year = "2011"
        XCTAssertFalse(form.hasChanges)
    }

    func testSingleSongEdit() {
        var form = TrackInfoForm(songs: [song], year: nil, genre: nil)
        form.title = "  Intro  (Live) "
        form.trackNumber = "2/22"
        form.albumArtist = "M83"
        form.year = "2011-10-18"
        form.genre = " Dream Pop "
        XCTAssertTrue(form.canSave)
        XCTAssertEqual(form.edit.fields, [.title, .trackNumber, .albumArtist])
        XCTAssertEqual(form.edit.values.title, "Intro (Live)")
        XCTAssertEqual(form.edit.values.trackNumber, 2)
        XCTAssertEqual(form.edit.values.albumArtist, "M83")
        XCTAssertEqual(form.yearChange, .some("2011"))
        XCTAssertEqual(form.genreChange, .some("Dream Pop"))
    }

    func testClearingANumberAndTheAlbumArtist() {
        let credited = TrackInfoValues(
            title: "A", artist: "B", albumTitle: "C", albumArtist: "Various Artists", trackNumber: 3, discNumber: 2
        )
        var form = TrackInfoForm(songs: [credited], year: "1999", genre: "Rock")
        form.trackNumber = ""
        form.discNumber = ""
        form.albumArtist = " "
        form.year = ""
        form.genre = ""
        XCTAssertTrue(form.canSave)
        XCTAssertEqual(form.edit.fields, [.trackNumber, .discNumber, .albumArtist])
        XCTAssertEqual(form.edit.values.trackNumber, 0)
        XCTAssertNil(form.edit.values.discNumber)
        XCTAssertNil(form.edit.values.albumArtist)
        XCTAssertEqual(form.yearChange, .some(nil))
        XCTAssertEqual(form.genreChange, .some(nil))
    }

    func testProblemsBlockSaving() {
        var form = TrackInfoForm(songs: [song], year: nil, genre: nil)
        form.title = " "
        XCTAssertEqual(form.problem, .missingTitle)
        XCTAssertFalse(form.canSave)
        form.title = "Intro"
        form.artist = ""
        XCTAssertEqual(form.problem, .missingArtist)
        form.artist = "M83"
        form.trackNumber = "x"
        XCTAssertEqual(form.problem, .badTrackNumber)
        form.trackNumber = "1"
        form.discNumber = "0"
        XCTAssertEqual(form.problem, .badDiscNumber)
        form.discNumber = ""
        form.year = "soon"
        XCTAssertEqual(form.problem, .badYear)
        XCTAssertNil(form.yearChange)
        form.year = ""
        XCTAssertNil(form.problem)
    }

    func testSeveralSongsShowSharedValuesAndMixedBlanks() {
        let second = TrackInfoValues(
            title: "Midnight City", artist: "M83", albumTitle: "Hurry Up, We're Dreaming", albumArtist: "M83",
            trackNumber: 2, discNumber: nil
        )
        let form = TrackInfoForm(songs: [song, second], year: nil, genre: nil)
        XCTAssertFalse(form.isSingleSong)
        XCTAssertEqual(form.shownFields, [.artist, .albumTitle, .albumArtist, .discNumber])
        XCTAssertEqual(form.artist, "M83")
        XCTAssertEqual(form.albumTitle, "Hurry Up, We're Dreaming")
        XCTAssertEqual(form.albumArtist, "")
        XCTAssertTrue(form.isMixed(.albumArtist))
        XCTAssertFalse(form.isMixed(.artist))
        XCTAssertFalse(form.isMixed(.discNumber))
    }

    func testSeveralSongsChangeOnlyTouchedFields() {
        let second = TrackInfoValues(
            title: "Midnight City", artist: "M83 feat. Someone", albumTitle: "Hurry Up", albumArtist: nil,
            trackNumber: 2, discNumber: nil
        )
        var form = TrackInfoForm(songs: [song, second], year: nil, genre: nil)
        form.albumTitle = "Hurry Up, We're Dreaming"
        XCTAssertEqual(form.edit.fields, [.albumTitle])
        XCTAssertEqual(form.edit.applied(to: second).artist, "M83 feat. Someone")
        XCTAssertEqual(form.edit.applied(to: second).title, "Midnight City")
        form.title = "ignored"
        XCTAssertEqual(form.edit.fields, [.albumTitle])
    }

    func testAnAlbumEditNeedsAnAlbumTitle() {
        let second = TrackInfoValues(
            title: "B", artist: "M83", albumTitle: "Hurry Up, We're Dreaming", albumArtist: nil, trackNumber: 2, discNumber: nil
        )
        var form = TrackInfoForm(songs: [song, second], year: nil, genre: nil)
        form.albumTitle = ""
        XCTAssertEqual(form.problem, .missingAlbum)
    }

    func testASingleSongMayLeaveItsAlbum() {
        var form = TrackInfoForm(songs: [song], year: nil, genre: nil)
        form.albumTitle = ""
        XCTAssertNil(form.problem)
        XCTAssertEqual(form.edit.fields, [.albumTitle])
        XCTAssertEqual(form.edit.values.albumTitle, "")
    }
}
