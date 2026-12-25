import GRDB
import XCTest
@testable import FlaccyEngine

/// What a person puts on the Wantlist themselves, over Flaccy's own suggestions and over their own earlier no.
final class WantlistDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-wantlist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func album(_ source: WantlistSource, imageURL: String? = nil, key: String = "album\u{0}nova lane\u{0}glass harbour", kind: WantlistKind = .album) -> WantlistRecord {
        WantlistRecord(
            normKey: key, kind: kind.rawValue, title: "Glass Harbour", artist: "Nova Lane", imageURL: imageURL,
            state: WantlistState.wanted.rawValue, source: source.rawValue, score: 1, reason: source.rawValue, playCount: 0, addedAt: Date(), acknowledged: source == .manual
        )
    }

    func testAnAlbumTakenOffTheListCanBePutBack() throws {
        try db.wantByHand(album(.manual))
        try db.updateWantlistState(normKey: album(.manual).normKey, state: WantlistState.dismissed.rawValue, resolvedAt: Date())
        try db.mergeWantlistSuggestions([album(.history)])
        XCTAssertEqual(try db.fetchWantlist(states: ["wanted"]).count, 0)
        try db.wantByHand(album(.manual))
        let wanted = try db.fetchWantlist(states: ["wanted"])
        XCTAssertEqual(wanted.map(\.source), ["manual"])
        XCTAssertNil(wanted.first?.resolvedAt)
    }

    private func counts() throws -> [Int] {
        [try db.fetchWantlist(states: ["wanted"]).count, try db.fetchHeldAlbums().count]
    }

    func testAnAlbumOwnedElsewhereIsNeverSuggestedAndGoesBackToHowItStood() throws {
        let key = album(.manual).normKey
        XCTAssertNil(try db.ownByHand(album(.manual)))
        try db.mergeWantlistSuggestions([album(.history)])
        XCTAssertEqual(try counts(), [0, 1])
        try db.disown(normKey: key, before: nil)
        try db.mergeWantlistSuggestions([album(.history)])
        XCTAssertEqual(try counts(), [1, 0], "nothing of it stays")

        let before = try XCTUnwrap(try db.ownByHand(album(.manual)))
        XCTAssertEqual(before.source, "history")
        try db.disown(normKey: key, before: before)
        let back = try XCTUnwrap(try db.fetchWantlist(states: ["wanted"]).first)
        XCTAssertEqual(back.source, "history")
        XCTAssertNil(back.resolvedAt)

        try db.ownByHand(album(.manual))
        try db.wantByHand(album(.manual))
        try db.disown(normKey: key, before: nil)
        XCTAssertEqual(try counts(), [1, 0], "wanted again, it is not what is taken back")
    }

    func testAnAlbumThatWasGotIsOwnedAndABetterCopyOfOneIsNot() throws {
        try db.mergeWantlistSuggestions([album(.history), album(.upgrade, key: "better"), album(.history, key: "song", kind: .track)])
        for key in [album(.history).normKey, "better", "song"] { try db.gotWantlistItem(normKey: key) }
        XCTAssertEqual(try counts(), [0, 1])
        XCTAssertEqual(try db.fetchHeldAlbums().map(\.normKey), [album(.history).normKey])
    }

    func testAskingForASuggestionMakesItThePersonsOwn() throws {
        try db.mergeWantlistSuggestions([album(.history, imageURL: "https://example.com/cover.jpg")])
        try db.wantByHand(album(.manual))
        let wanted = try db.fetchWantlist(states: ["wanted"])
        XCTAssertEqual(wanted.map(\.source), ["manual"])
        XCTAssertEqual(wanted.first?.imageURL, "https://example.com/cover.jpg")
        try db.mergeWantlistSuggestions([album(.history)])
        XCTAssertEqual(try db.fetchWantlist(states: ["wanted"]).map(\.source), ["manual"])
    }
}
