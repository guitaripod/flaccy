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

    func testAnAlbumsVolumeNamesItsAlbumAndStaysInsideWhatTheControlsOffer() throws {
        let document = AlbumGainDocument(title: "Album", artist: "Artist", tenths: -35)
        XCTAssertEqual(AlbumGainDocument.scalarKey(albumKey: "abc"), "pref/albumgain/abc")
        XCTAssertEqual(AlbumGainDocument(json: try roundTrip(document.json)), document)
        let loud: ServerJSON = .object(["title": .string("Album"), "artist": .string("Artist"), "tenths": .int(900)])
        XCTAssertEqual(AlbumGainDocument(json: loud)?.tenths, 120)
        XCTAssertNil(AlbumGainDocument(json: .object(["title": .string("Album"), "artist": .string("Artist")])))
        XCTAssertNil(AlbumGainDocument(json: .object(["artist": .string("Artist"), "tenths": .int(5)])))
    }

    func testAHiddenSongNamesItself() throws {
        let document = HiddenSongDocument(title: "Intro", artist: "Artist", album: "Album")
        XCTAssertEqual(HiddenSongDocument.scalarKey(songKey: "abc"), "pref/hidden/abc")
        XCTAssertEqual(HiddenSongDocument(json: try roundTrip(document.json)), document)
        XCTAssertNil(HiddenSongDocument(json: .object(["title": .string(""), "artist": .string("A"), "album": .string("B")])))
        XCTAssertNil(HiddenSongDocument(json: .object(["title": .string("T"), "artist": .string("A")])))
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

    func testAnAlbumCoverNamesItsPictureAndTheSongsItCovers() throws {
        let blob = String(repeating: "ab", count: 32)
        let names = [("Album", "Artist"), ("Album", "Artist feat. Guest"), ("Album (Disc 2)", "Artist")]
            .map { AlbumCoverName(title: $0.0, artist: $0.1) }
        let document = try XCTUnwrap(AlbumCoverDocument(names: names, blob: blob))
        XCTAssertEqual(document.json, .object([
            "v": .int(1), "title": .string("Album"), "artist": .string("Artist"), "blob": .string(blob),
            "names": .array([
                .array([.string("Album"), .string("Artist feat. Guest")]), .array([.string("Album (Disc 2)"), .string("Artist")]),
            ]),
        ]))
        XCTAssertEqual(AlbumCoverDocument(json: try roundTrip(document.json)), document)
        XCTAssertEqual(AlbumCoverDocument.scalarKey(albumKey: "ab"), "pref/cover/ab")
        XCTAssertNil(AlbumCoverDocument(names: [], blob: blob))
        XCTAssertNil(AlbumCoverDocument(names: [AlbumCoverName(title: "", artist: "Artist")], blob: blob))
    }

    func testAnAlbumCoverWithoutAUsablePictureNamesNone() throws {
        for blob: ServerJSON in [.null, .string("../secret"), .string(String(repeating: "AB", count: 32)), .int(7)] {
            let document = try XCTUnwrap(AlbumCoverDocument(json: .object(["title": .string("A"), "artist": .string("B"), "blob": blob])))
            XCTAssertNil(document.blob)
            XCTAssertTrue(document.names.isEmpty)
        }
        XCTAssertNil(AlbumCoverDocument(json: .object(["title": .string(""), "artist": .string("B")])))
    }

    func testACompilationOfManyPerformersStaysUnderTheServersLimit() throws {
        let names = (0..<500).map { AlbumCoverName(title: "A \"Quoted\" Compilation", artist: "Performer \"\($0)\"") }
        let document = try XCTUnwrap(AlbumCoverDocument(names: names, blob: String(repeating: "0", count: 64)))
        XCTAssertGreaterThan(document.names.count, 40)
        XCTAssertLessThan(try XCTUnwrap(document.json.text).utf8.count, 4_096)
    }

    func testSmartRulesTravelAsTextSoAFullRangeSeedSurvives() throws {
        let rules = SmartPlaylistRules(conditions: [SmartCondition(field: .loved, op: .isTrue)], seed: UInt64.max - 1)
        let document = SmartPlaylistDocument(name: "Loved", rules: rules, createdAtMs: 1_700_000_000_000)
        XCTAssertNotNil(document.json["rules"]?.string)
        XCTAssertEqual(SmartPlaylistDocument(json: try roundTrip(document.json)), document)
        XCTAssertNil(SmartPlaylistDocument(json: .object(["name": .string("x"), "rules": .string("{")])))
    }
}
