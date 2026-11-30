import XCTest
@testable import flaccy

nonisolated final class FlaccyLinkTests: XCTestCase {

    func testReadsThePageAndTheAppScheme() throws {
        let page = try XCTUnwrap(FlaccyLink(url: URL(string: "https://flaccy.midgarcorp.cc/s/617154366")!))
        XCTAssertEqual(page.kind, .song)
        XCTAssertEqual(page.id, "617154366")
        XCTAssertEqual(page.pageURL.absoluteString, "https://flaccy.midgarcorp.cc/s/617154366")

        let album = try XCTUnwrap(FlaccyLink(url: URL(string: "https://www.flaccy.link/a/1440857781")!))
        XCTAssertEqual(album.kind, .album)
        XCTAssertEqual(album.id, "1440857781")

        let app = try XCTUnwrap(FlaccyLink(url: URL(string: "flaccy://song/42")!))
        XCTAssertEqual(app, FlaccyLink(kind: .song, id: "42"))
        XCTAssertEqual(app.appURL.absoluteString, "flaccy://song/42")
    }

    func testRefusesAnythingThatIsNotAPage() {
        for url in [
            "https://example.com/s/1",
            "https://flaccy.midgarcorp.cc/x/1",
            "https://flaccy.midgarcorp.cc/s/abc",
            "https://flaccy.midgarcorp.cc/s/1/extra",
            "flaccy://server?url=http://arch:4545",
            "https://flaccy.midgarcorp.cc/a/",
        ] {
            XCTAssertNil(FlaccyLink(url: URL(string: url)!), url)
        }
    }

    func testAnAppleMusicURLGivesTheSharedPage() throws {
        let song = URL(string: "https://music.apple.com/us/album/random-access-memories/617154241?i=617154366")!
        XCTAssertEqual(
            SonglinkPage.flaccyLinkURL(forAppleMusic: song)?.absoluteString,
            "https://flaccy.midgarcorp.cc/s/617154366"
        )
        let album = URL(string: "https://music.apple.com/us/album/random-access-memories/617154241")!
        XCTAssertEqual(
            SonglinkPage.flaccyLinkURL(forAppleMusic: album)?.absoluteString,
            "https://flaccy.midgarcorp.cc/a/617154241"
        )
        XCTAssertNil(SonglinkPage.flaccyLinkURL(forAppleMusic: URL(string: "https://music.apple.com/us/artist/daft-punk/5468295")!))
    }

    func testTheWorkerEntityDecodesIntoTheSheet() throws {
        let json = """
        {"entity":{"kind":"song","id":"617154366","title":"Get Lucky","artist":"Daft Punk","album":{"id":"617154241","title":"Random Access Memories"},"year":2013,"genre":"Pop","durationMs":369000,"explicit":false,"artwork":"https://is1-ssl.mzstatic.com/image/thumb/a/b.jpg/{s}x{s}bb.jpg","previewUrl":"https://audio-ssl.itunes.apple.com/a.m4a","links":[{"key":"spotify","url":"https://open.spotify.com/track/x","search":false}],"tracks":[],"trackCount":null}}
        """
        let entity = try JSONDecoder().decode(FlaccyLinkPayload.self, from: Data(json.utf8)).entity
        XCTAssertEqual(entity.title, "Get Lucky")
        XCTAssertEqual(entity.albumTitle, "Random Access Memories")
        XCTAssertEqual(entity.artworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/a/b.jpg/600x600bb.jpg")
        XCTAssertEqual(entity.shareFacts, "2013 · Pop")
        XCTAssertEqual(SonglinkService.platformLinks(from: entity.links).map(\.key), ["spotify"])
    }

    private struct FlaccyLinkPayload: Decodable {
        let entity: FlaccyLinkEntity
    }
}
