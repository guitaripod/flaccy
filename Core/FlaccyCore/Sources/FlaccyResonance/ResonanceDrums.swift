import Foundation

/// How loud the places the drums live in are, column by column, and the blows found in them.
struct ResonanceDrums {
    private var kick: [Float]
    private var snare: [Float]
    private var hats: [Float]
    private var whole: [Float]

    init(columns: Int) {
        kick = [Float](repeating: 1e-12, count: columns)
        snare = kick
        hats = kick
        whole = kick
    }

    /// Adds what one look at the sound found: `power` is the short window's, out of the copy of the sound numbered `layer`,
    /// whose own rate is `rate`. A song that was sampled slowly has nothing in the highest places.
    mutating func add(_ power: [Float], layer: Int, rate: Double, column: Int) {
        let binHertz = rate / Double(power.count * 2)
        func sum(_ from: Double, _ to: Double) -> Float {
            let low = max(Int((from / binHertz).rounded()), 1)
            let high = min(max(Int((to / binHertz).rounded()), low), power.count - 1)
            guard low <= high else { return 0 }
            var sum: Float = 0
            for bin in low...high { sum += power[bin] }
            return sum
        }
        switch layer {
        case 0:
            snare[column] += sum(1_800, 6_000)
            hats[column] += sum(7_500, 15_000)
            whole[column] += sum(1_000, 12_000)
        case 1:
            kick[column] += sum(40, 110)
            whole[column] += sum(40, 1_000)
        default: break
        }
    }

    /// The level the loud moments reach, in decibels.
    var loudest: Double {
        let sorted = whole.sorted()
        return 10 * log10(Double(sorted[Int(Double(sorted.count - 1) * 0.9)]))
    }

    /// What the tape holds of the drums, and the blows, for `columns` columns behind the first `margin` ones. `first` is the
    /// song's column the first of them is.
    func heard(margin: Int, columns: Int, first: Int, reference: ResonanceReference) -> (pulses: [UInt16], blows: [ResonanceBlow]) {
        let kicks = Self.spaced(Self.blows(in: kick, rise: 5)), snares = Self.blows(in: snare, rise: 5), hits = Self.blows(in: hats, rise: 4)
        let kickWave = Self.ringing(kicks, count: kick.count, period: 0.082, decay: 0.07)
        let snareWave = Self.ringing(snares, count: kick.count, period: 0.06, decay: 0.05)
        let hatLight = Self.fading(hits, count: kick.count, decay: 0.05)
        var pulses = [UInt16](repeating: 0, count: columns * 4)
        var loudness: Float = 0
        for column in 0..<(margin + columns) {
            let decibels = 10 * log10(whole[column]) - Float(reference.loudness)
            let target = min(max((decibels + 30) / 32, 0), 1)
            loudness += (target - loudness) * (target > loudness ? 0.3 : 0.06)
            guard column >= margin else { continue }
            let at = (column - margin) * 4
            pulses[at] = Self.signed(kickWave[column])
            pulses[at + 1] = Self.signed(snareWave[column])
            pulses[at + 2] = UInt16(hatLight[column] * 65_535)
            pulses[at + 3] = UInt16(loudness * 65_535)
        }
        let found = [(ResonanceBlow.Drum.kick, kicks), (.snare, snares), (.hat, hits)].flatMap { drum, blows in
            blows.filter { $0.column >= margin && $0.column < margin + columns }
                .map { ResonanceBlow(drum: drum, column: first + $0.column - margin, strength: $0.strength) }
        }
        return (pulses, found.sorted { $0.column < $1.column })
    }

    private static func signed(_ value: Float) -> UInt16 {
        UInt16(min(max(Float(ResonanceStretch.atRest) + value * 32_767, 0), 65_535))
    }

    private struct Blow {
        let column: Int
        let strength: Float
    }

    /// Finds the blows in a level, looking a moment to either side of each: one is a rise of at least `rise` decibels
    /// that nothing around it beats, in a place nearly as loud as the loudest within a second.
    private static func blows(in power: [Float], rise: Float) -> [Blow] {
        let levels = power.map { 10 * log10($0) }
        let count = levels.count
        let reach = 6
        guard count > reach * 2 else { return [] }
        var growth = [Float](repeating: 0, count: count)
        for column in 3..<count { growth[column] = max(levels[column] - min(levels[column - 2], levels[column - 3]), 0) }
        return (reach..<(count - reach)).compactMap { column in
            guard growth[column] >= rise, growth[column] == growth[(column - reach)...(column + reach)].max() else { return nil }
            let peak = levels[column...min(column + 6, count - 1)].max() ?? levels[column]
            let loudest = levels[max(column - 120, 0)...min(column + 120, count - 1)].max() ?? peak
            let strength = min(max(1 - (loudest - peak) / 16, 0), 1) * min(growth[column] / (rise * 2.4), 1)
            return strength > 0.08 ? Blow(column: column - 1, strength: strength) : nil
        }
    }

    /// Blows that follow each other faster than three a second are made smaller: water struck that often has no room for
    /// whole rings, and light that runs over a screen faster than that is hard on some eyes.
    private static func spaced(_ blows: [Blow]) -> [Blow] {
        let room = 40
        return blows.enumerated().map { index, blow in
            let gap = index > 0 ? blow.column - blows[index - 1].column : room
            return Blow(column: blow.column, strength: blow.strength * (0.4 + 0.6 * min(Float(gap) / Float(room), 1)))
        }
    }

    /// The wave a drop makes, for every blow: a crest that swells up just before it lands, the trough behind it, and
    /// what rings on.
    private static func ringing(_ blows: [Blow], count: Int, period: Double, decay: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        let lead = 4
        for blow in blows {
            for column in max(blow.column - lead, 0)..<min(blow.column + Int(decay * 6 * 120), count) {
                let age = Double(column - blow.column) / 120
                let swell = age < 0 ? exp(-pow(age / 0.014, 2)) : exp(-age / decay)
                out[column] += blow.strength * Float(swell * cos(2 * .pi * max(age, 0) / period))
            }
        }
        return out.map { min(max($0, -1), 1) }
    }

    private static func fading(_ blows: [Blow], count: Int, decay: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        for blow in blows {
            for column in blow.column..<min(blow.column + Int(decay * 5 * 120), count) {
                out[column] = max(out[column], blow.strength * Float(exp(-Double(column - blow.column) / 120 / decay)))
            }
        }
        return out
    }
}
