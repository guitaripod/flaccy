import CoreGraphics
import simd

/// Mirrors `Drop` in Shaders/Resonance.metal byte for byte.
struct ResonanceDropUniforms {
    var place = SIMD2<Float>()
    var age: Float = 0
    var strength: Float = 0
    var speed: Float = 150
    var width: Float = 5
    var spare = SIMD2<Float>()
}

/// Mirrors `Water` in the same file.
struct ResonanceUniforms {
    var size = SIMD2<Float>()
    var pixelsPerPoint: Float = 1
    var pointsPerCell: Float = 1
    var coverCentre = SIMD2<Float>()
    var coverHalf = SIMD2<Float>()
    var sourceCentre = SIMD2<Float>()
    var sourceHalf = SIMD2<Float>()
    var sourceRadius: Float = 0
    var coverRadius: Float = 0
    var roundness: Float = 0
    var roundReach: Float = 0
    var column: Float = 0
    var seconds: Float = 0
    var rippleSpeed: Float = 0
    var ringSpeed: Float = 0
    var rippleLift: Float = 0
    var kickLift: Float = 0
    var snareLift: Float = 0
    var dropLift: Float = 0
    var reach: Float = 0
    var stretch: Float = 0
    var still: Float = 0
    var bend: Float = 0
    var split: Float = 0
    var crest: Float = 0
    var ringLight: Float = 0
    var brightness: Float = 1
    var coverBlend: Float = 0
    var pictureBlend: Float = 0
    var pictureStrength: Float = 0
    var reflectionStrength: Float = 1
    var sheetBend: Float = 0
    var sheetLight: Float = 0
    var calmWords: Float = 1
    var calmPage: Float = 0
    var push: Float = 0
    var rise: Float = 0
    /// How many pixels the water is drawn with along a point, which the screen has more of.
    var poolPixels: Float = 1
    /// How strong the grain is that keeps the darkest shades of still water from showing as steps.
    var grain: Float = 1
    /// How dark the water is right at the cover's edge, which the cover takes the light from while it lies there.
    var shade: Float = 1
    /// How much of the cover shows that is drawn with the water, from 0 to 1.
    var coverShows: Float = 1
    /// Half the size of the part around the cover's middle that is not drawn, because the cover lies over it.
    var hole = SIMD2<Float>()
    /// How far the cover's corners reach along its sides and how full they are, see `sheetDistance` in the shader.
    var corner = SIMD2<Float>(1, 2)
    var ground = SIMD3<Float>()
    var pictureFit = SIMD4<Float>(1, 1, 0, 0)
    var zones: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (SIMD4(), SIMD4(), SIMD4(), SIMD4())
    var drops: (
        ResonanceDropUniforms, ResonanceDropUniforms, ResonanceDropUniforms, ResonanceDropUniforms,
        ResonanceDropUniforms, ResonanceDropUniforms, ResonanceDropUniforms, ResonanceDropUniforms,
        ResonanceDropUniforms, ResonanceDropUniforms, ResonanceDropUniforms, ResonanceDropUniforms
    ) = (
        .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init()
    )

    /// Three places with words around the cover, and the one the lyrics or the queue fill.
    static let mostWords = 3
    static let mostDrops = 12

    /// Puts the places the water is calm in where the shader looks for them: words first, the page last.
    mutating func set(words: [ResonanceArea], page: ResonanceArea?) {
        let places = (0..<Self.mostWords).map { $0 < words.count ? words[$0].corners : SIMD4() } + [page?.corners ?? SIMD4()]
        zones = (places[0], places[1], places[2], places[3])
    }

    /// Puts at most ``mostDrops`` drops in their places; the water stops at the first with no strength.
    mutating func set(drops falling: [ResonanceDropUniforms]) {
        withUnsafeMutableBytes(of: &drops) { bytes in
            let room = bytes.bindMemory(to: ResonanceDropUniforms.self)
            for index in 0..<Self.mostDrops { room[index] = index < falling.count ? falling[index] : ResonanceDropUniforms() }
        }
    }
}

private extension ResonanceArea {
    var corners: SIMD4<Float> { SIMD4(centre.x, centre.y, half.x, half.y) }
}

/// Mirrors `Lens` in the same file: the glass of a button that lies on the water.
struct ResonanceLensUniforms {
    var centre = SIMD2<Float>()
    var extent = SIMD2<Float>()
    var radius: Float = 0
    var strength: Float = 0
    /// How freely it rides on the rings, which it does only while the water draws the button on it too.
    var looseness: Float = 0
    var spare: Float = 0

    init(_ area: ResonanceArea, strength: Float, looseness: Float) {
        centre = area.centre
        extent = area.half
        radius = area.radius
        self.strength = strength
        self.looseness = looseness
    }
}

/// Mirrors `Print` in the same file: a picture of words or buttons, in its own pixels but for the corner it lies at.
struct ResonancePrintUniforms {
    var corner = SIMD2<Float>()
    var offset = SIMD2<Float>()
    var turn: Float = 0
    var looseness: Float = 0
    /// How much of it shows, from 0 to 1.
    var strength: Float = 1
    var spare: Float = 0
}

/// Mirrors `Bar` in the same file: the scrubber's string, in the points of the water.
struct ResonanceStringUniforms {
    var ends: SIMD2<Float>
    var middle: Float
    var played: Float
    /// How high it swings at the loudest note.
    var lift: Float
    var width = Float(ResonanceLine.width)
    var bead = Float(ResonanceLine.bead)
    var strength: Float = 1

    /// A line that fills `area` from side to side, its round ends included.
    init(_ area: ResonanceArea, played: Float, lift: Float, strength: Float) {
        let reach = area.half.x - width / 2
        ends = SIMD2(area.centre.x - reach, area.centre.x + reach)
        middle = area.centre.y
        self.played = played
        self.lift = lift
        self.strength = strength
    }
}

/// How the scrubber's line looks at rest, for the view that shows it whenever the water does not. Sizes in points.
public enum ResonanceLine {
    public static let width: CGFloat = 3
    /// Half the width of the bead that rides on it where the song is.
    public static let bead: CGFloat = 5
    /// How much of the light of what has been played the rest of it has.
    public static let ahead: CGFloat = 0.3
}

/// Mirrors `Voice` in the same file: one of the ripples the music can make.
struct ResonanceVoice {
    var band: Float
    var wave: Float
    var rate: Float
    var phase: Float
    var weight: Float
    /// Half the time one of its waves takes to pass, in columns: its sound is taken over that long.
    var reach: Float
    var spare = SIMD2<Float>()

    static let orders = 12
    static let perOrder = 3

    /// The ripples, each a few semitones wide: low ones long and slow, high ones short and quick, dealt over the numbers
    /// of lobes around the cover so that every part of the scale has round waves and lobed ones. Their rates are whole
    /// 64ths of a hertz, so that the clock they turn by can start over every 64 seconds without a jump.
    static func all(speed: Float) -> [ResonanceVoice] {
        let count = orders * perOrder
        var random = Chance(state: 77)
        return (0..<orders).flatMap { order in
            (0..<perOrder).map { index in
                let share = (Float(index * orders + (order * 5 + index * 3) % orders) + 0.5) / Float(count)
                let wave = 86 * pow(9.5 / 86, pow(share, 0.62))
                return ResonanceVoice(
                    band: 1 + share * 105, wave: wave, rate: ((1.1 + 3.2 * share) * 64).rounded() / 64,
                    phase: random.next() * 2 * .pi, weight: order == 0 ? 1.1 : 0.9,
                    reach: max(wave / speed * Float(ResonanceStretch.columnsPerSecond) * 0.5, 3.5)
                )
            }
        }
    }

    private struct Chance {
        var state: UInt64
        mutating func next() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 24)
        }
    }
}
