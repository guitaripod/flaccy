import simd

/// The rings that start somewhere on the water itself: a hi-hat falls on it like a drop of rain, and a finger touches it.
/// A drop always falls in the same place for the same blow, so a frame can be drawn twice.
struct ResonanceRain: Sendable {
    struct Touch: Sendable, Equatable {
        var column: Double
        var place: SIMD2<Float>
        var strength: Float
    }

    /// Hi-hats in the order they fall, on the tape's own columns.
    private(set) var hats: [(column: Int, strength: Float)] = []
    private(set) var touches: [Touch] = []

    private static let mostTouches = 6
    /// How long a ring can be seen, in columns.
    private static let life = 110.0
    private static let touchLife = 190.0

    mutating func fall(_ blows: [ResonanceBlow], shift: Int) {
        hats += blows.filter { $0.drum == .hat }.map { ($0.column + shift, $0.strength) }
    }

    /// Forgets the drops that were to fall at `column` or later, as when the song stops or jumps.
    mutating func stop(from column: Int) {
        hats.removeAll { $0.column >= column }
    }

    mutating func touch(_ place: SIMD2<Float>, strength: Float, at column: Double) {
        touches.append(Touch(column: column, place: place, strength: strength))
        if touches.count > Self.mostTouches { touches.removeFirst() }
    }

    /// The rings on the water at `column`, newest last, and forgets the ones that have run out.
    mutating func rings(at column: Double, over layout: ResonanceLayout) -> [ResonanceDropUniforms] {
        touches.removeAll { column - $0.column > Self.touchLife }
        if let first = hats.firstIndex(where: { column - Double($0.column) <= Self.life }) {
            hats.removeFirst(first)
        } else {
            hats.removeAll()
        }
        var rings = touches.filter { $0.column <= column }.map {
            ResonanceDropUniforms(place: $0.place, age: Self.age(column - $0.column), strength: $0.strength, speed: 250, width: 12)
        }
        for hat in hats.prefix(while: { Double($0.column) <= column }).suffix(ResonanceUniforms.mostDrops - rings.count) {
            guard let place = Self.place(of: hat.column, over: layout) else { continue }
            rings.append(ResonanceDropUniforms(
                place: place, age: Self.age(column - Double(hat.column)), strength: hat.strength, speed: 92, width: 3.6 + 1.6 * hat.strength
            ))
        }
        return rings
    }

    var isEmpty: Bool { hats.isEmpty && touches.isEmpty }

    private static func age(_ columns: Double) -> Float {
        Float(columns / Double(ResonanceStretch.columnsPerSecond))
    }

    /// Somewhere on the open water, away from the cover and from words; nil where there is hardly any.
    static func place(of column: Int, over layout: ResonanceLayout) -> SIMD2<Float>? {
        var state = UInt64(bitPattern: Int64(column)) &* 0x9E37_79B9_7F4A_7C15 | 1
        func next() -> Float {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            return Float((state &* 0x2545_F491_4F6C_DD1D) >> 40) / Float(1 << 24)
        }
        for _ in 0..<8 {
            let place = SIMD2(next(), next()) * layout.size
            if layout.cover.holds(place, margin: 16) || layout.words.contains(where: { $0.holds(place, margin: 8) }) { continue }
            return place
        }
        return nil
    }
}
