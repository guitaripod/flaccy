import AVFoundation
import MidgarCore
import AVKit
import Combine
import FlaccyCore
import FlaccyResonance
import UIKit

final class NowPlayingViewController: UIViewController, SonglinkShareable {

    let viewModel = NowPlayingViewModel()
    var cancellables = Set<AnyCancellable>()

    let backdropView = PlayerBackgroundView()
    lazy var coverPart = makeCoverPart()
    lazy var controlsPart = makeControlsPart()
    lazy var glassRest = Stillness { [weak self] in
        self?.layGlass()
        return nil
    }
    /// Where the cover stood when the water was last told, and the glass it has now.
    var coverArea: ResonanceArea?
    /// The size the water was last laid out for.
    var waterSize = SIMD2<Float>()
    var glassStands: [GlassOnWater] = []
    var pointerRest: DispatchWorkItem?
    /// Where a finger last left a ring on the water.
    var lastRing = CGPoint.zero
    let scrimLayer = CAGradientLayer()
    let artworkView = CoverImageView()
    let artworkContainer = UIView()
    let titleMarquee = MarqueeLabel()
    let loveButton = LoveButton(pointSize: 22)
    let moreButton = UIButton(type: .system)
    let behindTheSong = NowPlayingBehindTheSong()
    let qualityBadge = QualityBadgeView(size: .regular)
    let versionRow = NowPlayingVersionRow()
    let artistAvatarButton = UIButton(type: .custom)
    let artistButton = UIButton(type: .system)
    let dashLabel = UILabel()
    lazy var artistLimit = artistButton.widthAnchor.constraint(lessThanOrEqualToConstant: 0)
    let albumLabel = UILabel()
    let playingFromLabel = UILabel()
    let scrubber = ScrubberView()
    let currentTimeLabel = UILabel()
    let remainingTimeLabel = UILabel()
    let scrubBubble = UIView()
    let scrubBubbleLabel = UILabel()
    let skipBackButton = UIButton(type: .system)
    let previousButton = UIButton(type: .system)
    let playPauseButton = UIButton(type: .custom)
    let playPauseIconView = UIImageView()
    let nextButton = UIButton(type: .system)
    let skipForwardButton = UIButton(type: .system)
    let volume = VolumeControl(place: .player)
    let shuffleButton = UIButton(type: .system)
    let repeatButton = UIButton(type: .system)
    let airplayButton = PlayOnRouteButton()
    let sleepTimerButton = UIButton(type: .system)
    let shareButton = UIButton(type: .system)
    let lyricsButton = UIButton(type: .system)
    let queueButton = UIButton(type: .system)
    let equalizerButton = UIButton(type: .system)
    let equalizerBadge = EqualizerBadgeView()
    let songVolumeBadge = EqualizerBadgeView()
    var equalizerCapsule: GlassCapsule?

    var shuffleCapsule: GlassCapsule?
    var repeatCapsule: GlassCapsule?
    var sleepTimerCapsule: GlassCapsule?
    var lyricsCapsule: GlassCapsule?
    var queueCapsule: GlassCapsule?
    var actionRowEditor: PlayerActionRowEditor?
    let actionRowContainer = PlayerActionRowView()
    let transportStack = UIStackView()

    var isMorphEmbedded = false
    var isPaneMode = false
    var paneStyle: AdaptiveLayout.SplitStyle = .halves
    var isFocused = false
    var onFocusRequest: ((Bool) -> Void)?
    var onPaletteChange: ((ArtworkPalette, Bool) -> Void)?
    weak var morphContainer: PlayerMorphContaining?
    var morphBackdropActive = false
    let grabberControl = UIControl()
    lazy var columnToggle = makeColumnToggle()
    lazy var columnSpreadToggle = makeColumnSpreadToggle(spreads: true)
    lazy var columnReturnToggle = makeColumnSpreadToggle(spreads: false)

    enum CenterState {
        case artwork
        case lyrics
        case queue
        case notes
    }

    var centerState: CenterState = .artwork
    let notesPan = UIPanGestureRecognizer()
    var notesMove: NotesMove?
    var notesPullStart: CGFloat = 0
    let pagePan = UIPanGestureRecognizer()
    var pagePanDirection = CGVector.zero
    var pageMove: SwipeMove?
    var pageMoveEnds: (start: CenterState, goal: CenterState)?
    var pagePullStart: CGFloat = 0
    weak var pullingScroll: UIScrollView?
    var lyricsPage: LyricsViewController?
    var queuePage: QueueViewController?
    var prewarmRound = 0
    let coverFlight = CoverFlightView()
    let headerPan = UIPanGestureRecognizer()
    var headerPastCommit = false
    let controlsPan = UIPanGestureRecognizer()
    var controlsMove: SwipeMove?
    var controlsMoveGoesDown = false
    var controlsLevel = PlayerPageMotion.Level.full
    var controlsRest: DispatchWorkItem?
    var fittedControls = CGRect.zero
    let controlsHandle = UIControl()
    let controlsChevron = UIImageView()
    let lyricsToggle = UIButton(type: .system)
    let queueToggle = UIButton(type: .system)
    lazy var lyricsToggleCapsule = GlassCapsule(hosting: lyricsToggle)
    lazy var queueToggleCapsule = GlassCapsule(hosting: queueToggle)
    let wakeArea = UIControl()
    let touchWatcher = TouchWatcher()
    let compactRow = UIStackView()
    let compactChevron = UIImageView()
    let compactPlayButton = UIButton(type: .system)
    var bottomControls = UIStackView()
    let infoBlock = InfoBlockView()
    let titleRow = UIStackView()
    let badgeStrip = UIStackView()
    let wrappedBadgeLine = UIStackView()
    var volumeRowView = UIView()
    var layoutMode: AdaptiveLayout.PlayerLayout = .portrait
    var landscapeControlsSide: AdaptiveLayout.Side = .trailing
    var appliedLandscapeSplit: AdaptiveLayout.LandscapeSplit?
    var landscapeControlsWidth: NSLayoutConstraint?
    var landscapeCentreShare: NSLayoutConstraint?
    var appliedArtworkShare: CGFloat = 0
    var modeConstraints: [NSLayoutConstraint] = []
    var laptopFoldTopConstraint: NSLayoutConstraint?
    var laptopFoldBottomConstraint: NSLayoutConstraint?
    var artworkGroupTrailing: NSLayoutConstraint!
    var artworkGroupTop: NSLayoutConstraint!
    let focusLeftColumn = UILayoutGuide()
    let focusRightColumn = UILayoutGuide()
    let portraitColumn = UILayoutGuide()
    var portraitColumnFill: NSLayoutConstraint?
    var artworkPreferredWidth: NSLayoutConstraint?
    var artworkLeadingRoom: NSLayoutConstraint?
    var artworkTrailingRoom: NSLayoutConstraint?
    var portraitMediaTop: NSLayoutConstraint?
    /// The most height the cover may take in the single column, measured on
    /// every pass from the room the title block and the controls leave it.
    var portraitCoverCap: NSLayoutConstraint?
    var compactControlsApplied: Bool?
    /// How much of the gaps between the controls is left, less than all only on a phone on its side that is too short for
    /// them.
    var controlGapShare: CGFloat = 1
    let landscapeControlsRegion = UILayoutGuide()
    let laptopLyricsHost = UIView()
    let laptopQueueHost = UIView()
    var laptopLyricsChild: LyricsViewController?
    var laptopQueueChild: QueueViewController?
    var stateChildController: UIViewController?
    let centerContainer = CenterContainerView()
    let artworkGroup = UIStackView()
    let compactHeader = UIControl()
    var compactHeaderTop: NSLayoutConstraint!
    var compactHeaderTrailing: NSLayoutConstraint!
    let compactArtworkView = CoverImageView()
    let compactTitleLabel = UILabel()
    let compactArtistLabel = UILabel()
    let stateContentContainer = UIView()
    private var reportedArtworkSide: CGFloat = 0

    /// Logs the room the cover actually took the first time a layout gives it
    /// a size of its own, so a pose whose cover comes out as a thumbnail can be
    /// told which constraint ran out (the debug log only, for captures).
    func reportArtworkRoom() {
        guard artworkContainer.bounds.width > 0, artworkContainer.bounds.width != reportedArtworkSide else { return }
        reportedArtworkSide = artworkContainer.bounds.width
        MidgarLog.debug(
            "Now Playing cover \(Int(artworkContainer.bounds.width))pt in \(layoutMode), "
                + "group \(artworkGroup.frame), center \(centerContainer.frame), controls \(bottomControls.frame)",
            category: .ui
        )
    }

    var artistImageTask: Task<Void, Never>?
    var currentArtistKey: String?
    var artistPhoto: UIImage?
    var isArtistPhotoCurrent = false
    var backdropTask: Task<Void, Never>?
    var backdropSubject: BackdropSubject?
    var backdropScene: PlayerBackdropStore.Scene?

    var isSeeking = false
    var chaseTime: TimeInterval = 0
    var seekGeneration = 0
    var seekRequestGeneration = 0
    var staleScrubTicks = 0
    var staleSeekTicks = 0
    var droppedSeekRetries = 0
    #if DEBUG
    var debugScrubSeekRequests = 0
    var debugScrubSeekCompletions = 0
    var debugScrubSeekFailures = 0
    #endif
    var lastTrackKey: String?
    var lastIsPlaying: Bool?
    var lastAppliedArtwork: UIImage?
    var peekArtworkKey: String?
    var hasAppliedInitialState = false
    var hasAnimatedAppearance = false
    var breatheAnimator: UIViewPropertyAnimator?
    var artworkRestScale: CGFloat = 1

    let peekArtworkView = CoverImageView()
    var trackPanAnimator: UIViewPropertyAnimator?
    var trackPanDirection: CGFloat = 0
    var trackPanBlocked = false
    var trackPanBaseFraction: CGFloat = 0
    var trackPanCommitted = false
    var trackPanPastThreshold = false
    var isInteractiveTrackTransitionActive = false
    var deferredArtwork: UIImage??
    lazy var thresholdTickGenerator = UIImpactFeedbackGenerator(style: .light)

    enum TrackPan {
        static let exitMultiplier: CGFloat = 1.15
        static let commitDistanceRatio: CGFloat = 0.35
        static let commitVelocity: CGFloat = 600
        static let linearLimitRatio: CGFloat = 0.6
        static let rubberRangeRatio: CGFloat = 0.25
        static let blockedRangeRatio: CGFloat = 0.16
        static let exitRotation: CGFloat = 0.06
        static let exitScale: CGFloat = 0.92
        static let peekScale: CGFloat = 0.9
        static let peekStartMultiplier: CGFloat = 1.08
    }

    static let pausedArtworkScale: CGFloat = 0.86
    static let playIconConfig = UIImage.SymbolConfiguration(pointSize: 44, weight: .bold)

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        configureSheet()
        setupBackdrop()
        setupUI()
        followWater()
        setupGrabberIfEmbedded()
        setupBehindTheSong()
        setupPages()
        setupAccessibilityOrder()
        bindViewModel()
        applyState(viewModel.currentState)
        hasAppliedInitialState = true
        updateShuffleRepeatState()
        updateSleepTimerButton()
        updateQueueBadge()

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.relayoutActionRow()
            DispatchQueue.main.async { [weak self] in
                self?.placeBadgeStrip()
                self?.shareNameLine()
            }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(shuffleRepeatDidChange), name: AudioPlayer.shuffleRepeatDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(queueDidChange), name: AudioPlayer.queueDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(pauseBackdrop), name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(resumeBackdrop), name: UIApplication.willEnterForegroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(lovedTracksDidChange), name: LovedTracksService.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(tracksRevised), name: Library.tracksRevised, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(equalizerStateDidChange), name: EqualizerEngine.stateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(equalizerOutputDidChange(_:)), name: EqualizerEngine.outputDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(songVolumeDidChange), name: SongVolumeStore.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(followWindowSide), name: AudioPlayer.playbackProgressDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(playOnDidChange), name: PlayOnService.didChange, object: nil
        )
        followBackdropChoices()
    }

    /// iPadOS tells an app nothing when its window only moves, so the side the
    /// controls face is read again whenever the window comes forward.
    @objc private func sceneDidActivate() {
        view.setNeedsLayout()
    }

    /// Moves the controls column to the other side when the window was
    /// dragged against the other edge of the screen, read with each tick of
    /// playback progress while the cover sits beside the controls.
    @objc private func followWindowSide() {
        guard layoutMode == .landscape, view.window != nil,
              view.reachableControlsSide(otherwise: .trailing) != landscapeControlsSide else { return }
        view.setNeedsLayout()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        resumeBackdrop()
        prepareAppearanceAnimationIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        runAppearanceAnimationIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        actionRowEditor?.endEditing()
        backdropView.setPaused(true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayoutModeIfNeeded()
        placeSkips(for: layoutMode)
        reportArtworkRoom()
        applyMediaClearance()
        refitControlsLevel()
        placeBadgeStrip()
        applyCoverRoom()
        applyControlRoom()
        backdropView.frame = view.bounds
        scrimLayer.frame = view.bounds
        layWater()
    }

    func coverDidLayout() {
        artworkContainer.layer.shadowPath = UIBezierPath(
            roundedRect: artworkContainer.bounds, cornerRadius: 20
        ).cgPath
        layWater()
    }

    func configureSheet() {
        guard !isMorphEmbedded else { return }
        sheetPresentationController?.prefersGrabberVisible = true
        sheetPresentationController?.preferredCornerRadius = 32
    }

    func setupBackdrop() {
        backdropView.frame = view.bounds
        view.addSubview(backdropView)
        scrimLayer.colors = [
            UIColor.black.withAlphaComponent(0.35).cgColor,
            UIColor.black.withAlphaComponent(0.12).cgColor,
            UIColor.black.withAlphaComponent(0.45).cgColor,
        ]
        scrimLayer.locations = [0, 0.45, 1]
        view.layer.addSublayer(scrimLayer)
    }

    func setupUI() {
        setupArtwork()
        setupInfoBlock()
        setupScrubber()
        setupTransport()

        let infoStack = infoBlock
        infoStack.onWidthChange = { [weak self] _ in
            self?.placeBadgeStrip()
            self?.shareNameLine()
        }
        for row in [makeTitleRow(), versionRow, makeArtistAlbumRow(), playingFromLabel] { infoStack.addArrangedSubview(row) }
        infoStack.axis = .vertical
        infoStack.spacing = 4

        let sliderStack = UIStackView(arrangedSubviews: [scrubber, makeTimeRow()])
        sliderStack.axis = .vertical
        sliderStack.spacing = 0
        sliderStack.setContentCompressionResistancePriority(.init(999), for: .vertical)

        for control in [skipBackButton, previousButton, playPauseButton, nextButton, skipForwardButton] {
            transportStack.addArrangedSubview(control)
        }
        transportStack.distribution = .equalSpacing
        transportStack.alignment = .center
        transportStack.semanticContentAttribute = .playback

        let volumeRow = makeVolumeRow()
        volumeRowView = volumeRow
        let bottomStack = UIStackView(arrangedSubviews: [
            sliderStack, transportStack, volumeRow, makeActionRow(),
        ])
        bottomStack.axis = .vertical
        bottomStack.spacing = 22
        bottomStack.setCustomSpacing(28, after: transportStack)
        bottomStack.setCustomSpacing(34, after: volumeRow)
        bottomStack.translatesAutoresizingMaskIntoConstraints = false

        setupCenterContainer(infoStack: infoStack)
        view.addSubview(bottomStack)
        setupScrubBubble()

        bottomControls = bottomStack
        setupLaptopCompanions()
        activateLayoutMode(.portrait, foldTop: nil, foldBottom: nil)
    }

    func setupLaptopCompanions() {
        view.addLayoutGuide(focusLeftColumn)
        view.addLayoutGuide(focusRightColumn)
        view.addLayoutGuide(landscapeControlsRegion)
        setupPortraitColumn()
        for host in [laptopLyricsHost, laptopQueueHost] {
            host.translatesAutoresizingMaskIntoConstraints = false
            host.isHidden = true
            host.clipsToBounds = true
            view.addSubview(host)
        }
        view.bringSubviewToFront(scrubBubble)
    }

    /// The single column's width: the view's less the usual margins, never
    /// wider than reads well, centred when the window is wider than that (a
    /// big iPad with the player over the whole window).
    func setupPortraitColumn() {
        view.addLayoutGuide(portraitColumn)
        let safe = view.safeAreaLayoutGuide
        let fillsWidth = portraitColumn.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -56)
        fillsWidth.priority = .init(999)
        portraitColumnFill = fillsWidth
        NSLayoutConstraint.activate([
            portraitColumn.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            portraitColumn.topAnchor.constraint(equalTo: safe.topAnchor),
            portraitColumn.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            portraitColumn.widthAnchor.constraint(lessThanOrEqualToConstant: AdaptiveLayout.playerContentMaximumWidth),
            fillsWidth,
        ])
    }

    /// A sheet-style grabber pill hinting the drag-to-collapse gesture, with a
    /// generous tap target that collapses the player outright.
    func setupGrabberIfEmbedded() {
        guard isMorphEmbedded else { return }
        let pill = UIView()
        pill.backgroundColor = UIColor.white.withAlphaComponent(0.35)
        pill.layer.themedCornerRadius = 2.5
        pill.layer.cornerCurve = .continuous
        pill.isUserInteractionEnabled = false
        pill.translatesAutoresizingMaskIntoConstraints = false

        grabberControl.accessibilityLabel = String(localized: "Collapse player")
        grabberControl.accessibilityIdentifier = "player.collapse"
        grabberControl.accessibilityTraits = .button
        grabberControl.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.morphContainer?.requestCollapse()
        }, for: .touchUpInside)
        grabberControl.translatesAutoresizingMaskIntoConstraints = false
        grabberControl.addSubview(pill)
        view.addSubview(grabberControl)

        NSLayoutConstraint.activate([
            grabberControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            grabberControl.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grabberControl.widthAnchor.constraint(equalToConstant: 88),
            grabberControl.heightAnchor.constraint(equalToConstant: 26),
            pill.topAnchor.constraint(equalTo: grabberControl.topAnchor, constant: 6),
            pill.centerXAnchor.constraint(equalTo: grabberControl.centerXAnchor),
            pill.widthAnchor.constraint(equalToConstant: 36),
            pill.heightAnchor.constraint(equalToConstant: 5),
        ])
    }

    /// The column's own way out, at its top corner where the window keeps its
    /// toolbar buttons: it hands the width back to the library and the mini
    /// player takes over, as View > Now Playing Column does from a keyboard.
    func makeColumnToggle() -> GlassCapsule {
        let toggle = makeCornerToggle(systemImage: "sidebar.trailing", accessibilityLabel: String(localized: "Now Playing Column")) {
            PlayerColumnSetting.setShown(false)
        }
        NSLayoutConstraint.activate([
            toggle.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            toggle.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])
        return toggle
    }

    /// Spreads the column over the window beside its own hide button, or, once
    /// spread, takes it back to the column from the same corner.
    func makeColumnSpreadToggle(spreads: Bool) -> GlassCapsule {
        let toggle = makeCornerToggle(
            systemImage: spreads ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
            accessibilityLabel: spreads ? String(localized: "Expand Now Playing") : String(localized: "Back to the Column")
        ) { [weak self] in
            self?.requestColumnSpread(spreads)
        }
        let trailing = spreads
            ? toggle.trailingAnchor.constraint(equalTo: columnToggle.leadingAnchor, constant: -8)
            : toggle.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            toggle.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            trailing,
        ])
        return toggle
    }

    private func makeCornerToggle(systemImage: String, accessibilityLabel: String, action: @escaping () -> Void) -> GlassCapsule {
        let button = LiquidGlass.iconButton(systemImage: systemImage, accessibilityLabel: accessibilityLabel, action: action)
        let toggle = GlassCapsule(hosting: button, height: 36)
        toggle.widthAnchor.constraint(equalToConstant: 36).isActive = true
        toggle.isHidden = true
        view.addSubview(toggle)
        return toggle
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        followKeyboard(to: context.nextFocusedView)
    }

    override func accessibilityPerformEscape() -> Bool {
        if isPaneMode, paneStyle == .column, isFocused {
            requestColumnSpread(false)
            return true
        }
        guard isMorphEmbedded else { return false }
        morphContainer?.requestCollapse()
        return true
    }

    func setupAccessibilityOrder() {
        let centerElements: [Any]
        switch centerState {
        case .artwork:
            centerElements = [
                artworkContainer, titleMarquee, versionRow, qualityBadge, loveButton, moreButton,
                artistAvatarButton, artistButton, albumLabel, playingFromLabel,
            ]
        case .lyrics, .queue, .notes:
            let page = [stateChildController?.view].compactMap { $0 }
            centerElements = pagesNameTheSong
                ? [compactHeader] + page
                : page + [titleMarquee, versionRow, qualityBadge, loveButton, moreButton, artistAvatarButton, artistButton, albumLabel, playingFromLabel]
        }
        let trailing: [Any] = isMorphEmbedded ? [grabberControl] : []
        if controlsStepAside {
            view.accessibilityElements = [compactHeader, compactPlayButton] + centerElements.dropFirst() + trailing
            return
        }
        var elements: [Any] = centerElements
        if pageHasColumn { elements.append(controlsHandle) }
        elements += [scrubber, currentTimeLabel, remainingTimeLabel]
        if pageHasColumn, controlsLevel != .full {
            elements += [lyricsToggle, previousButton, playPauseButton, nextButton, queueToggle]
            view.accessibilityElements = elements + trailing
            return
        }
        elements += [
            skipBackButton, previousButton, playPauseButton, nextButton, skipForwardButton,
            volume, equalizerButton,
        ]
        elements += actionRowEditor?.orderedControls ?? [
            shuffleButton, repeatButton, airplayButton, sleepTimerButton,
            shareButton, lyricsButton, queueButton,
        ]
        elements += trailing
        view.accessibilityElements = elements
    }

    @objc func shuffleRepeatDidChange() {
        updateShuffleRepeatState()
    }

    @objc func pauseBackdrop() {
        actionRowEditor?.endEditing()
        backdropView.setPaused(true)
    }

    /// Stops the action row's hold-to-rearrange before the player leaves the
    /// place it was held in, so no shield of its own outlives the morph.
    func endActionRowEditing() {
        actionRowEditor?.endEditing()
    }

    @objc func resumeBackdrop() {
        catchUpWithPlayback()
        if isMorphEmbedded {
            guard morphBackdropActive, !scrubber.isScrubbing else { return }
            backdropView.setPaused(false)
            return
        }
        guard view.window != nil || !hasAnimatedAppearance || isBeingPresented else {
            return
        }
        guard !scrubber.isScrubbing else { return }
        backdropView.setPaused(false)
    }

    func showSleepTimerSheet() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let sheet = UIAlertController(title: String(localized: "Sleep Timer"), message: nil, preferredStyle: .actionSheet)
        for minutes in [15, 30, 45, 60] {
            sheet.addAction(UIAlertAction(title: String(localized: "\(minutes) minutes"), style: .default) { [weak self] _ in
                AudioPlayer.shared.setSleepTimer(minutes: minutes)
                self?.updateSleepTimerButton()
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "End of Track"), style: .default) { [weak self] _ in
            AudioPlayer.shared.setSleepTimerEndOfTrack()
            self?.updateSleepTimerButton()
        })
        if AudioPlayer.shared.sleepTimerRemaining != nil || AudioPlayer.shared.sleepAtEndOfTrack {
            sheet.addAction(UIAlertAction(title: String(localized: "Cancel Timer"), style: .destructive) { [weak self] _ in
                AudioPlayer.shared.cancelSleepTimer()
                self?.updateSleepTimerButton()
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.anchorPopover(at: sleepTimerButton, fallback: view)
        present(sheet, animated: true)
    }

    func updateSleepTimerButton() {
        let isActive = AudioPlayer.shared.sleepTimerRemaining != nil || AudioPlayer.shared.sleepAtEndOfTrack
        let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let iconName = isActive ? "moon.zzz.fill" : "moon.zzz"
        sleepTimerButton.setImage(UIImage(systemName: iconName, withConfiguration: config), for: .normal)
        sleepTimerButton.tintColor = isActive ? .white : .white.withAlphaComponent(0.7)
        sleepTimerButton.accessibilityValue = isActive ? String(localized: "Active") : String(localized: "Off")
        sleepTimerCapsule?.setActive(isActive, animated: hasAppliedInitialState)
    }

}
