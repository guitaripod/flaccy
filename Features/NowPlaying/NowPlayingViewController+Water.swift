import FlaccyResonance
import MidgarCore
import UIKit

/// The water behind the player and what lies on it. While they lie still, the cover, the words, the buttons and the
/// scrubber's line are drawn in the water's own picture, where the music reaches every one of them. Their views have their
/// place back as soon as a swipe, a page, a finger or a fade moves them (``WaterPart``).
extension NowPlayingViewController {

    func followWater() {
        backdropView.onWaterChange = { [weak self] in self?.waterDidChange() }
        backdropView.onSightChange = { [weak self] in
            guard UIApplication.shared.applicationState != .background else { return }
            self?.stirWaterParts()
        }
        backdropView.onWaterEmpty = { [weak self] in self?.stirWaterParts() }
        for part in waterParts {
            part.onSink = { [weak self, weak part] isSunk in
                guard let self, let part, titleMarquee.isDescendant(of: part.host) else { return }
                titleMarquee.runsElsewhere = isSunk
            }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillReturn), name: UIApplication.willEnterForegroundNotification, object: nil
        )
    }

    private var waterParts: [WaterPart] { [coverPart, controlsPart] }

    /// Has the cover and the controls back in front of the water before something moves them by itself, which then begins
    /// after ``waterClears``. A finger has mostly had them back already when it landed.
    func clearWater() {
        waterParts.forEach { $0.makeWay() }
        stirGlass(for: waterClears)
    }

    /// In how many seconds what lies on the water is shown by its own views again, once they are on their way.
    var waterClears: TimeInterval {
        waterParts.map(\.wait).max() ?? 0
    }

    /// Does the same for a move that changes the player's size, which takes everything off the water at once, and has it begin
    /// only then.
    func clearWater(then move: @escaping () -> Void) {
        clearWater()
        let wait = waterClears
        guard wait > 0 else { return move() }
        DispatchQueue.main.asyncAfter(deadline: .now() + MidgarFilmPace.stretched(wait), execute: move)
    }

    private func waterDidChange() {
        let isOn = backdropView.water != nil
        scrimLayer.isHidden = isOn
        scrubber.isString = isOn
        artworkContainer.layer.shadowOpacity = isOn ? 0 : Self.coverShadow
        artworkContainer.motionEffects.forEach(artworkContainer.removeMotionEffect)
        if !isOn { addMotionParallax() }
        glassCapsules.forEach { $0.liesOnWater = isOn }
        stirWaterParts()
        guard isOn else { return }
        layWater()
        catchUpWithPlayback()
    }

    /// Gives every view its place back, and the water after a moment what lies still by then.
    private func stirWaterParts(for seconds: TimeInterval = 0) {
        waterParts.forEach { $0.stir(for: seconds) }
        stirGlass(for: seconds)
    }

    @objc private func appWillReturn() {
        stirWaterParts()
    }

    /// Called as the controls begin to move by themselves, for so many seconds when that is known.
    func stirControls(for seconds: TimeInterval = 0) {
        controlsPart.stir(for: seconds)
        stirGlass(for: seconds)
    }

    private func stirGlass(for seconds: TimeInterval = 0) {
        glassStands = glassInSight
        backdropView.water?.takeGlassAway()
        glassRest.stir(for: seconds)
    }

    /// A finger leaves a ring on the water where it lands, and smaller ones behind it where it is drawn through the open
    /// water around the cover.
    func stirWater(at point: CGPoint, lands: Bool) {
        if lands {
            controlsPart.hold(.finger)
            if mayMoveCover(at: point) { coverPart.hold(.finger) }
        }
        guard let water = backdropView.water else { return }
        guard lands || (centerState == .artwork && hypot(point.x - lastRing.x, point.y - lastRing.y) > Self.ringSpacing) else { return }
        lastRing = point
        water.touch(at: point, strength: lands ? 1 : 0.5)
    }

    func fingersHaveLeftWater() {
        waterParts.forEach { $0.release(.finger) }
    }

    private static let ringSpacing: CGFloat = 52

    /// Whether a finger that lands there may swipe the cover, turn the page or leave the player. What plays, where in the
    /// song and how loud changes under the cover, which goes on dancing.
    private func mayMoveCover(at point: CGPoint) -> Bool {
        ![scrubber, transportStack, volumeRowView].contains { $0.bounds.contains($0.convert(point, from: view)) }
    }

    /// A pointer lights up the button it comes to, which that has to be in front for, until the pointer has been still for so
    /// long that the system hides it.
    func followPointer(_ hover: UIHoverGestureRecognizer) {
        pointerRest?.cancel()
        pointerRest = nil
        let isHere = hover.state == .began || hover.state == .changed
        let point = hover.location(in: view)
        for part in waterParts {
            if isHere, part.host.frame.contains(point) { part.hold(.pointer) } else { part.release(.pointer) }
        }
        guard isHere else { return }
        let rest = DispatchWorkItem { [weak self] in self?.waterParts.forEach { $0.release(.pointer) } }
        pointerRest = rest
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pointerStays, execute: rest)
    }

    private static let pointerStays: TimeInterval = 3

    /// The ring the keyboard draws around what it is on lies with that.
    func followKeyboard(to focused: UIView?) {
        for part in waterParts {
            if let focused, focused.isDescendant(of: part.host) { part.hold(.keyboard) } else { part.release(.keyboard) }
        }
    }

    private var isWaterInSight: Bool {
        backdropView.water != nil && backdropView.isInSight && UIApplication.shared.applicationState != .background
    }

    func makeCoverPart() -> WaterPart {
        WaterPart(.cover, host: artworkGroup) { [weak self] in self?.backdropView.water } contents: { [weak self] in self?.coverOnWater }
    }

    private var coverOnWater: WaterPart.Contents? {
        guard isWaterInSight, pageMove == nil, notesMove == nil, !isInteractiveTrackTransitionActive, standsInFull(artworkGroup),
              artworkGroup.transform.isIdentity, artworkContainer.alpha == 1
        else { return nil }
        let hasCover = artworkView.image != nil && artworkView.contentMode == .scaleAspectFill
        guard let pieces = pieces(of: artworkGroup, without: hasCover ? [artworkContainer.superview].compactMap { $0 } : []) else { return nil }
        return WaterPart.Contents(pieces: pieces, hasCover: hasCover)
    }

    func makeControlsPart() -> WaterPart {
        WaterPart(.controls, host: bottomControls) { [weak self] in self?.backdropView.water } contents: { [weak self] in self?.controlsOnWater }
    }

    private var controlsOnWater: WaterPart.Contents? {
        guard isWaterInSight, pageMove == nil, notesMove == nil, controlsMove == nil, !scrubber.isScrubbing, standsInFull(bottomControls),
              actionRowEditor?.isEditing != true
        else { return nil }
        let times = [currentTimeLabel, remainingTimeLabel]
        let line = scrubber.duration > 0 ? Self.area(scrubber.convert(scrubber.lineFrame, to: view)) : nil
        guard let rows = pieces(of: bottomControls, without: times + (line == nil ? [] : [scrubber])) else { return nil }
        return WaterPart.Contents(pieces: rows + times.map { WaterPiece(subject: $0) }, line: line)
    }

    /// What a part is pictured in, a word or a button at a time: so none of its pictures takes long to draw, and one that has
    /// changed is all that has to be drawn again. Nothing while one of them is fading.
    private func pieces(of host: UIView, without: [UIView]) -> [WaterPiece]? {
        let parts = Self.parts(of: host).filter { isInSight($0) && !without.contains($0) }
        guard parts.allSatisfy({ standsInFull($0) }) else { return nil }
        let run = titleMarquee.run.flatMap { isInSight(titleMarquee) && titleMarquee.isDescendant(of: host) ? $0 : nil }
        let buttons = ([skipBackButton, previousButton, playPauseButton, nextButton, skipForwardButton] + glassCapsules).filter { isInSight($0) }
        let pieces = parts.filter { run == nil || $0 !== titleMarquee }.map { part in
            WaterPiece(
                subject: part, without: without.filter { $0.isDescendant(of: part) } + (run != nil && titleMarquee.isDescendant(of: part) ? [titleMarquee] : []),
                stiff: buttons.filter { $0.isDescendant(of: part) }
            )
        }
        guard let run else { return pieces }
        let slide = ResonanceSlide(began: run.began, seconds: run.seconds, distance: run.distance)
        return pieces + [WaterPiece(subject: titleMarquee.runner, window: titleMarquee, slide: slide)]
    }

    /// Takes a stack of views apart, and the stacks in it, as far as they show nothing of their own.
    private static func parts(of subject: UIView) -> [UIView] {
        let isStack = subject is UIStackView || subject is PlayerActionRowView
        guard isStack, subject.layer.backgroundColor == nil, subject.layer.borderWidth == 0, !subject.layer.masksToBounds else { return [subject] }
        return subject.subviews.flatMap(parts)
    }

    private var glassCapsules: [GlassCapsule] {
        PlayerAction.allCases.compactMap { actionRowEditor?.capsules[$0] } + [lyricsToggleCapsule, queueToggleCapsule]
            + [equalizerCapsule].compactMap { $0 }
            + (isPaneMode ? columnToggles : [])
    }

    /// The capsules whose glass the water draws, and where they stand.
    private var glassInSight: [GlassOnWater] {
        glassCapsules.filter { $0.needsLens && standsInFull($0) }.map { capsule in
            GlassOnWater(area: place(of: capsule), burden: waterParts.first { capsule.isDescendant(of: $0.host) }?.burden)
        }
    }

    struct GlassOnWater: Equatable {
        let area: ResonanceArea
        /// The part of the player it rides with, if it does.
        let burden: ResonanceBurden?
    }

    /// Lays the glass of the buttons on the water, where it stays under them when a finger has them back.
    func layGlass() {
        guard isWaterInSight, actionRowEditor?.isEditing != true else { return }
        layWater()
        glassStands = glassInSight
        backdropView.water?.lay(glass: glassStands.map { ($0.area, $0.burden) })
    }

    /// Lets the controls have their places back, and the water without their glass, when something has moved or faded them
    /// since this was last asked. Inside an animation they move as long as that does.
    func followControls() {
        guard backdropView.water != nil else { return }
        controlsPart.follow()
        if glassInSight != glassStands { stirGlass(for: UIView.inheritedAnimationDuration) }
    }

    /// Tells the water where things stand, after each layout and once all is still. Inside an animation it moves as long as
    /// that does.
    func layWater() {
        guard view.bounds.width > 0, artworkContainer.bounds.width > 0 else { return }
        var cover = area(of: artworkContainer, radius: artworkView.layer.cornerRadius)
        cover.isContinuous = artworkView.layer.cornerCurve == .continuous
        let seconds = UIView.inheritedAnimationDuration
        let size = SIMD2(Float(view.bounds.width), Float(view.bounds.height))
        if size != waterSize { stirWaterParts(for: seconds) }
        waterSize = size
        if cover != coverArea { coverPart.stir(for: seconds) }
        coverArea = cover
        backdropView.lay(
            ResonanceLayout(
                size: size,
                cover: cover,
                small: area(of: compactArtworkView, radius: compactArtworkView.layer.cornerRadius),
                words: [infoBlock, currentTimeLabel, remainingTimeLabel].map { area(of: $0) },
                page: area(of: stateContentContainer)
            ),
            over: seconds
        )
        coverPart.follow()
        followControls()
    }

    /// The place the player has come to rest at, for a centre that changed with nothing to carry it.
    func settleWaterOnPage() {
        backdropView.setPage(centerState == .artwork || isFocusLayout ? 0 : 1)
    }

    /// Where a view stands now, with whatever carries it.
    private func place(of subject: UIView) -> ResonanceArea {
        Self.area(subject.convert(subject.bounds, to: view))
    }

    private static func area(_ frame: CGRect) -> ResonanceArea {
        ResonanceArea(
            centre: SIMD2(Float(frame.midX), Float(frame.midY)), half: SIMD2(Float(frame.width / 2), Float(frame.height / 2)),
            radius: Float(frame.height / 2)
        )
    }

    /// Whether a view is there to be seen in full, with nothing on the way up to the player hiding or fading it.
    private func standsInFull(_ subject: UIView) -> Bool {
        isInSight(subject, atLeast: 1)
    }

    private func isInSight(_ subject: UIView, atLeast opacity: Float = 0.01) -> Bool {
        var current: UIView? = subject
        while let each = current, each !== view {
            guard !each.isHidden, each.layer.opacity >= opacity else { return false }
            current = each.superview
        }
        return current != nil
    }

    /// Where a view stands while nothing carries it: the transforms of a swipe, a page on its way or a paused cover are left
    /// out.
    private func area(of subject: UIView, radius: CGFloat = 0) -> ResonanceArea {
        var middle = CGPoint(x: subject.bounds.midX, y: subject.bounds.midY)
        var current: UIView = subject
        while current !== view, let parent = current.superview {
            middle = CGPoint(x: current.center.x + middle.x - current.bounds.midX, y: current.center.y + middle.y - current.bounds.midY)
            current = parent
        }
        return ResonanceArea(
            centre: SIMD2(Float(middle.x), Float(middle.y)), half: SIMD2(Float(subject.bounds.width / 2), Float(subject.bounds.height / 2)),
            radius: Float(radius)
        )
    }
}
