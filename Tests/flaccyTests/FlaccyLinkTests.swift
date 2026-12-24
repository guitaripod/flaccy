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
        XCTAssertEqual(entity.shareFacts, "2013 · Pop".dotsKept)
        XCTAssertEqual(SonglinkService.platformLinks(from: entity.links).map(\.key), ["spotify"])
    }

    /// A share names a song, but a cover is filed under the release it came on:
    /// asking with the song's own title finds nothing and draws the placeholder
    /// over a library full of art.
    func testASharedSongAsksTheLibraryForItsAlbumsCover() throws {
        let track = Track(
            fileURL: URL(fileURLWithPath: "/tmp/Cirrus.flac"),
            title: "Cirrus",
            artist: "Meridian Wolde",
            albumTitle: "Parallax Hours",
            albumArtist: "Meridian Wolde",
            trackNumber: 1,
            duration: 224,
            artwork: nil,
            dbID: 1
        )
        let content = try share(track: track, album: nil, title: "Cirrus", artist: "Meridian Wolde")
        XCTAssertEqual(content.artworkLookup.title, "Parallax Hours")
        XCTAssertEqual(content.artworkLookup.artist, "Meridian Wolde")
    }

    /// An album's own card files its cover under the grouped title and the
    /// release credit, so that is what an album share asks for.
    func testASharedAlbumAsksForItsCredit() throws {
        let album = Album(title: "Score", artist: "Various Artists", artwork: nil, tracks: [], year: "1998", genre: nil)
        let content = try share(track: nil, album: album, title: "Score", artist: "Various Artists")
        XCTAssertEqual(content.artworkLookup.title, "Score")
        XCTAssertEqual(content.artworkLookup.artist, "Various Artists")
    }

    /// A page someone sent that the library does not hold has no cover of its
    /// own, so the lookup falls back to what the page says and misses cleanly.
    func testAPageWithNoLibraryRowFallsBackToItsOwnNames() throws {
        let content = try share(track: nil, album: nil, title: "Get Lucky", artist: "Daft Punk")
        XCTAssertEqual(content.artworkLookup.title, "Get Lucky")
        XCTAssertEqual(content.artworkLookup.artist, "Daft Punk")
    }

    private func share(track: Track?, album: Album?, title: String, artist: String) throws -> FlaccyShareContent {
        let link = try XCTUnwrap(FlaccyLink(url: URL(string: "https://flaccy.midgarcorp.cc/s/617154366")!))
        return FlaccyShareContent(
            link: link,
            title: title,
            artist: artist,
            subtitle: nil,
            artwork: nil,
            artworkURL: nil,
            platformLinks: [],
            libraryTrack: track,
            libraryAlbum: album
        )
    }

    private struct FlaccyLinkPayload: Decodable {
        let entity: FlaccyLinkEntity
    }
}
