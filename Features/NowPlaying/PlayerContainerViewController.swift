import QuartzCore
import MidgarCore
import UIKit

protocol PlayerMorphContaining: AnyObject {
    func collapseAndPush(_ viewController: UIViewController)
    func requestCollapse()
}

private enum MorphState {
    case dock
    case dragging
    case settling
    case full
}

private enum MorphTuning {
    static let commitProgress: CGFloat = 0.18
    static let commitVelocity: CGFloat = 900
    static let springStiffness: CGFloat = 240
    static let springDamping: CGFloat = 28
    static let reduceMotionDuration: CFTimeInterval = 0.24
    static let dockCorner: CGFloat = 16
    static let fullCorner: CGFloat = 44
    static let dockHeight: CGFloat = 56
    static let dockInset: CGFloat = 12
    static let dockBottomGap: CGFloat = 4
    static let dockMaximumWidth: CGFloat = 420
    static let proxyDockCorner: CGFloat = 16
    static let proxyFullCorner: CGFloat = 20
    static let accessoryArtworkInset: CGFloat = 4
    static let accessoryArtworkCorner: CGFloat = 10
}

/// A window-level overlay whose empty regions pass touches through to the app
/// beneath it while the player is docked, and captures the whole screen once
/// the player is expanding or expanded.
private final class OverlayView: UIView {
    var capturesEverything = false
    var dockRect: CGRect = .zero

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if capturesEverything { return hit }
        return dockRect.contains(point) ? hit : nil
    }
}

/// Hosts the mini-player dock and the full Now Playing screen as two ends of a
/// single continuous morph. A normalized `t ∈ [0,1]` drives the card's frame,
/// corner radius, chrome cross-fades, and a flying artwork proxy; the same
/// interruptible, velocity-seeded spring settles either direction, with a soft
/// haptic on crossing the commit threshold and a rigid one when it locks in.
final class PlayerContainerViewController: UIViewController, PlayerMorphContaining {

    let miniPlayer = MiniPlayerView()
    private let npc = NowPlayingViewController()

    private let cardView = UIView()
    private let cardBackdrop = AmbientPaletteBackdropView()
    private let cardShadowView = UIView()
    private let proxyView = UIImageView()

    private var topConstraint: NSLayoutConstraint!
    private var bottomConstraint: NSLayoutConstraint!
    private var leadingConstraint: NSLayoutConstraint!
    private var trailingConstraint: NSLayoutConstraint!

    private var state: MorphState = .dock
    private var currentT: CGFloat = 0
    private var sessionStartTerminal: MorphState = .dock
    private var pastThreshold = false
    private var panBaseT: CGFloat = 0

    private var dockTopConstant: CGFloat = 0
    private var dockBottomConstant: CGFloat = 0
    private var dockLeadingConstant: CGFloat = MorphTuning.dockInset
    private var dockTrailingConstant: CGFloat = -MorphTuning.dockInset
    private var dockHeight: CGFloat = MorphTuning.dockHeight
    private var dockCorner: CGFloat = MorphTuning.dockCorner
    private var dockArtworkCorner: CGFloat = MorphTuning.proxyDockCorner
    private var miniPlayerHeight: NSLayoutConstraint!
    private var travelDistance: CGFloat = 1
    private var dockArtRect: CGRect = .zero
    private var fullArtRect: CGRect = .zero

    private var displayLink: CADisplayLink?
    private var spring: MorphSpring?
    private var springTarget: CGFloat = 0
    private var lastTick: CFTimeInterval = 0
    private var linearStart: CFTimeInterval = 0
    private var linearFrom: CGFloat = 0
    private var isLinearSettle = false

    private var dockVisible = false
    private(set) var isPaneMode = false
    private var isApplyingLayout = false
    private var contentVisible = false
    private var onSettleToDock: (() -> Void)?
    private var fullArtCornerRadius: CGFloat = MorphTuning.proxyFullCorner

    var onRequestPush: ((UIViewController) -> Void)?

    /// The frame of the system tab accessory that shows the mini player, in
    /// this view's space, or nil while the dock is this controller's own
    /// floating card. When set, the card is only visible during a morph.
    var externalDockFrame: (() -> CGRect?)? {
        didSet { refreshDockStyle() }
    }

    /// Whether the tab bar holds a bottom accessory at all, even before the
    /// system has given it a frame. The card must not show its own dock in that
    /// gap: the accessory is already on screen and the two would stand together.
    var externalDockPresent: (() -> Bool)?

    /// Whether that accessory is wearing its inline, scrolled-down shape.
    var externalDockIsInline: (() -> Bool)?

    /// Whether the system draws that accessory light or dark, so the copy that leaves its place keeps its colours.
    var externalDockStyle: (() -> UIUserInterfaceStyle)?

    /// Called with how much of the accessory shows: all of it at rest, less as
    /// the card leaves its place, none while the player is open.
    var onExternalDockPresence: ((CGFloat) -> Void)?

    /// How much of each edge a tab bar takes beyond this overlay's own safe
    /// area, in this view's space, so the floating dock clears it wherever the
    /// bar is: under the dock on a phone, down one side on an iPhone Duo.
    var dockObstruction: (() -> UIEdgeInsets)?
    var onMorphProgress: ((CGFloat) -> Void)?

    /// The height in this view's space above which something may rest: over the mini player, or over the tab bar while there is
    /// none.
    var restingFloor: CGFloat {
        if let accessory = externalDockFrame?(), !accessory.isEmpty { return accessory.minY }
        let bar = view.bounds.height - view.safeAreaInsets.bottom - (dockObstruction?() ?? .zero).bottom
        guard dockVisible, !isPaneMode, !usesExternalDock else { return bar }
        return bar - MorphTuning.dockBottomGap - MorphTuning.dockHeight
    }

    /// What kind of pane the card becomes beside the library: a half that
    /// ends at a fold, rounded on all four corners, or an iPad's column,
    /// rounded only on the window's own.
    var paneStyle: AdaptiveLayout.SplitStyle = .halves
    var onFocusChange: ((Bool) -> Void)?

    private var statusBarLight = false {
        didSet {
            guard statusBarLight != oldValue else { return }
            UIView.animate(withDuration: 0.2) { self.setNeedsStatusBarAppearanceUpdate() }
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        statusBarLight ? .lightContent : .default
    }

    /// Whether the system's tab accessory is on screen to hold the player. The
    /// frame is asked for every time: the accessory comes and goes as the bars
    /// move to a side edge, and the dock has to follow it.
    private var usesExternalDock: Bool {
        if let externalDockPresent { return externalDockPresent() }
        guard let frame = externalDockFrame?() else { return false }
        return !frame.isEmpty
    }

    private let thresholdGenerator = UIImpactFeedbackGenerator(style: .soft)
    private let lockInGenerator = UIImpactFeedbackGenerator(style: .soft)
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// The corner the card wears at full size. An iPad's window already clips
    /// its content to the system's own rounded shape, so the player adds none
    /// of its own there; iPhone keeps the 44-point corners of the full-screen
    /// sheet.
    private var fullCorner: CGFloat { DeviceKind.isPad ? 0 : MorphTuning.fullCorner }

    override func loadView() {
        view = OverlayView()
        view.backgroundColor = .clear
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupHierarchy()
        setupGesture()
        observeAudioPlayer()
        applyTerminalState(.dock)
        miniPlayer.isHidden = true
    }

    private func setupHierarchy() {
        cardShadowView.backgroundColor = .clear
        cardShadowView.layer.shadowColor = UIColor.black.cgColor
        cardShadowView.layer.shadowOffset = CGSize(width: 0, height: 4)
        cardShadowView.isUserInteractionEnabled = false
        view.addSubview(cardShadowView)

        cardView.clipsToBounds = true
        cardView.layer.cornerCurve = .continuous
        cardView.layer.cornerRadius = MorphTuning.dockCorner
        cardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cardView)

        cardBackdrop.alpha = 0
        cardBackdrop.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(cardBackdrop)

        npc.isMorphEmbedded = true
        npc.morphContainer = self
        npc.onPaletteChange = { [weak self] palette, animated in
            self?.cardBackdrop.apply(palette, animated: animated)
        }
        npc.onFocusRequest = { [weak self] focused in self?.onFocusChange?(focused) }
        addChild(npc)
        npc.view.translatesAutoresizingMaskIntoConstraints = false
        npc.view.alpha = 0
        npc.view.isUserInteractionEnabled = false
        npc.view.accessibilityElementsHidden = true
        cardView.addSubview(npc.view)
        npc.didMove(toParent: self)

        miniPlayer.translatesAutoresizingMaskIntoConstraints = false
        miniPlayer.onTap = { [weak self] in self?.expand() }
        cardView.addSubview(miniPlayer)

        proxyView.contentMode = .scaleAspectFill
        proxyView.clipsToBounds = true
        proxyView.layer.cornerCurve = .continuous
        proxyView.isHidden = true
        proxyView.isUserInteractionEnabled = false
        view.addSubview(proxyView)

        miniPlayerHeight = miniPlayer.heightAnchor.constraint(equalToConstant: MorphTuning.dockHeight)
        topConstraint = cardView.topAnchor.constraint(equalTo: view.topAnchor)
        bottomConstraint = cardView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        leadingConstraint = cardView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        trailingConstraint = cardView.trailingAnchor.constraint(equalTo: view.trailingAnchor)

        NSLayoutConstraint.activate([
            topConstraint, bottomConstraint, leadingConstraint, trailingConstraint,
            cardBackdrop.topAnchor.constraint(equalTo: cardView.topAnchor),
            cardBackdrop.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            cardBackdrop.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            cardBackdrop.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            miniPlayer.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            miniPlayer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            miniPlayer.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            miniPlayerHeight,
            npc.view.topAnchor.constraint(equalTo: view.topAnchor),
            npc.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            npc.view.widthAnchor.constraint(equalTo: view.widthAnchor),
            npc.view.heightAnchor.constraint(equalTo: view.heightAnchor),
        ])
    }

    private func setupGesture() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleMorphPan(_:)))
        pan.delegate = self
        pan.delaysTouchesEnded = false
        cardView.addGestureRecognizer(pan)
    }

    private func observeAudioPlayer() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(trackDidChange), name: AudioPlayer.trackDidChange, object: nil
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !isApplyingLayout else { return }
        if state == .dock || state == .full {
            recomputeGeometry()
            setProgress(currentT)
            if state == .dock { refreshCardVisibility() }
        }
        updateOverlayCapture()
    }

    func syncDock(track: Track?, isPlaying: Bool) {
        if let track {
            miniPlayer.configure(with: track, isPlaying: isPlaying)
            showDock()
        } else {
            if state != .dock { collapse() }
            hideDock()
        }
    }

    func setFocused(_ focused: Bool) {
        npc.setFocused(focused)
    }

    /// Has the player ready to be given another size, and then does so.
    func prepareForNewSize(then resize: @escaping () -> Void) {
        npc.clearWater(then: resize)
    }

    /// Turns the player into a permanent pane (the library sits beside it) or
    /// back into the dock that morphs to full screen. In the pane it is always
    /// at its full state, has no dock, no grabber and no drag-to-collapse.
    func setPaneMode(_ enabled: Bool, keepsExpanded: Bool = false) {
        guard enabled != isPaneMode else { return }
        stopDisplayLink()
        onSettleToDock = nil
        isPaneMode = enabled
        applyTerminalState(enabled || keepsExpanded ? .full : .dock)
        npc.setPaneMode(enabled, style: paneStyle)
        proxyView.isHidden = true
        npc.setArtworkHiddenForMorph(false)
        miniPlayer.setMorphArtworkHidden(false)
    }

    private func showDock() {
        guard !dockVisible else { return }
        dockVisible = true
        miniPlayer.isHidden = false
        cardShadowView.alpha = 1
        if state == .dock {
            refreshCardVisibility()
            miniPlayer.alpha = 0
            cardShadowView.alpha = 0
            UIView.animate(withDuration: 0.3) {
                self.miniPlayer.alpha = 1
                self.cardShadowView.alpha = 1
            }
        }
        updateOverlayCapture()
    }

    private func hideDock() {
        guard dockVisible else { return }
        dockVisible = false
        UIView.animate(withDuration: 0.2, animations: {
            self.miniPlayer.alpha = 0
            if self.state == .dock { self.cardShadowView.alpha = 0 }
        }, completion: { _ in
            guard !self.dockVisible else { return }
            self.miniPlayer.isHidden = true
            if self.state == .dock { self.refreshCardVisibility() }
        })
        updateOverlayCapture()
    }

    func expand() {
        guard state == .dock, !isPaneMode else { return }
        beginMorphSession(from: .dock)
        startSpring(to: 1, initialPointVelocity: 0)
    }

    func collapse() {
        guard state == .full, !isPaneMode else { return }
        beginMorphSession(from: .full)
        startSpring(to: 0, initialPointVelocity: 0)
    }

    func requestCollapse() {
        collapse()
    }

    func expandShowingQueue() {
        npc.showQueueCenterState()
        expand()
    }

    /// Opens the player and raises the Play On sheet over it once the player has settled, for a capture.
    func expandShowingPlayOn() {
        expand()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.npc.presentPlayOn()
        }
    }

    /// Opens the player with the sheet that changes its background over it, for a capture. `FLACCY_BACKDROP_SEARCH` types
    /// words of its own and `FLACCY_BACKDROP_PICK` picks what they find.
    func expandShowingBackdropPicker(_ environment: [String: String]) {
        expand()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.npc.presentBackdropPicker()
            #if DEBUG
            (self?.npc.presentedViewController as? PlayerBackdropViewController)?.debugSearch(
                environment["FLACCY_BACKDROP_SEARCH"], pick: environment["FLACCY_BACKDROP_PICK"].flatMap(Int.init)
            )
            #endif
        }
    }

    /// Opens the player and slides Behind the Song over it once the player has settled, resting on `card` when one
    /// is named, for a capture.
    func expandShowingBehindTheSong(card: BehindTheSongCard? = nil) {
        expand()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.showBehindTheSongOnceRead(card: card, triesLeft: 20)
        }
    }

    /// Slides the notes up as soon as they have read the song, which on a fresh launch can take longer than the
    /// player takes to open, trying every quarter second for a few seconds.
    private func showBehindTheSongOnceRead(card: BehindTheSongCard?, triesLeft: Int) {
        guard npc.behindTheSong.hasSong || triesLeft <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.showBehindTheSongOnceRead(card: card, triesLeft: triesLeft - 1)
            }
            return
        }
        npc.showBehindTheSong()
        guard let card else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.npc.behindTheSong.showCard(card) }
    }

    func expandShowingLyrics() {
        npc.showLyricsCenterState()
        expand()
    }

    /// Opens the player on its lyrics, or turns an open one to them.
    func showLyrics() {
        guard isPaneMode || state == .full else { return expandShowingLyrics() }
        npc.setCenterState(.lyrics)
    }

    /// Puts Now Playing out of the way of a place the person asked for: a
    /// player over the library collapses to the mini player, and an iPad's
    /// column spread over the window goes back beside the library.
    func collapseIfExpanded() {
        if isPaneMode, paneStyle == .column {
            npc.requestColumnSpread(false)
            return
        }
        guard state == .full, !isPaneMode else { return }
        collapse()
    }

    /// Shows lyrics or the queue, opening the player first when it is docked,
    /// or goes back to the artwork when that state is already showing.
    func toggleCenterState(_ target: NowPlayingViewController.CenterState) {
        guard isPaneMode || state == .full else {
            target == .queue ? expandShowingQueue() : expandShowingLyrics()
            return
        }
        npc.setCenterState(npc.centerState == target ? .artwork : target)
    }

    /// Opens or closes Now Playing over the library. An iPad's column spreads
    /// over the window or returns beside the library; halves that end at a fold
    /// spread with the lyrics, or return to their half.
    func toggleFullPlayer() {
        if isPaneMode, paneStyle == .column {
            npc.requestColumnSpread(!npc.isFocused)
        } else if isPaneMode {
            npc.setCenterState(npc.centerState == .artwork ? .lyrics : .artwork)
        } else if state == .dock {
            expand()
        } else if state == .full {
            collapse()
        }
    }

    /// What Now Playing shows in its centre: the cover, lyrics or the queue.
    var centerState: NowPlayingViewController.CenterState { npc.centerState }

    /// Whether the player has the whole window while it is a pane.
    var isSpread: Bool { npc.isFocused }

    /// Whether the full player covers the window, as a widget tap leaves it.
    var isExpanded: Bool { state == .full }

    /// Whether the player rests in its dock, neither open nor in a hand or on its way.
    var isDocked: Bool { state == .dock }

    func toggleLoveForPlayingSong() {
        npc.toggleLove()
    }

    func beginActionRowEditing() {
        npc.beginActionRowEditing()
    }

    #if DEBUG
    var debugNowPlayingController: NowPlayingViewController { npc }

    func bottomRowHitReport() -> [String] { npc.bottomRowHitReport() }

    func bottomRowHitOutcomes() -> [NowPlayingViewController.BottomRowHit] { npc.bottomRowHitOutcomes() }
    #endif

    func collapseAndPush(_ viewController: UIViewController) {
        guard state != .dock, !isPaneMode else {
            onRequestPush?(viewController)
            return
        }
        onSettleToDock = { [weak self] in self?.onRequestPush?(viewController) }
        beginMorphSession(from: .full)
        startSpring(to: 0, initialPointVelocity: 0)
    }

    /// Called when the system gives its bottom accessory a new frame: the card
    /// hides behind it at rest and takes its exact place during a morph.
    func refreshExternalDock() {
        guard !isPaneMode, state == .dock || state == .full else { return }
        recomputeGeometry()
        guard state == .dock else { return }
        setProgress(0)
        refreshCardVisibility()
    }

    private func recomputeGeometry() {
        view.layoutIfNeeded()
        miniPlayer.refreshControlsSide()
        refreshDockStyle()
        let height = view.bounds.height
        let width = view.bounds.width
        if let accessory = externalDockFrame?(), !accessory.isEmpty {
            applyExternalDockGeometry(accessory, in: CGSize(width: width, height: height))
        } else if !usesExternalDock {
            applyFloatingDockGeometry(in: CGSize(width: width, height: height))
        }
        miniPlayer.setDockCompact(usesExternalDock && (externalDockIsInline?() ?? false))
        miniPlayer.overrideUserInterfaceStyle = usesExternalDock ? externalDockStyle?() ?? .unspecified : .unspecified
        travelDistance = max(dockTopConstant, 1)
        fullArtRect = npc.artworkMorphFrame()
        fullArtCornerRadius = npc.artworkMorphCornerRadius
    }

    /// The dock wears the system accessory's bare interior only while that
    /// accessory is on screen; anywhere else it is the app's own glass card,
    /// which comes and goes as the bars move to a side edge.
    private func refreshDockStyle() {
        let style: MiniPlayerView.Style = usesExternalDock ? .accessory : .floating
        guard miniPlayer.style != style else { return }
        miniPlayer.style = style
    }

    /// The dock is the card resting where the system put the tab accessory, so
    /// the morph starts from exactly the pixels the person tapped.
    private func applyExternalDockGeometry(_ accessory: CGRect, in size: CGSize) {
        dockTopConstant = accessory.minY
        dockBottomConstant = -(size.height - accessory.maxY)
        dockLeadingConstant = accessory.minX
        dockTrailingConstant = -(size.width - accessory.maxX)
        dockHeight = accessory.height
        dockCorner = accessory.height / 2
        dockArtworkCorner = MorphTuning.accessoryArtworkCorner
        miniPlayerHeight.constant = dockHeight
        let inset = MorphTuning.accessoryArtworkInset
        let side = dockHeight - inset * 2
        let artX = miniPlayer.artworkIsOnRight ? accessory.maxX - inset - side : accessory.minX + inset
        dockArtRect = CGRect(x: artX, y: accessory.minY + inset, width: side, height: side)
    }

    private func applyFloatingDockGeometry(in size: CGSize) {
        let obstruction = dockObstruction?() ?? .zero
        let safe = view.safeAreaInsets
        let safeBottom = safe.bottom + obstruction.bottom
        dockHeight = MorphTuning.dockHeight
        dockCorner = MorphTuning.dockCorner
        dockArtworkCorner = MorphTuning.proxyDockCorner
        dockLeadingConstant = MorphTuning.dockInset + max(safe.left, obstruction.left)
        dockTrailingConstant = -(MorphTuning.dockInset + max(safe.right, obstruction.right))
        let overflow = Self.dockWidthOverflow(size: size, leading: dockLeadingConstant, trailing: dockTrailingConstant)
        if miniPlayer.controlsSide == .trailing {
            dockLeadingConstant += overflow
        } else {
            dockTrailingConstant -= overflow
        }
        miniPlayerHeight.constant = dockHeight
        dockTopConstant = size.height - safeBottom - MorphTuning.dockBottomGap - dockHeight
        dockBottomConstant = -(safeBottom + MorphTuning.dockBottomGap)
        dockArtRect = CGRect(
            x: miniPlayer.artworkIsOnRight ? size.width + dockTrailingConstant - dockHeight : dockLeadingConstant,
            y: dockTopConstant,
            width: dockHeight,
            height: dockHeight
        )
    }

    /// How much of the dock's width to give back on the far side, so it stays a
    /// card the width of a phone's wherever the window is wider than one: left
    /// to span an iPad, a Duo's inner display held upright or the outer display
    /// on its side, it stretched into a thin strip whose controls and title sat
    /// a screen apart, over the content rather than on it.
    private static func dockWidthOverflow(size: CGSize, leading: CGFloat, trailing: CGFloat) -> CGFloat {
        let width = size.width + trailing - leading
        return max(0, width - MorphTuning.dockMaximumWidth)
    }

    /// The single source of truth: maps `t` onto the card geometry, the chrome
    /// cross-fades, and the flying artwork proxy in one pass.
    private func setProgress(_ raw: CGFloat) {
        let t = min(max(raw, 0), 1)
        currentT = t

        let collapsing = sessionStartTerminal == .full
        let widthT = collapsing ? smoothstep(t, 0, 0.7) : t
        isApplyingLayout = true
        topConstraint.constant = lerp(dockTopConstant, 0, t)
        bottomConstraint.constant = lerp(dockBottomConstant, 0, t)
        leadingConstraint.constant = lerp(dockLeadingConstant, 0, widthT)
        trailingConstraint.constant = lerp(dockTrailingConstant, 0, widthT)
        view.layoutIfNeeded()
        isApplyingLayout = false

        let dockFade = smoothstep(t, 0, 0.22)
        cardBackdrop.alpha = dockFade
        let npcAlpha: CGFloat
        if collapsing {
            npcAlpha = smoothstep(t, 0.5, 0.95)
        } else if contentVisible {
            npcAlpha = 1
        } else {
            npcAlpha = smoothstep(t, 0.45, 0.95)
        }
        miniPlayer.alpha = dockVisible ? miniPlayerAlpha(at: t, collapsing: collapsing) : 0
        onExternalDockPresence?(externalDockPresence(at: t))
        npc.view.alpha = npcAlpha

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cornerRadius = lerp(dockCorner, fullCorner, t)
        cardView.layer.cornerRadius = cornerRadius
        cardView.layer.maskedCorners = isPaneMode && paneStyle == .column ? .rightCorners : .allCorners
        cardShadowView.frame = cardView.frame
        cardShadowView.layer.shadowPath = UIBezierPath(
            roundedRect: cardShadowView.bounds, cornerRadius: cornerRadius
        ).cgPath
        cardShadowView.layer.shadowOpacity = Float(lerp(0.18, 0, dockFade))
        cardShadowView.layer.shadowRadius = 12

        if reduceMotion {
            miniPlayer.setMorphArtworkHidden(false)
            npc.setArtworkHiddenForMorph(false)
        } else {
            proxyView.frame = interpolate(dockArtRect, fullArtRect, t)
            proxyView.layer.cornerRadius = lerp(dockArtworkCorner, fullArtCornerRadius, t)
            let flushCorners: CACornerMask = miniPlayer.artworkIsOnRight
                ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            proxyView.layer.maskedCorners = t < 0.03 && !usesExternalDock ? flushCorners : .allCorners
        }
        CATransaction.commit()

        onMorphProgress?(t)
        updateThresholdTick()
    }

    /// The floating dock carries its own glass, so it can ride the card most of the way. The accessory's interior is
    /// bare and its words are dark in light mode: it shows only until the card's own colour has come in behind it, and
    /// near the dock it gives way to the accessory itself.
    private func miniPlayerAlpha(at t: CGFloat, collapsing: Bool) -> CGFloat {
        guard usesExternalDock else {
            return collapsing ? 1 - smoothstep(t, 0.55, 0.85) : 1 - smoothstep(t, 0.8, 0.96)
        }
        return (1 - externalDockPresence(at: t)) * (1 - smoothstep(t, 0.08, 0.3))
    }

    /// Dissolves the accessory and its glass as the card leaves its place, and back in as the card arrives, so the glass
    /// is never missing under the controls while the spring comes to rest.
    private func externalDockPresence(at t: CGFloat) -> CGFloat {
        guard usesExternalDock, !(state == .dock && !isPaneMode) else { return 1 }
        return 1 - smoothstep(t, 0, 0.14)
    }

    private func updateThresholdTick() {
        guard state == .dragging else { return }
        let progress = sessionStartTerminal == .dock ? currentT : (1 - currentT)
        let past = progress >= MorphTuning.commitProgress
        guard past != pastThreshold else { return }
        pastThreshold = past
        thresholdGenerator.impactOccurred(intensity: past ? 1 : 0.7)
        thresholdGenerator.prepare()
    }

    private func beginMorphSession(from terminal: MorphState) {
        sessionStartTerminal = terminal
        contentVisible = terminal == .full
        pastThreshold = (terminal == .dock ? currentT : (1 - currentT)) >= MorphTuning.commitProgress
        recomputeGeometry()
        cardView.isHidden = false
        cardShadowView.isHidden = false
        cardShadowView.alpha = 1
        npc.endActionRowEditing()
        thresholdGenerator.prepare()
        lockInGenerator.prepare()
        npc.setBackdropActive(true)
        if !reduceMotion {
            applyProxyArtwork()
        }
        npc.view.isUserInteractionEnabled = false
        miniPlayer.isUserInteractionEnabled = false
        view.isUserInteractionEnabled = true
        (view as? OverlayView)?.capturesEverything = true
        setProgress(currentT)
    }

    /// Re-reads the real artwork's frame so the proxy targets where the artwork
    /// actually is now, not where it was when the session began — any relayout
    /// during the flight is absorbed instead of popping at the handoff.
    private func refreshFullArtTarget(context: String) {
        let fresh = npc.artworkMorphFrame()
        let drift = max(
            abs(fresh.midX - fullArtRect.midX) + abs(fresh.midY - fullArtRect.midY),
            abs(fresh.width - fullArtRect.width)
        )
        if drift > 0.5 {
            MidgarLog.info(
                "Morph art target drift \(String(format: "%.1f", drift))pt at \(context): \(fullArtRect) -> \(fresh)",
                category: .ui
            )
        }
        fullArtRect = fresh
        fullArtCornerRadius = npc.artworkMorphCornerRadius
    }

    private func endMorphSession(at terminal: MorphState) {
        let landedFull = terminal == .full
        recomputeGeometry()
        if landedFull, !reduceMotion {
            refreshFullArtTarget(context: "handoff")
        }
        contentVisible = landedFull
        state = terminal
        setProgress(landedFull ? 1 : 0)
        refreshCardVisibility()
        statusBarLight = landedFull
        proxyView.isHidden = true
        npc.setArtworkHiddenForMorph(!landedFull)
        miniPlayer.setMorphArtworkHidden(landedFull)
        npc.view.isUserInteractionEnabled = landedFull
        npc.view.accessibilityElementsHidden = !landedFull
        miniPlayer.isUserInteractionEnabled = !landedFull
        view.accessibilityViewIsModal = landedFull
        npc.setBackdropActive(landedFull)
        npc.volume.isShown = landedFull
        updateOverlayCapture()
        if terminal != sessionStartTerminal {
            lockInGenerator.impactOccurred(intensity: 1)
        }
        UIAccessibility.post(notification: .screenChanged, argument: landedFull ? npc.view : miniPlayer)
        MidgarLog.info("Player morph settled -> \(landedFull ? "full" : "dock")", category: .ui)
        if landedFull, terminal != sessionStartTerminal {
            FlaccyLifestream.opened(.nowPlaying)
            if PlayerEffectSetting.worn == .water { FlaccyLifestream.used(.effectWater) }
        }
        if !landedFull, let settle = onSettleToDock {
            onSettleToDock = nil
            settle()
        }
    }

    private func applyTerminalState(_ terminal: MorphState) {
        state = terminal
        contentVisible = terminal == .full
        recomputeGeometry()
        setProgress(terminal == .full ? 1 : 0)
        refreshCardVisibility()
        let landedFull = terminal == .full
        statusBarLight = landedFull
        npc.view.isUserInteractionEnabled = landedFull
        npc.view.accessibilityElementsHidden = !landedFull
        miniPlayer.isUserInteractionEnabled = !landedFull
        view.accessibilityViewIsModal = landedFull
        npc.setBackdropActive(landedFull)
        npc.volume.isShown = landedFull
        updateOverlayCapture()
    }

    /// With the dock living in the tab accessory the card exists only for the
    /// length of a morph: shown the moment one begins, handed back when the
    /// player has settled at the dock. With nothing to play there is no dock
    /// either, and the card would be a shadow with nothing in it.
    private func refreshCardVisibility() {
        let resting = state == .dock && !isPaneMode && (usesExternalDock || !dockVisible)
        cardView.isHidden = resting
        cardShadowView.isHidden = resting
        onExternalDockPresence?(externalDockPresence(at: currentT))
    }

    private func updateOverlayCapture() {
        guard let overlay = view as? OverlayView else { return }
        overlay.capturesEverything = state != .dock && !isPaneMode
        overlay.dockRect = ((dockVisible || isPaneMode) && !cardView.isHidden) ? cardView.frame : .zero
    }

    @objc private func handleMorphPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view).y
        let velocity = gesture.velocity(in: view).y
        switch gesture.state {
        case .began:
            let origin: MorphState
            if state == .settling {
                stopDisplayLink()
                origin = springTarget >= 0.5 ? .dock : .full
            } else {
                origin = currentT <= 0.5 ? .dock : .full
            }
            onSettleToDock = nil
            beginMorphSession(from: origin)
            state = .dragging
            panBaseT = currentT
        case .changed:
            setProgress(panBaseT - translation / travelDistance)
        case .ended, .cancelled, .failed:
            settle(velocity: velocity)
        default:
            break
        }
    }

    private func settle(velocity: CGFloat) {
        let expanding = sessionStartTerminal == .dock
        let progress = expanding ? currentT : (1 - currentT)
        let velocityTowardOpposite = expanding ? -velocity : velocity
        let commit: Bool
        if abs(velocity) > MorphTuning.commitVelocity {
            commit = velocityTowardOpposite > 0
        } else {
            commit = progress >= MorphTuning.commitProgress
        }
        let target: CGFloat = expanding ? (commit ? 1 : 0) : (commit ? 0 : 1)
        startSpring(to: target, initialPointVelocity: velocity)
    }

    private func startSpring(to target: CGFloat, initialPointVelocity: CGFloat) {
        if target == 1 {
            refreshFullArtTarget(context: "settle start")
            statusBarLight = true
        }
        state = .settling
        springTarget = target
        updateOverlayCapture()
        if reduceMotion {
            startLinearSettle(to: target)
            return
        }
        isLinearSettle = false
        spring = MorphSpring(
            from: currentT, to: target, velocity: travelDistance > 0 ? -initialPointVelocity / travelDistance : 0,
            stiffness: MorphTuning.springStiffness, damping: MorphTuning.springDamping
        )
        lastTick = CACurrentMediaTime()
        startDisplayLink(#selector(springTick(_:)))
    }

    private func startLinearSettle(to target: CGFloat) {
        isLinearSettle = true
        linearStart = CACurrentMediaTime()
        linearFrom = currentT
        springTarget = target
        startDisplayLink(#selector(linearTick))
    }

    /// Moves the card to where the spring will be when this frame reaches the screen.
    @objc private func springTick(_ link: CADisplayLink) {
        guard var moving = spring else { return }
        moving.advance(by: MidgarFilmPace.appTime(link.targetTimestamp - lastTick))
        lastTick = link.targetTimestamp
        spring = moving
        guard !moving.isSettled else {
            finishSettle(at: moving.target)
            return
        }
        setProgress(moving.position)
    }

    @objc private func linearTick() {
        let progress = min(MidgarFilmPace.appTime(CACurrentMediaTime() - linearStart) / MorphTuning.reduceMotionDuration, 1)
        setProgress(lerp(linearFrom, springTarget, CGFloat(progress)))
        if progress >= 1 { finishSettle(at: springTarget) }
    }

    private func finishSettle(at target: CGFloat) {
        stopDisplayLink()
        endMorphSession(at: target >= 0.5 ? .full : .dock)
    }

    /// Runs `selector` on every refresh the display has.
    private func startDisplayLink(_ selector: Selector) {
        stopDisplayLink()
        let link = CADisplayLink(target: self, selector: selector)
        link.preferredFrameRateRange = MidgarFrameRate.motion.range(on: view)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func trackDidChange() {
        guard state == .dragging || state == .settling, !reduceMotion else { return }
        applyProxyArtwork()
    }

    /// Points the flying proxy at the current artwork and hides the real
    /// artwork views only when there is a real image to fly, so a placeholder
    /// glyph stays visible for the whole morph instead of blanking out.
    private func applyProxyArtwork() {
        let art = AudioPlayer.shared.currentTrack?.artwork ?? miniPlayer.currentArtwork
        let hasArt = art != nil
        proxyView.image = art
        proxyView.isHidden = !hasArt
        miniPlayer.setMorphArtworkHidden(hasArt)
        npc.setArtworkHiddenForMorph(hasArt)
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private func smoothstep(_ x: CGFloat, _ edge0: CGFloat, _ edge1: CGFloat) -> CGFloat {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private func interpolate(_ from: CGRect, _ to: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: lerp(from.minX, to.minX, t),
            y: lerp(from.minY, to.minY, t),
            width: lerp(from.width, to.width, t),
            height: lerp(from.height, to.height, t)
        )
    }
}

extension PlayerContainerViewController: UIGestureRecognizerDelegate {

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer is UIPanGestureRecognizer else { return true }
        let point = touch.location(in: npc.scrubber)
        return !npc.scrubber.point(inside: point, with: nil)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        guard !isPaneMode else { return false }
        switch state {
        case .dragging, .settling:
            return true
        case .dock:
            let drag = dominantDrag(of: pan)
            return abs(drag.y) > abs(drag.x) && drag.y < 0 && dockVisible
        case .full:
            let drag = dominantDrag(of: pan)
            return abs(drag.y) > abs(drag.x) && drag.y > 0
                && npc.morphCollapseAllowed(at: pan.location(in: npc.view))
        }
    }

    /// Direction from accumulated translation rather than instantaneous
    /// velocity: at recognition time velocity is often (0,0) for a slow drag,
    /// which used to refuse legitimate downward swipes and let the horizontal
    /// track-change pan steal the touch.
    private func dominantDrag(of pan: UIPanGestureRecognizer) -> CGPoint {
        let translation = pan.translation(in: view)
        if hypot(translation.x, translation.y) > 2 { return translation }
        return pan.velocity(in: view)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        other.view is UIScrollView
    }
}

extension CACornerMask {
    static let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    static let rightCorners: CACornerMask = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
}
