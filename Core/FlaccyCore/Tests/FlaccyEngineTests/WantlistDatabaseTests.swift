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

    private func album(_ source: WantlistSource, imageURL: String? = nil) -> WantlistRecord {
        WantlistRecord(
            normKey: "album\u{0}nova lane\u{0}glass harbour", kind: WantlistKind.album.rawValue, title: "Glass Harbour", artist: "Nova Lane", imageURL: imageURL,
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
