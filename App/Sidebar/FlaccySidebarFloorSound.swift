import AVFoundation
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import MidgarStage

/// The song that plays, as the sidebar's floor hears it: Share Lyrics' bands (`LyricShareSpectrum`) worked out from
/// the song's own file a few seconds ahead of the playhead. Reading the file instead of the audio path means a song
/// that plays bit-perfect stays untouched, with no tap put on it for a picture. The work happens only while the floor
/// asks, and a song with no complete copy on the device, or whose file once stopped the app, is heard as silence.
@MainActor
final class FlaccySidebarFloorSound {
    private let reader = FlaccySidebarFloorReader()
    private var heard: FlaccySidebarFloorStretch?
    private var coming: FlaccySidebarFloorStretch?
    private var reading: Task<Void, Never>?
    private var readingFrom: Double?
    private var song: (track: URL, file: URL?, at: Date)?

    /// The music at the playhead, or nil while nothing plays or the song cannot be read.
    func sound() -> MidgarHeroSound? {
        let audio = AudioPlayer.shared
        guard audio.isPlaying, let track = audio.currentTrack, let file = readableFile(for: track.fileURL) else { return nil }
        let time = audio.currentTime + Self.lead
        if let stretch = heard, stretch.file != file || !stretch.holds(time) { heard = nil }
        if heard == nil, let next = coming, next.file == file, next.holds(time) {
            heard = next
            coming = nil
        }
        guard let stretch = heard else {
            read(file, from: time)
            return nil
        }
        if coming == nil, time > stretch.end - Self.lookAhead { read(file, from: stretch.end) }
        return stretch.sound(at: time)
    }

    /// Lets go of the song's file, as when the floor stops asking.
    func forget() {
        reading?.cancel()
        reading = nil
        readingFrom = nil
        heard = nil
        coming = nil
        Task { [reader] in await reader.close() }
    }

    /// The song's file on the device, looked up once a song and again now and then while a stream finishes caching.
    private func readableFile(for track: URL) -> URL? {
        if let song, song.track == track, song.file != nil || Date().timeIntervalSince(song.at) < Self.lookAgain {
            return song.file
        }
        let file = ScanJournal.isQuarantined(track) ? nil : RemoteStreamCache.shared.readableFile(for: track)
        song = (track, file, Date())
        return file
    }

    /// Asks for the stretch at `start`, once. A place that could not be read is asked for again only when the song has moved on.
    private func read(_ file: URL, from start: Double) {
        if let readingFrom, abs(readingFrom - start) < Self.lookAhead { return }
        reading?.cancel()
        readingFrom = start
        let reader = reader
        let began = Date()
        reading = Task { [weak self] in
            let stretch = await reader.read(file, from: start, seconds: Self.stretchLength)
            guard !Task.isCancelled, let self else { return }
            self.reading = nil
            guard let stretch else {
                return MidgarLog.notice("Sidebar floor could not read \(file.lastPathComponent) at \(Int(start)) s", category: .ui)
            }
            self.readingFrom = nil
            if self.heard == nil, stretch.holds(AudioPlayer.shared.currentTime + Self.lead) {
                self.heard = stretch
                MidgarLog.debug(
                    "Sidebar floor hears \(file.lastPathComponent) from \(Int(start)) s, read in \(Int(Date().timeIntervalSince(began) * 1000)) ms",
                    category: .ui
                )
            } else {
                self.coming = stretch
            }
        }
    }

    /// How far ahead of the playhead the floor looks, so the bars land with the sound instead of after the smoothing.
    private static let lead = 0.05
    /// How long before the stretch it plays from ends the next one is read.
    private static let lookAhead = 1.0
    private static let stretchLength = 3.0
    /// How often a song with no file on the device is looked for again.
    private static let lookAgain: TimeInterval = 2
}

/// A few seconds of a song as Share Lyrics' bands, frame by frame from `start`.
nonisolated struct FlaccySidebarFloorStretch: Sendable {
    let file: URL
    let start: Double
    let analysis: LyricShareAnalysis

    static let framesPerSecond = 30

    var end: Double { start + Double(analysis.levels.count) / Double(Self.framesPerSecond) }

    func holds(_ time: Double) -> Bool {
        time >= start && time < end
    }

    func sound(at time: Double) -> MidgarHeroSound {
        let frame = Int(((time - start) * Double(Self.framesPerSecond)).rounded(.down))
        return MidgarHeroSound(bands: analysis.bands(at: frame), level: Double(analysis.level(at: frame)))
    }
}

/// Reads stretches of one song's file off the main thread, keeping it open from one stretch to the next. A song only the player
/// reads, which on an iPhone is one in Vorbis, is opened anew for each.
actor FlaccySidebarFloorReader {
    private var file: AVAudioFile?
    private var url: URL?

    /// `seconds` of the file from `start` as bands, analysed from a moment earlier so the first frames are already
    /// smoothed like the rest. Nil when the file cannot be read there.
    func read(_ url: URL, from start: Double, seconds: Double) async -> FlaccySidebarFloorStretch? {
        let fps = FlaccySidebarFloorStretch.framesPerSecond
        let lead = min(Self.warmUpFrames, max(Int(start * Double(fps)), 0))
        let from = max(start, 0) - Double(lead) / Double(fps)
        guard let (mono, rate) = await sound(of: url, from: from, seconds: seconds + Double(lead) / Double(fps)) else { return nil }
        let frames = Int(Double(mono.count) / rate * Double(fps))
        guard frames > lead else { return nil }
        let whole = LyricShareSpectrum.analyze(mono: mono, sampleRate: rate, frames: frames, fps: fps)
        let analysis = LyricShareAnalysis(bands: Array(whole.bands.dropFirst(lead)), levels: Array(whole.levels.dropFirst(lead)))
        return FlaccySidebarFloorStretch(file: url, start: from + Double(lead) / Double(fps), analysis: analysis)
    }

    func close() {
        file = nil
        url = nil
    }

    private func sound(of url: URL, from start: Double, seconds: Double) async -> (mono: [Float], rate: Double)? {
        do {
            let buffer = if let file = open(url) {
                try Self.stretch(of: file, from: start, seconds: seconds)
            } else {
                try await SongStretch.decode(url, from: start, seconds: seconds)
            }
            return (Self.mono(buffer), buffer.format.sampleRate)
        } catch {
            MidgarLog.notice("Sidebar floor read failed: \(error.localizedDescription)", category: .ui)
            return nil
        }
    }

    private static func stretch(of file: AVAudioFile, from start: Double, seconds: Double) throws -> AVAudioPCMBuffer {
        let rate = file.processingFormat.sampleRate
        let first = AVAudioFramePosition((start * rate).rounded(.down))
        guard first >= 0, first < file.length else { throw SongStretch.Failure.outOfRange }
        let wanted = AVAudioFrameCount(min((seconds * rate).rounded(.up), Double(file.length - first)))
        guard wanted > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: wanted)
        else { throw SongStretch.Failure.outOfRange }
        file.framePosition = first
        try file.read(into: buffer, frameCount: wanted)
        return buffer
    }

    private func open(_ wanted: URL) -> AVAudioFile? {
        if url == wanted { return file }
        file = try? AVAudioFile(forReading: wanted)
        url = wanted
        return file
    }

    /// The buffer's channels mixed to one.
    private static func mono(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let count = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard count > 0, channels > 0, let data = buffer.floatChannelData else { return [] }
        var mono = [Float](repeating: 0, count: count)
        let share = 1 / Float(channels)
        for channel in 0..<channels {
            let samples = data[channel]
            for index in 0..<count { mono[index] += samples[index] * share }
        }
        return mono
    }

    /// How many frames before a stretch are analysed and dropped, long enough for the smoothing to settle.
    private static let warmUpFrames = 9
}
