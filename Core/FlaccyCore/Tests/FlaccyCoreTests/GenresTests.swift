import XCTest
@testable import FlaccyCore

final class GenresTests: XCTestCase {

    func testG1SpellingsOfOneGenreShareAKey() {
        XCTAssertEqual(Genres.key("Hip-Hop"), "hiphop")
        XCTAssertEqual(Genres.key("hip hop"), "hiphop")
        XCTAssertEqual(Genres.key(" HipHop "), "hiphop")
        XCTAssertEqual(Genres.key("Música Electrónica"), "musicaelectronica")
        XCTAssertEqual(Genres.key("R&B"), "randb")
        XCTAssertEqual(Genres.key("Rhythm & Blues"), "rhythmandblues")
        XCTAssertEqual(Genres.key("Mu\u{301}sica"), "musica")
    }

    func testG2TagsSplitOnSemicolonCommaAndNulButNeverSlash() {
        let names = Genres.names(in: "electro house; electronic dance music,progressive house\0trance", artists: [])
        XCTAssertEqual(names, ["electro house", "electronic dance music", "progressive house", "trance"])
        XCTAssertEqual(Genres.names(in: "R&B/Soul", artists: []), ["R&B/Soul"])
        XCTAssertEqual(Genres.names(in: "Hip-Hop/Rap", artists: []), ["Hip-Hop/Rap"])
        XCTAssertEqual(Genres.names(in: "Folk, World, & Country", artists: []), ["Folk", "World", "Country"])
        XCTAssertEqual(Genres.names(in: "Rock; and Roll; Android", artists: []), ["Rock", "Roll", "Android"])
        XCTAssertEqual(Genres.names(in: "& Country", artists: []), ["& Country"])
    }

    func testG3JunkTagsArtistNamesYearsAndPrivateTagsAreDropped() {
        let tag = "no isrc; Title On Cover; censored album cover; hi-res; 2004; private/0994201a-77; ozzy osbourne; heavy metal"
        XCTAssertEqual(Genres.names(in: tag, artists: ["Ozzy Osbourne"]), ["heavy metal"])
        XCTAssertEqual(Genres.names(in: "Pitbull", artists: ["Pitbull", "Ne-Yo"]), [])
        XCTAssertEqual(Genres.names(in: nil, artists: []), [])
        XCTAssertEqual(Genres.names(in: " ; , ", artists: []), [])
        XCTAssertEqual(Genres.names(in: "40993955 apply ac; animated cover art; check scans; 2step; 808 state", artists: []), ["2step", "808 state"])
    }

    func testG4OneTagNamesEachGenreOnce() {
        XCTAssertEqual(Genres.names(in: "Hip Hop; hip-hop; Rap", artists: []), ["Hip Hop", "Rap"])
    }

    func testG5DisplayNamePrefersTheCommonSpellingThenCapitals() {
        XCTAssertEqual(Genres.displayName(["hip hop", "hip hop", "Hip-Hop"]), "Hip Hop")
        XCTAssertEqual(Genres.displayName(["hip hop", "Hip-Hop"]), "Hip-Hop")
        XCTAssertEqual(Genres.displayName(["Hip-Hop", "Hip Hop"]), "Hip Hop")
        XCTAssertEqual(Genres.displayName(["Soundtrack"]), "Soundtrack")
    }

    func testG6LowercaseTagsAreTitleCased() {
        XCTAssertEqual(Genres.displayName(["electro house"]), "Electro House")
        XCTAssertEqual(Genres.displayName(["g-funk"]), "G-Funk")
        XCTAssertEqual(Genres.displayName(["drum and bass"]), "Drum and Bass")
        XCTAssertEqual(Genres.displayName(["the and of"]), "The and of")
        XCTAssertEqual(Genres.displayName(["vgm"]), "VGM")
        XCTAssertEqual(Genres.displayName(["uk garage"]), "UK Garage")
        XCTAssertEqual(Genres.displayName(["r&b"]), "R&B")
        XCTAssertEqual(Genres.displayName(["80s"]), "80s")
        XCTAssertEqual(Genres.displayName(["électro"]), "Électro")
        XCTAssertEqual(Genres.displayName(["j-pop"]), "J-Pop")
    }

    func testG7GroupFilesEachAlbumUnderEveryGenreItNames() {
        let albums = [
            Genres.Album(tag: "Hip-Hop", artists: ["A"]),
            Genres.Album(tag: nil, artists: ["B"]),
            Genres.Album(tag: "hip hop; jazz", artists: ["C"]),
            Genres.Album(tag: "hip hop", artists: ["D"]),
            Genres.Album(tag: "isrc", artists: ["E"]),
            Genres.Album(tag: "Électro", artists: ["F"]),
            Genres.Album(tag: "electro", artists: ["G"]),
        ]
        let groups = Genres.group(albums)
        XCTAssertEqual(groups.map(\.key), ["electro", "hiphop", "jazz"])
        XCTAssertEqual(groups.map(\.name), ["Électro", "Hip Hop", "Jazz"])
        XCTAssertEqual(groups.map(\.members), [[5, 6], [0, 2, 3], [2]])
    }

    func testG8EmptyLibraryHasNoGenres() {
        XCTAssertEqual(Genres.group([]), [])
        XCTAssertEqual(Genres.group([Genres.Album(tag: nil, artists: [])]), [])
    }
}
