#if canImport(UIKit) && !os(watchOS)
import MidgarCore
import MidgarStage
import UIKit

/// The water behind the player, and what lies on it: the cover, the words, the buttons with their glass and the scrubber's
/// line, all in one picture, so that the music reaches every part of it and the system has nothing of its own left to draw
/// over moving water. It is drawn on a thread of its own from the song's file and the song's clock; this view only passes on
/// what has changed, and holds the frames when there is nothing left to move.
///
/// What lies on the water belongs to views, which show it while anything moves them or a finger is on them.
/// ``take(_:_:)`` has the water draw a part of them while they lie still.
public final class ResonanceWaterView: UIView {
    /// Told just before the water gives its pictures back and shows nothing, for the views whose place it has.
    public var onEmpty: (() -> Void)?

    private let scene: ResonanceScene
    private var stage: MidgarStageView?
    private var emptying: Task<Void, Never>?
    private let device: MTLDevice
    private let pictures = DispatchQueue(label: "cc.midgarcorp.flaccy.resonance.pictures", qos: .userInitiated)
    private var isPlaying = false
    private var isOutOfSight = true
    private var isHolding = true
    private var isCalm = false
    private var movesUntil: CFTimeInterval = 0
    private var holding: Task<Void, Never>?
    private var cover: (image: CGImage?, colours: [SIMD3<Float>]) = (nil, [])
    private var coverEdition = 0
    /// The cover the water has, and the moment from which on it shows nothing of the one before.
    private var worn = (edition: 0, from: 0.0)
    private var coverSide = 0
    /// The moments at which views are to be back whose way there has not been handed to the display yet.
    private var returns: [ResonanceBurden: CFTimeInterval] = [:]
    private var pictureEdition = 0
    private var layoutShown: ResonanceLayout?

    /// How long the last waves take to leave the screen once the music has stopped.
    private static let afterglow = 2.4
    /// The glass of the buttons comes up in the water once they lie still, and is gone as soon as they do not.
    private static let glassComes = 0.3
    private static let glassGoes = 0.06

    /// Makes the water off the main thread, where its shaders and maps would hold up whatever moves, and hands it over on it.
    /// Nil where there is no Metal.
    public static func make() async -> ResonanceWaterView? {
        let made = await Task.detached(priority: .userInitiated) { () -> Made? in
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            let layout = ResonanceLayout(size: SIMD2(1, 1), cover: ResonanceArea(centre: .zero, half: SIMD2(1, 1)))
            do {
                return Made(device: device, scene: try ResonanceScene(device: device, layout: layout))
            } catch {
                MidgarLog.error("Water could not start: \(error)", category: .ui)
                return nil
            }
        }.value
        return made.map { ResonanceWaterView($0) }
    }

    /// What is made away from the main thread and carried over to it. Safe: whoever made it lets go of it in the same breath.
    private struct Made: @unchecked Sendable {
        let device: MTLDevice
        let scene: ResonanceScene
    }

    private init(_ made: Made) {
        device = made.device
        scene = made.scene
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .black
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// A column that is put away narrows to nothing, and takes the water with it as it is.
    override public func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        stage?.frame = bounds
    }

    /// Says what plays now, what follows and whether it sounds.
    public func play(_ score: ResonanceScore?, isPlaying: Bool) {
        scene.update { $0.score = isPlaying ? score : nil }
        guard isPlaying != self.isPlaying else { return }
        self.isPlaying = isPlaying
        scene.update { $0.grain.go(to: isPlaying ? 0 : 1, over: 1, at: ResonanceTime.now) }
        keepMoving(for: Self.afterglow)
    }

    /// Where the song is and how long it is, for the scrubber's line while the song stands still.
    public func setProgress(_ seconds: Double, of duration: Double) {
        scene.update {
            $0.progress = seconds
            $0.duration = duration
        }
        if !isPlaying { keepMoving(for: 0.05) }
    }

    /// Lays the water out for the view's size and the places of the cover and the words. What it draws of the player leaves
    /// it at once when the size has changed, since it was pictured for a screen that is being turned away. The last whole
    /// picture then stays until the views that take its place are on their way to the display.
    public func lay(_ layout: ResonanceLayout, over seconds: Double) {
        guard layout != layoutShown else { return }
        let isFirst = layoutShown == nil || layoutShown?.size != layout.size
        if isFirst, layoutShown != nil { waitForCommit() }
        layoutShown = layout
        let moment = ResonanceTime.now
        scene.update {
            let share = $0.layoutShare.value(at: moment)
            $0.oldLayout.cover = $0.oldLayout.cover.toward($0.layout.cover, share: share)
            $0.oldLayout.small = $0.oldLayout.small.toward($0.layout.small, share: share)
            $0.layout = layout
            if isFirst {
                $0.carried = [:]
                $0.loads = [:]
            }
            if isFirst || seconds <= 0 {
                $0.oldLayout = layout
                $0.layoutShare.jump(to: 1)
            } else {
                $0.layoutShare.jump(to: 0)
                $0.layoutShare.go(to: 1, over: seconds, at: moment)
            }
        }
        if coverEdition > 0, cover.image != nil, sideOfCover != coverSide { show(cover: cover.image, colours: cover.colours, over: 0) }
        keepMoving(for: seconds + 0.05)
    }

    private func waitForCommit() {
        scene.update { $0.isWaiting = true }
        Self.afterCommit { [scene] in scene.update { $0.isWaiting = false } }
    }

    /// Shows a cover, or the song's colours when it has none. `seconds` is how long the one before takes to give way.
    public func show(cover image: CGImage?, colours: [SIMD3<Float>], over seconds: Double) {
        cover = (image, colours)
        coverEdition += 1
        coverSide = sideOfCover
        let edition = coverEdition, side = coverSide
        let device = device
        let shared = image.map(Shared.init)
        pictures.async { [weak self] in
            let picture = shared.flatMap { ResonancePicture.cover($0.image, side: side, device: device) } ?? ResonancePicture.colours(colours, device: device)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.wear(picture, edition: edition, over: seconds) }
            }
        }
    }

    private func wear(_ picture: ResonancePicture?, edition: Int, over seconds: Double) {
        guard edition == coverEdition, let picture else { return }
        let moment = ResonanceTime.now
        worn = (edition, moment + seconds)
        scene.update { $0.covers.show(picture, over: seconds, at: moment) }
        keepMoving(for: seconds + 0.2)
    }

    /// The cover's width on the screen in its own pixels, so that it lies there dot for dot.
    private var sideOfCover: Int {
        let side = Int((CGFloat((layoutShown?.cover.half.x ?? 0) * 2) * screenScale).rounded())
        return side > 16 ? side : 1_200
    }

    /// Whether the water has the same cover as the view that shows it, and nothing of the one before any more.
    public var hasCover: Bool {
        cover.image != nil && worn.edition == coverEdition && ResonanceTime.now > worn.from
    }

    /// Whether a frame is on its way to the screen just now. A stage that is held takes a moment to start again, which this
    /// has it do.
    public var isFlowing: Bool {
        if scene.latestFrame > ResonanceTime.now - 0.05 { return true }
        keepMoving(for: 0.5)
        return false
    }

    /// How long before something is taken it has to be said, for the frames that are being drawn already.
    private static let notice: CFTimeInterval = 0.05

    /// Makes a picture of `subject` as it is at this moment, dot for dot with the screen, for ``take(_:_:)``.
    /// - Parameters:
    ///   - frame: what of it is pictured, in its own points.
    ///   - window: what shows of that, in this view's points, when it moves by itself under something.
    ///   - stiff: the views in it that ride on a ring in one piece.
    public func print(
        of subject: UIView, in frame: CGRect, window: CGRect? = nil, stiff: [UIView] = [], slide: ResonanceSlide? = nil
    ) -> ResonancePrint? {
        let corner = subject.convert(CGPoint.zero, to: self)
        return ResonancePrint(
            over: frame.offsetBy(dx: corner.x, dy: corner.y), window: window, scale: screenScale,
            stiff: stiff.map { $0.convert($0.bounds.insetBy(dx: -Self.brim, dy: -Self.brim), to: self) }, slide: slide, device: device
        ) { context in
            context.translateBy(x: corner.x, y: corner.y)
            subject.layer.render(in: context)
        }
    }

    /// How far something that belongs to a button may stand over its edge, as the number on the queue's does.
    private static let brim: CGFloat = 4

    /// Draws a part of the player as soon as a frame can have it. Returns the moment at which that is on the screen, for its
    /// views to leave at, by the same clock.
    public func take(_ burden: ResonanceBurden, _ load: ResonanceLoad) -> CFTimeInterval {
        returns[burden] = nil
        let moment = betweenFrames(after: ResonanceTime.now + Self.notice)
        scene.update {
            $0.loads[burden] = load
            $0.carried[burden, default: ResonanceCarried()].take(at: moment)
        }
        keepMoving(for: moment - ResonanceTime.now + 0.5)
        return moment
    }

    /// Draws something else in a part's place, which has changed while the water has it.
    public func change(_ burden: ResonanceBurden, to load: ResonanceLoad) {
        scene.update { $0.loads[burden] = load }
        if !isPlaying { keepMoving(for: 0.25) }
    }

    /// Lays a part flat, as its views show it, and ends there what ``take(_:_:)`` began. Returns the moment at which it does,
    /// for the views to be back at, by the same clock.
    public func giveBack(_ burden: ResonanceBurden) -> CFTimeInterval {
        let from = max(ResonanceTime.now + Self.onItsWay * frameLength, scene.latestFrame)
        scene.update { $0.carried[burden]?.flatten(at: from) }
        return expectViews(of: burden, at: betweenFrames(after: from + (isHolding ? 0 : ResonanceCarried.flattening) + frameLength / 2))
    }

    /// Ends what ``take(_:_:)`` began as soon as the frames that are on their way with it have been shown. Returns that
    /// moment for the views to be back at.
    @discardableResult
    public func leave(_ burden: ResonanceBurden) -> CFTimeInterval {
        expectViews(of: burden, at: betweenFrames(after: ResonanceTime.now + Self.onItsWay * frameLength))
    }

    private func expectViews(of burden: ResonanceBurden, at moment: CFTimeInterval) -> CFTimeInterval {
        returns[burden] = moment
        keepMoving(for: 0.25)
        Self.afterCommit { [weak self] in self?.letGo(burden) }
        return moment
    }

    /// Has the water let go of a part once the display knows when its views are back, which happens by itself after the turn
    /// that ``giveBack(_:)`` or ``leave(_:)`` was called in. It fades over the two frames after that moment and does not just
    /// end: the system shows its own layers a frame late at times, for seconds on end and without a word of it, and then
    /// nobody would show the part for that frame. It stays for longer when the main thread has been so busy that the views will
    /// not be there in time.
    public func letGo(_ burden: ResonanceBurden) {
        guard let moment = returns.removeValue(forKey: burden) else { return }
        let soonest = betweenFrames(after: ResonanceTime.now + Self.onItsWay * frameLength)
        scene.leave(burden, at: max(moment, soonest) + frameLength / 2, fadingFor: 2 * frameLength)
    }

    /// How many frames are on their way to the screen already when something changes.
    private static let onItsWay = 2.0

    /// The first moment after `moment` that lies half-way between two frames of the water. Views and water change places at
    /// such moments: as long as the clocks they go by are less than half a frame apart, they do so in the same frame.
    private func betweenFrames(after moment: CFTimeInterval) -> CFTimeInterval {
        let shown = scene.latestFrame
        guard shown.isFinite else { return moment }
        return shown + (((moment - shown) / frameLength - 0.5).rounded(.up) + 0.5) * frameLength
    }

    /// How long a frame of the water is on this screen.
    public var frameLength: CFTimeInterval {
        let fastest = Double(window?.screen.maximumFramesPerSecond ?? 60)
        return MidgarFilmPace.appTime(1 / (isCalm ? min(fastest, 60) : fastest))
    }

    /// Runs `work` once everything the main thread has changed in this turn has been handed to the display, which Core
    /// Animation does just before the thread goes to sleep, in an observer two million deep in the line.
    private static func afterCommit(_ work: @escaping () -> Void) {
        let moments = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, moments, false, 2_000_001) { _, _ in
            MainActor.assumeIsolated { work() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Lays buttons of glass on the water, each with the part of the player it rides with, if it does.
    public func lay(glass: [(area: ResonanceArea, of: ResonanceBurden?)]) {
        scene.update {
            $0.glass = glass
            $0.glassShown.go(to: 1, over: Self.glassComes, at: ResonanceTime.now)
        }
        keepMoving(for: Self.glassComes + 0.05)
    }

    public func takeGlassAway() {
        scene.update { $0.glassShown.go(to: 0, over: Self.glassGoes, at: ResonanceTime.now) }
        keepMoving(for: Self.glassGoes + 0.05)
    }

    /// Shows a picture deep in the water, and how much of the light it takes from the mirrored cover.
    public func show(picture: CGImage?, strength: Float, reflection: Float, over seconds: Double) {
        pictureEdition += 1
        let edition = pictureEdition
        setPicture(strength: picture == nil ? 0 : strength, reflection: reflection, over: seconds)
        guard let picture else { return }
        let longest = Int(max(bounds.width, bounds.height, 800) * 2)
        let device = device
        let shared = Shared(image: picture)
        pictures.async { [weak self] in
            let uploaded = ResonancePicture.background(shared.image, longest: longest, device: device)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, edition == self.pictureEdition, let uploaded else { return }
                    self.scene.update { $0.pictures.show(uploaded, over: seconds, at: ResonanceTime.now) }
                    self.keepMoving(for: seconds + 0.1)
                }
            }
        }
    }

    /// Follows a finger on a strength slider when `seconds` is 0.
    public func setPicture(strength: Float, reflection: Float, over seconds: Double) {
        let moment = ResonanceTime.now
        scene.update {
            $0.pictureStrength.go(to: strength, over: seconds, at: moment)
            $0.reflection.go(to: reflection, over: seconds, at: moment)
        }
        keepMoving(for: seconds + 0.1)
    }

    /// How far lyrics or the queue have taken the cover's place, from 0 to 1. The waves then come from the small cover above
    /// them, and the water darkens. It follows a finger when `seconds` is 0.
    public func setPage(_ share: Float, over seconds: Double) {
        scene.update { $0.page.go(to: share, over: seconds, at: ResonanceTime.now) }
        keepMoving(for: seconds + 0.1)
    }

    /// The size the cover is shown at against the one it was laid out at, as when it draws back while the song is paused. It
    /// gets there as a view does that springs with the same `damping`.
    public func setCoverScale(_ scale: Float, over seconds: Double, damping: Double) {
        scene.update { $0.coverScale.go(to: scale, over: seconds, at: ResonanceTime.now, .sprung(damping: damping)) }
        keepMoving(for: seconds + 0.1)
    }

    /// Says that the cover has come down on the water, which sends a ring out from under it, or has left it.
    public func setLanded(_ landed: Bool) {
        scene.update { $0.landed.go(to: landed ? 1 : 0, over: landed ? Self.landing : Self.leaving, at: ResonanceTime.now) }
        keepMoving(for: Self.landing + 0.05)
        guard landed, let cover = layoutShown?.cover else { return }
        touch(at: CGPoint(x: CGFloat(cover.centre.x), y: CGFloat(cover.centre.y)), strength: Self.splash)
    }

    private static let landing = 0.25
    private static let leaving = 0.12
    private static let splash: Float = 1.6

    /// Starts a ring on the water under a finger.
    public func touch(at point: CGPoint, strength: Float = 1) {
        scene.touch(SIMD2(Float(point.x), Float(point.y)), strength: strength)
        keepMoving(for: 1.8)
    }

    /// Lets a display that could show 120 pictures a second show 60, for a device that is hot or saves its battery.
    public func setCalm(_ calm: Bool) {
        isCalm = calm
        scene.update { $0.isCalm = calm }
    }

    /// Lowers the waves and the light on them for somebody who has asked the system to dim flashing lights.
    public func setDimmed(_ dimmed: Bool) {
        scene.update { $0.look = dimmed ? .dimmed : ResonanceLook() }
        keepMoving(for: 0.1)
    }

    /// Holds the frames while nobody can see them, and after a while gives back the memory they take, which is that of three
    /// pictures as large as the screen.
    public func setOutOfSight(_ outOfSight: Bool) {
        guard outOfSight != isOutOfSight else { return }
        isOutOfSight = outOfSight
        emptying?.cancel()
        guard outOfSight else {
            fill()
            return keepMoving(for: 0.3)
        }
        holding?.cancel()
        hold(true)
        scene.rest()
        emptying = Task { [weak self] in
            try? await Task.sleep(for: MidgarFilmPace.stretched(Self.keptOutOfSight))
            guard !Task.isCancelled else { return }
            self?.empty()
        }
    }

    /// How long the water keeps its pictures for somebody who comes right back, and for the system, which photographs the app
    /// for its switcher a moment after it has left the screen.
    private static let keptOutOfSight: Duration = .seconds(3)

    /// Only a layer that is gone gives its pictures back, so what shows the frames is made anew when it is needed.
    private func empty() {
        guard stage != nil else { return }
        onEmpty?()
        stage?.removeFromSuperview()
        stage = nil
    }

    private func fill() {
        guard stage == nil else { return }
        let scene = scene
        let stage = MidgarStageView(label: "Water", pixelFormat: ResonanceRenderer.pixelFormat) { _, _ in scene }
        (stage.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        stage.setHolding(isHolding)
        stage.frame = bounds
        addSubview(stage)
        self.stage = stage
    }

    /// Lets the frames run while music plays, or for so many seconds more when none does.
    private func keepMoving(for seconds: Double) {
        guard !isOutOfSight else { return }
        movesUntil = max(movesUntil, ResonanceTime.now + seconds)
        hold(false)
        holding?.cancel()
        guard !isPlaying else { return }
        holding = Task { [weak self] in
            while let self, !Task.isCancelled {
                let left = self.movesUntil - ResonanceTime.now
                guard left > 0 else { return self.hold(true) }
                try? await Task.sleep(for: .seconds(MidgarFilmPace.stretched(left)))
            }
        }
    }

    /// Every change makes the stage count its frames anew, so it is told only of changes.
    private func hold(_ hold: Bool) {
        guard hold != isHolding else { return }
        isHolding = hold
        stage?.setHolding(hold)
    }

    #if DEBUG
    /// How evenly the frames have come since this was last asked, for a measurement.
    public func takePacing() -> MidgarStagePacing { scene.takePacing() }

    /// The second of the song the water shows at `moment` on the display's clock, for the sound of a film of it.
    public func second(at moment: CFTimeInterval) -> Double? { scene.second(at: moment) }
    #endif

    /// How many pixels the screen has along a point.
    public var screenScale: CGFloat {
        window?.screen.scale ?? max(traitCollection.displayScale, 2)
    }

    /// Carries a picture to another thread. Safe: a `CGImage` never changes once it is made.
    private struct Shared: @unchecked Sendable {
        let image: CGImage
    }
}
#endif
