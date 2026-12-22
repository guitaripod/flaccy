import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/remote/server_address.rs`: same inputs, same normalized strings.
final class ServerAddressTests: XCTestCase {

    private func normalized(_ input: String) -> String? {
        ServerAddress.normalize(input)?.absoluteString
    }

    func testBareHostGetsHTTPS() {
        XCTAssertEqual(normalized("music.example.ts.net"), "https://music.example.ts.net")
    }

    func testTrailingSlashAndPortAreKept() {
        XCTAssertEqual(normalized("http://192.168.1.5:4533/"), "http://192.168.1.5:4533")
    }

    func testRestSuffixIsDroppedKeepingThePathPrefix() {
        XCTAssertEqual(normalized("https://h.example/navidrome/rest/"), "https://h.example/navidrome")
        XCTAssertEqual(normalized("https://h.example/navidrome/rest"), "https://h.example/navidrome")
    }

    func testOtherSchemesAreRejected() {
        XCTAssertNil(normalized("ftp://x"))
        XCTAssertNil(normalized("file:///etc"))
    }

    func testEmptyInputIsRejected() {
        XCTAssertNil(normalized(""))
        XCTAssertNil(normalized("   "))
        XCTAssertNil(normalized("https://"))
    }

    func testQueryAndFragmentAreDropped() {
        XCTAssertEqual(normalized("  https://h.example:8443?x=1#y "), "https://h.example:8443")
    }

    private func alternatives(_ input: String) -> [String] {
        ServerAddress.alternatives(to: input).map(\.absoluteString)
    }

    func testABareAddressAtHomeIsTriedWithoutEncryptionAndOnTheUsualPorts() {
        XCTAssertEqual(alternatives("192.168.1.20:4533"), ["http://192.168.1.20:4533"])
        XCTAssertEqual(alternatives(" nas "), ["http://nas", "http://nas:4533", "http://nas:8096"])
        XCTAssertEqual(alternatives("http://nas.local"), ["http://nas.local:4533", "http://nas.local:8096"])
        XCTAssertEqual(alternatives("[fd12::5]:4533"), ["http://[fd12::5]:4533"])
        XCTAssertEqual(alternatives("https://nas.local"), [])
    }

    func testAnAddressCopiedFromTheBrowserLeadsToTheServerAboveIt() {
        XCTAssertEqual(alternatives("http://nas:4533/app/#/album/all?view=grid"), ["http://nas:4533"])
        XCTAssertEqual(alternatives("https://h.example/navidrome/app/"), ["https://h.example/navidrome", "https://h.example"])
        XCTAssertEqual(alternatives("nas:4533/app"), ["http://nas:4533/app", "http://nas:4533", "https://nas:4533"])
    }

    func testAServerOnTheInternetIsNeverTriedWithoutEncryption() {
        XCTAssertEqual(alternatives("music.example.com"), [])
        XCTAssertEqual(alternatives("music.example.com:4533/app"), ["https://music.example.com:4533"])
        XCTAssertEqual(alternatives(""), [])
    }

    func testAPlaceIsTheSameHoweverItsHostWasTyped() {
        XCTAssertTrue(ServerAddress.isSame("https://Nas.local:4533/Music/", "HTTPS://nas.LOCAL.:4533/Music/rest"))
        XCTAssertTrue(ServerAddress.isSame("Studio-PC.local", "https://studio-pc.local"))
        XCTAssertTrue(ServerAddress.isSame("http://[FD12::5]:4533", "http://[fd12::5]:4533"))
        XCTAssertFalse(ServerAddress.isSame("https://nas.local/Music", "https://nas.local/music"))
        XCTAssertFalse(ServerAddress.isSame("https://Ana:Pw@nas.local", "https://ana:pw@nas.local"))
        XCTAssertFalse(ServerAddress.isSame("http://nas.local", "https://nas.local"))
        XCTAssertFalse(ServerAddress.isSame("nas.local:4533", "nas.local"))
        XCTAssertFalse(ServerAddress.isSame("", ""))
    }

    func testSchemeIsCaseInsensitive() {
        XCTAssertEqual(normalized("HTTPS://h.example"), "https://h.example")
    }
}
