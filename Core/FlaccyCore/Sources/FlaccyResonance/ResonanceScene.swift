import Foundation
import Metal
import MidgarCore
import MidgarStage
import QuartzCore
import simd

/// The player's water as a stage draws it: every frame from the moment it will be on screen, the song's own clock at that
/// moment, and what the main thread last asked for. The main thread only says what has changed; nothing it does can hold a
/// frame up.
final class ResonanceScene: MidgarStageScene, @unchecked Sendable {
    /// What the main thread hands over and the drawing thread reads, under the lock.
    struct State {
        var score: ResonanceScore?
        /// Where the song is while its clock stands still, and how long it is, for the scrubber's string.
        var progress: Double = 0
        var duration: Double = 0
        var covers = ResonancePictureChange()
        var pictures = ResonancePictureChange()
        var layout: ResonanceLayout
        var oldLayout: ResonanceLayout
        var layoutShare = ResonanceGlide(1)
        /// How far lyrics or the queue have taken the cover's place.
        var page = ResonanceGlide(0)
        var coverScale = ResonanceGlide(1)
        /// How far the cover has come down on the water.
        var landed = ResonanceGlide(1)
        var pictureStrength = ResonanceGlide(0)
        var reflection = ResonanceGlide(1)
        var look = ResonanceLook()
        /// The parts of the player drawn with the water, each in its views' place.
        var carried: [ResonanceBurden: ResonanceCarried] = [:]
        var loads: [ResonanceBurden: ResonanceLoad] = [:]
        /// The glass of the buttons, and the part of the player each belongs to.
        var glass: [(area: ResonanceArea, of: ResonanceBurden?)] = []
        var glassShown = ResonanceGlide(0)
        /// Comes in on still water, where its darkest shades would show as steps.
        var grain = ResonanceGlide(1)
        /// A display at 60 and not at 120, for a device that is hot or saves its battery.
        var isCalm = false
        /// Leaves the last frame on screen, while what the next ones are drawn for is not on its way there yet.
        var isWaiting = false
        fileprivate var rain = ResonanceRain()
        fileprivate var plan = ResonancePlan()
        /// Rises once the first sound lies on the tape, so that water which has moved all along does not appear at once.
        fileprivate var liveliness = ResonanceGlide(1)
    }

    private let renderer: ResonanceRenderer
    private let tape: ResonanceTape
    private let lock = NSLock()
    private var state: State
    /// The moment the last frame was drawn for.
    private var shownLast = -Double.infinity
    #if DEBUG
    private var pacing = MidgarStagePacing()
    #endif
    private var scribe: ResonanceScribe?

    /// Lyrics and the queue are read over the water, which is darker behind them.
    private static let brightnessBehindPages: Float = 0.5
    /// How long the water takes to come alive when the player opens.
    private static let awakening = 0.6

    init(device: MTLDevice, layout: ResonanceLayout) throws {
        renderer = try ResonanceRenderer(device: device)
        guard let tape = ResonanceTape(device: device) else { throw ResonanceRenderer.Failure.noMemory }
        self.tape = tape
        state = State(layout: layout, oldLayout: layout)
        scribe = ResonanceScribe(tape: tape) { [weak self] in self?.hear($0) }
    }

    /// Changes what the next frame is drawn from. Called from the main thread.
    func update(_ change: (inout State) -> Void) {
        lock.withLock { change(&state) }
    }

    /// When the last frame that was drawn is on screen: soon, while the stage keeps its step.
    var latestFrame: Double {
        lock.withLock { shownLast }
    }

    #if DEBUG
    /// How evenly the frames have come since this was last asked, for a measurement.
    func takePacing() -> MidgarStagePacing {
        lock.withLock {
            defer { pacing.restart() }
            return pacing
        }
    }

    /// The second of the song the water shows at `moment` on the display's clock.
    func second(at moment: Double) -> Double? {
        lock.withLock { state.score?.clock.second(at: moment) }
    }
    #endif

    /// Ends a part once it has faded from `moment` on, or at once when no frame on its way to the screen has it yet.
    func leave(_ burden: ResonanceBurden, at moment: Double, fadingFor seconds: Double) {
        lock.withLock {
            if state.carried[burden]?.isToCome(after: shownLast) == true { state.carried[burden] = nil }
            state.carried[burden]?.leave(at: moment, fadingFor: seconds)
        }
    }

    /// Lets go of the song's file while nobody looks.
    func rest() {
        scribe?.rest()
    }

    /// Starts a ring where a finger touched the water.
    func touch(_ place: SIMD2<Float>, strength: Float) {
        let column = ResonanceTime.now * Double(ResonanceStretch.columnsPerSecond)
        lock.withLock { state.rain.touch(place, strength: strength, at: column) }
    }

    /// Takes note of what was laid on the tape: where drops fall, and that there is something to hear.
    private func hear(_ laid: ResonanceLaid) {
        lock.withLock {
            state.rain.stop(from: laid.from)
            state.rain.fall(laid.blows, shift: laid.shift)
            if !laid.isSilence { state.liveliness.go(to: 1, over: Self.awakening, at: ResonanceTime.now) }
        }
    }

    func isAtRest(at time: Double) -> Bool { false }

    func pace(at time: Double) -> MidgarStagePace {
        lock.withLock { state.isCalm ? .calm : .full }
    }

    /// The stage logs how evenly the frames came for either part by itself.
    func phase(at time: Double) -> String {
        lock.withLock { state.score == nil ? "still" : "playing" }
    }

    func draw(_ tick: MidgarStageTick, to drawable: CAMetalDrawable) {
        let moment = MidgarFilmPace.appTime(tick.shownAt)
        let column = moment * Double(ResonanceStretch.columnsPerSecond)
        guard let (frame, orders) = lock.withLock({ next(at: moment, column: column, shownAt: tick.shownAt) }) else { return }
        scribe?.follow(orders)
        let pixelsPerPoint = Float(drawable.texture.width) / max(frame.layout.size.x, 1)
        guard let buffer = renderer.draw(frame, tape: tape, into: drawable.texture, pixelsPerPoint: pixelsPerPoint) else { return }
        buffer.present(drawable)
        buffer.commit()
        lock.withLock {
            shownLast = moment
            #if DEBUG
            pacing.note(timestamp: tick.shownAt, rate: state.isCalm ? min(tick.fastestRate, 60) : tick.fastestRate)
            #endif
        }
    }

    /// Works out the frame at `moment`, or nothing while there is no picture to mirror yet, and then the plan is not asked
    /// either: what it wants is asked for once. The song is asked where it is by the display's own clock. Called with the lock
    /// held.
    private func next(at moment: Double, column: Double, shownAt: Double) -> (ResonanceFrame, [ResonancePlan.Order])? {
        guard !state.isWaiting, let (covers, ground, _) = state.covers.blend(at: moment) else { return nil }
        let second = state.score?.clock.second(at: shownAt)
        let orders = state.plan.orders(at: column, second: second, score: state.score)
        if orders.contains(where: \.isOpening) { state.liveliness.jump(to: 0) }
        let share = state.layoutShare.value(at: moment)
        let layout = state.layout
        let page = state.page.value(at: moment)
        let cover = state.oldLayout.cover.toward(layout.cover, share: share).scaled(by: state.coverScale.value(at: moment))
        let small = state.oldLayout.small.toward(layout.small, share: share)
        var frame = ResonanceFrame(layout: layout, cover: cover, source: cover.toward(small, share: page), covers: covers)
        frame.column = column
        frame.look = state.look
        frame.ground = ground
        frame.page = page
        frame.landed = state.landed.value(at: moment)
        frame.brightness = 1 + (Self.brightnessBehindPages - 1) * page
        frame.reflection = state.reflection.value(at: moment)
        frame.liveliness = state.liveliness.value(at: moment)
        frame.drops = state.rain.rings(at: column, over: layout)
        frame.grain = state.grain.value(at: moment)
        for burden in ResonanceBurden.allCases {
            guard let carried = state.carried[burden], let load = state.loads[burden] else { continue }
            if carried.hasLeft(at: moment) { state.loads[burden] = nil }
            let strength = carried.strength(at: moment), looseness = carried.looseness(at: moment)
            guard strength > 0 else { continue }
            if load.hasCover {
                frame.coverShows = strength
                frame.sheet = looseness
            }
            if let line = load.line { frame.string = string(along: line, at: second ?? state.progress, looseness: looseness, strength: strength) }
            frame.prints += load.prints.map { ($0, $0.uniforms(at: moment, looseness: looseness, strength: strength)) }
        }
        let shown = state.glassShown.value(at: moment)
        if shown > 0 {
            frame.lenses = state.glass.map { glass in
                ResonanceLensUniforms(glass.area, strength: shown, looseness: glass.of.flatMap { looseness(of: $0, at: moment) } ?? 0)
            }
        }
        if let (pictures, _, shape) = state.pictures.blend(at: moment) {
            frame.pictures = pictures
            frame.pictureStrength = state.pictureStrength.value(at: moment)
            frame.pictureFit = Self.fill(shape, into: layout.size)
        }
        return (frame, orders)
    }

    /// How freely the music moves a part of the player at `moment`, or nothing while its views show it.
    private func looseness(of burden: ResonanceBurden, at moment: Double) -> Float? {
        guard let carried = state.carried[burden], carried.strength(at: moment) > 0 else { return nil }
        return carried.looseness(at: moment)
    }

    /// The scrubber's line with the song at so many seconds.
    private func string(along line: ResonanceArea, at second: Double, looseness: Float, strength: Float) -> ResonanceStringUniforms {
        let played = state.duration > 0 ? second / state.duration : 0
        return ResonanceStringUniforms(line, played: Float(min(max(played, 0), 1)), lift: state.look.stringLift * looseness, strength: strength)
    }

    /// The part of a picture that fills the screen, as a scale and an offset of the screen's own coordinates.
    static func fill(_ shape: Float, into size: SIMD2<Float>) -> SIMD4<Float> {
        let screen = size.x / max(size.y, 1)
        guard shape > screen else { return SIMD4(1, shape / screen, 0, (1 - shape / screen) / 2) }
        return SIMD4(screen / shape, 1, (1 - screen / shape) / 2, 0)
    }
}
