import FlaccyCore
import XCTest
@testable import flaccy

nonisolated final class MusicServerFinderTests: XCTestCase {

    private static let asksWhoIsCalling = #"{"subsonic-response":{"status":"failed","version":"1.16.1","type":"navidrome","error":{"code":10,"message":"missing parameter: 'u'"}}}"#
    private static let jellyfin = #"{"LocalAddress":"http://nas:8096","ServerName":"nas","Version":"10.11.6","ProductName":"Jellyfin Server","Id":"1"}"#

    /// What each address answers, by the address without its path to the ping; `asked` keeps every URL a search opens.
    private actor Network {
        private let subsonic: Set<String>
        private let jellyfin: Set<String>
        private let pages: Set<String>
        private let wantsEncryption: Set<String>
        private(set) var asked: [String] = []

        init(subsonic: Set<String> = [], jellyfin: Set<String> = [], pages: Set<String> = [], wantsEncryption: Set<String> = []) {
            self.subsonic = subsonic
            self.jellyfin = jellyfin
            self.pages = pages
            self.wantsEncryption = wantsEncryption
        }

        func answer(_ url: URL) -> MusicServerFinder.Page? {
            let address = url.absoluteString
            asked.append(address)
            if let base = address.components(separatedBy: "/rest/ping?").first, base != address {
                if subsonic.contains(base) { return page(200, asksWhoIsCalling) }
                if wantsEncryption.contains(base) { return page(400, "Client sent an HTTP request to an HTTPS server.") }
                return jellyfin.contains(base) || pages.contains(base) ? page(404, "<html>404</html>") : nil
            }
            guard address.hasSuffix("/System/Info/Public") else { return nil }
            let isJellyfin = jellyfin.contains(String(address.dropLast("/System/Info/Public".count)))
            return page(200, isJellyfin ? MusicServerFinderTests.jellyfin : "<html></html>")
        }

        private func page(_ status: Int, _ body: String) -> MusicServerFinder.Page {
            MusicServerFinder.Page(status: status, body: Data(body.utf8))
        }
    }

    private func find(_ address: String, on network: Network) async -> MusicServerFinder.Found? {
        await MusicServerFinder { await network.answer($0) }.find(from: address)
    }

    private func url(_ text: String) -> URL { URL(string: text)! }

    func testTheAddressTypedWinsWhenAServerIsThere() async {
        let network = Network(subsonic: ["https://nas", "http://nas", "http://nas:4533"])

        let found = await find("nas", on: network)

        XCTAssertEqual(found, .subsonic(url("https://nas")))
    }

    func testABareNameFindsTheServerOnItsUsualPort() async {
        let network = Network(subsonic: ["http://nas:4533"], pages: ["http://nas"])

        let found = await find("nas", on: network)

        XCTAssertEqual(found, .subsonic(url("http://nas:4533")))
    }

    func testAnAddressCopiedFromTheBrowserFindsTheServerAboveThePage() async {
        let network = Network(subsonic: ["http://192.168.1.20:4533"], pages: ["http://192.168.1.20:4533/app"])

        let found = await find("192.168.1.20:4533/app/#/album/recentlyAdded", on: network)

        XCTAssertEqual(found, .subsonic(url("http://192.168.1.20:4533")))
    }

    func testAJellyfinIsNamedOnlyWhenNoSubsonicServerAnswers() async {
        let page = "http://nas:8096/web/index.html#/home"
        let alone = await find(page, on: Network(jellyfin: ["http://nas:8096"]))
        let beside = await find("nas", on: Network(subsonic: ["http://nas:4533"], jellyfin: ["http://nas", "http://nas:8096"]))

        XCTAssertEqual(alone, .jellyfin(url("http://nas:8096")))
        XCTAssertEqual(beside, .subsonic(url("http://nas:4533")))
    }

    func testAnyOtherPageIsNamedWhereItAnswers() async {
        let typed = await find("http://router.lan", on: Network(pages: ["http://router.lan"]))
        let withoutEncryption = await find("nas:5000", on: Network(pages: ["http://nas:5000"]))

        XCTAssertEqual(typed, .website(url("http://router.lan")))
        XCTAssertEqual(withoutEncryption, .website(url("http://nas:5000")))
    }

    func testAPortThatOnlySpeaksEncryptedAndASilentAddressAreNothing() async {
        let certificateRefused = await find("nas:4533", on: Network(wantsEncryption: ["http://nas:4533"]))
        let silence = await find("music.example.com", on: Network())
        let nonsense = await find("ftp://nas", on: Network())

        XCTAssertNil(certificateRefused)
        XCTAssertNil(silence)
        XCTAssertNil(nonsense)
    }

    func testTheSearchSignsNobodyIn() async {
        let network = Network()

        _ = await find("nas", on: network)

        let asked = await network.asked
        XCTAssertEqual(asked.count, 4)
        XCTAssertTrue(asked.allSatisfy { $0.hasSuffix("/rest/ping?v=1.16.1&c=flaccy&f=json") }, "\(asked)")
    }

    func testAServerIsNotHeldUpByTheSlowerPlacesBehindIt() async {
        let finder = MusicServerFinder { url in
            if url.absoluteString.hasPrefix("https://nas/") { return .init(status: 200, body: Data(Self.asksWhoIsCalling.utf8)) }
            try? await Task.sleep(for: .seconds(60))
            return nil
        }
        let clock = ContinuousClock()

        let taken = await clock.measure { _ = await finder.find(from: "nas") }

        XCTAssertLessThan(taken, .seconds(10))
    }
}
