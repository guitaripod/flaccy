import FlaccyResonance
import MidgarCore
import UIKit

/// A part of the player that the water draws while it lies still, where the music reaches every word and every button of it:
/// the cover with what is said of the song, or the controls. Its views lie under the water for that long, where a finger and
/// VoiceOver still find them. They are back in front as soon as anything moves them or a finger lands, and go under again
/// once they have come to rest.
final class WaterPart {

    /// What keeps the views in front although they lie still.
    enum Hold {
        case finger, tilt, menu, pointer, keyboard
    }

    /// What the water is to show in the views' place.
    struct Contents {
        var pieces: [WaterPiece]
        /// Whether the cover is among the views, which the water draws as a sheet of its own.
        var hasCover = false
        /// The place of the scrubber's line, which the water draws as a string.
        var line: ResonanceArea?
    }

    /// A piece with the picture the water has of it, and how it looked when that was made.
    private struct Shown {
        let piece: WaterPiece
        let look: WaterLook
        let print: ResonancePrint?
        /// When the piece changed under the water to look like this, if it has.
        let changedAt: CFTimeInterval?

        /// The same for the piece as it looks now, when this picture can stay or only has to be laid somewhere else.
        func kept(for piece: WaterPiece, _ now: WaterLook, changedAt moment: CFTimeInterval?) -> Shown? {
            guard piece.subject === self.piece.subject else { return nil }
            if now == look { return self }
            guard let way = look.way(to: now) else { return nil }
            return Shown(piece: piece, look: now, print: print?.moved(byPixels: way.across, way.down), changedAt: moment)
        }
    }

    /// Whether the water shows it now, or is about to.
    private(set) var isLent = false
    let host: UIView
    /// Told once nobody can see the views any more, and again just before they come back.
    var onSink: ((Bool) -> Void)?

    let burden: ResonanceBurden
    private let water: () -> ResonanceWaterView?
    private let contents: () -> Contents?
    private lazy var rest = Stillness { [weak self] in self?.settle() }
    private var holds: Set<Hold> = []
    private var shown: [Shown] = []
    /// How the views looked the last time somebody asked whether they lie still.
    private var glimpse: [WaterLook]?
    private var patience = 0.0
    /// When the water has the views' place once they are lent, and when it is theirs again that are on their way there.
    private var lentAt: CFTimeInterval = 0
    private var backAt: CFTimeInterval = 0
    /// Until when something waits for the views to be in front before it moves them.
    private var awaitedUntil: CFTimeInterval = 0
    /// Where the views are still to be seen after they have been told to be elsewhere, and until when.
    private var held = (depth: CGFloat(0), until: CFTimeInterval(0))
    /// Where the views stood when they were last looked at for that.
    private var stood: Stand?
    private var watch: CFRunLoopObserver?
    private var glancedAt: CFTimeInterval = 0
    private var nextGlance: Task<Void, Never>?
    private var hasNoticed = false
    private var isSunk = false

    private struct Stand: Equatable {
        let frame: CGRect
        let opacity: Float
    }

    private static let underWater: CGFloat = -1
    /// How long after one look at the views another has to find them the same.
    private static let secondLook: TimeInterval = 0.05
    /// How long pictures are made in one go before whatever else the main thread has to do gets its turn, and how long that
    /// has then.
    private static let drawingTurn: TimeInterval = 0.002
    private static let breather: TimeInterval = 0.004
    /// How often what moves without an end is asked whether it still does.
    private static let longestPatience: TimeInterval = 0.5

    /// - Parameters:
    ///   - host: the view that holds the part, beside the water in the same view.
    ///   - contents: what the water is to show, or nothing while the views have to show it themselves.
    init(_ burden: ResonanceBurden, host: UIView, water: @escaping () -> ResonanceWaterView?, contents: @escaping () -> Contents?) {
        self.burden = burden
        self.host = host
        self.water = water
        self.contents = contents
    }

    /// Says that something moves the views from now on, for so many seconds when that is known. What ends later says so again
    /// when it ends.
    func stir(for seconds: TimeInterval = 0) {
        if ResonanceTime.now >= awaitedUntil { comeBack(gently: false) }
        rest.stir(for: seconds + wait)
    }

    /// Has the views in front again for something that moves them by itself, and is to do so after ``wait``. That goes to the
    /// display at once, however long it then takes to get the move ready.
    func makeWay() {
        if isLent {
            comeBack(gently: true)
            CATransaction.flush()
            water()?.letGo(burden)
        }
        awaitedUntil = backAt
        rest.stir(for: wait)
    }

    /// In how many seconds the views are in front that are on their way there, and the water has all but let go of them.
    var wait: TimeInterval { max(backAt - ResonanceTime.now, 0) }

    /// Keeps the views in front until ``release(_:after:)``.
    func hold(_ hold: Hold) {
        guard holds.insert(hold).inserted else { return }
        if isLent { comeBack(gently: true) }
    }

    func release(_ hold: Hold, after seconds: TimeInterval = 0) {
        guard holds.remove(hold) != nil, holds.isEmpty else { return }
        rest.stir(for: seconds)
    }

    /// Gives the views their place back when they have been moved or faded since this was last asked, in the same breath as
    /// that. Inside an animation they move as long as it does.
    func follow() {
        let now = stand
        guard now != stood else { return }
        stood = now
        stir(for: UIView.inheritedAnimationDuration)
    }

    private var stand: Stand? {
        water().map { Stand(frame: host.convert(host.bounds, to: $0), opacity: host.layer.opacity) }
    }

    /// Lends the views once they look the same twice and there is a picture of each of them. Returns in how many seconds to ask
    /// again, or nothing when there is no use in that before something has stirred them.
    private func settle() -> TimeInterval? {
        guard !isLent, holds.isEmpty, let water = water(), let contents = contents() else { return nil }
        let looks = contents.pieces.map { WaterLook(of: $0, on: water) }
        let before = glimpse
        glimpse = looks
        guard !looks.contains(where: \.isMoving), water.isFlowing, !contents.hasCover || water.hasCover else {
            patience = min(max(patience * 2, Self.secondLook), Self.longestPatience)
            return patience
        }
        patience = 0
        guard looks == before else { return Self.secondLook }
        guard picture(contents.pieces, looks, on: water, within: Self.drawingTurn) else { return Self.breather }
        glimpse = nil
        lend(contents, to: water)
        return nil
    }

    private func lend(_ contents: Contents, to water: ResonanceWaterView) {
        isLent = true
        stood = stand
        lentAt = water.take(burden, load(contents)) + Self.lateness
        place(Self.underWater, at: lentAt)
        startWatching()
        sink(after: lentAt)
    }

    /// How much later than it should the simulator shows a picture that is new to it.
    #if targetEnvironment(simulator)
    private static let lateness = MidgarFilmPace.appTime(0.045)
    #else
    private static let lateness = 0.0
    #endif

    private func sink(after moment: CFTimeInterval) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(MidgarFilmPace.stretched(max(moment - ResonanceTime.now, 0) + 0.05)))
            guard let self, isLent, lentAt == moment else { return }
            isSunk = true
            onSink?(true)
        }
    }

    /// Has a picture of every piece as it looks now: the last one wherever that still holds, and else a new one. Gives up after
    /// so many seconds of drawing, for the next call to go on, and returns whether they are all there.
    private func picture(
        _ pieces: [WaterPiece], _ looks: [WaterLook], on water: ResonanceWaterView, changedAt moment: CFTimeInterval? = nil,
        within seconds: TimeInterval = .infinity
    ) -> Bool {
        let began = CACurrentMediaTime(), before = shown
        shown = zip(pieces, looks).compactMap { piece, look in
            if let kept = before.lazy.compactMap({ $0.kept(for: piece, look, changedAt: moment) }).first { return kept }
            guard CACurrentMediaTime() - began < seconds else { return nil }
            return Shown(piece: piece, look: look, print: piece.print(on: water), changedAt: moment)
        }
        return shown.count == pieces.count
    }

    private func load(_ contents: Contents) -> ResonanceLoad {
        ResonanceLoad(prints: shown.compactMap(\.print), hasCover: contents.hasCover, line: contents.line)
    }

    /// Has the views in front again: when something is moving them already as soon as the water can have left their place, and
    /// else once the music has let go of what shows there.
    private func comeBack(gently: Bool) {
        guard isLent || backAt > ResonanceTime.now else { return }
        let isInFront = ResonanceTime.now < lentAt
        isLent = false
        glimpse = nil
        stopWatching()
        if isSunk {
            isSunk = false
            onSink?(false)
        }
        guard let water = water(), !isInFront else {
            backAt = 0
            place(0, at: 0)
            water()?.leave(burden)
            return
        }
        let moment = gently ? water.giveBack(burden) : water.leave(burden)
        backAt = gently ? moment + water.frameLength : 0
        place(0, at: moment)
    }

    /// Puts the views under the water or in front of it at a moment of the display's clock, whatever the main thread does
    /// then. An animation that is being made just now has no part in it: they would stay where they are until its end. Both
    /// halves go to the display in one piece, or it could show the views gone before it hears that they are to stay a while.
    private func place(_ depth: CGFloat, at moment: CFTimeInterval) {
        let layer = host.layer, now = ResonanceTime.now
        let before = now < held.until ? held.depth : layer.zPosition
        held = (before, moment)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: WaterLook.holding)
        layer.zPosition = depth
        if moment > now { layer.add(Self.holding(at: before, from: layer.convertTime(CACurrentMediaTime(), from: nil), for: moment - now), forKey: WaterLook.holding) }
        CATransaction.commit()
    }

    private static func holding(at depth: CGFloat, from begin: CFTimeInterval, for seconds: TimeInterval) -> CABasicAnimation {
        let hold = CABasicAnimation(keyPath: "zPosition")
        hold.fromValue = depth
        hold.toValue = depth
        hold.beginTime = begin
        hold.duration = seconds
        hold.fillMode = .backwards
        hold.preferredFrameRateRange = MidgarFrameRate.motion.range()
        return hold
    }

    /// Looks at the views after everything that changes them, which is when Core Animation has just sent that to the display:
    /// it does so as the thread is about to sleep, in an observer two million deep in the line.
    private func startWatching() {
        guard watch == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { [weak self] observer, _ in
            guard let self else { return CFRunLoopObserverInvalidate(observer) }
            MainActor.assumeIsolated { self.glance() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        watch = observer
    }

    private func stopWatching() {
        watch.map(CFRunLoopObserverInvalidate)
        watch = nil
        nextGlance?.cancel()
        nextGlance = nil
    }

    /// The thread goes to sleep dozens of times a second while a song plays, mostly with nothing changed that can be seen, so
    /// the views are looked at ten times a second at most. A turn that is passed over has the thread wake for a look later.
    private func mayGlance() -> Bool {
        let now = ResonanceTime.now, left = glancedAt + Self.glances - now
        guard left > 0 else {
            glancedAt = now
            return true
        }
        guard nextGlance == nil else { return false }
        nextGlance = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MidgarFilmPace.stretched(left)))
            self?.nextGlance = nil
        }
        return false
    }

    private static let glances: TimeInterval = 0.1

    /// Whatever has to be done about a change is done in a turn of its own, which the display then gets as it does any other.
    /// In the background nothing is done: the picture of the app in the switcher would show what comes back twice.
    private func glance() {
        guard isLent, !hasNoticed, UIApplication.shared.applicationState != .background, mayGlance(), let water = water() else { return }
        guard !shown.allSatisfy({ WaterLook(of: $0.piece, on: water) == $0.look }) else { return }
        hasNoticed = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.hasNoticed = false
                self?.catchUp()
            }
        }
    }

    /// Makes the pictures anew that no longer hold, or has the views back when they are moving or will not lie still.
    private func catchUp() {
        guard isLent, let water = water() else { return }
        guard let contents = contents() else { return giveUp() }
        let looks = contents.pieces.map { WaterLook(of: $0, on: water) }
        let now = ResonanceTime.now
        let isRestless = zip(contents.pieces, looks).contains { piece, look in
            look.isMoving || shown.contains { $0.piece.subject === piece.subject && $0.look != look && now - ($0.changedAt ?? 0) < Self.restless }
        }
        guard !isRestless else { return giveUp() }
        _ = picture(contents.pieces, looks, on: water, changedAt: now)
        water.change(burden, to: load(contents))
    }

    /// Two changes that come as close as this are a movement.
    private static let restless = 0.06

    private func giveUp() {
        comeBack(gently: true)
        rest.stir()
    }
}

/// Waits until nothing has stirred for a moment.
final class Stillness {
    private var restsAt: CFTimeInterval = 0
    private var wait: Task<Void, Never>?
    private let settle: () -> TimeInterval?

    /// How long something has to have lain still, which outlasts the last frame of whatever moved it.
    private static let moment: TimeInterval = 0.12

    /// - Parameter settle: called once all is still. Returns in how many seconds to call it again, or nothing when it is done.
    init(settle: @escaping () -> TimeInterval?) {
        self.settle = settle
    }

    /// Says that something moves from now on, for so many seconds when that is known.
    func stir(for seconds: TimeInterval = 0) {
        restsAt = max(restsAt, ResonanceTime.now + seconds + Self.moment)
        guard wait == nil else { return }
        wait = Task { [weak self] in
            while let pause = self?.pause() { try? await Task.sleep(for: .seconds(MidgarFilmPace.stretched(pause))) }
            self?.wait = nil
        }
    }

    private func pause() -> TimeInterval? {
        let left = restsAt - ResonanceTime.now
        return left > 0 ? left : settle()
    }
}
