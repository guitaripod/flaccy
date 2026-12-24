/// How the colours of a cover become a wash that a light page can wear. Laid over it as they are, the colours of a dark
/// cover turn the page grey under its black words. Raised until their hue shows, made more vivid and then taken most of the
/// way to white, they tint it instead. `linux/shared/src/cover_wash.rs` mirrors this.
public struct CoverWash: Sendable, Equatable {

    /// How far every colour goes towards white.
    public static let lift = 0.84

    /// What the brightest channel of a dark cover's average is raised to, so that its hue can be told at all.
    private static let liveliness = 0.7

    /// The most a cover is raised by: what is left of a black one is noise.
    private static let mostGain = 6.0

    /// How much further from grey a colour is pulled, so that its hue is still there once most of it is white.
    private static let vividness = 2.0

    /// What each channel is multiplied by first.
    public let gain: Double

    /// The wash of a cover whose colours average `average`: red, green and blue, each from 0 to 1.
    public init(average: SIMD3<Double>) {
        let brightest = average.max()
        gain = brightest * Self.mostGain <= Self.liveliness ? Self.mostGain : max(Self.liveliness / brightest, 1)
    }

    /// What a colour of the cover is in the wash.
    public func color(_ color: SIMD3<Double>, lift: Double = CoverWash.lift) -> SIMD3<Double> {
        let raised = (color * gain).clamped(lowerBound: .zero, upperBound: .one)
        let grey = SIMD3<Double>(repeating: raised.sum() / 3)
        let vivid = (grey + (raised - grey) * Self.vividness).clamped(lowerBound: .zero, upperBound: .one)
        return vivid * (1 - lift) + lift
    }

    /// The pastel of a single colour, which is its own average.
    public static func pastel(of color: SIMD3<Double>, lift: Double = CoverWash.lift) -> SIMD3<Double> {
        CoverWash(average: color).color(color, lift: lift)
    }
}
