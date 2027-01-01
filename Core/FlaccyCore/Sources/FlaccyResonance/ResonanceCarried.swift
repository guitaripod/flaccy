/// The parts of the player the water draws in their views' place while those lie still: the cover with the song's words, and
/// the controls.
public enum ResonanceBurden: Sendable, CaseIterable {
    case cover, controls
}

/// Such a part, drawn from one moment to another on the display's clock, which its views leave and come back at by the same
/// clock. It comes flat, just as they show it, and then gives in to the music.
struct ResonanceCarried {
    private var comes = Double.infinity
    private var leaves = Double.infinity
    /// How long before it leaves it begins to fade.
    private var fading = 0.0
    private var loose = ResonanceGlide(0)

    /// How long it takes to give in to the music, in seconds.
    private static let loosening = 0.35
    /// How long it takes to lie flat again, which fits into the time a finger that taps stays down.
    static let flattening = 0.04

    mutating func take(at moment: Double) {
        self = ResonanceCarried()
        comes = moment
        loose.go(to: 1, over: Self.loosening, at: moment)
    }

    /// Ends it once it has faded from `moment` on. The soonest ending counts.
    mutating func leave(at moment: Double, fadingFor seconds: Double = 0) {
        guard moment + seconds < leaves else { return }
        leaves = moment + seconds
        fading = seconds
    }

    /// Has the music let go of it, so that its views can come back in its place without a jump.
    mutating func flatten(at moment: Double) {
        loose.go(to: 0, over: Self.flattening, at: moment)
    }

    /// Whether it is still to come after `moment`.
    func isToCome(after moment: Double) -> Bool {
        comes > moment
    }

    /// How much of it shows at `moment`, from 0 to 1.
    func strength(at moment: Double) -> Float {
        guard moment >= comes, moment < leaves else { return 0 }
        return fading > 0 ? Float(min((leaves - moment) / fading, 1)) : 1
    }

    func hasLeft(at moment: Double) -> Bool {
        moment >= leaves
    }

    /// How freely the music moves it, from 0 to 1.
    func looseness(at moment: Double) -> Float {
        loose.value(at: moment)
    }
}
