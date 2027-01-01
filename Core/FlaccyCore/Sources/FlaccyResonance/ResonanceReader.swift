import AVFoundation
import Accelerate
import FlaccyCore
import Foundation
import MidgarCore

/// Reads stretches of songs out of their own files, off the main thread. A song that plays bit for bit stays untouched, with
/// no tap put on it for a picture.
actor ResonanceReader {
    private let analyzer = ResonanceAnalyzer()
    private var open: [(url: URL, file: AVAudioFile?)] = []
    private var references: [(url: URL, reference: ResonanceReference)] = []

    /// The song that plays and the one behind it.
    private static let mostFiles = 2
    private static let mostReferences = 48
    /// How many places of a song its loudness is taken from, and how long each is.
    private static let places = 8
    private static let placeLength = 0.5

    /// `columns` columns of a song from its column `first` on; silence where the song is, or a light wind over the water when
    /// it has no file to read.
    func stretch(of song: ResonanceSong, first: Int, columns: Int) async -> ResonanceStretch {
        guard let file = song.file, let analyzer else { return .breeze(firstColumn: first, columns: columns) }
        do {
            let reference = try await reference(of: song, file)
            let pad = ResonanceAnalyzer.margin + 0.05
            let from = Double(first) / Double(ResonanceStretch.columnsPerSecond) - pad
            let seconds = Double(columns) / Double(ResonanceStretch.columnsPerSecond) + pad * 2
            guard let sound = try await sound(of: file, from: from, seconds: seconds) else { return .silence(firstColumn: first, columns: columns) }
            return analyzer.stretch(
                left: sound.left, right: sound.right, rate: sound.rate, origin: sound.origin, firstColumn: first, columns: columns, reference: reference
            )
        } catch {
            MidgarLog.notice("Water could not read \(file.lastPathComponent) at \(first / ResonanceStretch.columnsPerSecond) s: \(error.localizedDescription)", category: .ui)
            return .breeze(firstColumn: first, columns: columns)
        }
    }

    /// Lets go of the files, as when the player has been out of sight for a while.
    func close() {
        open = []
    }

    private struct Sound {
        var left: [Float]
        var right: [Float]
        var rate: Double
        var origin: Double
    }

    /// How loud the song gets, found once from a few places of it.
    private func reference(of song: ResonanceSong, _ file: URL) async throws -> ResonanceReference {
        if let known = references.first(where: { $0.url == file }) { return known.reference }
        guard let analyzer, let length = try await length(of: file) else { return .standard }
        let begins = min(song.begins, length), ends = min(song.ends ?? length, length)
        var heard: [ResonanceReference] = []
        for place in 0..<Self.places {
            let from = begins + (ends - begins) * (0.08 + 0.84 * Double(place) / Double(Self.places - 1))
            guard let sound = try await sound(of: file, from: from, seconds: Self.placeLength) else { continue }
            if let level = analyzer.reference(left: sound.left, right: sound.right, rate: sound.rate) { heard.append(level) }
        }
        let reference = ResonanceReference.of(heard) ?? .standard
        references.append((file, reference))
        if references.count > Self.mostReferences { references.removeFirst() }
        return reference
    }

    private func length(of url: URL) async throws -> Double? {
        if let file = file(at: url) { return Double(file.length) / file.processingFormat.sampleRate }
        let seconds = try await SongAsset.file(at: url).load(.duration).seconds
        return seconds.isFinite ? seconds : nil
    }

    /// The sound between two moments, as much of it as the song has; nil where it has none.
    private func sound(of url: URL, from: Double, seconds: Double) async throws -> Sound? {
        let start = max(from, 0)
        let wanted = from + seconds - start
        guard wanted > 0 else { return nil }
        do {
            let buffer: AVAudioPCMBuffer?
            if let file = file(at: url) {
                buffer = try Self.stretch(of: file, from: start, seconds: wanted)
            } else {
                buffer = try await SongStretch.decode(url, from: start, seconds: wanted)
            }
            return buffer.flatMap { Self.sound($0, origin: start) }
        } catch SongStretch.Failure.outOfRange {
            return nil
        }
    }

    private static func stretch(of file: AVAudioFile, from start: Double, seconds: Double) throws -> AVAudioPCMBuffer? {
        let rate = file.processingFormat.sampleRate
        let first = AVAudioFramePosition((start * rate).rounded(.down))
        guard first < file.length else { return nil }
        let count = AVAudioFrameCount(min((seconds * rate).rounded(.up), Double(file.length - first)))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return nil }
        file.framePosition = first
        try file.read(into: buffer, frameCount: count)
        return buffer
    }

    /// The first two channels; a song with one is heard on both sides.
    private static func sound(_ buffer: AVAudioPCMBuffer, origin: Double) -> Sound? {
        let count = Int(buffer.frameLength)
        guard count > 0, let data = buffer.floatChannelData else { return nil }
        let left = samples(data[0], count)
        let right = buffer.format.channelCount > 1 ? samples(data[1], count) : left
        return Sound(left: left, right: right, rate: buffer.format.sampleRate, origin: origin)
    }

    /// A file of floating point numbers can hold some that are none or far too large, which would spread to all that is
    /// worked out from them.
    private static func samples(_ data: UnsafePointer<Float>, _ count: Int) -> [Float] {
        let samples = Array(UnsafeBufferPointer(start: data, count: count))
        guard !vDSP.sumOfSquares(samples).isFinite else { return samples }
        return samples.map { $0.isFinite ? min(max($0, -loudestSample), loudestSample) : 0 }
    }

    private static let loudestSample: Float = 8

    /// The file, kept open from one stretch to the next; nil for one only the player can read.
    private func file(at url: URL) -> AVAudioFile? {
        if let known = open.first(where: { $0.url == url }) { return known.file }
        let file = try? AVAudioFile(forReading: url)
        open.append((url, file))
        if open.count > Self.mostFiles { open.removeFirst() }
        return file
    }
}
