#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import Accelerate
import Foundation

/// The band that plays the demo library's songs, worked out in numbers so that nothing has to be licensed or shipped: an
/// electric piano on the left, a melody on the right, a bass and drums. The player's water shows what a song is made of,
/// and a single tone has nothing to show. Its form follows the hero song's words, at 84 beats a minute: four bars of
/// piano, a verse, a build, the chorus and a break.
enum DemoBand {
    private static let rate = 22_050
    private static let eighth = rate * 60 / 84 / 2
    private static let bar = eighth * 8
    private static let verse = 4, build = 11, chorus = 19, rest = 27, form = 31
    private static let loudest: Float = 0.2
    private static let bytesPerFrame = 4
    private static let headerLength = 44

    private struct Chord {
        let root: Int
        let notes: [Int]
    }

    private static let chords = [
        Chord(root: 45, notes: [60, 64, 67, 71]),
        Chord(root: 41, notes: [57, 60, 64, 67]),
        Chord(root: 48, notes: [55, 60, 64, 71]),
        Chord(root: 43, notes: [59, 62, 64, 67]),
    ]

    /// The melody of eight bars: which eighth of the bar, and the key.
    private static let melody: [[(eighth: Int, key: Int)]] = [
        [(0, 76), (3, 79), (6, 76)], [(0, 72), (4, 74)], [(0, 71), (3, 74), (5, 76), (7, 79)], [(2, 74), (4, 71)],
        [(0, 81), (3, 79), (6, 76)], [(1, 77), (4, 76), (6, 72)], [(0, 76), (2, 74), (4, 72), (6, 71)], [(0, 74)],
    ]

    /// Writes a file of its own for every song. All of them are clones of one recording, cut to length, so they take no
    /// room of their own on the disk.
    static func write(_ songs: [(file: URL, seconds: Double)]) throws {
        guard let longest = songs.map(\.seconds).max() else { return }
        let files = FileManager.default
        let recording = files.temporaryDirectory.appendingPathComponent("demo-band-\(UUID().uuidString).wav")
        defer { try? files.removeItem(at: recording) }
        try (header(for: 0) + played(for: longest)).write(to: recording)
        for song in songs {
            try? files.removeItem(at: song.file)
            try files.copyItem(at: recording, to: song.file)
            let length = Int(song.seconds * Double(rate)) * bytesPerFrame
            let handle = try FileHandle(forUpdating: song.file)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(headerLength + length))
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: header(for: length))
        }
    }

    /// The piano's four bars once, and everything after them over and over for as long as `seconds` last.
    private static func played(for seconds: Double) -> Data {
        let once = mixed()
        let again = once.suffix(from: verse * bar * bytesPerFrame)
        var sound = once
        while sound.count < Int(seconds * Double(rate)) * bytesPerFrame { sound.append(again) }
        return sound
    }

    /// The whole form as sixteen-bit stereo. What still rings at its end rings on into the verse that follows it.
    private static func mixed() -> Data {
        var desk = DemoMixer(length: form * bar, tail: bar)
        for number in 0..<form { play(number, on: &desk) }
        desk.ringOn(from: form * bar, into: verse * bar)
        return desk.stereo(loudest: loudest)
    }

    private static func play(_ number: Int, on desk: inout DemoMixer) {
        let chord = chords[number % chords.count], start = number * bar
        let isFull = (build..<rest).contains(number)
        for step in 0..<8 where isFull || step.isMultiple(of: 2) {
            let key = chord.notes[[0, 2, 1, 3, 2, 1, 3, 2][step]]
            desk.play(.piano(key), at: start + step * eighth, strength: step == 0 ? 0.5 : 0.34, side: -0.55)
        }
        if number >= chorus || number < verse {
            for note in melody[number % melody.count] {
                desk.play(.piano(note.key), at: start + note.eighth * eighth, strength: 0.46, side: 0.6)
            }
        }
        guard number >= verse else { return }
        if number < rest {
            for (step, strength) in [(0, 0.6), (3, 0.4), (6, 0.45)] as [(Int, Float)] {
                desk.play(.bass(chord.root), at: start + step * eighth, strength: strength)
            }
        }
        for step in isFull ? [0, 3, 4] : [0, 4] { desk.play(.kick, at: start + step * eighth, strength: 0.95) }
        guard number >= build else { return }
        for step in [2, 6] { desk.play(.snare, at: start + step * eighth, strength: 0.5) }
        for step in 0..<8 {
            desk.play(.hat, at: start + step * eighth, strength: step.isMultiple(of: 2) ? 0.16 : 0.26, side: step % 4 == 1 ? -0.4 : 0.4)
        }
    }

    private static func header(for length: Int) -> Data {
        var header = Data()
        func text(_ letters: String) { header.append(contentsOf: letters.utf8) }
        func number<Value: FixedWidthInteger>(_ value: Value) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
        text("RIFF"); number(UInt32(headerLength - 8 + length)); text("WAVE")
        text("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(2)); number(UInt32(rate))
        number(UInt32(rate * bytesPerFrame)); number(UInt16(bytesPerFrame)); number(UInt16(16))
        text("data"); number(UInt32(length))
        return header
    }

    /// What the band has to play with. Each is worked out once and laid down wherever it is played.
    enum Voice: Hashable {
        case piano(Int), bass(Int), kick, snare, hat

        func sound() -> [Float] {
            switch self {
            case .piano(let key):
                ringing(at: Self.pitch(of: key), for: 1.8, overtones: [(1, 1, 0.9), (2, 0.35, 0.6), (3, 0.12, 0.4), (7, 0.08, 0.12)])
            case .bass(let key):
                ringing(at: Self.pitch(of: key), for: 0.9, overtones: [(1, 1, 0.45), (2, 0.4, 0.3), (3, 0.1, 0.2)])
            case .kick:
                each(for: 0.45) { second in
                    let turns = 48 * second + 90 * 0.035 * (1 - exp(-second / 0.035))
                    return sin(2 * .pi * turns) * exp(-second / 0.13) + 0.25 * exp(-second / 0.002)
                }
            case .snare:
                hissing(for: 0.3, fading: 0.07, edge: 0.4, under: 190)
            case .hat:
                hissing(for: 0.1, fading: 0.02, edge: 1, under: nil)
            }
        }

        private static func pitch(of key: Int) -> Double {
            440 * pow(2, Double(key - 69) / 12)
        }

        private func each(for seconds: Double, _ value: (Double) -> Double) -> [Float] {
            (0..<Int(seconds * Double(DemoBand.rate))).map { Float(value(Double($0) / Double(DemoBand.rate))) }
        }

        private func ringing(at pitch: Double, for seconds: Double, overtones: [(times: Double, share: Double, fading: Double)]) -> [Float] {
            each(for: seconds) { second in
                let swell = min(second / 0.004, 1), end = min((seconds - second) / 0.05, 1)
                return overtones.reduce(0) { $0 + $1.share * exp(-second / $1.fading) * sin(2 * .pi * pitch * $1.times * second) } * swell * end
            }
        }

        /// Noise from a seed of its own, so that every demo library sounds the same. `edge` is how much of its low end goes.
        private func hissing(for seconds: Double, fading: Double, edge: Double, under tone: Double?) -> [Float] {
            var seed: UInt32 = 2_463_534_242, before = 0.0
            return each(for: seconds) { second in
                seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
                let noise = Double(seed) / Double(UInt32.max) * 2 - 1
                defer { before = noise }
                let drum = tone.map { 0.6 * sin(2 * .pi * $0 * second) * exp(-second / 0.05) } ?? 0
                return (noise - before * edge) * 0.6 * exp(-second / fading) + drum
            }
        }
    }
}

/// Two sides of sound that voices are added to.
private struct DemoMixer {
    private var sides: [[Float]]
    private var voices: [DemoBand.Voice: [Float]] = [:]
    private let length: Int

    init(length: Int, tail: Int) {
        self.length = length
        sides = Array(repeating: Array(repeating: 0, count: length + tail), count: 2)
    }

    /// Adds a voice at a frame. A `side` of -1 is all the way to the left.
    mutating func play(_ voice: DemoBand.Voice, at frame: Int, strength: Float, side: Float = 0) {
        let sound = voices[voice] ?? voice.sound()
        voices[voice] = sound
        for (index, share) in [strength * (1 - side) / 2, strength * (1 + side) / 2].enumerated() {
            add(sound[...], times: share, to: index, at: frame)
        }
    }

    /// Adds what lies behind `end` to where the music goes on.
    mutating func ringOn(from end: Int, into start: Int) {
        for index in sides.indices { add(sides[index][end...], times: 1, to: index, at: start) }
    }

    private mutating func add(_ sound: ArraySlice<Float>, times share: Float, to index: Int, at frame: Int) {
        let part = frame..<min(frame + sound.count, sides[index].count)
        let louder = vDSP.multiply(share, sound.prefix(part.count))
        sides[index].replaceSubrange(part, with: vDSP.add(sides[index][part], louder))
    }

    func stereo(loudest: Float) -> Data {
        let peak = sides.map { vDSP.maximumMagnitude($0[..<length]) }.max() ?? 0
        let scale = peak > 0 ? loudest * Float(Int16.max) / peak : 0
        var frames = [Int16](repeating: 0, count: length * 2)
        for (index, side) in sides.enumerated() {
            let scaled = vDSP.multiply(scale, side[..<length])
            for (frame, value) in scaled.enumerated() { frames[frame * 2 + index] = Int16(value) }
        }
        return frames.withUnsafeBytes { Data($0) }
    }
}
#endif
