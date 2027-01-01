import MidgarCore
import UIKit

/// The controls under lyrics and the queue: slim by default, all of them a pull or a tap on their handle away, and out
/// of sight while timed words run and nobody touches the screen.
extension NowPlayingViewController {

    /// How long the words run untouched before the controls leave the screen to them.
    static let controlsRestDelay: TimeInterval = 4
    /// The room over the scrubber the handle stands in.
    static let controlsHandleRoom: CGFloat = 16

    func setupControlsLevels() {
        lyricsToggle.setImage(UIImage(systemName: "text.quote", withConfiguration: Self.pageToggleIcon), for: .normal)
        lyricsToggle.accessibilityLabel = String(localized: "Lyrics")
        lyricsToggle.accessibilityIdentifier = "nowplaying.page.lyrics"
        queueToggle.setImage(UIImage(systemName: "list.bullet", withConfiguration: Self.pageToggleIcon), for: .normal)
        queueToggle.accessibilityLabel = String(localized: "Queue")
        queueToggle.accessibilityIdentifier = "nowplaying.page.queue"
        for (toggle, capsule, place, state) in [
            (lyricsToggle, lyricsToggleCapsule, skipBackButton, CenterState.lyrics),
            (queueToggle, queueToggleCapsule, skipForwardButton, .queue),
        ] {
            toggle.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                setCenterState(headedState == state ? .artwork : state)
            }, for: .touchUpInside)
            capsule.alpha = 0
            transportStack.addSubview(capsule)
            NSLayoutConstraint.activate([
                capsule.widthAnchor.constraint(equalToConstant: 44),
                capsule.centerXAnchor.constraint(equalTo: place.centerXAnchor),
                capsule.centerYAnchor.constraint(equalTo: place.centerYAnchor),
            ])
        }
        setupControlsHandle()

        wakeArea.isHidden = true
        wakeArea.isAccessibilityElement = false
        view.insertSubview(wakeArea, aboveSubview: centerContainer)

        touchWatcher.onTouch = { [weak self] touching in
            if touching {
                self?.wakeControls()
            } else {
                self?.fingersHaveLeftWater()
                self?.restControlsSoon()
            }
        }
        touchWatcher.onFinger = { [weak self] point, lands in self?.stirWater(at: point, lands: lands) }
        view.addGestureRecognizer(touchWatcher)
        view.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(pointerMoved(_:))))
        controlsPan.addTarget(self, action: #selector(handleControlsPan(_:)))
        controlsPan.delegate = self
        controlsPan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(controlsPan)
        drawControls(at: 0, handle: 0)
    }

    private static let pageToggleIcon = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)

    private func setupControlsHandle() {
        let icon = UIImage(systemName: "chevron.compact.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
        controlsChevron.image = icon
        controlsChevron.tintColor = .white.withAlphaComponent(0.45)
        controlsChevron.isUserInteractionEnabled = false
        controlsChevron.translatesAutoresizingMaskIntoConstraints = false
        controlsHandle.accessibilityIdentifier = "nowplaying.controls.handle"
        controlsHandle.isAccessibilityElement = true
        controlsHandle.accessibilityTraits = .button
        controlsHandle.translatesAutoresizingMaskIntoConstraints = false
        controlsHandle.addSubview(controlsChevron)
        controlsHandle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            setControlsLevel(controlsLevel == .full ? .slim : .full)
        }, for: .touchUpInside)
        view.addSubview(controlsHandle)
        NSLayoutConstraint.activate([
            controlsHandle.centerXAnchor.constraint(equalTo: bottomControls.centerXAnchor),
            controlsHandle.bottomAnchor.constraint(equalTo: bottomControls.topAnchor, constant: 10),
            controlsHandle.widthAnchor.constraint(equalToConstant: 120),
            controlsHandle.heightAnchor.constraint(equalToConstant: 32),
            controlsChevron.centerXAnchor.constraint(equalTo: controlsHandle.centerXAnchor),
            controlsChevron.centerYAnchor.constraint(equalTo: controlsHandle.centerYAnchor),
        ])
    }

    /// The top of the controls where layout puts them, before any step out of the way.
    private var controlsTop: CGFloat {
        bottomControls.center.y - bottomControls.bounds.height / 2
    }

    /// How far down the slim controls stand: the transport just over the home indicator, or a little off the edge of a
    /// screen that has none.
    private var slimDrop: CGFloat {
        let foot = view.bounds.height - max(view.safeAreaInsets.bottom, 10)
        return max(foot - controlsTop - transportStack.frame.maxY, 0)
    }

    private var hiddenDrop: CGFloat {
        view.bounds.height - controlsTop + Self.controlsHandleRoom * 2
    }

    /// How much of the page's foot the controls cover at `place`.
    private func controlsRoom(at place: CGFloat) -> CGFloat {
        let drop = PlayerPageMotion.drop(at: place, slim: slimDrop, hidden: hiddenDrop)
        return max(view.bounds.height - controlsTop - drop + Self.controlsHandleRoom, 0)
    }

    /// Draws the controls at `place` between the levels, and fades the page out where they begin. `handle` is how much
    /// of their handle shows, none of it over the cover. Rows with glass in them fade by their layer: a view's own
    /// alpha has UIKit prepare every piece of glass in it again, which held a tap for most of two frames.
    func drawControls(at place: CGFloat, handle: CGFloat) {
        let look = PlayerPageMotion.look(at: place)
        let moved = CGAffineTransform(
            translationX: 0, y: PlayerPageMotion.drop(at: place, slim: slimDrop, hidden: hiddenDrop)
        )
        bottomControls.transform = moved
        bottomControls.layer.opacity = Float(look.controls)
        controlsHandle.transform = moved
        controlsHandle.alpha = look.controls * handle
        controlsChevron.transform = CGAffineTransform(scaleX: 1, y: min(max(place, 0), 1) * 2 - 1)
        for row in [volumeRowView, actionRowContainer] { row.layer.opacity = Float(look.rows) }
        for skip in [skipBackButton, skipForwardButton] { skip.layer.opacity = Float(look.skips) }
        for toggle in [lyricsToggleCapsule, queueToggleCapsule] { toggle.layer.opacity = Float(look.toggles) }
        compactPlayButton.layer.opacity = Float(look.headerPlay)
        compactChevron.alpha = 1 - look.headerPlay
        layPageFeet(at: place)
        followControls()
    }

    /// Tells the pages how much of their foot the controls cover, nothing where the controls stand clear of them.
    func layPageFeet(at place: CGFloat? = nil) {
        let covers = pagesTakeColumn
        let rest = covers ? controlsRoom(at: PlayerPageMotion.Level.slim.place) : 0
        let showing = covers ? controlsRoom(at: place ?? controlsLevel.place) : 0
        for page in [lyricsPage, queuePage] as [PlayerPage?] { page?.setFoot(rest: rest, showing: showing) }
    }

    /// Puts the controls where the centre state wants them: aside for Behind the Song, at their level for lyrics and
    /// the queue, and in full for everything else.
    func applyControlsPose() {
        guard !controlsStepAside else {
            applyControlsStepAside(true)
            return
        }
        if !pageHasColumn { controlsLevel = .full }
        drawControls(at: controlsLevel.place, handle: pageHasColumn ? 1 : 0)
        settleControlsTouches()
    }

    private func settleControlsTouches() {
        let hidden = pageHasColumn && controlsLevel == .hidden
        bottomControls.isUserInteractionEnabled = !hidden
        bottomControls.accessibilityElementsHidden = hidden
        wakeArea.isHidden = !hidden
        let room = controlsRoom(at: PlayerPageMotion.Level.slim.place)
        wakeArea.frame = CGRect(x: 0, y: view.bounds.height - room, width: view.bounds.width, height: room)
        controlsHandle.accessibilityLabel = controlsLevel == .full
            ? String(localized: "Fewer Controls") : String(localized: "All Controls")
    }

    /// Fits the levels again once a layout pass has moved the controls: a turned window, another text size.
    func refitControlsLevel() {
        guard pageHasColumn, pageMove == nil, controlsMove == nil else { return }
        let fit = CGRect(x: slimDrop, y: controlsTop, width: view.bounds.width, height: view.bounds.height)
        guard fit != fittedControls else { return }
        fittedControls = fit
        drawControls(at: controlsLevel.place, handle: 1)
        settleControlsTouches()
    }

    func setControlsLevel(_ level: PlayerPageMotion.Level) {
        guard pageHasColumn, pageMove == nil, level != controlsLevel else { return }
        controlsMove?.landAtOnce()
        controlsLevel = level
        settleControlsTouches()
        setupAccessibilityOrder()
        guard !UIAccessibility.isReduceMotionEnabled else {
            drawControls(at: level.place, handle: 1)
            for part in [bottomControls, controlsHandle] {
                let shown = part.alpha
                part.alpha = 0
                UIView.animate(withDuration: 0.2) { part.alpha = shown }
            }
            return
        }
        clearWater()
        UIView.animate(
            springDuration: level == .hidden ? 0.7 : 0.38, bounce: 0, initialSpringVelocity: 0, delay: waterClears,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.drawControls(at: level.place, handle: 1)
        }
    }

    /// Brings the controls back under a finger that landed while the words had the screen.
    func wakeControls() {
        cancelControlsRest()
        if controlsLevel == .hidden { setControlsLevel(.slim) }
    }

    func cancelControlsRest() {
        controlsRest?.cancel()
        controlsRest = nil
    }

    /// Lets the controls leave the screen a few seconds from now, unless something wants them by then.
    func restControlsSoon() {
        cancelControlsRest()
        guard controlsMayRest else { return }
        let rest = DispatchWorkItem { [weak self] in
            guard let self, controlsMayRest else { return }
            setControlsLevel(.hidden)
        }
        controlsRest = rest
        DispatchQueue.main.asyncAfter(deadline: .now() + MidgarFilmPace.stretched(Self.controlsRestDelay), execute: rest)
    }

    /// The controls only leave timed words that are running, on a screen nobody touches, and never someone who finds
    /// their way by what is on it.
    private var controlsMayRest: Bool {
        pageHasColumn && centerState == .lyrics && controlsLevel == .slim && lyricsPage?.showsTimedLines == true
            && AudioPlayer.shared.isPlaying && pagesAreAwake && pageMove == nil && controlsMove == nil
            && !touchWatcher.isTouching && !scrubber.isScrubbing && presentedViewController == nil
            && !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
    }

    @objc private func pointerMoved(_ hover: UIHoverGestureRecognizer) {
        followPointer(hover)
        guard hover.state == .began || hover.state == .changed else { return }
        wakeControls()
        restControlsSoon()
    }

    /// Whether a drag may pull the rest of the controls up, or push them away again, from anywhere on the controls that
    /// has no drag of its own.
    func controlsPanShouldBegin(_ pan: UIPanGestureRecognizer) -> Bool {
        guard pageHasColumn, controlsLevel != .hidden, pageMove == nil, controlsMove == nil, !scrubber.isScrubbing,
              actionRowEditor?.isEditing != true else { return false }
        let translation = pan.translation(in: view)
        let drag = hypot(translation.x, translation.y) > 2 ? translation : pan.velocity(in: view)
        guard abs(drag.y) > abs(drag.x) else { return false }
        return controlsLevel == .full ? drag.y > 0 : drag.y < 0
    }

    func controlsPanMayReceive(_ touch: UITouch) -> Bool {
        let point = touch.location(in: view)
        guard pageHasColumn else { return false }
        if controlsHandle.frame.contains(point) { return true }
        return bottomControls.frame.insetBy(dx: -28, dy: 0).contains(point)
            && !scrubber.point(inside: touch.location(in: scrubber), with: nil)
            && !volume.point(inside: touch.location(in: volume), with: nil)
    }

    /// Whether a downward drag at `point` pushes the full controls back to slim rather than putting the player away.
    func controlsTakePull(at point: CGPoint) -> Bool {
        pageHasColumn && controlsLevel == .full
            && (bottomControls.frame.contains(point) || controlsHandle.frame.contains(point))
    }

    @objc func handleControlsPan(_ pan: UIPanGestureRecognizer) {
        let down = controlsMoveGoesDown
        switch pan.state {
        case .began:
            controlsMoveGoesDown = controlsLevel == .full
            let goesDown = controlsMoveGoesDown
            guard !UIAccessibility.isReduceMotionEnabled else {
                pan.isEnabled = false
                pan.isEnabled = true
                setControlsLevel(goesDown ? .slim : .full)
                return
            }
            controlsMove = SwipeMove(distance: slimDrop, byFinger: true, duration: 0.38) { [weak self] progress in
                self?.drawControls(at: goesDown ? progress : 1 - progress, handle: 1)
            } landed: { [weak self] finished in
                self?.landControls(on: finished == goesDown ? .slim : .full)
            }
            controlsMove?.follow(goesDown ? pan.translation(in: view).y : -pan.translation(in: view).y)
        case .changed:
            controlsMove?.follow(down ? pan.translation(in: view).y : -pan.translation(in: view).y)
        case .ended:
            controlsMove?.release(velocity: down ? pan.velocity(in: view).y : -pan.velocity(in: view).y)
        case .cancelled, .failed:
            controlsMove?.release(velocity: 0)
        default:
            break
        }
    }

    private func landControls(on level: PlayerPageMotion.Level) {
        controlsMove = nil
        if level != controlsLevel { UISelectionFeedbackGenerator().selectionChanged() }
        controlsLevel = level
        applyControlsPose()
        stirControls()
        setupAccessibilityOrder()
        restControlsSoon()
    }
}
