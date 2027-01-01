import Accelerate
import Foundation

/// How loud a song gets, which its stretches are measured against: a quiet verse then stays quiet beside its chorus,
/// and a soft recording still fills the surface.
public struct ResonanceReference: Sendable, Equatable {
    /// The level the song's strong notes reach, in decibels of a band's power.
    public var decibels: Double
    /// The level the whole sound reaches in the song's loud passages, in the same decibels.
    public var loudness: Double

    public init(decibels: Double, loudness: Double) {
        self.decibels = decibels
        self.loudness = loudness
    }

    /// What a loud, modern recording reaches; used until the song itself has been sampled.
    public static let standard = ResonanceReference(decibels: -16, loudness: -12)

    /// The reference of a song out of those of a few places in it: the louder ones decide.
    public static func of(_ samples: [ResonanceReference]) -> ResonanceReference? {
        guard !samples.isEmpty else { return nil }
        let strong = { (levels: [Double]) in levels.sorted()[Int(Double(levels.count - 1) * 0.75)] }
        return ResonanceReference(decibels: strong(samples.map(\.decibels)), loudness: strong(samples.map(\.loudness)))
    }
}

/// Turns sound into ``ResonanceStretch``es. Every band is looked at through two windows at once, a long one that tells
/// its pitch from its neighbours' and a short one that tells when it was struck, and what both agree on is kept; the
/// bass is looked at in a copy of the sound slowed to a quarter and a sixteenth of its rate, which makes every window
/// the same small transform. It keeps its buffers between stretches and is used by one thread at a time.
public final class ResonanceAnalyzer {
    private static let longSize = 1024
    private static let shortSize = 256

    private let long: RealTransform
    private let short: RealTransform
    private var shelves: [Shelf] = []
    private var rate = 0.0

    /// Nil when there is no memory for the transforms.
    public init?() {
        guard let long = RealTransform(size: Self.longSize), let short = RealTransform(size: Self.shortSize) else { return nil }
        self.long = long
        self.short = short
    }

    /// How much sound a stretch needs before its first column and after its last, in seconds: half the longest window,
    /// and the time the drums are looked for around a moment.
    public static let margin = 0.6

    /// `columns` columns from `firstColumn`, out of sound that begins `origin` seconds into the song. Places the sound
    /// does not reach are silence.
    public func stretch(
        left: [Float], right: [Float], rate: Double, origin: Double, firstColumn: Int, columns: Int, reference: ResonanceReference
    ) -> ResonanceStretch {
        let thinning = Self.thinning(of: rate)
        prepare(rate: rate / Double(thinning))
        let sides = [layers(of: left, thinning), layers(of: right, thinning)]
        let margin = Int(Self.margin * Double(ResonanceStretch.columnsPerSecond))
        var levels = BandLevels(columns: columns)
        var drums = ResonanceDrums(columns: columns + margin * 2)
        for column in -margin..<(columns + margin) {
            let moment = Double(firstColumn + column) / Double(ResonanceStretch.columnsPerSecond) - origin
            let isShown = column >= 0 && column < columns
            for (side, layers) in sides.enumerated() {
                for shelf in shelves {
                    let centre = Int((moment * shelf.rate).rounded())
                    short.power(of: layers[shelf.layer], centre: centre)
                    drums.add(short.output, layer: shelf.layer, rate: shelf.rate, column: column + margin)
                    guard isShown else { continue }
                    long.power(of: layers[shelf.layer], centre: centre)
                    for band in shelf.bands { levels[band.index, column, side] = band.level(long: long.output, short: short.output) }
                }
            }
        }
        let heard = drums.heard(margin: margin, columns: columns, first: firstColumn, reference: reference)
        return ResonanceStretch(
            firstColumn: firstColumn, columns: columns, bands: levels.shaped(reference: reference), pulses: heard.pulses, blows: heard.blows
        )
    }

    /// What some sound reaches, nil for none at all.
    public func reference(left: [Float], right: [Float], rate: Double) -> ResonanceReference? {
        let thinning = Self.thinning(of: rate)
        prepare(rate: rate / Double(thinning))
        let layers = layers(of: zip(left, right).map { ($0 + $1) / 2 }, thinning)
        let seconds = Double(left.count) / rate
        var strongest: [Double] = []
        let count = Int(seconds * 30)
        var drums = ResonanceDrums(columns: count)
        for column in 0..<count {
            let moment = Double(column) / 30
            var loud = -160.0
            for shelf in shelves {
                long.power(of: layers[shelf.layer], centre: Int(moment * shelf.rate))
                short.power(of: layers[shelf.layer], centre: Int(moment * shelf.rate))
                drums.add(short.output, layer: shelf.layer, rate: shelf.rate, column: column)
                for band in shelf.bands { loud = max(loud, Double(band.level(long: long.output, short: short.output))) }
            }
            strongest.append(loud)
        }
        guard !strongest.isEmpty else { return nil }
        strongest.sort()
        return ResonanceReference(decibels: strongest[Int(Double(strongest.count - 1) * 0.9)], loudness: drums.loudest)
    }

    private func prepare(rate: Double) {
        guard rate != self.rate else { return }
        self.rate = rate
        let all = (0..<ResonanceStretch.bandCount).map { ($0, ResonanceStretch.hertz(ofBand: $0)) }
        let splits = [1_760.0, 220.0, 0.0]
        shelves = splits.enumerated().map { layer, from in
            let to = layer == 0 ? Double.infinity : splits[layer - 1]
            let layerRate = rate / pow(4, Double(layer))
            let bands = all.filter { $0.1 >= from && $0.1 < to && $0.1 < layerRate * 0.47 }.map {
                Band(index: $0.0, hertz: $0.1, rate: layerRate, longSize: Self.longSize, shortSize: Self.shortSize)
            }
            return Shelf(layer: layer, rate: layerRate, bands: bands)
        }
    }

    /// How many samples of a finely sampled song stand for one, which brings 88.2 to 192 kHz down to where the windows are
    /// made for. What is lost lies above hearing.
    private static func thinning(of rate: Double) -> Int {
        rate > 150_000 ? 4 : rate > 60_000 ? 2 : 1
    }

    /// The sound at 44.1 or 48 kHz, at a quarter and at a sixteenth of it.
    private func layers(of sound: [Float], _ thinning: Int) -> [[Float]] {
        let whole = thinning == 1 ? sound : Self.thinned(sound, by: thinning)
        let quarter = Self.thinned(whole, by: 4)
        return [whole, quarter, Self.thinned(quarter, by: 4)]
    }

    private static let halving = filter(cutoff: 0.21)
    private static let quartering = filter(cutoff: 0.105)

    /// A low pass, `cutoff` being a share of the sound's own rate.
    private static func filter(cutoff: Double) -> [Float] {
        let taps = 48
        let values = (0..<taps).map { tap -> Double in
            let x = Double(tap) - Double(taps - 1) / 2
            let sinc = sin(2 * .pi * cutoff * x) / (.pi * x)
            let window = 0.42 - 0.5 * cos(2 * .pi * Double(tap) / Double(taps - 1)) + 0.08 * cos(4 * .pi * Double(tap) / Double(taps - 1))
            return sinc * window
        }
        let sum = values.reduce(0, +)
        return values.map { Float($0 / sum) }
    }

    /// Every second or fourth sample of the sound, once what would fold over is filtered out. The filter's own delay is made
    /// up for, so a sample still stands at its moment.
    private static func thinned(_ sound: [Float], by factor: Int) -> [Float] {
        let filter = factor == 2 ? halving : quartering
        let taps = filter.count
        let padded = [Float](repeating: 0, count: taps / 2) + sound + [Float](repeating: 0, count: taps / 2 + factor)
        let count = max((padded.count - taps) / factor, 0)
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: count)
        vDSP_desamp(padded, vDSP_Stride(factor), filter, &out, vDSP_Length(count), vDSP_Length(taps))
        return out
    }
}

/// One of the three copies of the sound, with the bands read from it.
private struct Shelf {
    let layer: Int
    let rate: Double
    let bands: [Band]
}

/// A semitone, as the bins it covers in the long window's transform and the place it stands at in the short one's.
private struct Band {
    let index: Int
    private let firstBin: Int
    private let weights: [Float]
    private let shortBin: Int
    private let shortShare: Float
    private let tilt: Float

    init(index: Int, hertz: Double, rate: Double, longSize: Int, shortSize: Int) {
        self.index = index
        let binHertz = rate / Double(longSize)
        let reach = pow(2, 1.2 / 12)
        let low = max(Int((hertz / reach / binHertz).rounded(.down)), 1)
        let high = min(max(Int((hertz * reach / binHertz).rounded(.up)), low), longSize / 2 - 1)
        firstBin = low
        weights = (low...high).map { bin in
            let semitones = 12 * log2(Double(bin) * binHertz / hertz)
            return Float(exp(-0.5 * pow(semitones / 0.62, 2)))
        }
        let place = hertz / (rate / Double(shortSize))
        shortBin = min(max(Int(place.rounded(.down)), 0), shortSize / 2 - 2)
        shortShare = Float(min(max(place - Double(shortBin), 0), 1))
        tilt = Float(3.2 * log2(hertz / 440)) - Self.breadth(rate: rate)
    }

    /// What a wide window hears of noise beside a long one, taken off so that the bands of two copies of the sound
    /// meet without a step.
    private static func breadth(rate: Double) -> Float {
        rate > 20_000 ? 6 : rate > 5_000 ? 2.5 : 0
    }

    /// The band's level in decibels: the mean of what the two windows say, with the treble raised the way ears do.
    func level(long: [Float], short: [Float]) -> Float {
        var power: Float = 0
        for (offset, weight) in weights.enumerated() { power = max(power, long[firstBin + offset] * weight) }
        let struck = short[shortBin] + (short[shortBin + 1] - short[shortBin]) * shortShare
        return 5 * log10(max(power, 1e-16)) + 5 * log10(max(struck, 1e-16)) + tilt
    }
}

/// The levels of every band, column by column, on both sides.
private struct BandLevels {
    let columns: Int
    private var values: [Float]

    init(columns: Int) {
        self.columns = columns
        values = [Float](repeating: -160, count: columns * ResonanceStretch.bandCount * 2)
    }

    subscript(band: Int, column: Int, side: Int) -> Float {
        get { values[(band * columns + column) * 2 + side] }
        set { values[(band * columns + column) * 2 + side] = newValue }
    }

    /// The levels as the surface draws them: the range below the song's reference spread from 0 to 1, each note lifted
    /// off the bands around it.
    func shaped(reference: ResonanceReference) -> [UInt16] {
        let range: Float = 40
        let floor = Float(reference.decibels) - range + 4
        let bands = ResonanceStretch.bandCount
        var shaped = [UInt16](repeating: 0, count: values.count)
        var ringing = [Float](repeating: 0, count: bands * 2)
        for column in 0..<columns {
            for side in 0..<2 {
                let row = (0..<bands).map { min(max((self[$0, column, side] - floor) / range, 0), 1.15) }
                for band in 0..<bands {
                    let around = max(band - 5, 0)...min(band + 5, bands - 1)
                    var mean: Float = 0
                    for other in around { mean += row[other] }
                    mean /= Float(around.count)
                    let lifted = row[band] + 1.5 * (row[band] - mean) - 0.12
                    let value = min(max(lifted, 0), 1)
                    let held = ringing[band * 2 + side]
                    let next = held + (value - held) * (value > held ? 0.55 : 0.16)
                    ringing[band * 2 + side] = next
                    shaped[(band * columns + column) * 2 + side] = UInt16(next * next * (3 - 2 * next) * 65_535)
                }
            }
        }
        return shaped
    }
}
