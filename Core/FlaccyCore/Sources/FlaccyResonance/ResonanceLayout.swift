import simd

/// Where things stand over the water, in points of the view it fills.
public struct ResonanceLayout: Sendable, Equatable {
    public var size: SIMD2<Float>
    /// The cover's place while it lies still, which the mirror image belongs to.
    public var cover: ResonanceArea
    /// Where the cover goes, small, when lyrics or the queue take its place.
    public var small: ResonanceArea
    /// Where words stand around the cover, at most three places. The water is calmer behind them.
    public var words: [ResonanceArea]
    /// What the lyrics or the queue fill.
    public var page: ResonanceArea?

    public init(size: SIMD2<Float>, cover: ResonanceArea, small: ResonanceArea? = nil, words: [ResonanceArea] = [], page: ResonanceArea? = nil) {
        self.size = size
        self.cover = cover
        self.small = small ?? cover
        self.words = words
        self.page = page
    }
}

/// A rounded rectangle on the water.
public struct ResonanceArea: Sendable, Equatable {
    public var centre: SIMD2<Float>
    public var half: SIMD2<Float>
    public var radius: Float
    /// Whether its corners are the system's continuous ones, and not quarter circles.
    public var isContinuous: Bool

    public init(centre: SIMD2<Float>, half: SIMD2<Float>, radius: Float = 0, isContinuous: Bool = false) {
        self.centre = centre
        self.half = half
        self.radius = radius
        self.isContinuous = isContinuous
    }

    /// How far its corners reach along the sides, and the power of the curve they follow. A continuous corner is a curve of
    /// this kind to within a hundredth of a point.
    var corner: SIMD2<Float> {
        isContinuous ? SIMD2(min(radius * 1.245, half.x, half.y), 2.62) : SIMD2(radius, 2)
    }

    /// The area `share` of the way from this one to `other`.
    func toward(_ other: ResonanceArea, share: Float) -> ResonanceArea {
        ResonanceArea(
            centre: simd_mix(centre, other.centre, SIMD2(repeating: share)), half: simd_mix(half, other.half, SIMD2(repeating: share)),
            radius: radius + (other.radius - radius) * share, isContinuous: isContinuous
        )
    }

    /// The same area made larger or smaller around its middle.
    func scaled(by scale: Float) -> ResonanceArea {
        ResonanceArea(centre: centre, half: half * scale, radius: radius * scale, isContinuous: isContinuous)
    }

    func holds(_ point: SIMD2<Float>, margin: Float = 0) -> Bool {
        abs(point.x - centre.x) < half.x + margin && abs(point.y - centre.y) < half.y + margin
    }
}
