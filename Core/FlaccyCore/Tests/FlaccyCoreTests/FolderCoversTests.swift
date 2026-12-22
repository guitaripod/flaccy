import XCTest
@testable import FlaccyCore

/// The same answers as the tests of `linux/shared/src/folder_covers.rs`.
final class FolderCoversTests: XCTestCase {

    func testF1TheCoverBesideTheSongsIsTheirs() {
        let covers = FolderCovers(
            names: ["Artist/Album": ["back.jpg", "cover.jpg", "01.flac"]],
            songs: [("Artist/Album/01.flac", "a"), ("Artist/Album/02.flac", "a")]
        )
        XCTAssertEqual(covers.picture(forSongAt: "Artist/Album/01.flac", of: "a"), "Artist/Album/cover.jpg")
        XCTAssertEqual(covers.picture(forSongAt: "Artist/Album/02.flac", of: "a"), "Artist/Album/cover.jpg")
        XCTAssertNil(covers.picture(forSongAt: "Artist/Album/02.flac", of: "b"))
    }

    func testF2APictureThatDoesNotSayItIsACoverIsLeftAlone() {
        let covers = FolderCovers(
            names: ["Album": ["booklet.jpg", "IMG_2041.jpg", "back cover.jpg"]], songs: [("Album/01.flac", "a")]
        )
        XCTAssertNil(covers.picture(forSongAt: "Album/01.flac", of: "a"))
    }

    func testF3APictureAmongLooseSongsBelongsToTheReleaseMostOfThemAreOf() {
        let names = ["Downloads": ["cover.jpg"]]
        let scattered = FolderCovers(
            names: names,
            songs: [("Downloads/1.mp3", "a"), ("Downloads/2.mp3", "b"), ("Downloads/3.mp3", "c"), ("Downloads/4.mp3", "c")]
        )
        XCTAssertNil(scattered.picture(forSongAt: "Downloads/1.mp3", of: "a"))
        XCTAssertNil(scattered.picture(forSongAt: "Downloads/3.mp3", of: "c"))
        let mostly = FolderCovers(
            names: names,
            songs: [("Downloads/1.mp3", "a"), ("Downloads/2.mp3", "c"), ("Downloads/3.mp3", "c"), ("Downloads/4.mp3", "c")]
        )
        XCTAssertEqual(mostly.picture(forSongAt: "Downloads/2.mp3", of: "c"), "Downloads/cover.jpg")
        XCTAssertNil(mostly.picture(forSongAt: "Downloads/1.mp3", of: "a"))
    }

    func testF4AnArtistFolderAndTheTopOfTheLibraryAreNeverAsked() {
        let covers = FolderCovers(
            names: ["": ["cover.jpg"], "Artist": ["folder.jpg"]],
            songs: [("Artist/Album/01.flac", "a"), ("Artist/Album/02.flac", "a"), ("loose.flac", "a")]
        )
        XCTAssertNil(covers.picture(forSongAt: "Artist/Album/01.flac", of: "a"))
        XCTAssertNil(covers.picture(forSongAt: "loose.flac", of: "a"))
    }

    func testF5TheDiscsOfASetShareTheCoverAroundThem() {
        let covers = FolderCovers(
            names: ["Set": ["folder.jpg"], "Set/CD1": ["cover.jpg"]],
            songs: [("Set/CD1/01.flac", "a"), ("Set/CD2/01.flac", "a")]
        )
        XCTAssertEqual(covers.picture(forSongAt: "Set/CD1/01.flac", of: "a"), "Set/folder.jpg")
        XCTAssertEqual(covers.picture(forSongAt: "Set/CD2/01.flac", of: "a"), "Set/folder.jpg")
    }

    func testF6TheAlbumsOfABoxKeepTheirOwnCovers() {
        let covers = FolderCovers(
            names: ["Box": ["folder.jpg"], "Box/CD1": ["cover.jpg"], "Box/CD2": ["cover.jpg"]],
            songs: [("Box/CD1/01.flac", "a"), ("Box/CD1/02.flac", "a"), ("Box/CD2/01.flac", "b")]
        )
        XCTAssertEqual(covers.picture(forSongAt: "Box/CD1/01.flac", of: "a"), "Box/CD1/cover.jpg")
        XCTAssertEqual(covers.picture(forSongAt: "Box/CD2/01.flac", of: "b"), "Box/CD2/cover.jpg")
    }

    func testF7ABonusDiscWithATitleOfItsOwnDoesNotTakeTheSetApart() {
        let covers = FolderCovers(
            names: ["Set": ["cover.jpg"]],
            songs: [("Set/CD1/01.flac", "a"), ("Set/CD1/02.flac", "a"), ("Set/CD2/01.flac", "bonus")]
        )
        XCTAssertEqual(covers.picture(forSongAt: "Set/CD1/01.flac", of: "a"), "Set/cover.jpg")
        XCTAssertNil(covers.picture(forSongAt: "Set/CD2/01.flac", of: "bonus"))
    }

    func testF8OnlyAFolderNamedForADiscLooksAroundItself() {
        for name in ["CD1", "cd 2", "Disc 2", "disk_03", "LP 1 (Side A)", "Disc.4 - Live", "CD#5"] {
            let song = "Set/\(name)/01.flac"
            let covers = FolderCovers(names: ["Set": ["cover.jpg"]], songs: [(song, "a")])
            XCTAssertEqual(covers.picture(forSongAt: song, of: "a"), "Set/cover.jpg", name)
            XCTAssertEqual(FolderCovers.places(forSongAt: song), ["Set/\(name)", "Set"], name)
        }
        for name in ["CD", "Discovery", "Disco 3", "CDs 1", "1999", "Bonus"] {
            let song = "Set/\(name)/01.flac"
            let covers = FolderCovers(names: ["Set": ["cover.jpg"]], songs: [(song, "a")])
            XCTAssertNil(covers.picture(forSongAt: song, of: "a"), name)
            XCTAssertEqual(FolderCovers.places(forSongAt: song), ["Set/\(name)"], name)
        }
        XCTAssertEqual(FolderCovers.places(forSongAt: "CD1/01.flac"), ["CD1"])
        XCTAssertEqual(FolderCovers.places(forSongAt: "01.flac"), [])
    }
}
