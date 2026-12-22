import XCTest
@testable import FlaccyCore

/// The choice among several pictures gives the same answers as the tests of `linux/library/src/embedded_picture.rs`. The files
/// are put together here byte by byte, with no sound in them.
final class EmbeddedPictureTests: XCTestCase {

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("embedded-picture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testE1TheFrontCoverWinsAndAnIconComesLast() {
        XCTAssertNil(EmbeddedPicture.cover(ofKinds: []))
        let answers: [([Int], Int)] = [
            ([3], 0), ([0], 0), ([4], 0), ([1], 0), ([0, 3], 1), ([4, 3], 1), ([1, 3, 3], 1), ([4, 0], 1), ([5, 0], 1),
            ([4, 5], 1), ([1, 4], 1), ([2, 8, 5], 1), ([0, 0], 0), ([5, 6], 0),
        ]
        for (kinds, place) in answers { XCTAssertEqual(EmbeddedPicture.cover(ofKinds: kinds), place, "\(kinds)") }
    }

    func testE2AFlacPictureIsTakenWhateverItSaysItIsOf() throws {
        for kind in [0, 3, 4, 5, 6] {
            XCTAssertEqual(try cover(flac([picture(kind)])), bytes(kind), "\(kind)")
        }
        XCTAssertEqual(try cover(flac([picture(4), picture(1), picture(3), picture(0)])), bytes(3))
        XCTAssertNil(try cover(flac([])))
    }

    func testE3AllPicturesComeWithTheCoverFirst() throws {
        let file = try file(flac([picture(1), picture(4), picture(5), picture(0), picture(3)]))
        XCTAssertEqual(EmbeddedPicture.all(in: file), [3, 0, 5, 4, 1].map(bytes))
    }

    func testE4AnID3TagInFrontOfAFlacFileIsSteppedOver() throws {
        let tag = Array("ID3".utf8) + [4, 0, 0, 0, 0, 2, 5] + [UInt8](repeating: 7, count: 261)
        XCTAssertEqual(try cover(tag + flac([picture(0)])), bytes(0))
    }

    func testE5ALinkAnEmptyPictureAndACutFileAreNoCover() throws {
        XCTAssertNil(try cover(flac([picture(3, mediaType: "-->")])))
        XCTAssertNil(try cover(flac([picture(3, of: [])])))
        let whole = flac([picture(3)])
        XCTAssertNil(try cover(Array(whole.dropLast(20))))
    }

    func testE6APictureInOggCommentsIsPutTogetherFromItsPages() throws {
        let large = (0..<150_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        for opening in [[0x03] + Array("vorbis".utf8), Array("OpusTags".utf8)] {
            let comments = opening + comments(["TITLE=Boat", "metadata_block_picture=\(base64(picture(0, of: large)))"])
            XCTAssertEqual(try cover(ogg([Array("head".utf8), comments])), Data(large))
        }
    }

    func testE7TheOlderCommentForACoverIsReadAndAFrontCoverBesideItWins() throws {
        let old = "COVERART=\(Data(bytes(9)).base64EncodedString())"
        let opening = Array("OpusTags".utf8)
        XCTAssertEqual(try cover(ogg([[1], opening + comments([old])])), bytes(9))
        XCTAssertEqual(try cover(ogg([[1], opening + comments([old, "METADATA_BLOCK_PICTURE=\(base64(picture(3)))"])])), bytes(3))
        XCTAssertNil(try cover(ogg([[1], opening + comments(["ARTIST=North Window"])])))
    }

    func testE8FlacInsideOggKeepsItsBlocks() throws {
        let head = [0x7F] + Array("FLAC".utf8) + [1, 0, 0, 3] + Array("fLaC".utf8) + block(0, [UInt8](repeating: 0, count: 34), last: false)
        let packets = [head, block(4, comments(["TITLE=Boat"]), last: false), block(6, picture(4), last: false), block(6, picture(0), last: true)]
        XCTAssertEqual(try cover(ogg(packets)), bytes(0))
    }

    func testE9EveryOtherFileHasNone() throws {
        XCTAssertNil(try cover(Array("ID3".utf8) + [3, 0, 0, 0, 0, 0, 0] + [0xFF, 0xFB, 0x90, 0]))
        XCTAssertNil(try cover([]))
        XCTAssertNil(EmbeddedPicture.cover(in: folder.appendingPathComponent("gone.flac")))
        XCTAssertNil(EmbeddedPicture.cover(in: URL(string: "https://example.com/song.flac")!))
    }

    /// A damaged file answers with nothing or a picture. It never traps.
    func testE10DamageNeverTraps() throws {
        let files = [
            flac([picture(4), picture(0)]),
            ogg([[1], Array("OpusTags".utf8) + comments(["TITLE=Boat", "METADATA_BLOCK_PICTURE=\(base64(picture(0)))"])]),
        ]
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random(below limit: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(limit))
        }
        for whole in files {
            for length in stride(from: 0, to: whole.count, by: 3) { _ = try cover(Array(whole.prefix(length))) }
            for _ in 0..<600 {
                var damaged = whole
                for _ in 0...random(below: 4) { damaged[random(below: damaged.count)] = [0, 0xFF, UInt8(random(below: 256))][random(below: 3)] }
                _ = try file(damaged, then: EmbeddedPicture.all(in:))
            }
        }
    }

    private func file(_ bytes: [UInt8]) throws -> URL {
        let file = folder.appendingPathComponent("song")
        try Data(bytes).write(to: file)
        return file
    }

    private func file<Answer>(_ bytes: [UInt8], then ask: (URL) -> Answer) throws -> Answer {
        ask(try file(bytes))
    }

    private func cover(_ bytes: [UInt8]) throws -> Data? {
        try file(bytes, then: EmbeddedPicture.cover(in:))
    }

    /// What stands for the picture of a kind: a few bytes no other kind has.
    private func bytes(_ kind: Int) -> Data {
        Data([UInt8](repeating: UInt8(100 + kind), count: 40 + kind))
    }

    private func picture(_ kind: Int, mediaType: String = "image/jpeg", of content: [UInt8]? = nil) -> [UInt8] {
        let content = content ?? Array(bytes(kind))
        let description = Array("Cover".utf8)
        return big(kind) + big(mediaType.utf8.count) + Array(mediaType.utf8) + big(description.count) + description
            + big(200) + big(200) + big(24) + big(0) + big(content.count) + content
    }

    private func big(_ number: Int) -> [UInt8] {
        [UInt8(number >> 24), UInt8(number >> 16 & 255), UInt8(number >> 8 & 255), UInt8(number & 255)]
    }

    private func block(_ type: UInt8, _ content: [UInt8], last: Bool) -> [UInt8] {
        [type | (last ? 0x80 : 0)] + big(content.count).dropFirst() + content
    }

    private func flac(_ pictures: [[UInt8]]) -> [UInt8] {
        let blocks: [(UInt8, [UInt8])] = [(0, [UInt8](repeating: 1, count: 34)), (4, comments(["TITLE=Boat"]))] + pictures.map { (6, $0) }
        return Array("fLaC".utf8) + blocks.enumerated().flatMap { block($1.0, $1.1, last: $0 == blocks.count - 1) }
    }

    private func comments(_ comments: [String]) -> [UInt8] {
        let vendor = "Flaccy"
        return [vendor].flatMap(field) + big(comments.count).reversed() + comments.flatMap(field)
    }

    private func field(_ text: String) -> [UInt8] {
        big(text.utf8.count).reversed() + Array(text.utf8)
    }

    private func base64(_ block: [UInt8]) -> String {
        Data(block).base64EncodedString()
    }

    /// An Ogg file with a packet to a page, or as many pages as it takes, and a page of another stream after each.
    private func ogg(_ packets: [[UInt8]]) -> [UInt8] {
        packets.flatMap { packet in
            var lacing = [UInt8](repeating: 255, count: packet.count / 255) + [UInt8(packet.count % 255)]
            var rest = packet[...]
            var pages: [UInt8] = []
            while !lacing.isEmpty {
                let table = lacing.prefix(255)
                let length = table.reduce(0) { $0 + Int($1) }
                pages += page(stream: 1, table: Array(table), content: Array(rest.prefix(length)))
                    + page(stream: 2, table: [3], content: [9, 9, 9])
                lacing.removeFirst(table.count)
                rest = rest.dropFirst(length)
            }
            return pages
        }
    }

    private func page(stream: UInt8, table: [UInt8], content: [UInt8]) -> [UInt8] {
        Array("OggS".utf8) + [0, 0] + [UInt8](repeating: 0, count: 8) + [stream, 0, 0, 0] + [UInt8](repeating: 0, count: 8)
            + [UInt8(table.count)] + table + content
    }
}
