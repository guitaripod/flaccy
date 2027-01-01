import Foundation

/// A few seconds of a song the way the player's water hears it, in columns of a hundred and twentieth of a second: how
/// loud each of 108 semitones is on the left and on the right, and the blows of the drums. Every column is counted from
/// the song's own start, so a stretch means the same wherever it is read from.
public struct ResonanceStretch: Sendable, Equatable {
    public static let columnsPerSecond = 120
    /// Nine octaves of semitones, from the lowest A of a piano up to 14 kHz.
    public static let bandCount = 108
    public static let lowestHertz = 27.5

    /// The song's column this stretch starts at.
    public let firstColumn: Int
    public let columns: Int
    /// `bands[(band * columns + column) * 2]` is the left side and the next one the right, silent at 0 and as loud as
    /// the song gets at 65535.
    public let bands: [UInt16]
    /// Four to a column: the wave a kick makes and the one a snare makes, both at rest in the middle of the range, then the
    /// hats and the loudness, both at rest at 0.
    public let pulses: [UInt16]
    /// The blows themselves, in the order they fall.
    public let blows: [ResonanceBlow]

    public init(firstColumn: Int, columns: Int, bands: [UInt16], pulses: [UInt16], blows: [ResonanceBlow]) {
        self.firstColumn = firstColumn
        self.columns = columns
        self.bands = bands
        self.pulses = pulses
        self.blows = blows
    }

    /// Nothing heard for so many columns.
    public static func silence(firstColumn: Int = 0, columns: Int) -> ResonanceStretch {
        ResonanceStretch(
            firstColumn: firstColumn, columns: columns, bands: [UInt16](repeating: 0, count: columns * bandCount * 2),
            pulses: (0..<columns).flatMap { _ in [atRest, atRest, 0, 0] }, blows: []
        )
    }

    static let atRest: UInt16 = 32_768

    /// The same stretch with everything before `column` silent and the waves swelling up over the columns after it, so that
    /// music which starts in the middle does not stand there at once.
    func swelling(from column: Int, over length: Int) -> ResonanceStretch {
        var bands = bands, pulses = pulses
        for at in 0..<min(column + length, columns) {
            let share = min(max(Float(at - column) / Float(length), 0), 1)
            for band in 0..<Self.bandCount {
                for side in 0..<2 {
                    let place = (band * columns + at) * 2 + side
                    bands[place] = UInt16(Float(bands[place]) * share)
                }
            }
            for drum in 0..<2 {
                let rest = Float(Self.atRest)
                pulses[at * 4 + drum] = UInt16(min(max(rest + (Float(pulses[at * 4 + drum]) - rest) * share, 0), 65_535))
            }
            for level in 2..<4 { pulses[at * 4 + level] = UInt16(Float(pulses[at * 4 + level]) * share) }
        }
        return ResonanceStretch(
            firstColumn: firstColumn, columns: columns, bands: bands, pulses: pulses, blows: blows.filter { $0.column - firstColumn >= column }
        )
    }

    /// A light wind over the water, for a song that plays with no file to read: low waves that swell and fade by themselves.
    public static func breeze(firstColumn: Int, columns: Int) -> ResonanceStretch {
        var bands = [UInt16](repeating: 0, count: columns * bandCount * 2)
        for band in stride(from: 1, to: 66, by: 1) {
            let strength = 0.34 * (1 - Double(band) / 80)
            for column in 0..<columns {
                let moment = Double(firstColumn + column) / Double(columnsPerSecond)
                for side in 0..<2 {
                    let gust = sin(moment * (0.31 + 0.07 * Double(band % 7)) + Double(band * (side == 0 ? 5 : 7)))
                        * sin(moment * (0.17 + 0.05 * Double(band % 5)) + Double(band * 3))
                    bands[(band * columns + column) * 2 + side] = UInt16(max(gust, 0) * strength * 65_535)
                }
            }
        }
        let pulses = (0..<columns).flatMap { _ in [atRest, atRest, 0, UInt16(0.35 * 65_535)] }
        return ResonanceStretch(firstColumn: firstColumn, columns: columns, bands: bands, pulses: pulses, blows: [])
    }

    public var start: Double { Double(firstColumn) / Double(Self.columnsPerSecond) }
    public var end: Double { Double(firstColumn + columns) / Double(Self.columnsPerSecond) }

    /// The pitch a band stands for.
    public static func hertz(ofBand band: Int) -> Double {
        lowestHertz * pow(2, Double(band) / 12)
    }
}

/// One blow to a drum.
public struct ResonanceBlow: Sendable, Equatable {
    public enum Drum: Sendable, Equatable {
        case kick, snare, hat
    }

    public let drum: Drum
    /// The song's column it falls in.
    public let column: Int
    /// From 0 to 1, against the hardest blows around it.
    public let strength: Float

    public init(drum: Drum, column: Int, strength: Float) {
        self.drum = drum
        self.column = column
        self.strength = strength
    }
}
