import Foundation
import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/flac_tag.rs`: same fixtures, same golden output bytes.
final class FlacTagTests: XCTestCase {

    private let streamInfo: [UInt8] = (0..<34).map { UInt8($0) }
    private let seekTable: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00]
    private let picture: [UInt8] = [0x00, 0x00, 0x00, 0x03, 0x66, 0x6F, 0x6F, 0xFF, 0xFE, 0x00]
    private let room: [UInt8] = [0x00, 0x00, 0x00, 0x00]
    private let audio: [UInt8] = [0xFF, 0xF8, 0x69, 0x18, 0x00, 0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0x80, 0x7F, 0x00]
    private let vendor = "Flaccy Test"
    private let goldenComments = [
        "title=old", "ARTIST=a", "X-CUSTOM=Keep=Me", "artist=b", "ALBUM=alb", "TRACKNUMBER=5",
    ]

    private let goldenHex =
        "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400006a0b000000466c61636379205465737406000000090000007469746c653d6f6c64080000004152544953543d6110000000582d435553544f4d3d4b6565703d4d65080000006172746973743d6209000000414c42554d3d616c620d000000545241434b4e554d4245523d350600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00"
    private let bareHex =
        "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00"
    private let updateHex =
        "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400006e0b000000466c616363792054657374050000000f0000005449544c453d4e6577205469746c65120000004152544953543d4f6e6c792041727469737410000000582d435553544f4d3d4b6565703d4d6509000000414c42554d3d616c620d000000545241434b4e554d4245523d350600000a00000003666f6ffffe0081000000fff869180000deadbeef807f00"
    private let addHex =
        "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400009c0b000000466c61636379205465737409000000090000007469746c653d6f6c64080000004152544953543d6110000000582d435553544f4d3d4b6565703d4d65080000006172746973743d6209000000414c42554d3d616c620d000000545241434b4e554d4245523d3513000000414c42554d4152544953543d566172696f757309000000444154453d323032360a00000047454e52453d526f636b0600000a00000003666f6ffffe0081000006000000000000fff869180000deadbeef807f00"
    private let removeHex =
        "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400005d0b000000466c61636379205465737405000000090000007469746c653d6f6c64080000004152544953543d6110000000582d435553544f4d3d4b6565703d4d65080000006172746973743d620d000000545241434b4e554d4245523d350600000a00000003666f6ffffe00810000110000000000000000000000000000000000fff869180000deadbeef807f00"
    private let bareAddHex =
        "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210600000a00000003666f6ffffe000400002906000000466c61636379020000000a0000005449544c453d536f6e6709000000444154453d3230323681000006000000000000fff869180000deadbeef807f00"

    private func block(type: UInt8, payload: [UInt8], last: Bool) -> [UInt8] {
        [
            (last ? 0x80 : 0) | type,
            UInt8((payload.count >> 16) & 0xFF),
            UInt8((payload.count >> 8) & 0xFF),
            UInt8(payload.count & 0xFF),
        ] + payload
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ]
    }

    private func vorbisComment(vendor: String, comments: [String]) -> [UInt8] {
        vorbisCommentBytes(vendor: Array(vendor.utf8), comments: comments.map { Array($0.utf8) })
    }

    private func vorbisCommentBytes(vendor: [UInt8], comments: [[UInt8]]) -> [UInt8] {
        var payload = le32(UInt32(vendor.count)) + vendor + le32(UInt32(comments.count))
        for comment in comments {
            payload += le32(UInt32(comment.count)) + comment
        }
        return payload
    }

    private func flac(blocks: [(type: UInt8, payload: [UInt8], last: Bool)]) -> [UInt8] {
        Array("fLaC".utf8) + blocks.flatMap { block(type: $0.type, payload: $0.payload, last: $0.last) } + audio
    }

    private var goldenFlac: Data {
        Data(flac(blocks: [
            (0, streamInfo, false),
            (3, seekTable, false),
            (4, vorbisComment(vendor: vendor, comments: goldenComments), false),
            (6, picture, false),
            (1, room, true),
        ]))
    }

    private var bareFlac: Data {
        Data(flac(blocks: [
            (0, streamInfo, false),
            (6, picture, false),
            (1, room, true),
        ]))
    }

    private func flacWithRawCommentPayload(_ payload: [UInt8]) -> Data {
        Data(flac(blocks: [
            (0, streamInfo, false),
            (4, payload, true),
        ]))
    }

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private func metadataBlocks(
        in data: Data
    ) -> (blocks: [(type: UInt8, last: Bool, payload: [UInt8])], audio: [UInt8])? {
        let bytes = Array(data)
        guard bytes.starts(with: Array("fLaC".utf8)) else { return nil }
        var offset = 4
        var blocks: [(type: UInt8, last: Bool, payload: [UInt8])] = []
        while true {
            guard offset + 4 <= bytes.count else { return nil }
            let header = bytes[offset]
            let last = header & 0x80 != 0
            let type = header & 0x7F
            let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let start = offset + 4
            let end = start + length
            guard end <= bytes.count else { return nil }
            blocks.append((type, last, Array(bytes[start..<end])))
            offset = end
            if last { return (blocks, Array(bytes[offset..<bytes.count])) }
        }
    }

    private func containsSubsequence(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count)
        where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(".flaccy-tag-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// What a change leaves of a song holding `data`, with six bytes of room where the audio has to move.
    private func applying(_ changes: [FlacTagKey: String?], to data: Data) throws -> Data {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("song.flac")
        try data.write(to: file)
        try FlacTag.rewrite(changes, to: file, spare: 6)
        return try Data(contentsOf: file)
    }

    private func posixMode(of url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        if let number = attributes[.posixPermissions] as? NSNumber { return number.intValue }
        if let value = attributes[.posixPermissions] as? UInt { return Int(value) }
        return attributes[.posixPermissions] as? Int
    }

    private func directoryEntries(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testKeyRawValuesAndOrder() {
        XCTAssertEqual(
            FlacTagKey.allCases.map(\.rawValue),
            ["TITLE", "ARTIST", "ALBUM", "ALBUMARTIST", "TRACKNUMBER", "DISCNUMBER", "DATE", "GENRE"]
        )
    }

    func testFixtureMatchesMirroredGoldenBytes() {
        XCTAssertEqual(hex(goldenFlac), goldenHex)
        XCTAssertEqual(hex(bareFlac), bareHex)
    }

    func testCommentsReadsCaseInsensitiveKeysInFileOrder() {
        XCTAssertEqual(FlacTag.comments(in: goldenFlac), [
            "TITLE": ["old"],
            "ARTIST": ["a", "b"],
            "ALBUM": ["alb"],
            "TRACKNUMBER": ["5"],
            "X-CUSTOM": ["Keep=Me"],
        ])
        XCTAssertEqual(FlacTag.comments(in: bareFlac), [:])
    }

    func testUpdateExistingKeyInPlace() throws {
        let updated = try applying([.title: "New Title", .artist: "Only Artist"], to: goldenFlac)
        XCTAssertEqual(hex(updated), updateHex)
        XCTAssertEqual(FlacTag.comments(in: updated), [
            "TITLE": ["New Title"],
            "ARTIST": ["Only Artist"],
            "X-CUSTOM": ["Keep=Me"],
            "ALBUM": ["alb"],
            "TRACKNUMBER": ["5"],
        ])
    }

    func testAddMissingKeysAppendsInCaseOrder() throws {
        let updated = try applying(
            [.genre: "Rock", .date: "2026", .albumArtist: "Various"], to: goldenFlac
        )
        XCTAssertEqual(hex(updated), addHex)
        XCTAssertEqual(FlacTag.comments(in: updated), [
            "TITLE": ["old"],
            "ARTIST": ["a", "b"],
            "ALBUM": ["alb"],
            "ALBUMARTIST": ["Various"],
            "TRACKNUMBER": ["5"],
            "DATE": ["2026"],
            "GENRE": ["Rock"],
            "X-CUSTOM": ["Keep=Me"],
        ])
    }

    func testRemoveKeyWithNilOrEmptyString() throws {
        let removedNil = try applying([.album: nil], to: goldenFlac)
        let removedEmpty = try applying([.album: ""], to: goldenFlac)
        XCTAssertEqual(hex(removedNil), removeHex)
        XCTAssertEqual(removedEmpty, removedNil)
        XCTAssertNil(FlacTag.comments(in: removedNil)["ALBUM"])
        let removedArtist = try applying([.artist: nil], to: goldenFlac)
        XCTAssertNil(FlacTag.comments(in: removedArtist)["ARTIST"])
        XCTAssertEqual(FlacTag.comments(in: removedArtist)["ALBUM"], ["alb"])
        XCTAssertEqual(FlacTag.comments(in: removedArtist)["X-CUSTOM"], ["Keep=Me"])
    }

    func testAChangedDateReachesTheOriginalOneAndAClearedOneTakesEveryDateAlong() throws {
        let dated = flacWithRawCommentPayload(vorbisComment(vendor: vendor, comments: [
            "originalyear=1973", "TITLE=old", "DATE=2011-01-31", "ORIGINALDATE=1973-03-01", "YEAR=2011", "Release Date=2011-01-31",
        ]))
        let changed = try applying([.date: "1975"], to: dated)
        XCTAssertEqual(FlacTag.comments(in: changed), [
            "ORIGINALYEAR": ["1975"], "TITLE": ["old"], "DATE": ["1975"], "ORIGINALDATE": ["1975"],
            "YEAR": ["2011"], "RELEASE DATE": ["2011-01-31"],
        ])
        XCTAssertNotNil(changed.range(of: Data("ORIGINALYEAR=1975\u{9}\0\0\0TITLE=old\u{9}\0\0\0DATE=1975".utf8)))

        let cleared = try applying([.date: nil as String?], to: dated)
        XCTAssertEqual(FlacTag.comments(in: cleared), ["TITLE": ["old"]])
        let untouched = try applying([.genre: "Rock"], to: dated)
        XCTAssertEqual(FlacTag.comments(in: untouched)["ORIGINALDATE"], ["1973-03-01"])
    }

    func testNoCommentBlockGainsOneWithLastFlagMoved() throws {
        let updated = try applying([.date: "2026", .title: "Song"], to: bareFlac)
        XCTAssertEqual(hex(updated), bareAddHex)
        XCTAssertEqual(FlacTag.comments(in: updated), ["TITLE": ["Song"], "DATE": ["2026"]])
        guard let before = metadataBlocks(in: bareFlac), let after = metadataBlocks(in: updated) else {
            return XCTFail("fixture or output did not parse as FLAC metadata")
        }
        XCTAssertEqual(after.blocks.map(\.type), [0, 6, 4, 1])
        XCTAssertEqual(after.blocks.map(\.last), [false, false, false, true])
        for index in 0..<2 { XCTAssertEqual(after.blocks[index].payload, before.blocks[index].payload) }
        XCTAssertEqual(
            after.blocks[2].payload,
            vorbisComment(vendor: "Flaccy", comments: ["TITLE=Song", "DATE=2026"])
        )
        XCTAssertEqual(after.blocks[3].payload, [UInt8](repeating: 0, count: 6))
        XCTAssertEqual(after.audio, before.audio)
        XCTAssertEqual(after.audio, audio)
    }

    func testAFileThatSaysItAllAlreadyIsLeftAlone() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let same: [FlacTagKey: String?] = [.trackNumber: "5", .genre: nil]
        for (data, changes) in [(goldenFlac, [:]), (goldenFlac, same), (bareFlac, [:]), (bareFlac, [.genre: nil])] {
            let file = folder.appendingPathComponent("song.flac")
            try data.write(to: file)
            let before = try FileManager.default.attributesOfItem(atPath: file.path)
            try FlacTag.write(changes, to: file)
            let after = try FileManager.default.attributesOfItem(atPath: file.path)
            XCTAssertEqual(try Data(contentsOf: file), data)
            XCTAssertEqual(after[.systemFileNumber] as? Int, before[.systemFileNumber] as? Int)
            XCTAssertEqual(after[.modificationDate] as? Date, before[.modificationDate] as? Date)
        }
    }

    func testTheAudioStaysWhereItIsWhileThePaddingCanGiveOrTakeTheRoom() throws {
        let cases: [(title: String, padding: Int?)] = [("", 17), ("old", 4), ("older", 2), ("old son", 0), ("older songs", nil)]
        for (title, padding) in cases {
            let changed = try applying([.title: title], to: goldenFlac)
            let (blocks, sound) = try XCTUnwrap(metadataBlocks(in: changed), title)
            XCTAssertEqual(changed.count, goldenFlac.count, title)
            XCTAssertEqual(blocks.map(\.type), padding == nil ? [0, 3, 4, 6] : [0, 3, 4, 6, 1], title)
            XCTAssertEqual(blocks.last?.payload, padding.map { [UInt8](repeating: 0, count: $0) } ?? picture, title)
            XCTAssertEqual(sound, audio, title)
        }
    }

    func testAChangeThePaddingCannotHoldMovesTheAudioAndLeavesRoomForTheNext() throws {
        for title in ["old song", "old songs", "old songs!", "older songs!"] {
            let changed = try applying([.title: title], to: goldenFlac)
            let (blocks, sound) = try XCTUnwrap(metadataBlocks(in: changed), title)
            XCTAssertEqual(blocks.last?.type, 1, title)
            XCTAssertEqual(blocks.last?.payload, [UInt8](repeating: 0, count: 6), title)
            XCTAssertEqual(sound, audio, title)
        }

        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("song.flac")
        try goldenFlac.write(to: file)
        try FlacTag.write([.title: "older songs!"], to: file)
        let moved = try Data(contentsOf: file)
        XCTAssertEqual(metadataBlocks(in: moved)?.blocks.last?.payload.count, 8192)
        let long = String(repeating: "a", count: 8000)
        try FlacTag.write([.title: long], to: file)
        let next = try Data(contentsOf: file)
        XCTAssertEqual(next.count, moved.count)
        XCTAssertEqual(FlacTag.comments(in: next)["TITLE"], [long])
        XCTAssertEqual(Array(next.suffix(audio.count)), audio)
    }

    func testAudioOfSeveralStretchesArrivesWhole() throws {
        let long = (0..<2_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }
        let song = goldenFlac.dropLast(audio.count) + Data(long)
        for title in ["older", "older songs!"] {
            let changed = try applying([.title: title], to: song)
            XCTAssertEqual(FlacTag.comments(in: changed)["TITLE"], [title])
            XCTAssertTrue(metadataBlocks(in: changed)?.audio == long, title)
        }
    }

    func testScatteredPaddingBecomesOneBlockAtTheEnd() throws {
        let scattered = Data(flac(blocks: [
            (0, streamInfo, false),
            (1, [UInt8](repeating: 0, count: 10), false),
            (4, vorbisComment(vendor: vendor, comments: goldenComments), false),
            (1, [UInt8](repeating: 0, count: 3), false),
            (6, picture, true),
        ]))
        let changed = try applying([.title: "older"], to: scattered)
        let (blocks, sound) = try XCTUnwrap(metadataBlocks(in: changed))
        XCTAssertEqual(blocks.map(\.type), [0, 4, 6, 1])
        XCTAssertEqual(blocks.last?.payload, [UInt8](repeating: 0, count: 15))
        XCTAssertEqual(changed.count, scattered.count)
        XCTAssertEqual(sound, audio)
    }

    func testAReadOnlySongIsTaggedAndStaysReadOnly() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for title in ["older", "older songs!"] {
            let file = folder.appendingPathComponent("\(title).flac")
            try goldenFlac.write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
            try FlacTag.write([.title: title], to: file)
            XCTAssertEqual(FlacTag.comments(in: try Data(contentsOf: file))["TITLE"], [title])
            XCTAssertEqual(posixMode(of: file), 0o444)
        }
    }

    func testALinkToASongLeavesTheSongItLeadsToAsItWas() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let elsewhere = folder.appendingPathComponent("elsewhere.flac")
        let link = folder.appendingPathComponent("song.flac")
        try goldenFlac.write(to: elsewhere)
        for title in ["older", "older songs!"] {
            try? FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)
            try FlacTag.write([.title: title], to: link)
            XCTAssertEqual(try Data(contentsOf: elsewhere), goldenFlac)
            XCTAssertEqual(FlacTag.comments(in: try Data(contentsOf: link))["TITLE"], [title])
        }
        XCTAssertEqual(try directoryEntries(folder), ["elsewhere.flac", "song.flac"])
    }

    #if canImport(Darwin)
    func testWhatTheFinderKnowsOfASongStaysWithIt() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = Array("mine".utf8)
        for title in ["older", "older songs!"] {
            let file = folder.appendingPathComponent("\(title).flac")
            try goldenFlac.write(to: file)
            XCTAssertEqual(setxattr(file.path, "com.example.note", note, note.count, 0, 0), 0)
            try FlacTag.write([.title: title], to: file)
            XCTAssertEqual(getxattr(file.path, "com.example.note", nil, 0, 0, 0), note.count, title)
        }
    }

    func testASongLockedInTheFinderIsRefusedAndNothingIsLeftBeside() throws {
        let folder = try makeTemporaryFolder()
        let file = folder.appendingPathComponent("song.flac")
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try goldenFlac.write(to: file)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        for title in ["older", "older songs!"] {
            XCTAssertThrowsError(try FlacTag.write([.title: title], to: file)) { error in
                XCTAssertEqual(error as? FlacTagError, .unwritable)
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), goldenFlac)
        XCTAssertEqual(try directoryEntries(folder), ["song.flac"])
    }
    #endif

    func testOtherBlocksAndAudioStayByteIdenticalWithUTF8Comments() throws {
        let customVendor = "Flaccy ✓ 1.0"
        let rich = Data(flac(blocks: [
            (0, streamInfo, false),
            (3, seekTable, false),
            (4, vorbisComment(
                vendor: customVendor,
                comments: ["TITLE=夜に駆ける", "ARTIST=YOASOBI", "NOTE=Café", "EMPTY=", "NOEQUALS"]
            ), false),
            (6, picture, false),
            (1, room, true),
        ]))
        let updated = try applying([.title: "群青", .artist: "YOASOBI"], to: rich)
        guard let before = metadataBlocks(in: rich), let after = metadataBlocks(in: updated) else {
            return XCTFail("fixture or output did not parse as FLAC metadata")
        }
        XCTAssertEqual(after.blocks.count, before.blocks.count)
        XCTAssertEqual(updated.count, rich.count)
        for index in 0..<before.blocks.count where ![1, 4].contains(before.blocks[index].type) {
            XCTAssertEqual(after.blocks[index].type, before.blocks[index].type)
            XCTAssertEqual(after.blocks[index].last, before.blocks[index].last)
            XCTAssertEqual(after.blocks[index].payload, before.blocks[index].payload)
        }
        XCTAssertEqual(after.audio, before.audio)
        XCTAssertEqual(after.audio, audio)
        let payload = after.blocks[2].payload
        let vendorBytes = Array(customVendor.utf8)
        let vendorRecord = le32(UInt32(vendorBytes.count)) + vendorBytes
        XCTAssertEqual(Array(payload.prefix(vendorRecord.count)), vendorRecord)
        let rawNote = Array("NOTE=Café".utf8)
        XCTAssertTrue(containsSubsequence(payload, le32(UInt32(rawNote.count)) + rawNote))
        let rawEmpty = Array("EMPTY=".utf8)
        XCTAssertTrue(containsSubsequence(payload, le32(UInt32(rawEmpty.count)) + rawEmpty))
        let rawNoEquals = Array("NOEQUALS".utf8)
        XCTAssertTrue(containsSubsequence(payload, le32(UInt32(rawNoEquals.count)) + rawNoEquals))
        XCTAssertEqual(FlacTag.comments(in: updated), [
            "TITLE": ["群青"],
            "ARTIST": ["YOASOBI"],
            "NOTE": ["Café"],
            "EMPTY": [""],
        ])
    }

    func testRejectsNonFlacAndID3Prefix() {
        for data in [Data("RIFF0000WAVEfmt ".utf8), Data(), Data([0x66, 0x4C, 0x61])] {
            XCTAssertEqual(FlacTag.comments(in: data), [:])
            XCTAssertThrowsError(try applying([.title: "x"], to: data)) { error in
                XCTAssertEqual(error as? FlacTagError, .notFlac)
            }
        }
        let id3Flac = Data(
            Array("ID3".utf8) + [3, 0, 0, 0, 0, 0, 6] + [UInt8](repeating: 0, count: 6) + Array(goldenFlac)
        )
        XCTAssertEqual(FlacTag.comments(in: id3Flac), [:])
        XCTAssertThrowsError(try applying([.title: "x"], to: id3Flac)) { error in
            XCTAssertEqual(error as? FlacTagError, .malformed)
        }
    }

    func testRejectsTruncatedOrUnterminatedMetadata() {
        let truncated = [
            Data("fLaC".utf8),
            Data(Array("fLaC".utf8) + [0x00, 0x00, 0x00]),
            Data(Array("fLaC".utf8) + [0x80, 0, 0, 34] + [0x01, 0x02]),
            Data(Array("fLaC".utf8) + [0x00, 0, 0, 34] + streamInfo),
            Data(Array("fLaC".utf8) + [0x80, 0, 2, 34] + streamInfo),
        ]
        for data in truncated {
            XCTAssertEqual(FlacTag.comments(in: data), [:])
            XCTAssertThrowsError(try applying([.title: "x"], to: data)) { error in
                XCTAssertEqual(error as? FlacTagError, .malformed)
            }
        }
    }

    func testRejectsMalformedVorbisCommentPayloads() {
        let valid = vorbisComment(vendor: "v", comments: ["A=1", "B=2"])
        let malformed: [[UInt8]] = [
            [],
            le32(10) + [0x61, 0x62],
            le32(1) + [0x76],
            le32(1) + [0x76] + le32(2) + le32(3) + Array("A=1".utf8),
            le32(1) + [0x76] + le32(1) + le32(9) + Array("A=1".utf8),
            le32(1) + [0x76] + le32(0xFFFF_FFFF),
            valid + [0x00],
        ]
        for payload in malformed {
            let data = flacWithRawCommentPayload(payload)
            XCTAssertEqual(FlacTag.comments(in: data), [:])
            XCTAssertThrowsError(try applying([.title: "x"], to: data)) { error in
                XCTAssertEqual(error as? FlacTagError, .malformed)
            }
            XCTAssertThrowsError(try applying([:], to: data)) { error in
                XCTAssertEqual(error as? FlacTagError, .malformed)
            }
        }
    }

    func testWriteReplacesAtomicallyAndPreservesPermissions() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("song.flac")
        try goldenFlac.write(to: file, options: [])
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let changes: [FlacTagKey: String?] = [.title: "New Title", .artist: "Only Artist"]
        try FlacTag.write(changes, to: file)
        let written = try Data(contentsOf: file)
        XCTAssertEqual(written, try applying(changes, to: goldenFlac))
        XCTAssertEqual(hex(written), updateHex)
        XCTAssertEqual(posixMode(of: file), 0o640)
        XCTAssertEqual(try directoryEntries(folder), ["song.flac"])
        try FlacTag.write([:], to: file)
        XCTAssertEqual(try Data(contentsOf: file), written)
        XCTAssertEqual(posixMode(of: file), 0o640)
        XCTAssertEqual(try directoryEntries(folder), ["song.flac"])
    }

    func testWriteRefusesInvalidFilesWithoutTouchingThem() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let notFlac = folder.appendingPathComponent("song.wav")
        let riff = Data("RIFF0000WAVEfmt ".utf8)
        try riff.write(to: notFlac)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: notFlac.path)
        XCTAssertThrowsError(try FlacTag.write([.title: "x"], to: notFlac)) { error in
            XCTAssertEqual(error as? FlacTagError, .notFlac)
        }
        XCTAssertEqual(try Data(contentsOf: notFlac), riff)
        XCTAssertEqual(posixMode(of: notFlac), 0o600)
        let malformed = folder.appendingPathComponent("broken.flac")
        let broken = flacWithRawCommentPayload(le32(10) + [0x61])
        try broken.write(to: malformed)
        try FileManager.default.setAttributes([.posixPermissions: 0o604], ofItemAtPath: malformed.path)
        XCTAssertThrowsError(try FlacTag.write([.title: "x"], to: malformed)) { error in
            XCTAssertEqual(error as? FlacTagError, .malformed)
        }
        XCTAssertEqual(try Data(contentsOf: malformed), broken)
        XCTAssertEqual(posixMode(of: malformed), 0o604)
        XCTAssertEqual(try directoryEntries(folder), ["broken.flac", "song.wav"])
    }

    func testWriteReportsUnreadableAndUnwritable() throws {
        let folder = try makeTemporaryFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let missing = folder.appendingPathComponent("missing.flac")
        XCTAssertThrowsError(try FlacTag.write([.title: "x"], to: missing)) { error in
            XCTAssertEqual(error as? FlacTagError, .unreadable)
        }
        let locked = folder.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let file = locked.appendingPathComponent("song.flac")
        try goldenFlac.write(to: file, options: [])
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        }
        XCTAssertThrowsError(try FlacTag.write([.title: "New"], to: file)) { error in
            XCTAssertEqual(error as? FlacTagError, .unwritable)
        }
        XCTAssertEqual(try Data(contentsOf: file), goldenFlac)
        XCTAssertEqual(posixMode(of: file), 0o640)
        XCTAssertEqual(try directoryEntries(locked), ["song.flac"])
    }

    func testASongTellsItsNamesPlaceAndYearWithoutItsAudio() throws {
        let comments = ["TITLE=Aria", "Artist=Kimiko Ishizaka", "album=Goldberg", "ALBUM ARTIST=Kimiko", "TRACKNUMBER=1/32", "DATE=2012", "genre=Classical"]
        let head = Array("fLaC".utf8) + block(type: 0, payload: streamInfo, last: false)
            + block(type: 4, payload: vorbisComment(vendor: vendor, comments: comments), last: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("song-tag-\(UUID().uuidString).flac")
        try Data(head + audio).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let tag = try XCTUnwrap(FlacSongTag(of: url))
        XCTAssertEqual(tag.names, ["Aria", "Kimiko Ishizaka", "Goldberg", "Kimiko"])
        XCTAssertEqual(tag.trackNumber, 1)
        XCTAssertEqual(tag.fields.map(\.text), ["2012", "Classical"])
    }

    func testASongWithoutCommentsHasNoTag() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("no-tag-\(UUID().uuidString).flac")
        try Data(Array("fLaC".utf8) + block(type: 0, payload: streamInfo, last: true) + audio).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(FlacSongTag(of: url))
        XCTAssertNil(FlacSongTag(of: url.appendingPathExtension("gone")))
        let blank = try XCTUnwrap(FlacSongTag(comments: ["TITLE": ["  "], "ARTIST": ["", "b"]]))
        XCTAssertEqual(blank.names, [nil, "b", nil, nil])
        XCTAssertEqual(blank.trackNumber, 0)
    }
}
