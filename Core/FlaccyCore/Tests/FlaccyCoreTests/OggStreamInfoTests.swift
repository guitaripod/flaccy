import XCTest
@testable import FlaccyCore

/// Files with nothing in them but the first page of an Ogg stream, put together byte by byte.
final class OggStreamInfoTests: XCTestCase {

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogg-stream-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testVorbisSaysItsRateAndChannels() throws {
        for (rate, channels) in [(44_100, 2), (22_050, 1), (192_000, 6)] {
            let info = try XCTUnwrap(info(page(vorbis(rate: rate, channels: channels))))
            XCTAssertEqual([info.codec, "\(info.sampleRate)", "\(info.channels)"], ["OGG", "\(rate)", "\(channels)"])
        }
    }

    func testOpusPlaysAtOneRateWhateverItWasMadeFrom() throws {
        for rate in [44_100, 48_000, 16_000] {
            let info = try XCTUnwrap(info(page(opus(inputRate: rate, channels: 2))))
            XCTAssertEqual([info.codec, "\(info.sampleRate)", "\(info.channels)"], ["OPUS", "48000", "2"])
        }
    }

    func testAnythingElseHasNone() throws {
        XCTAssertNil(try info(page([0x7F] + Array("FLAC".utf8) + [UInt8](repeating: 0, count: 40))))
        XCTAssertNil(try info(page(vorbis(rate: 0, channels: 2))))
        XCTAssertNil(try info(page(vorbis(rate: 44_100, channels: 0))))
        XCTAssertNil(try info(page(opus(inputRate: 48_000, channels: 0))))
        XCTAssertNil(try info(vorbis(rate: 44_100, channels: 2)))
        XCTAssertNil(try info([]))
        XCTAssertNil(OggStreamInfo(of: folder.appendingPathComponent("missing.ogg")))
    }

    func testAFileCutShortAnywhereInItsFirstPageHasNone() throws {
        for whole in [page(vorbis(rate: 44_100, channels: 2)), page(opus(inputRate: 48_000, channels: 2))] {
            XCTAssertNotNil(try info(whole))
            for length in 0..<whole.count { XCTAssertNil(try info(Array(whole.prefix(length))), "\(length)") }
        }
    }

    private func info(_ bytes: [UInt8]) throws -> OggStreamInfo? {
        let file = folder.appendingPathComponent("song.ogg")
        try Data(bytes).write(to: file)
        return OggStreamInfo(of: file)
    }

    private func vorbis(rate: Int, channels: Int) -> [UInt8] {
        [0x01] + Array("vorbis".utf8) + little(0) + [UInt8(channels)] + little(rate) + little(0) + little(160_000) + little(0) + [0xB8, 1]
    }

    private func opus(inputRate: Int, channels: Int) -> [UInt8] {
        Array("OpusHead".utf8) + [1, UInt8(channels), 0x38, 0x01] + little(inputRate) + [0, 0, 0]
    }

    private func little(_ number: Int) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) }
    }

    private func page(_ packet: [UInt8]) -> [UInt8] {
        Array("OggS".utf8) + [0, 2] + [UInt8](repeating: 0, count: 8) + little(7) + little(0) + little(0) + [1, UInt8(packet.count)] + packet
    }
}
