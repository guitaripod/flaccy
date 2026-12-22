import AVFoundation
import XCTest
@testable import FlaccyCore

/// Three seconds of sound whose every sample says where in the song it is: the left channel climbs evenly from the first frame to
/// the last and the right one is its mirror image.
final class SongStretchTests: XCTestCase {

    private static let rate = 44_100.0
    private static let frames = 132_300
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("song-stretch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testAStretchIsTheSoundAtThatPlace() async throws {
        for file in try songs() {
            for start in [0, 1.25, 2.4] {
                let stretch = try await SongStretch.decode(file, from: start, seconds: 0.5)
                XCTAssertEqual(stretch.frameLength, 22_050, "\(file.lastPathComponent) \(start)")
                XCTAssertEqual(stretch.format.channelCount, 2)
                try assertPlace(of: stretch, is: start, file.lastPathComponent)
            }
        }
    }

    func testItEndsWithTheSong() async throws {
        for file in try songs() {
            let stretch = try await SongStretch.decode(file, from: 2.9, seconds: 1)
            XCTAssertEqual(Double(stretch.frameLength), 4_410, accuracy: 1, file.lastPathComponent)
            try assertPlace(of: stretch, is: 2.9, file.lastPathComponent)
        }
    }

    func testPastTheEndAndBeforeTheStartThereIsNone() async throws {
        for file in try songs() {
            for (start, seconds) in [(3.5, 1.0), (-1, 1), (1, 0)] {
                do {
                    _ = try await SongStretch.decode(file, from: start, seconds: seconds)
                    XCTFail("\(file.lastPathComponent) \(start)")
                } catch {
                    XCTAssertEqual(error as? SongStretch.Failure, .outOfRange, "\(file.lastPathComponent) \(start)")
                }
            }
        }
    }

    func testAFileThatIsNoSongIsRefused() async throws {
        let file = folder.appendingPathComponent("letter.wav")
        try Data("Dear reader, this is a letter.".utf8).write(to: file)
        do {
            _ = try await SongStretch.decode(file, from: 0, seconds: 1)
            XCTFail("a letter was decoded")
        } catch {
            XCTAssertNotEqual(error as? SongStretch.Failure, .outOfRange)
        }
    }

    private func assertPlace(of stretch: AVAudioPCMBuffer, is start: Double, _ name: String) throws {
        let channels = try XCTUnwrap(stretch.floatChannelData)
        for frame in [0, Int(stretch.frameLength) / 2, Int(stretch.frameLength) - 1] {
            let expected = Self.level(at: Int(start * Self.rate) + frame)
            XCTAssertEqual(channels[0][frame], expected, accuracy: 0.0002, "\(name) \(start) \(frame)")
            XCTAssertEqual(channels[1][frame], -expected, accuracy: 0.0002, "\(name) \(start) \(frame)")
        }
    }

    private static func level(at frame: Int) -> Float {
        Float(frame) / Float(frames)
    }

    private func songs() throws -> [URL] {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2))
        let sound = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.frames)))
        sound.frameLength = sound.frameCapacity
        let channels = try XCTUnwrap(sound.floatChannelData)
        for frame in 0..<Self.frames {
            channels[0][frame] = Self.level(at: frame)
            channels[1][frame] = -Self.level(at: frame)
        }
        return try [("song.wav", kAudioFormatLinearPCM), ("song.flac", kAudioFormatFLAC), ("song.m4a", kAudioFormatAppleLossless)].map { name, codec in
            let url = folder.appendingPathComponent(name)
            let settings: [String: Any] = [
                AVFormatIDKey: codec, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 2,
                codec == kAudioFormatLinearPCM ? AVLinearPCMBitDepthKey : AVEncoderBitDepthHintKey: 16,
            ]
            try AVAudioFile(forWriting: url, settings: settings).write(from: sound)
            return url
        }
    }
}
