import AVFoundation
import Foundation
import Testing
@testable import FlaccyResonance

/// Libraries hold voice memos at 8 kHz, files of a few samples and float files with numbers that are none. None of them may
/// stop the app, and each has to give as many columns as were asked for.
@Suite struct ResonanceReaderTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("resonance-\(UUID().uuidString)")

    private func write(rate: Double, channels: AVAudioChannelCount, frames: Int, _ sample: (Int) -> Float) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        ]
        let layout = try #require(AVAudioChannelLayout(layoutTag: channels == 1 ? kAudioChannelLayoutTag_Mono : channels == 2 ? kAudioChannelLayoutTag_Stereo : kAudioChannelLayoutTag_MPEG_5_1_A))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(frames, 1))))
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = try #require(buffer.floatChannelData)
        for channel in 0..<Int(channels) { for frame in 0..<frames { data[channel][frame] = sample(frame) } }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        if frames > 0 { try file.write(from: buffer) }
        return url
    }

    private func read(_ url: URL, first: Int = 0, columns: Int = 120) async -> ResonanceStretch {
        await ResonanceReader().stretch(of: ResonanceSong(name: url.lastPathComponent, file: url), first: first, columns: columns)
    }

    private func isWhole(_ stretch: ResonanceStretch, first: Int, columns: Int) -> Bool {
        stretch.firstColumn == first && stretch.columns == columns && stretch.bands.count == columns * ResonanceStretch.bandCount * 2
            && stretch.pulses.count == columns * 4
    }

    @Test(arguments: [8_000.0, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 96_000])
    func aSongOfAnyRateIsHeard(rate: Double) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(rate: rate, channels: 2, frames: Int(rate * 2)) { Float(0.5 * sin(2 * .pi * 440 * Double($0) / rate)) }
        let heard = await read(url)
        #expect(isWhole(heard, first: 0, columns: 120))
        let band = 48, loudest = (0..<ResonanceStretch.bandCount).max { heard.bands[($0 * 120 + 60) * 2] < heard.bands[($1 * 120 + 60) * 2] }
        #expect(abs((loudest ?? 0) - band) <= 1, "440 Hz at \(rate) Hz was found in band \(loudest ?? -1)")
    }

    @Test(arguments: [0, 1, 64, 441, 2_000])
    func aSongOfNextToNothingIsSilentAndNotTheEnd(frames: Int) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(rate: 44_100, channels: 1, frames: frames) { _ in 0.3 }
        #expect(isWhole(await read(url), first: 0, columns: 120))
        #expect(isWhole(await read(url, first: 50_000), first: 50_000, columns: 120))
        #expect(isWhole(await read(url, first: -500), first: -500, columns: 120))
    }

    @Test func numbersThatAreNoneAreSilence() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken: [Float] = [.nan, .infinity, -.infinity, 1e30, 0.2]
        let url = try write(rate: 48_000, channels: 2, frames: 96_000) { broken[($0 / 977) % broken.count] }
        #expect(isWhole(await read(url), first: 0, columns: 120))
    }

    @Test func sixChannelsAreHeardByTheirFirstTwo() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(rate: 48_000, channels: 6, frames: 96_000) { Float(0.4 * sin(Double($0) * 0.05)) }
        let heard = await read(url)
        #expect(isWhole(heard, first: 0, columns: 120) && heard.bands.contains { $0 > 20_000 })
    }

    @Test func aFileThatIsNoMusicMakesALightWind() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("letter.mp3")
        try Data("not a song".utf8).write(to: url)
        #expect(await read(url, first: 12) == .breeze(firstColumn: 12, columns: 120))
        #expect(await read(folder.appendingPathComponent("gone.flac"), first: 12) == .breeze(firstColumn: 12, columns: 120))
    }
}
