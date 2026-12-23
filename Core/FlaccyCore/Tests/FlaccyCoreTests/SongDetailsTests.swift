import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/song_details.rs`: the same tags, the same answers.
final class SongDetailsTests: XCTestCase {

    private func year(_ fields: (String, String)...) -> String? {
        SongDetails.stated(in: fields.map { SongDetails.Field(name: $0.0, text: $0.1) }).year
    }

    private func genre(_ values: String...) -> String? {
        SongDetails.stated(in: values.map { SongDetails.Field(name: "GENRE", text: $0) }).genre
    }

    func testD1TheYearOfTheMusicComesBeforeThatOfAReissue() {
        XCTAssertEqual(year(("DATE", "2011-01-31"), ("ORIGINALDATE", "1973-03-01")), "1973")
        XCTAssertEqual(year(("TDRC", "2011"), ("TDOR", "1973")), "1973")
        XCTAssertEqual(year(("TYER", "2004"), ("TORY", "1994")), "1994")
        XCTAssertEqual(year(("TYE", "1992"), ("TOR", "1981")), "1981")
        for name in ["originalyear", "Original Release Date", "ORIGINAL_YEAR", "origyear", "original-date"] {
            XCTAssertEqual(year(("DATE", "2009"), (name, "1966")), "1966", name)
        }
    }

    func testD2EveryFormatNamesItsDateInItsOwnWay() {
        for name in ["DATE", "date", "TDRC", "TYER", "TYE", "YEAR", "RELEASEDATE", "Release Date", "TDRL"] {
            XCTAssertEqual(year((name, "1999")), "1999", name)
        }
        XCTAssertEqual(year(("TDRL", "2005"), ("YEAR", "2004"), ("DATE", "2003")), "2003")
        XCTAssertNil(year(("COPYRIGHT", "1999"), ("ENCODINGTIME", "2020")))
        XCTAssertEqual(year(("DATE", "1999-05-03T07:00:00Z")), "1999")
        XCTAssertEqual(year(("DATE", " 1999 ")), "1999")
    }

    func testD3ADateThatIsNoneLeavesTheWordToTheNext() {
        XCTAssertNil(year(("DATE", "20150612")))
        XCTAssertEqual(year(("DATE", "20150612"), ("YEAR", "1999")), "1999")
        XCTAssertEqual(year(("ORIGINALDATE", "0000"), ("DATE", "1999")), "1999")
        XCTAssertNil(year(("DATE", ""), ("DATE", "unknown")))
    }

    func testD4GenresAreListedOnceAndJoinedTheSameWay() {
        XCTAssertEqual(genre("Rock", "Pop"), "Rock; Pop")
        XCTAssertEqual(genre("pop, rock"), "pop; rock")
        XCTAssertEqual(genre("Rock\0Pop"), "Rock; Pop")
        XCTAssertEqual(genre("Hip-Hop", "hip hop", "HipHop"), "Hip-Hop")
        XCTAssertEqual(genre("R&B/Soul"), "R&B/Soul")
        XCTAssertEqual(genre("Folk, World, & Country"), "Folk; World; Country")
        let mixed = [("tcon", "Dub"), ("TCO", "Ska"), ("genre", "Ska")].map { SongDetails.Field(name: $0.0, text: $0.1) }
        XCTAssertEqual(SongDetails.stated(in: mixed).genre, "Dub; Ska")
        XCTAssertNil(genre())
        XCTAssertNil(genre("", " ; "))
    }

    /// Only Apple's reader hands the number over as bytes. A file may say anything there.
    func testThePredefinedGenreOfAnM4AIsCountedFromOne() {
        XCTAssertEqual(SongDetails.genreText(ofPredefined: [0, 18]), "17")
        XCTAssertEqual(SongDetails.genreText(ofPredefined: [18]), "17")
        XCTAssertEqual(SongDetails.genreText(ofPredefined: [0x80, 0, 0, 0, 0, 0, 0, 18]), "17")
        for none in [[], [0], [0, 0], [0x80, 0, 0, 0, 0, 0, 0, 0]] as [[UInt8]] {
            XCTAssertNil(SongDetails.genreText(ofPredefined: none))
        }
    }

    func testD5ANumberBecomesTheGenreID3GivesIt() {
        XCTAssertEqual(genre("(17)"), "Rock")
        XCTAssertEqual(genre("17"), "Rock")
        XCTAssertEqual(genre("(15)Rap"), "Rap")
        XCTAssertEqual(genre("(7)hip-hop"), "Hip-Hop")
        XCTAssertEqual(genre("(4)Eurodisco"), "Disco; Eurodisco")
        XCTAssertEqual(genre("(51)(39)"), "Techno-Industrial; Noise")
        XCTAssertEqual(genre("17", "13"), "Rock; Pop")
        XCTAssertEqual(genre("(191)"), "Psybient")
        XCTAssertNil(genre("(192)", "255", "(1999)", "0080"))
        XCTAssertNil(genre("(RX)", "(CR)"))
        XCTAssertEqual(genre("(RX)House"), "House")
        XCTAssertEqual(genre("((Not) a number"), "(Not) a number")
        XCTAssertEqual(genre("(Alternative)", "Electronic (IDM)"), "(Alternative); Electronic (IDM)")
        XCTAssertNil(genre("(", "()", "(17"))
    }

    func testD6WordsThatStandForNoGenreAreNotOne() {
        XCTAssertNil(genre("Music"))
        XCTAssertNil(genre("(12)"))
        XCTAssertNil(genre("People & Blogs", "Divers", "N/A", "Música"))
        XCTAssertEqual(genre("Music; Rock"), "Rock")
        XCTAssertEqual(genre("World Music"), "World Music")
    }

    func testD7AListOfKeywordsIsCutAndASentenceIsNoGenre() throws {
        let kept = try XCTUnwrap(genre((1...40).map { "word \($0)" }.joined(separator: ", ")))
        XCTAssertEqual(kept.components(separatedBy: "; ").count, 10)
        XCTAssertTrue(kept.hasPrefix("word 1; word 2;"), kept)
        XCTAssertEqual(genre(String(repeating: "long ", count: 20), "Dub"), "Dub")
    }

    func testD8AnAlbumShowsTheYearMostOfItsSongsName() {
        XCTAssertEqual(SongDetails.albumYear(of: ["1999", "1999", "2001"]), "1999")
        XCTAssertEqual(SongDetails.albumYear(of: ["1999", "", "", ""]), "1999")
        XCTAssertEqual(SongDetails.albumYear(of: ["1999", "2001"]), "2001")
        XCTAssertEqual(SongDetails.albumYear(of: ["2001", "1999", "1999", "2001"]), "2001")
        XCTAssertEqual(SongDetails.albumYear(of: ["1971", "1985", "1973", "1980"]), "1985")
        XCTAssertNil(SongDetails.albumYear(of: ["", ""]))
        XCTAssertNil(SongDetails.albumYear(of: []))
    }

    func testD9AnAlbumShowsTheGenresHalfOfItsSongsShare() {
        XCTAssertEqual(SongDetails.albumGenre(of: ["Rock; Pop", "Rock; Pop", ""]), "Rock; Pop")
        XCTAssertEqual(SongDetails.albumGenre(of: ["Pop", "Rock; Pop", "Rock", "Rock"]), "Rock; Pop")
        XCTAssertEqual(SongDetails.albumGenre(of: ["hip hop", "Hip-Hop", "Jazz"]), "hip hop")
        XCTAssertEqual(SongDetails.albumGenre(of: ["Rock", "Pop", "Jazz", "Pop"]), "Pop")
        XCTAssertEqual(SongDetails.albumGenre(of: ["Rock", "Pop", "Jazz"]), "Rock")
        XCTAssertEqual(SongDetails.albumGenre(of: ["Rock", "Pop"]), "Rock; Pop")
        XCTAssertNil(SongDetails.albumGenre(of: [""]))
    }

    func testD10EveryNumberedGenreIsANameOfItsOwn() {
        XCTAssertEqual(SongDetails.id3Genres.count, 192)
        XCTAssertEqual(Set(SongDetails.id3Genres.map(Genres.key)).count, SongDetails.id3Genres.count)
        XCTAssertEqual([79, 125, 147].map { SongDetails.id3Genres[$0] }, ["Hard Rock", "Dancehall", "Synth-Pop"])
        XCTAssertTrue(SongDetails.placeholders.allSatisfy { Genres.key($0) == $0 })
    }
}
