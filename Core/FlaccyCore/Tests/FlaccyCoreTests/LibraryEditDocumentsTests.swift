import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/library_edit_sync.rs`.
final class LibraryEditDocumentsTests: XCTestCase {

    private func values(_ title: String, track: Int) -> TrackInfoValues {
        TrackInfoValues(title: title, artist: "Artist", albumTitle: "Album", albumArtist: nil, trackNumber: track, discNumber: nil)
    }

    private func roundTrip(_ json: ServerJSON) throws -> ServerJSON {
        try JSONDecoder().decode(ServerJSON.self, from: JSONEncoder().encode(json))
    }

    func testASongEditCarriesOnlyTheFieldsSetAndReadsBackEqual() throws {
        let document = SongEditDocument(fields: [.title, .trackNumber], values: values("Renamed", track: 7))
        XCTAssertEqual(document.json, .object(["v": .int(1), "title": .string("Renamed"), "track": .int(7)]))
        XCTAssertEqual(SongEditDocument(json: try roundTrip(document.json)), document)
        XCTAssertEqual(SongEditDocument.scalarKey(songKey: "ab"), "meta/ab")
    }

    func testAClearedCreditAndDiscAreKeptAsSetToNothing() throws {
        let document = try XCTUnwrap(SongEditDocument(json: .object(["albumArtist": .null, "disc": .null])))
        XCTAssertEqual(document.fields, [.albumArtist, .discNumber])
        XCTAssertNil(document.values.albumArtist)
        XCTAssertNil(document.values.discNumber)
    }

    func testValuesOutsideTheRulesAreDroppedAndAnEmptyDocumentIsNothing() throws {
        let document = try XCTUnwrap(SongEditDocument(json: .object([
            "title": .string("  Two   words "), "track": .int(1000), "disc": .int(0),
        ])))
        XCTAssertEqual(document.fields, [.title])
        XCTAssertEqual(document.values.title, "Two words")
        XCTAssertNil(SongEditDocument(json: .object(["title": .string("   ")])))
        XCTAssertNil(SongEditDocument(json: .string("text")))
    }

    func testAlbumDetailsNameTheirAlbumAndCarryAClearedDetail() throws {
        let document = AlbumDetailsDocument(title: "Album", artist: "Artist", year: "1999", genre: nil)
        XCTAssertEqual(document.json["genre"], .null)
        XCTAssertEqual(AlbumDetailsDocument(json: try roundTrip(document.json)), document)
        let cleared = AlbumDetailsDocument(title: "Album", artist: "Artist", year: "1999", genre: "")
        XCTAssertEqual(cleared.json["genre"], .string(""))
        XCTAssertEqual(AlbumDetailsDocument(json: try roundTrip(cleared.json)), cleared)
        XCTAssertNil(AlbumDetailsDocument(json: .object(["artist": .string("A")])))
    }

    func testSmartRulesTravelAsTextSoAFullRangeSeedSurvives() throws {
        let rules = SmartPlaylistRules(conditions: [SmartCondition(field: .loved, op: .isTrue)], seed: UInt64.max - 1)
        let document = SmartPlaylistDocument(name: "Loved", rules: rules, createdAtMs: 1_700_000_000_000)
        XCTAssertNotNil(document.json["rules"]?.string)
        XCTAssertEqual(SmartPlaylistDocument(json: try roundTrip(document.json)), document)
        XCTAssertNil(SmartPlaylistDocument(json: .object(["name": .string("x"), "rules": .string("{")])))
    }
}
