import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/id3_details.rs`: the same tags, byte for byte.
final class ID3DetailsTests: XCTestCase {

    private let picture = 300

    private func details(_ file: [UInt8]) -> SongDetails? {
        ID3Details { offset, count in Array(file.dropFirst(Int(offset)).prefix(count)) }.map { SongDetails.stated(in: $0.fields) }
    }

    private func said(_ file: [UInt8], _ line: UInt = #line) -> [String] {
        guard let details = details(file) else {
            XCTFail("no tag", line: line)
            return []
        }
        return [details.year ?? "", details.genre ?? ""]
    }

    private func sevenBits(_ length: Int) -> [UInt8] {
        [21, 14, 7, 0].map { UInt8(length >> $0 & 0x7F) }
    }

    private func plain(_ length: Int) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(length >> $0 & 0xFF) }
    }

    private func frame(_ version: UInt8, _ name: String, _ flags: UInt8, _ content: [UInt8]) -> [UInt8] {
        let length = switch version {
        case 2: Array(plain(content.count).dropFirst())
        case 3: plain(content.count)
        default: sevenBits(content.count)
        }
        return Array(name.utf8) + length + (version > 2 ? [0, flags] : []) + content
    }

    private func text(_ version: UInt8, _ name: String, _ encoding: UInt8, _ bytes: [UInt8]) -> [UInt8] {
        frame(version, name, 0, [encoding] + bytes)
    }

    private func latin(_ version: UInt8, _ name: String, _ value: String) -> [UInt8] {
        text(version, name, 0, Array(value.utf8))
    }

    private func picture(_ version: UInt8) -> [UInt8] {
        frame(version, version == 2 ? "PIC" : "APIC", 0, Array(repeating: 0xFF, count: picture))
    }

    /// A tag with `frames` and some padding, then what stands for the audio.
    private func file(_ version: UInt8, _ flags: UInt8, _ frames: [UInt8]...) -> [UInt8] {
        let body = frames.flatMap { $0 } + Array(repeating: 0, count: 32)
        return Array("ID3".utf8) + [version, 0, flags] + sevenBits(body.count) + body + [0xFF, 0xFB, 0x90, 0x00]
    }

    func testT1EveryVersionIsReadPastItsPicture() {
        let v2 = file(2, 0, picture(2), latin(2, "TCO", "(17)"), latin(2, "TYE", "1992"), latin(2, "TOR", "1981"))
        XCTAssertEqual(said(v2), ["1981", "Rock"])
        let v3 = file(3, 0, latin(3, "TIT2", "A song"), picture(3), latin(3, "TCON", "(51)(39)"), latin(3, "TYER", "2004"))
        XCTAssertEqual(said(v3), ["2004", "Techno-Industrial; Noise"])
        let v4 = file(4, 0, picture(4), text(4, "TCON", 3, Array("Rock\0Pop".utf8)), text(4, "TDRC", 3, Array("1999-05-03".utf8)))
        XCTAssertEqual(said(v4), ["1999", "Rock; Pop"])
    }

    func testT2AFieldTheTaggerNamedCountsByThatName() {
        let date = text(4, "TDRC", 3, Array("2011".utf8))
        XCTAssertEqual(said(file(4, 0, date, text(4, "TXXX", 3, Array("originalyear\01975".utf8)))), ["1975", ""])
        XCTAssertEqual(said(file(4, 0, date, text(4, "TXXX", 3, Array("MOOD\01975".utf8)))), ["2011", ""])
    }

    func testT3TheDayAVideoWentOnlineIsNoYear() {
        let video = file(4, 0, text(4, "TCON", 3, Array("Music".utf8)), text(4, "TDRC", 3, Array("20150612".utf8)))
        XCTAssertEqual(said(video), ["", ""])
    }

    func testT4EachWayOfWritingTextIsRead() {
        let little = "\u{FEFF}\u{C9}lectro\0\u{FEFF}Dub".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        let markedOnce = "\u{FEFF}\u{C9}lectro\0Dub".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        let big = "\u{C9}lectro\0Dub".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        let ways: [(UInt8, [UInt8])] = [
            (0, [0xC9] + Array("lectro\0Dub".utf8)), (1, little), (1, markedOnce), (2, big), (3, Array("\u{C9}lectro\0Dub".utf8)),
        ]
        for (encoding, bytes) in ways {
            XCTAssertEqual(said(file(4, 0, text(4, "TCON", encoding, bytes))), ["", "\u{C9}lectro; Dub"], "\(encoding)")
        }
        XCTAssertEqual(said(file(4, 0, text(4, "TCON", 9, Array("Dub".utf8)), frame(4, "TDRC", 0, []))), ["", ""])
    }

    func testT5WhatFlagsPutAroundAFrameIsTakenOff() {
        func genre(_ version: UInt8, _ flags: UInt8, _ content: [UInt8]) -> [UInt8] {
            file(version, 0, frame(version, "TCON", flags, content), latin(version, "TYER", "1999"))
        }
        let dub = Array("Dub".utf8)
        XCTAssertEqual(said(genre(3, 0x20, [7, 0] + dub)), ["1999", "Dub"])
        XCTAssertEqual(said(genre(4, 0x40, [7, 0] + dub)), ["1999", "Dub"])
        XCTAssertEqual(said(genre(4, 0x01, [0, 0, 0, 4, 0] + dub)), ["1999", "Dub"])
        XCTAssertEqual(said(genre(4, 0x02, [0] + dub + [0xFF, 0])), ["1999", "Dub\u{FF}"])
        let wide: [UInt8] = [1, 0xFF, 0, 0xFE, 0x44, 0, 0x75, 0, 0x62, 0, 0xFF, 0, 0, 0, 0, 0x53, 0, 0x6B, 0, 0x61, 0]
        XCTAssertEqual(said(genre(4, 0x02, wide)), ["1999", "Dub\u{FF}; Ska"])
        for (version, flags) in [(3, 0x80), (3, 0x40), (4, 0x08), (4, 0x04)] as [(UInt8, UInt8)] {
            XCTAssertEqual(said(genre(version, flags, [0] + dub)), ["1999", ""], "\(version) \(flags)")
        }
    }

    func testT6ATagKeptFromLookingLikeAudioIsPutRightFirst() {
        let stuffed: ([UInt8]) -> [UInt8] = { $0.flatMap { $0 == 0xFF ? [0xFF, 0] : [$0] } }
        let frames = picture(3) + latin(3, "TCON", "Dub") + latin(3, "TYER", "1999")
        XCTAssertEqual(said(file(3, 0x80, stuffed(frames))), ["1999", "Dub"])
        let art = frame(4, "APIC", 0x02, stuffed(Array(repeating: 0xFF, count: picture)))
        XCTAssertEqual(said(file(4, 0x80, art + text(4, "TCON", 0, Array("Dub".utf8)))), ["", "Dub"])
    }

    func testT7ALengthITunesWroteWrongStillLeadsToTheNextFrame() {
        let wrong = Array("APIC".utf8) + plain(picture) + [0, 0] + Array(repeating: 0xFF, count: picture)
        let genre = text(4, "TCON", 0, Array("Dub".utf8))
        XCTAssertEqual(said(file(4, 0, wrong, genre)), ["", "Dub"])
        XCTAssertEqual(said(file(4, 0, genre, wrong)), ["", "Dub"])
    }

    func testT8AnExtendedHeaderIsSteppedOver() {
        XCTAssertEqual(said(file(3, 0x40, [0, 0, 0, 6, 0, 0, 0, 0, 0, 0] + latin(3, "TCON", "Dub"))), ["", "Dub"])
        XCTAssertEqual(said(file(4, 0x40, [0, 0, 0, 6, 1, 0] + latin(4, "TCON", "Dub"))), ["", "Dub"])
    }

    func testT9AFileWithoutATagOrWithHalfOfOneIsNoTrouble() {
        XCTAssertNil(details([]))
        XCTAssertNil(details(Array("ID3".utf8)))
        XCTAssertNil(details(Array(repeating: [0xFF, 0xFB, 0x90, 0x00], count: 8).flatMap { $0 }))
        XCTAssertNil(details(Array("ID3".utf8) + [5, 0, 0, 0, 0, 0, 16] + latin(3, "TCON", "Dub")))
        let whole = file(4, 0, latin(4, "TDRC", "1999"), latin(4, "TCON", "Rock"), picture(4))
        for length in 10..<whole.count {
            XCTAssertNotNil(details(Array(whole[..<length])), "\(length)")
        }
        let endless: [UInt8] = [0x7F, 0x7F, 0x7F, 0x7F]
        let cut = Array("ID3".utf8) + [4, 0, 0] + endless + latin(4, "TCON", "Dub") + Array("TDRC".utf8) + endless + [0, 0]
        XCTAssertEqual(said(cut), ["", "Dub"])
        XCTAssertEqual(details(Array("ID3".utf8) + [3, 0, 0x80] + endless + latin(3, "TCON", "Dub"))?.genre, "Dub")
    }

    func testT10OnlyTheTextsThatCountAreReadFromTheFile() {
        let song = file(4, 0, picture(4), latin(4, "TIT2", "A song"), latin(4, "TCON", "Dub"), latin(4, "TDRC", "1999"))
        var longest = 0
        let tag = ID3Details { offset, count in
            longest = max(longest, count)
            return Array(song.dropFirst(Int(offset)).prefix(count))
        }
        XCTAssertEqual(tag.map { SongDetails.stated(in: $0.fields).genre }, "Dub")
        XCTAssertLessThanOrEqual(longest, 10)
    }

    func testT11ATagMadeToFillTheMemoryIsNotKept() {
        func long(_ name: String) -> [UInt8] {
            let frame = text(4, "TXXX", 3, Array(name.utf8) + [0] + Array(repeating: 0x78, count: 60 * 1024))
            return Array(repeating: frame, count: 40).flatMap { $0 }
        }
        let song = file(4, 0, long("MOOD"), long("GENRE"), latin(4, "TDRC", "1999"))
        let kept = ID3Details { offset, count in Array(song.dropFirst(Int(offset)).prefix(count)) }?.fields ?? []
        XCTAssertFalse(kept.contains { $0.name == "MOOD" })
        XCTAssertLessThanOrEqual(kept.reduce(0) { $0 + $1.text.utf8.count }, 1024 * 1024)
        XCTAssertEqual(kept.last, SongDetails.Field(name: "TDRC", text: "1999"))
    }
}
