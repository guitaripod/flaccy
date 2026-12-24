import AppKit
import MidgarCore
import Combine
import FlaccyCore
import FlaccyServerEmbed

/// The one glass panel the Mac floats over the library, in two shapes.
///
/// It starts as the first-launch welcome. When a library is being built for the
/// first time it grows in place into the Debut — same panel, same glass, wider
/// and taller — and fades as soon as there is an album to browse. It never
/// becomes a window takeover: the sidebar, the toolbar and the transport stay
/// exactly where they were.
final class OnboardingPanelView: NSView {

    private enum Metrics {
        static let leastWelcomeWidth: CGFloat = 476
        static let debutWidth: CGFloat = 640
        static let debutHeight: CGFloat = 420
        static let resize: TimeInterval = 0.45
        static let crossfade: TimeInterval = 0.35
        /// What stays free between the welcome and the toolbar above it, and the player below it.
        static let clearance: CGFloat = 16
    }

    private enum Presentation {
        case welcome
        case debut
    }

    /// How much air the welcome's icon and edges take. A low window gets the tight one, so the panel stands clear of the
    /// toolbar and the player.
    private struct WelcomeShape: Equatable {
        let iconSide: CGFloat
        let top: CGFloat
        let bottom: CGFloat

        static let roomy = WelcomeShape(iconSide: 96, top: 40, bottom: 36)
        static let tight = WelcomeShape(iconSide: 64, top: 26, bottom: 22)

        var height: CGFloat { iconSide + top + bottom }
        var insets: NSEdgeInsets { NSEdgeInsets(top: top, left: 48, bottom: bottom, right: 48) }
    }

    var isPresentingDebut: Bool { presentation != .welcome }

    private let progressLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let sampleButton = GlassCapsuleButton(title: String(localized: "Download Sample Album"), symbolName: "arrow.down.circle")
    private let serverButton = NSButton(title: String(localized: "Music on another computer? Connect to Flaccy Server…"), target: nil, action: nil)
    private let trialStartsLabel = NSTextField(wrappingLabelWithString: PaywallCopy.trialStartsLine)
    private let notNowButton = NSButton(title: String(localized: "Not Now"), target: nil, action: nil)
    private var isDownloading = false
    private let isMovingLibrary = HandoffFolderPrompt.isPending

    private let scrim = NSView()
    private let host = NSView()
    private let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
    private lazy var iconSide = icon.heightAnchor.constraint(equalToConstant: welcomeShape.iconSide)
    private lazy var welcomeContent: NSStackView = Self.makeWelcomeContent(
        icon: icon, spinner: spinner, progressLabel: progressLabel, sampleButton: sampleButton, serverButton: serverButton,
        notNowButton: notNowButton, trialStartsLabel: trialStartsLabel, movingLibrary: isMovingLibrary
    )
    private let debutView = MacLibraryDebutView()
    private var hostWidth: NSLayoutConstraint!
    private var hostHeight: NSLayoutConstraint!
    private var presentation: Presentation = .welcome
    private var welcomeShape = WelcomeShape.roomy {
        didSet {
            guard welcomeShape != oldValue else { return }
            iconSide.constant = welcomeShape.iconSide
            welcomeContent.edgeInsets = welcomeShape.insets
            fitWelcome()
        }
    }

    enum Visibility {
        case show
        case hide
        case keep
    }

    /// Posted when the person closes the welcome with Not Now.
    static let didDismiss = Notification.Name("FlaccyOnboardingWelcomeDismissed")
    static let dismissedKey = "flaccy.mac.welcome.dismissed"

    /// True once the person closed the welcome; Home's first-run card still offers the same ways in.
    static var wasDismissed: Bool {
        UserDefaults.standard.bool(forKey: dismissedKey)
    }

    #if DEBUG
    /// Set by `--shot-home empty`, which captures Home's own first-run card
    /// without the welcome panel standing in front of it.
    static var isSuppressedForCapture = false
    #endif

    /// Loading is intentionally a "keep" state: the library posts its update
    /// notification while a reload is still marked in-flight, so hiding on
    /// isLoading would dismiss the panel the moment the empty first scan runs.
    /// It comes before the folder is asked about, because a folder just chosen
    /// is read next and the panel stays to become the Debut of what is in it.
    static var visibility: Visibility {
        #if DEBUG
        if isSuppressedForCapture { return .hide }
        #endif
        if MacLibrarySurfaceModel.shared.state.value.surface == .debut { return .show }
        if HandoffFolderPrompt.isPending { return .show }
        if wasDismissed || !Library.shared.allTracks.isEmpty { return .hide }
        if Library.shared.isLoading { return .keep }
        if !LibraryRoot.shared.isUsingDefaultRoot || LibraryRoot.shared.isFallbackActive { return .hide }
        return databaseHasTracks ? .hide : .show
    }

    /// Set while the panel fades out, when what is behind it already answers.
    var isLeaving = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        isLeaving ? nil : super.hitTest(point)
    }

    /// The in-memory library is empty until the first reload completes, so a
    /// returning user's launch checks the database directly instead of
    /// flashing the welcome panel over an existing library.
    private static var databaseHasTracks: Bool {
        !((try? DatabaseManager.shared.fetchAllTrackRelativePaths().isEmpty) ?? true)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        sampleButton.onClick = { [weak self] in self?.downloadSample() }
        serverButton.target = self
        serverButton.action = #selector(connectToServer)
        notNowButton.target = self
        notNowButton.action = #selector(notNow)

        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = NSColor.flaccyWindowBackground.withAlphaComponent(0.78).cgColor
        scrim.alphaValue = 0
        scrim.isHidden = true
        scrim.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrim)

        host.translatesAutoresizingMaskIntoConstraints = false
        welcomeContent.translatesAutoresizingMaskIntoConstraints = false
        debutView.translatesAutoresizingMaskIntoConstraints = false
        debutView.alphaValue = 0
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([iconSide, icon.widthAnchor.constraint(equalTo: icon.heightAnchor)])
        welcomeContent.edgeInsets = welcomeShape.insets
        welcomeContent.keepInsetsAcross()
        host.addSubview(welcomeContent)
        host.addSubview(debutView)

        hostWidth = host.widthAnchor.constraint(equalToConstant: welcomeSize.width)
        hostHeight = host.heightAnchor.constraint(equalToConstant: welcomeSize.height)

        let panel = MacLiquidGlass.surface(hosting: host, cornerRadius: 26)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)

        NSLayoutConstraint.activate([
            scrim.topAnchor.constraint(equalTo: topAnchor),
            scrim.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrim.bottomAnchor.constraint(equalTo: bottomAnchor),
            hostWidth, hostHeight,
            welcomeContent.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            welcomeContent.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            debutView.topAnchor.constraint(equalTo: host.topAnchor),
            debutView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            debutView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            debutView.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
        ])

        NotificationCenter.default.addObserver(
            self, selector: #selector(progressChanged),
            name: SampleMusicService.progressDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementChanged),
            name: PurchaseManager.stateDidChange, object: nil
        )
        refreshTrialStartsLabel()
    }

    @objc private func entitlementChanged() {
        refreshTrialStartsLabel()
    }

    override func layout() {
        let roomyHeight = welcomeSize.height - welcomeShape.height + WelcomeShape.roomy.height
        let room = safeAreaLayoutGuide.frame.height - 2 * Metrics.clearance
        if room > 0 { welcomeShape = room < roomyHeight ? .tight : .roomy }
        super.layout()
    }

    /// The welcome is as wide as its longest row and keeps its margins in every language.
    private var welcomeSize: NSSize {
        let content = welcomeContent.fittingSize
        return NSSize(width: max(content.width, Metrics.leastWelcomeWidth), height: content.height)
    }

    private func fitWelcome() {
        guard presentation == .welcome else { return }
        hostWidth.constant = welcomeSize.width
        hostHeight.constant = welcomeSize.height
    }

    /// The line only belongs while free days wait on a play, the trial's or a
    /// second look's, and the welcome panel is sized to its content, so the
    /// host follows when it comes or goes.
    private func refreshTrialStartsLabel() {
        let waitingLine = PaywallCopy.waitingLine(for: PurchaseManager.shared.state)
        let hidden = isMovingLibrary || waitingLine == nil
        if let waitingLine, trialStartsLabel.stringValue != waitingLine { trialStartsLabel.stringValue = waitingLine }
        guard trialStartsLabel.isHidden != hidden else { return }
        trialStartsLabel.isHidden = hidden
        fitWelcome()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func render(_ state: MacLibrarySurfaceModel.State) {
        guard state.surface == .debut else {
            present(.welcome)
            return
        }
        debutView.render(state)
        present(.debut)
    }

    /// Grows or shrinks the panel into `next`. One that is not on screen yet takes the shape at once.
    private func present(_ next: Presentation) {
        guard next != presentation else { return }
        presentation = next

        let incoming = next == .welcome ? welcomeContent : debutView
        let size = next == .welcome ? welcomeSize : NSSize(width: Metrics.debutWidth, height: Metrics.debutHeight)
        let isStill = superview == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        scrim.isHidden = next == .welcome && scrim.alphaValue == 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = isStill ? 0 : Metrics.resize
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            hostWidth.animator().constant = size.width
            hostHeight.animator().constant = size.height
            scrim.animator().alphaValue = next == .welcome ? 0 : 1
            layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.scrim.isHidden = self?.scrim.alphaValue == 0 }
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = isStill ? 0 : Metrics.crossfade
            for view in [welcomeContent, debutView] {
                view.animator().alphaValue = view === incoming ? 1 : 0
            }
        }
    }

    private static func makeWelcomeContent(
        icon: NSImageView,
        spinner: NSProgressIndicator,
        progressLabel: NSTextField,
        sampleButton: GlassCapsuleButton,
        serverButton: NSButton,
        notNowButton: NSButton,
        trialStartsLabel: NSTextField,
        movingLibrary: Bool
    ) -> NSStackView {
        let title = NSTextField(labelWithString: String(localized: "Welcome to Flaccy"))
        title.font = .systemFont(ofSize: 26, weight: .bold)

        let subtitle = NSTextField(wrappingLabelWithString: movingLibrary
            ? String(localized: "Choose your music folder once more. macOS asks every app for permission separately.")
            : String(localized: "Point Flaccy at your music folder and it indexes everything in place — FLAC, ALAC, MP3 and more, nothing copied or moved.")
        )
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = MacColors.secondaryLabel
        subtitle.alignment = .center
        subtitle.preferredMaxLayoutWidth = 380

        let chooseButton = GlassCapsuleButton(
            title: String(localized: "Choose Music Folder…"), symbolName: "folder", prominent: true
        )
        chooseButton.onClick = {
            NSApp.sendAction(#selector(MacAppDelegate.chooseMusicFolder(_:)), to: nil, from: nil)
        }

        let buttons = MacLiquidGlass.buttonGroup(movingLibrary ? [chooseButton] : [chooseButton, sampleButton], spacing: 12)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        progressLabel.font = .systemFont(ofSize: 12)
        progressLabel.textColor = MacColors.secondaryLabel

        let progressRow = NSStackView(views: [spinner, progressLabel])
        progressRow.orientation = .horizontal
        progressRow.spacing = 6

        let hintIcon = NSImageView(image: NSImage(
            systemSymbolName: "square.and.arrow.down.on.square", accessibilityDescription: nil
        ) ?? NSImage())
        hintIcon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        hintIcon.contentTintColor = NSColor.flaccySecondaryLabel
        let hintLabel = NSTextField(labelWithString: String(localized: "Or drop audio files and folders anywhere in this window."))
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = MacColors.secondaryLabel
        let hint = NSStackView(views: [hintIcon, hintLabel])
        hint.orientation = .horizontal
        hint.spacing = 6

        trialStartsLabel.font = .systemFont(ofSize: 11)
        trialStartsLabel.textColor = MacColors.secondaryLabel
        trialStartsLabel.alignment = .center
        trialStartsLabel.preferredMaxLayoutWidth = 380

        serverButton.bezelStyle = .accessoryBarAction
        serverButton.isBordered = false
        serverButton.font = .systemFont(ofSize: 12, weight: .medium)
        serverButton.contentTintColor = .flaccyAccent
        serverButton.setAccessibilityIdentifier("onboarding.connectServer")

        notNowButton.bezelStyle = .accessoryBarAction
        notNowButton.isBordered = false
        notNowButton.font = .systemFont(ofSize: 12)
        notNowButton.contentTintColor = NSColor.flaccySecondaryLabel
        notNowButton.setAccessibilityIdentifier("onboarding.notNow")

        let content = NSStackView(
            views: movingLibrary
                ? [icon, title, subtitle, buttons]
                : [icon, title, subtitle, buttons, progressRow, hint, serverButton, trialStartsLabel, notNowButton]
        )
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 14
        content.setCustomSpacing(6, after: title)
        content.setCustomSpacing(22, after: subtitle)
        content.setCustomSpacing(10, after: buttons)
        return content
    }

    /// Closes the welcome for good: the person looks around first, and Home's first-run card keeps the same ways in.
    @objc private func notNow() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        MidgarLog.info("Onboarding: welcome closed with Not Now", category: .ui)
        UserDefaults.standard.set(true, forKey: Self.dismissedKey)
        NotificationCenter.default.post(name: Self.didDismiss, object: nil)
    }

    /// Opens Add Flaccy Server for a person whose music lives on another computer running Flaccy Server.
    @objc private func connectToServer() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        MidgarLog.info("Onboarding: connect to Flaccy Server", category: .ui)
        window?.contentViewController?.presentAsSheet(AddFlaccyServerPanelViewController(link: nil))
    }

    private func downloadSample() {
        guard !isDownloading else { return }
        isDownloading = true
        spinner.startAnimation(nil)
        progressLabel.stringValue = String(localized: "Contacting server…")
        MidgarLog.info("Onboarding: sample album download started", category: .content)
        Task { [weak self] in
            let success = await SampleMusicService.shared.downloadSamples()
            guard let self else { return }
            self.isDownloading = false
            self.spinner.stopAnimation(nil)
            self.progressLabel.stringValue = ""
            if !success {
                let message = SampleMusicService.shared.interruption == .resumable
                    ? String(localized: "The sample album download was interrupted. Try again to pick up where it stopped.")
                    : String(localized: "Couldn't reach the sample music server. Check your connection and try again.")
                MacToast.show(message, style: .error, in: self.window)
            }
        }
    }

    @objc private func progressChanged() {
        let text = SampleMusicService.shared.progressText
        if !text.isEmpty {
            progressLabel.stringValue = text
        }
    }
}
