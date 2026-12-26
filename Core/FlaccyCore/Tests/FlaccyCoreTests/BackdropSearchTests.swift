import XCTest
@testable import FlaccyCore

/// Pictures for the player's background, read from answers shaped like the catalogs' own.
final class BackdropSearchTests: XCTestCase {

    private func read(
        _ json: String, _ catalog: BackdropSearch.Catalog, words: String = "", artist: String? = nil
    ) -> [BackdropPicture]? {
        BackdropSearch.pictures(in: Data(json.utf8), from: catalog, words: artist ?? words, artist: artist)
    }

    private func file(_ name: String, _ width: Int, _ height: Int, mime: String = "image/jpeg", index: Int = 0) -> String {
        """
        {"title":"File:\(name)","index":\(index),"imageinfo":[{"width":\(width),"height":\(height),"mime":"\(mime)",
        "url":"https://upload.wikimedia.org/a/\(name)?utm=1","descriptionurl":"https://commons.wikimedia.org/wiki/File:\(name)",
        "thumburl":"https://thumb.wikimedia.org/a/\(name)/330px-\(name)?utm=1",
        "extmetadata":{"Artist":{"value":"<a href=\\"x\\">Samuel &amp; Wiki</a>\\n"}}}]}
        """
    }

    func testWikimediaKeepsPhotosThatCanFillAScreenInTheirOrder() {
        let pages = [
            file("Second.jpg", 4000, 3000, index: 2), file("First.jpg", 1000, 900, index: 1),
            file("Logo.png", 2000, 2000, mime: "image/png"), file("Small.jpg", 425, 306), file("Banner.jpg", 5940, 2160),
        ].joined(separator: ",")
        let found = read("{\"query\":{\"pages\":[\(pages)]}}", .commons)
        XCTAssertEqual(found?.map(\.title), ["First", "Second"])
        XCTAssertEqual(found?[0].full.absoluteString, "https://upload.wikimedia.org/a/First.jpg")
        XCTAssertEqual(found?[1].full.absoluteString, "https://thumb.wikimedia.org/a/Second.jpg/1920px-Second.jpg")
        XCTAssertEqual(found?[1].thumbnail.absoluteString, "https://thumb.wikimedia.org/a/Second.jpg/330px-Second.jpg")
        XCTAssertEqual(found?[1].credit, "Samuel & Wiki · Wikimedia Commons")
    }

    func testAFileWithoutAnAuthorDoesNotLoseTheOthers() {
        let nameless = """
            {"title":"File:Old.jpg","imageinfo":[{"width":900,"height":900,"mime":"image/jpeg","extmetadata":[],
            "url":"https://upload.wikimedia.org/a/Old.jpg","thumburl":"https://thumb.wikimedia.org/a/Old.jpg/330px-Old.jpg"}]}
            """
        let found = read("{\"query\":{\"pages\":[\(nameless),\(file("New.jpg", 900, 900))]}}", .category)
        XCTAssertEqual(found?.map(\.credit), ["Wikimedia Commons", "Samuel & Wiki · Wikimedia Commons"])
    }

    func testATooBusyAnswerIsNoAnswerWhileNothingFoundIsOne() {
        XCTAssertNil(read(#"{"error":{"code":"cirrussearch-too-busy-error"}}"#, .commons))
        XCTAssertEqual(read(#"{"batchcomplete":true}"#, .commons), [])
        XCTAssertNil(read("<html>", .openverse))
        XCTAssertNil(read(#"{"error":{"code":4,"message":"Quota limit exceeded"}}"#, .deezer))
    }

    func testAnArticlesPicturesOfTheArtistComeFirst() {
        let pages = [file("Trump.jpg", 1400, 900), file("Kanye West in Portland.jpg", 1040, 1301)].joined(separator: ",")
        let found = read("{\"query\":{\"pages\":[\(pages)]}}", .wikipedia, artist: "Kanye West")
        XCTAssertEqual(found?.map(\.title), ["Kanye West in Portland", "Trump"])
    }

    func testDeezerGivesTheArtistAskedForAndTheKnownOneOfSeveral() {
        let artist = { (id: Int, name: String, fans: Int, picture: String) in
            """
            {"id":\(id),"name":"\(name)","link":"https://www.deezer.com/artist/\(id)","nb_fan":\(fans),
            "picture_big":"https://cdn/images/artist/\(picture)/500x500-000000-80-0-0.jpg",
            "picture_xl":"https://cdn/images/artist/\(picture)/1000x1000-000000-80-0-0.jpg"}
            """
        }
        let json = "{\"data\":[\(artist(1, "Burial", 29, "a")),\(artist(2, "Burial", 68134, "b")),"
            + "\(artist(3, "The Pumpkins", 9, "c")),\(artist(4, "Faceless", 1, ""))]}"
        XCTAssertEqual(read(json, .deezer, artist: "Burial")?.map(\.id), ["deezer-2"])
        XCTAssertEqual(read(json, .deezer, words: "burial live")?.map(\.id), ["deezer-2"])
        XCTAssertEqual(read(json, .deezer, words: "burials")?.map(\.id), [])
        XCTAssertEqual(read(json, .deezer, words: "Faceless")?.map(\.id), [])
        XCTAssertEqual(read(json, .deezer, artist: "Burial")?.first?.full.lastPathComponent, "1900x1900-000000-80-0-0.jpg")
    }

    func testOpenverseTakesWhatIsLargeEnoughOrDoesNotSay() {
        let item = { (id: String, size: String) in
            """
            {"id":"\(id)","title":"Rain","creator":"IQRemix","url":"https://live.staticflickr.com/\(id).jpg","source":"flickr",
            "thumbnail":"https://api.openverse.org/v1/images/\(id)/thumb/","foreign_landing_url":"https://flickr.com/\(id)"\(size)}
            """
        }
        let json = "{\"results\":[\(item("a", ",\"width\":1024,\"height\":683")),\(item("b", ",\"width\":240,\"height\":240")),"
            + "\(item("c", ",\"width\":null,\"height\":null"))]}"
        XCTAssertEqual(read(json, .openverse)?.map(\.id), ["openverse-a", "openverse-c"])
        XCTAssertEqual(read(json, .openverse)?.first?.credit, "IQRemix · Flickr")
    }

    func testMergingListsAPictureOnceAndPortraitsFirst() {
        let picture = { (id: String) in
            BackdropPicture(
                id: id, thumbnail: URL(fileURLWithPath: "/"), full: URL(fileURLWithPath: "/"), title: "", author: "", source: "",
                page: ""
            )
        }
        let merged = BackdropSearch.merged([
            .commons: [picture("x"), picture("y")], .deezer: [picture("d")], .wikipedia: [picture("y")],
        ])
        XCTAssertEqual(merged.map(\.id), ["d", "y", "x"])
    }

    func testAddressesKeepSignsInNames() throws {
        let florence = try XCTUnwrap(BackdropSearch.request("Florence + The Machine & more", from: .openverse)?.absoluteString)
        XCTAssertTrue(florence.contains("q=Florence%20%2B%20The%20Machine%20%26%20more"), florence)
        for catalog in BackdropSearch.Catalog.allCases { XCTAssertNotNil(BackdropSearch.request("東京|雨", from: catalog)) }
    }
}

/// How a background is drawn and which song it belongs to.
final class PlayerBackdropTests: XCTestCase {

    func testAPictureClearsUpWithStrengthAndABrightOneIsHeldBack() {
        let steps = stride(from: 0, through: 100, by: 10).map { BackdropLook.picked(strength: $0, brightness: 0.3).clarity }
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(BackdropLook.picked(strength: 0, brightness: 0.3), .automatic)
        XCTAssertGreaterThan(BackdropLook.picked(strength: 50, brightness: 0.3).clarity, BackdropLook.automatic.clarity * 2)
        for brightness in [0, 0.5, 1.0] {
            XCTAssertLessThanOrEqual(BackdropLook.picked(strength: 100, brightness: brightness).clarity * brightness, 0.3201)
        }
    }

    func testGuestsAndEditionsDoNotSplitASubject() {
        let song = BackdropSubject(artist: "Lil Nas X feat. Cardi B", album: "7", credit: "Lil Nas X")
        XCTAssertEqual(song.artist, "Lil Nas X")
        XCTAssertEqual(song.key(.artist), BackdropSubject(artist: "Lil Nas X", album: "", credit: "").key(.artist))
        XCTAssertNotEqual(
            BackdropSubject(artist: "Ed Sheeran", album: "÷", credit: "").key(.album),
            BackdropSubject(artist: "Ed Sheeran", album: "+", credit: "").key(.album)
        )
    }

    func testTheNarrowestChoiceDecides() {
        let choices = [BackdropScope.everything, .artist].map { BackdropChoice(scope: $0, kind: .picture) }
        XCTAssertEqual(BackdropChoice.deciding(among: choices)?.scope, .artist)
        XCTAssertNil(BackdropChoice.deciding(among: []))
        XCTAssertEqual(BackdropScope.everything.narrower, [.album, .artist])
        XCTAssertEqual(BackdropScope.album.narrower, [])
    }
}
