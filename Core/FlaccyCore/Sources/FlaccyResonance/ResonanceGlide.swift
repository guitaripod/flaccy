import Foundation
import simd

/// A number on its way from one value to another, worked out from the moment alone.
struct ResonanceGlide {
    /// How it gets there: with its speed rising and falling evenly, or as a spring does that views on the screen move by.
    enum Manner {
        case even
        case sprung(damping: Double)
    }

    private var from: Float
    private(set) var goal: Float
    private var began = -Double.infinity
    private var length = 0.0
    private var manner = Manner.even

    init(_ value: Float) {
        from = value
        goal = value
    }

    /// Nothing happens when it is on its way there already; over no time it is there at once.
    mutating func go(to value: Float, over seconds: Double, at moment: Double, _ manner: Manner = .even) {
        guard seconds > 0 else { return jump(to: value) }
        guard value != goal else { return }
        from = self.value(at: moment)
        goal = value
        began = moment
        length = seconds
        self.manner = manner
    }

    mutating func jump(to value: Float) {
        from = value
        goal = value
        length = 0
    }

    func value(at moment: Double) -> Float {
        let share = length > 0 ? min(max((moment - began) / length, 0), 1) : 1
        guard share < 1 else { return goal }
        switch manner {
        case .even: return from + (goal - from) * Self.eased(Float(share))
        case .sprung(let damping): return from + (goal - from) * Self.sprung(share, damping: damping)
        }
    }

    static func eased(_ share: Float) -> Float {
        share * share * (3 - 2 * share)
    }

    /// A spring that has come to rest, to a thousandth, when `share` is 1, as `UIViewPropertyAnimator(duration:dampingRatio:)`
    /// has after its duration.
    private static func sprung(_ share: Double, damping: Double) -> Float {
        let turn = (1 - damping * damping).squareRoot()
        let speed = -log(0.001 * turn) / damping
        let swing = speed * turn * share
        return Float(1 - exp(-damping * speed * share) * (cos(swing) + damping / turn * sin(swing)))
    }
}

/// A picture that gives way to another over a moment. One that is asked for in the middle of that waits for nobody: the
/// picture that shows more stays, and the new one comes in over it.
struct ResonancePictureChange {
    private(set) var shown: ResonancePicture?
    private(set) var coming: ResonancePicture?
    private var began = 0.0
    private var length = 0.0

    mutating func show(_ picture: ResonancePicture?, over seconds: Double, at moment: Double) {
        if let coming { shown = share(at: moment) > 0.5 ? coming : shown }
        guard seconds > 0, shown != nil, let picture else {
            shown = picture
            coming = nil
            return
        }
        coming = picture
        began = moment
        length = seconds
    }

    /// What is drawn at `moment`, once what has come in all the way has taken the place of what it covers.
    mutating func blend(at moment: Double) -> (ResonanceBlend, ground: SIMD3<Float>, shape: Float)? {
        if let coming, share(at: moment) >= 1 {
            shown = coming
            self.coming = nil
        }
        guard let shown else { return nil }
        let share = coming == nil ? 0 : ResonanceGlide.eased(share(at: moment))
        return (
            ResonanceBlend(shown: shown.texture, coming: coming?.texture, share: share),
            simd_mix(shown.ground, coming?.ground ?? shown.ground, SIMD3(repeating: share)), shown.shape
        )
    }

    private func share(at moment: Double) -> Float {
        length > 0 ? Float(min(max((moment - began) / length, 0), 1)) : 1
    }
}
