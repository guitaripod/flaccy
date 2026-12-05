import Foundation

/// Integrated loudness and sample peak of one song, measured the way ITU-R
/// BS.1770-4 and EBU R 128 describe: K-weighted mean square over 400 ms blocks
/// stepping every 100 ms, an absolute gate at -70 LUFS and a relative gate
/// 10 LU under the loudness of the blocks that passed it. Fed interleaved
/// samples in any number of chunks, at any sample rate. Mirrored in Rust as
/// `linux/shared/src/equalizer/loudness.rs`, which must measure the same
/// signal to the same value.
public struct LoudnessMeter: Sendable {

    /// What a finished measurement found: `lufs` is nil when the song never
    /// rose over the absolute gate (silence), `peak` is the largest sample
    /// magnitude, 1.0 at full scale.
    public struct Result: Equatable, Sendable {
        public var lufs: Double?
        public var peak: Double

        public init(lufs: Double?, peak: Double) {
            self.lufs = lufs
            self.peak = peak
        }
    }

    private struct Biquad: Sendable {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0
        var z2 = 0.0

        init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
            self.b0 = b0
            self.b1 = b1
            self.b2 = b2
            self.a1 = a1
            self.a2 = a2
        }

        @inline(__always)
        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    public let sampleRate: Double
    public let channels: Int
    private let weights: [Double]
    private var shelves: [Biquad]
    private var highPasses: [Biquad]
    private let framesPerStep: Int
    private var framesInStep = 0
    private var stepEnergy = 0.0
    private var steps: [Double] = []
    private var peak = 0.0

    public init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = max(channels, 1)
        weights = Self.channelWeights(count: max(channels, 1))
        let (shelf, highPass) = Self.kWeighting(sampleRate: sampleRate)
        shelves = Array(repeating: shelf, count: max(channels, 1))
        highPasses = Array(repeating: highPass, count: max(channels, 1))
        framesPerStep = max(Int((sampleRate / 10).rounded()), 1)
    }

    /// Measures interleaved samples; callers hand whole frames, a trailing
    /// partial frame is ignored.
    public mutating func feed(_ samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        var index = 0
        for _ in 0..<frames {
            var energy = 0.0
            for channel in 0..<channels {
                let sample = Double(samples[index])
                index += 1
                let magnitude = abs(sample)
                if magnitude > peak { peak = magnitude }
                let weighted = highPasses[channel].run(shelves[channel].run(sample))
                energy += weights[channel] * weighted * weighted
            }
            stepEnergy += energy
            framesInStep += 1
            if framesInStep == framesPerStep {
                steps.append(stepEnergy / Double(framesPerStep))
                stepEnergy = 0
                framesInStep = 0
            }
        }
    }

    /// Measures an array of interleaved samples.
    public mutating func feed(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { feed($0) }
    }

    /// The gated integrated loudness of everything fed so far. A song shorter
    /// than one 400 ms block counts as one block of what it has.
    public func result() -> Result {
        var blocks: [Double] = []
        if steps.count >= 4 {
            blocks.reserveCapacity(steps.count - 3)
            var window = steps[0] + steps[1] + steps[2]
            for index in 3..<steps.count {
                window += steps[index]
                blocks.append(window / 4)
                window -= steps[index - 3]
            }
        } else {
            let frames = steps.count * framesPerStep + framesInStep
            if frames > 0 {
                blocks.append((steps.reduce(0, +) * Double(framesPerStep) + stepEnergy) / Double(frames))
            }
        }
        return Result(lufs: Self.gatedLoudness(of: blocks), peak: peak)
    }

    /// The loudness of mean-square block energies through both gates.
    static func gatedLoudness(of blocks: [Double]) -> Double? {
        let absoluteGate = energy(ofLoudness: -70)
        let audible = blocks.filter { $0 > absoluteGate }
        guard !audible.isEmpty else { return nil }
        let relativeGate = audible.reduce(0, +) / Double(audible.count) * pow(10, -1)
        let kept = audible.filter { $0 > relativeGate }
        guard !kept.isEmpty else { return nil }
        return loudness(ofEnergy: kept.reduce(0, +) / Double(kept.count))
    }

    static func loudness(ofEnergy energy: Double) -> Double {
        -0.691 + 10 * log10(energy)
    }

    static func energy(ofLoudness lufs: Double) -> Double {
        pow(10, (lufs + 0.691) / 10)
    }

    /// The surround weighting of BS.1770: the rear pair of a 5.1 layout
    /// (L R C LFE Ls Rs) counts 1.41 and the LFE not at all; every other layout
    /// weighs each channel the same.
    private static func channelWeights(count: Int) -> [Double] {
        guard count == 6 else { return Array(repeating: 1, count: count) }
        return [1, 1, 1, 0, 1.41, 1.41]
    }

    /// The two K-weighting stages for any sample rate, derived from the analog
    /// prototypes so 44.1 kHz and 96 kHz files are weighted alike. At a rate
    /// too low to hold the shelf's corner (under about 3.7 kHz) the shelf would
    /// turn unstable, so it passes the signal unchanged.
    private static func kWeighting(sampleRate: Double) -> (Biquad, Biquad) {
        let shelfCorner = 1681.974450955533
        guard shelfCorner < sampleRate * 0.45 else {
            return (Biquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0), highPass(sampleRate: sampleRate))
        }
        let shelfK = tan(Double.pi * shelfCorner / sampleRate)
        let shelfQ = 0.7071752369554196
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        let shelfA0 = 1 + shelfK / shelfQ + shelfK * shelfK
        let shelf = Biquad(
            b0: (vh + vb * shelfK / shelfQ + shelfK * shelfK) / shelfA0,
            b1: 2 * (shelfK * shelfK - vh) / shelfA0,
            b2: (vh - vb * shelfK / shelfQ + shelfK * shelfK) / shelfA0,
            a1: 2 * (shelfK * shelfK - 1) / shelfA0,
            a2: (1 - shelfK / shelfQ + shelfK * shelfK) / shelfA0
        )
        return (shelf, highPass(sampleRate: sampleRate))
    }

    private static func highPass(sampleRate: Double) -> Biquad {
        let passK = tan(Double.pi * 38.13547087602444 / sampleRate)
        let passQ = 0.5003270373238773
        let passA0 = 1 + passK / passQ + passK * passK
        return Biquad(
            b0: 1,
            b1: -2,
            b2: 1,
            a1: 2 * (passK * passK - 1) / passA0,
            a2: (1 - passK / passQ + passK * passK) / passA0
        )
    }
}
