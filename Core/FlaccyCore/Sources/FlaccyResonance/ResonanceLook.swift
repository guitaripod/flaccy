/// How the water looks and moves: every number that was settled by eye.
public struct ResonanceLook: Sendable, Equatable {
    /// How many points a cell of the water is wide. The cells are joined by cubics, so this is how fine a ripple can be and
    /// not how fine it is drawn.
    public var cell: Float = 2.25
    /// How many pixels the water is drawn with along a point. It is soft, and a screen has two or three there, which only what
    /// lies on the water needs.
    public var poolPixels: Float = 1.5
    /// How fast a note's ripple leaves the cover, in points a second, and how fast a drum's ring crosses the screen.
    public var rippleSpeed: Float = 520
    public var ringSpeed: Float = 900
    public var rippleLift: Float = 0.042
    public var kickLift: Float = 9
    public var snareLift: Float = 2.6
    public var dropLift: Float = 0.55
    /// How far from the cover the water is lively, in points.
    public var reach: Float = 300
    public var roundness: Float = 0.9
    public var roundReach: Float = 420
    /// How much slower the mirrored cover runs out than the water does: below one it is drawn larger than life.
    public var stretch: Float = 0.8
    public var still: Float = 0.34
    public var bend: Float = 0.8
    public var split: Float = 0.05
    /// How strongly a light from above shines on the crests.
    public var crest: Float = 0.5
    /// How much brighter the crest of a drum's ring is than the water around it.
    public var ringLight: Float = 0.9
    /// How far a ring that passes under the cover moves what is printed on it, and how much light slides over with it.
    public var sheetBend: Float = 0.019
    public var sheetLight: Float = 0.5
    /// How far a kick's ring pushes what floats on the water away from the cover, in points, and how much larger it is on top
    /// of the ring.
    public var push: Float = 5
    public var rise: Float = 0.05
    /// How high the scrubber's string swings at the loudest note, in points.
    public var stringLift: Float = 8

    public init() {}

    /// The same water for eyes that flashing light is hard on: lower waves, with little light on them.
    public static let dimmed: ResonanceLook = {
        var look = ResonanceLook()
        look.rippleLift *= 0.6
        look.kickLift *= 0.5
        look.snareLift *= 0.4
        look.crest *= 0.3
        look.ringLight *= 0.2
        look.sheetLight *= 0.3
        return look
    }()
}
