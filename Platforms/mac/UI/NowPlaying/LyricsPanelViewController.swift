import AppKit
import MidgarCore
import FlaccyCore

/// Synced-lyrics karaoke panel: the current line renders at full alpha and
/// scale while the rest dim and shrink toward the leading edge, the scroll
/// view follows the current line with a three-second grace period after the
/// user scrolls, and clicking a line seeks. Falls back to plain text, an
/// instrumental state, or an empty state.
final class LyricsPanelViewController: NSViewController {

    /// How far ahead of the clock a line lights up. The player reports the
    /// position it has rendered, not the one you are hearing, and the emphasis
    /// still has to animate in — without a lead the line always arrives late.
    private static let lyricLead: TimeInterval = 0.22
    /// Where the active line sits in the viewport — slightly above center, the
    /// way every good lyrics view frames the line you are about to sing.
    private static let activeLineAnchor: CGFloat = 0.42
    /// 60 Hz, the rate at which the clock is asked for the line and the word being sung.
    private static let frameInterval: TimeInterval = 1.0 / 60

    private let player: AudioPlaying = AudioPlayer.shared

    /// What fades at the panel's edges: the lines, timed or not, but none of the buttons over them.
    private let words = FlippedView()
    private let edgeFade = PlayerEdgeMask()
    private var fittedFade: LyricsEdgeFade?
    private var fadeStrip = PlayerEdgeMask.topFade
    /// In the full-window player the words have a column of their own to grow with, and run on under its controls.
    private let onStage: Bool
    private(set) var textSize: CGFloat = 17
    private var footRest: CGFloat = 0
    private var footShowing: CGFloat = 0
    /// Called when the panel shows other words, or a note in their place.
    var onWordsChange: (() -> Void)?
    private let scrollView = NSScrollView()
    private let linesStack = NSStackView()
    private var plainFoot: NSLayoutConstraint?
    private var stateCentre: NSLayoutConstraint?
    private let documentView = FlippedView()
    private let plainTextView = NSTextField(wrappingLabelWithString: "")
    private let stateTitle = NSTextField(labelWithString: "")
    private let stateLabel = NSTextField(wrappingLabelWithString: "")
    private let stateIcon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let retryButton = NSButton(title: "", target: nil, action: nil)
    private let timingControls = NSStackView()
    private let timingButton = NSButton()
    private let shareButton = NSButton()
    private let meaningButton = NSButton()
    private let floatButton = NSButton()
    private var meaningPopover: NSPopover?
    private var shareableLyrics: Lyrics?
    private let timingNoteChip = NSButton()
    private var timingNoteKind: LyricsTimingNoteKind?
    private var timingNotePopover: NSPopover?
    private static let offsetStepMs = 100
    private static let offsetLimitMs = 10_000
    private static let seekLeadIn: TimeInterval = 0.15
    private static let stateWidth: CGFloat = 300
    private static let timingNoteFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    private var lineViews: [LyricRowView] = []
    private var document = LyricsDocument()
    private var lyrics: Lyrics?
    private var litLines: [Int] = []
    private var lastLyricTime: TimeInterval = 0
    private var currentLineIndex = -1
    private var loadGeneration = 0
    private var lyricsLoad: LyricsLoad?
    private var loadedTrackKey: String?
    private var lastUserScroll: Date = .distantPast
    private var isProgrammaticScroll = false
    private var isActive = true
    private var ticker: Timer?
    private var needsLineRefresh = false

    init(onStage: Bool = false) {
        self.onStage = onStage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Whether timed words are on show, which is when the player's controls may leave them the window.
    var showsTimedLines: Bool { document.hasSynced }

    /// How far down the panel the sung line stands, in the room the controls leave free where they usually are.
    var anchorLine: CGFloat { max(scrollView.contentView.bounds.height - footRest, 0) * Self.activeLineAnchor }

    private var sideInset: CGFloat { onStage ? 6 : 20 }

    override func loadView() {
        view = NSView()

        linesStack.orientation = .vertical
        linesStack.alignment = .leading
        linesStack.spacing = 14
        linesStack.edgeInsets = NSEdgeInsets(top: 24, left: sideInset, bottom: 200, right: sideInset)
        linesStack.translatesAutoresizingMaskIntoConstraints = false

        plainTextView.isSelectable = true
        plainTextView.allowsEditingTextAttributes = true
        plainTextView.translatesAutoresizingMaskIntoConstraints = false

        documentView.addSubview(linesStack)
        documentView.addSubview(plainTextView)
        let plainFoot = plainTextView.bottomAnchor.constraint(lessThanOrEqualTo: documentView.bottomAnchor, constant: -24 - footRest)
        self.plainFoot = plainFoot
        NSLayoutConstraint.activate([
            linesStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            linesStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            linesStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            linesStack.bottomAnchor.constraint(lessThanOrEqualTo: documentView.bottomAnchor),
            plainTextView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 44),
            plainTextView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: sideInset),
            plainTextView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -sideInset),
            plainFoot,
        ])

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView
        scrollView.hasVerticalScroller = !onStage
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        words.wantsLayer = true
        words.layer?.mask = edgeFade.layer
        words.translatesAutoresizingMaskIntoConstraints = false
        words.addSubview(scrollView)
        view.addSubview(words)

        stateIcon.symbolConfiguration = .init(pointSize: 28, weight: .light)
        stateIcon.contentTintColor = .flaccyTertiaryLabel
        stateTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        stateTitle.textColor = .labelColor
        stateTitle.alignment = .center
        stateTitle.lineBreakMode = .byWordWrapping
        stateTitle.maximumNumberOfLines = 3
        stateTitle.preferredMaxLayoutWidth = Self.stateWidth
        stateLabel.font = .systemFont(ofSize: 12.5)
        stateLabel.textColor = .secondaryLabelColor
        stateLabel.alignment = .center
        stateLabel.preferredMaxLayoutWidth = Self.stateWidth
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        retryButton.title = String(localized: "Try Again")
        retryButton.bezelStyle = .accessoryBarAction
        retryButton.controlSize = .large
        retryButton.isHidden = true
        retryButton.target = self
        retryButton.action = #selector(retryLoad)

        timingButton.image = NSImage(systemSymbolName: "clock", accessibilityDescription: String(localized: "Lyrics timing"))
        timingButton.imagePosition = .imageOnly
        timingButton.isBordered = false
        timingButton.contentTintColor = .flaccyTertiaryLabel
        timingButton.toolTip = String(localized: "Lyrics timing")
        timingButton.isHidden = true
        timingButton.target = self
        timingButton.action = #selector(showTimingMenu(_:))

        timingNoteChip.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        timingNoteChip.imagePosition = .imageLeading
        timingNoteChip.bezelStyle = .accessoryBarAction
        timingNoteChip.controlSize = .small
        timingNoteChip.contentTintColor = .flaccySecondaryLabel
        timingNoteChip.isHidden = true
        timingNoteChip.target = self
        timingNoteChip.action = #selector(toggleTimingNote(_:))

        shareButton.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: LyricShareCopy.sheetTitle)
        shareButton.imagePosition = .imageOnly
        shareButton.isBordered = false
        shareButton.contentTintColor = .flaccyTertiaryLabel
        shareButton.toolTip = LyricShareCopy.sheetTitle
        shareButton.isHidden = true
        shareButton.target = self
        shareButton.action = #selector(shareLyricsTapped)

        meaningButton.image = NSImage(systemSymbolName: "text.book.closed", accessibilityDescription: LyricsMeaningCopy.buttonTitle)
        meaningButton.imagePosition = .imageOnly
        meaningButton.isBordered = false
        meaningButton.contentTintColor = .flaccyTertiaryLabel
        meaningButton.toolTip = LyricsMeaningCopy.buttonTitle
        meaningButton.isHidden = true
        meaningButton.target = self
        meaningButton.action = #selector(meaningTapped(_:))

        floatButton.imagePosition = .imageOnly
        floatButton.isBordered = false
        floatButton.contentTintColor = .flaccyTertiaryLabel
        floatButton.toolTip = FloatingLyricsCopy.title
        floatButton.isHidden = true
        floatButton.target = self
        floatButton.action = #selector(floatTapped)
        refreshFloatButton()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFloatButton), name: MacFloatingLyrics.didChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(modelRegionDidChange), name: FlaccyModelRegion.didChangeNotification, object: nil
        )

        [meaningButton, shareButton, floatButton, timingNoteChip, timingButton].forEach(timingControls.addArrangedSubview)
        timingControls.orientation = .horizontal
        timingControls.alignment = .centerY
        timingControls.spacing = 6
        timingControls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(timingControls)

        let stateStack = NSStackView(views: [stateIcon, stateTitle, stateLabel, spinner, retryButton])
        stateStack.orientation = .vertical
        stateStack.spacing = 8
        stateStack.alignment = .centerX
        stateStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stateStack)
        let stateCentre = stateStack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -footRest / 2)
        self.stateCentre = stateCentre

        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: view.topAnchor),
            words.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            words.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.topAnchor.constraint(equalTo: words.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: words.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: words.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: words.bottomAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stateStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stateCentre,
            stateStack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            timingControls.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            timingControls.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
        ])
    }

    @objc private func modelRegionDidChange() {
        if !FlaccyModelRegion.modelsAvailable { meaningButton.isHidden = true }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(trackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(progressChanged), name: AudioPlayer.playbackProgressDidChange, object: nil)
        center.addObserver(self, selector: #selector(playbackStateChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        center.addObserver(
            self, selector: #selector(userScrolled),
            name: NSScrollView.willStartLiveScrollNotification, object: scrollView
        )
        center.addObserver(
            self, selector: #selector(userScrolled),
            name: NSScrollView.didLiveScrollNotification, object: scrollView
        )
        documentView.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(linesLaidOut), name: NSView.frameDidChangeNotification, object: documentView)
        loadForCurrentTrack()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        loadForCurrentTrack()
        syncDisplayLink()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        stopDisplayLink()
    }

    override func viewWillLayout() {
        super.viewWillLayout()
        fitTextSize()
    }

    /// End padding scales with the viewport so the first and last lines can
    /// reach the anchor instead of being pinned to an edge.
    override func viewDidLayout() {
        super.viewDidLayout()
        fitEdgeFade(animated: false)
        let viewport = scrollView.contentView.bounds.height
        guard viewport > 1 else { return }
        let insets = NSEdgeInsets(top: max(24, anchorLine), left: sideInset, bottom: max(24, viewport - anchorLine), right: sideInset)
        guard insets.top != linesStack.edgeInsets.top || insets.bottom != linesStack.edgeInsets.bottom || insets.left != linesStack.edgeInsets.left
        else { return }
        linesStack.edgeInsets = insets
        view.needsLayout = true
        placeCurrentLineSoon()
    }

    /// Lines that have just been set have no places until now, so the scroll that lit the first of them went nowhere.
    @objc private func linesLaidOut() {
        placeCurrentLineSoon()
    }

    /// Puts the sung line back where it belongs once a panel of another size has set its lines again.
    private func placeCurrentLineSoon() {
        DispatchQueue.main.async { [weak self] in self?.placeCurrentLine() }
    }

    private func placeCurrentLine() {
        guard let target = currentLineOffset, Date().timeIntervalSince(lastUserScroll) > 3 else { return }
        stopGlide()
        scrollTo(target)
    }

    /// `rest` is how much of the panel's foot the player's controls cover where they usually stand, which places the
    /// words; `showing` is how much they cover now, which only fades them.
    func setFoot(rest: CGFloat, showing: CGFloat, animated: Bool) {
        footShowing = showing
        if rest != footRest {
            footRest = rest
            plainFoot?.constant = -24 - rest
            stateCentre?.constant = -rest / 2
            if isViewLoaded { view.needsLayout = true }
        }
        guard isViewLoaded else { return }
        fitEdgeFade(animated: animated)
        let share: CGFloat = rest > 0 && showing <= 0 ? 0 : 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? PlayerMotion.chrome : 0
            timingControls.animator().alphaValue = share
        }
    }

    private func fitEdgeFade(animated: Bool) {
        let corner = words.convert(timingControls.bounds, from: timingControls)
        let fade = LyricsEdgeFade(size: words.bounds.size, buttons: corner.width > 0 && corner.height > 0 ? corner : nil)
        if fade != fittedFade {
            fittedFade = fade
            fadeStrip = fade.topStrip
            edgeFade.setTop(fade.mask(strip: fadeStrip))
        }
        edgeFade.fit(words.bounds.size, strip: fadeStrip, covered: footShowing, animated: animated)
    }

    /// Sings larger in a wider column of the player, and as ever in the window's inspector.
    private func fitTextSize() {
        guard onStage else { return }
        let size = PlayerStage.lyricSize(columnWidth: view.bounds.width)
        guard size != textSize, view.bounds.width > 1 else { return }
        textSize = size
        linesStack.spacing = lineSpacing
        for line in lineViews { line.setTextSize(size) }
        plainTextView.attributedStringValue = Self.untimedWords(plainTextView.stringValue, size: plainSize)
    }

    private var lineSpacing: CGFloat { onStage ? (textSize * 0.72).rounded() : 14 }
    private var plainSize: CGFloat { onStage ? min(max((textSize * 0.62).rounded(), 15), 24) : 15 }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        ticker?.invalidate()
    }

    /// Called when this panel's Now Playing column shows or hides, so a hidden
    /// lyrics column stops tracking lines every frame. Defaults to active for
    /// the always-on window inspector.
    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if active {
            loadForCurrentTrack()
            progressChanged()
        } else {
            stopDisplayLink()
        }
    }

    @objc private func trackChanged() {
        loadForCurrentTrack()
    }

    @objc private func retryLoad() {
        retryButton.isHidden = true
        loadedTrackKey = nil
        loadForCurrentTrack()
    }

    @objc private func userScrolled() {
        guard !isProgrammaticScroll else { return }
        lastUserScroll = Date()
        cancelScroll()
    }

    /// Asks the clock for the active line every frame rather than on the player's quarter-second tick, so a line change
    /// is only ever a frame late.
    @objc private func step() {
        if player.isPlaying || needsLineRefresh {
            needsLineRefresh = false
            updateLitLines(at: player.currentTime + Self.lyricLead)
        }
        if !player.isPlaying { stopDisplayLink() }
    }

    /// Lights the lines the clock is on and moves the fill inside them. The
    /// listener's timing correction is applied to the clock, not to the lines.
    private func updateLitLines(at position: TimeInterval) {
        guard let lyrics, document.hasSynced else { return }
        let time = lyrics.songTime(at: position)
        lastLyricTime = time
        let primary = document.primaryIndex(at: time) ?? -1
        let lit = document.highlighted(at: time)
        if primary != currentLineIndex || lit != litLines {
            let moved = primary != currentLineIndex
            let before = litLines
            currentLineIndex = primary
            litLines = lit
            applyLineStyles(animated: true, from: before)
            if moved { followCurrentLine() }
        }
        for index in lit where index < lineViews.count {
            lineViews[index].show(document.lines[index], time: time)
        }
    }

    @objc private func playbackStateChanged() {
        syncDisplayLink()
    }

    @objc private func progressChanged() {
        // A seek moves the clock without a frame of playback behind it.
        needsLineRefresh = true
        syncDisplayLink()
    }

    /// The link runs only while there is something to light: a hidden or paused panel costs nothing.
    private func syncDisplayLink() {
        let wanted = isActive && document.hasSynced && view.window != nil
            && (player.isPlaying || needsLineRefresh)
        if wanted {
            startDisplayLink()
        } else {
            stopDisplayLink()
        }
    }

    /// A run-loop ticker rather than a `CADisplayLink`: AppKit pauses a view's
    /// display link whenever its app isn't frontmost, and a music player spends
    /// most of its life in a window you are not clicking on — the lyrics would
    /// simply stop moving. `.common` mode keeps it running through menu tracking
    /// and live resize too.
    private func startDisplayLink() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: Self.frameInterval, target: self, selector: #selector(step), userInfo: nil, repeats: true)
        timer.tolerance = Self.frameInterval / 4
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopDisplayLink() {
        ticker?.invalidate()
        ticker = nil
    }

    private func loadForCurrentTrack() {
        guard isViewLoaded, isActive else { return }
        guard let track = player.currentTrack else {
            loadedTrackKey = nil
            showState(icon: "quote.bubble", words: LyricsStatusCopy.idle)
            return
        }
        let key = "\(track.title)\u{0}\(track.artist)"
        guard key != loadedTrackKey else { return }
        loadedTrackKey = key
        loadGeneration += 1
        let generation = loadGeneration

        document = LyricsDocument()
        lyrics = nil
        shareableLyrics = nil
        litLines = []
        currentLineIndex = -1
        clearLines()
        plainTextView.isHidden = true
        showState(icon: nil, words: nil)
        spinner.startAnimation(nil)

        let updates = LyricsService.shared.lyricsUpdates(
            track: track.title, artist: track.artist, album: track.albumTitle,
            fileURL: track.fileURL, duration: track.duration
        )
        lyricsLoad = LyricsLoad(Task { [weak self] in
            for await outcome in updates {
                guard let self, self.loadGeneration == generation else { return }
                self.spinner.stopAnimation(nil)
                self.render(outcome, song: track.title)
            }
        })
    }

    private func render(_ outcome: LyricsOutcome, song: String) {
        let found: Lyrics
        switch outcome {
        case .found(let result):
            found = result
        case .missing:
            showState(icon: "quote.bubble", words: LyricsStatusCopy.missing(song: song))
            return
        case .failed(let failure):
            showState(icon: Self.icon(for: failure), words: LyricsStatusCopy.failed(failure))
            retryButton.isHidden = false
            return
        }
        if found.document.instrumental {
            showState(icon: "music.note", words: LyricsStatusCopy.instrumental)
            return
        }
        if found.document.hasSynced {
            hideState()
            lyrics = found
            shareableLyrics = found
            shareButton.isHidden = false
            meaningButton.isHidden = !FlaccyModelRegion.modelsAvailable || MeaningPrompt.sungLines(found.document).isEmpty
            document = found.document
            timingButton.isHidden = false
            floatButton.isHidden = false
            showTimingNote(for: found.document)
            buildLineViews()
            onWordsChange?()
            progressChanged()
            return
        }
        if let plain = found.document.plain, !plain.isEmpty {
            hideState()
            plainTextView.attributedStringValue = Self.untimedWords(plain, size: plainSize)
            plainTextView.isHidden = false
            shareableLyrics = found
            shareButton.isHidden = false
            meaningButton.isHidden = !FlaccyModelRegion.modelsAvailable || MeaningPrompt.sungLines(found.document).isEmpty
            showTimingNote(for: found.document)
            scrollToTop()
            return
        }
        showState(icon: "quote.bubble", words: LyricsStatusCopy.missing(song: song))
    }

    private static func icon(for failure: LyricsFailure) -> String {
        switch failure {
        case .unreachable: return "wifi.exclamationmark"
        case .timedOut: return "hourglass"
        case .busy: return "tortoise"
        case .server, .rejected: return "exclamationmark.triangle"
        }
    }

    private func buildLineViews() {
        clearLines()
        linesStack.spacing = lineSpacing
        for (index, line) in document.lines.enumerated() {
            let lineView: LyricRowView = line.isInterlude ? InterludeLineView() : LyricLineView(line: line)
            if onStage { lineView.setTextSize(textSize) }
            lineView.onClick = { [weak self] in
                guard let self, index < self.document.lines.count else { return }
                let start = self.document.lines[index].start + (self.lyrics?.offsetSeconds ?? 0)
                let time = max(0, start - Self.seekLeadIn)
                self.player.seek(to: time)
                self.lastUserScroll = .distantPast
                MidgarLog.info("Lyrics line seek to \(time)", category: .ui)
            }
            lineView.contextMenuProvider = { [weak self] in self?.lineMenu(forLine: index) }
            linesStack.addArrangedSubview(lineView)
            lineView.widthAnchor.constraint(equalTo: linesStack.widthAnchor, constant: -2 * sideInset).isActive = true
            lineViews.append(lineView)
        }
        applyLineStyles(animated: false)
        scrollToTop()
    }

    @objc private func floatTapped() {
        MacFloatingLyrics.shared.toggle()
    }

    @objc private func refreshFloatButton() {
        let isOn = MacFloatingLyrics.shared.isOn
        floatButton.image = NSImage(systemSymbolName: isOn ? "pip.exit" : "pip.enter", accessibilityDescription: FloatingLyricsCopy.title)
    }

    @objc private func shareLyricsTapped() {
        openShare(line: nil)
    }

    @objc private func shareFromLine(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        openShare(line: index)
    }

    /// Opens the share window on the lyrics showing for the playing track,
    /// with the clip starting at `line` when one was picked.
    private func openShare(line: Int?) {
        guard let current = lyrics ?? shareableLyrics,
              let session = LyricShareSession.forCurrentTrack(lyrics: current, line: line)
        else {
            MacToast.show(LyricShareCopy.nothingToShare, style: .error, in: view.window)
            return
        }
        LyricShareWindowController.present(session, from: view.window)
    }

    /// The right-click menu of a sung line: what it means, and a clip
    /// starting from it. An instrumental stretch has none: there is nothing
    /// to sing in it.
    private func lineMenu(forLine index: Int) -> NSMenu? {
        guard MeaningPrompt.focus(document, index: index) != nil else { return nil }
        let menu = NSMenu()
        if FlaccyModelRegion.modelsAvailable {
            let explain = menu.addItem(withTitle: LyricsMeaningCopy.explainLine, action: #selector(explainLine(_:)), keyEquivalent: "")
            explain.image = NSImage(systemSymbolName: "text.book.closed", accessibilityDescription: nil)
            explain.target = self
            explain.representedObject = index
        }
        if LyricShareClip.isSelectable(index, in: document) {
            let share = menu.addItem(withTitle: LyricShareCopy.fromLine, action: #selector(shareFromLine(_:)), keyEquivalent: "")
            share.image = NSImage(systemSymbolName: "quote.bubble", accessibilityDescription: nil)
            share.target = self
            share.representedObject = index
        }
        return menu
    }

    @objc private func meaningTapped(_ sender: NSButton) {
        showMeaning(line: nil)
    }

    @objc private func explainLine(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        showMeaning(line: index)
    }

    /// Opens the Meaning popover on line `line`, beside it, or on the whole
    /// song under the corner button, for the lyrics showing. Returns the
    /// popover so a capture can find its window.
    @discardableResult
    func showMeaning(line: Int?) -> NSPopover? {
        closeMeaningPopover()
        guard FlaccyModelRegion.modelsAvailable, let current = lyrics ?? shareableLyrics, let track = player.currentTrack else { return nil }
        let anchor: NSView
        let edge: NSRectEdge
        if let line {
            guard line < lineViews.count else { return nil }
            anchor = lineViews[line]
            edge = .minX
        } else {
            anchor = meaningButton
            edge = .maxY
        }
        meaningPopover = MacLyricsMeaningViewController.show(
            song: MeaningSong(title: track.title, artist: track.artist, album: track.albumTitle),
            document: current.document, line: line, relativeTo: anchor, edge: edge)
        return meaningPopover
    }

    private func closeMeaningPopover() {
        (meaningPopover?.contentViewController as? MacLyricsMeaningViewController)?.cancel()
        meaningPopover?.close()
        meaningPopover = nil
    }

    private func clearLines() {
        lineViews.forEach { $0.removeFromSuperview() }
        lineViews = []
    }

    /// Restyles the lines whose turn came or went, and every line of a song that has just been laid out.
    private func applyLineStyles(animated: Bool, from before: [Int]? = nil) {
        let changed = before.map { Set($0).symmetricDifference(litLines) } ?? Set(lineViews.indices)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let apply = {
            for index in changed where index < self.lineViews.count {
                let lit = self.litLines.contains(index)
                self.lineViews[index].setCurrent(lit, reduceMotion: reduceMotion)
                if !lit { self.lineViews[index].clearProgress() }
            }
        }
        guard animated, !reduceMotion else {
            apply()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            context.allowsImplicitAnimation = true
            apply()
        }
    }

    /// Where the list scrolls to for the active line to stand at its place. It comes from the line's real geometry, so
    /// wrapped lines don't drift it out of step.
    private var currentLineOffset: CGFloat? {
        guard currentLineIndex >= 0, currentLineIndex < lineViews.count else { return nil }
        let line = lineViews[currentLineIndex]
        guard scrollView.contentView.bounds.height > 1 else { return nil }
        return min(max(line.convert(line.bounds, to: documentView).midY - anchorLine, 0), maxScrollOffset)
    }

    /// Glides the active line to its place. The list stands there at once and the window server draws the way, at the
    /// display's own rate and whatever the main thread is doing; a line that follows before the last has settled adds
    /// its own way to what is left of it, so a run of lines reads as one glide.
    private func followCurrentLine() {
        guard Date().timeIntervalSince(lastUserScroll) > 3, let target = currentLineOffset else { return }
        let way = scrollView.contentView.bounds.origin.y - target
        guard abs(way) > 0.5 else { return }
        scrollTo(target)
        guard !PlayerMotion.isReduced, let layer = scrollView.contentView.layer else { return }
        PlayerMotion.settle(layer, "bounds.origin.y", from: way, to: 0)
    }

    /// Stops the glide where it is on screen, for a hand that takes the list over.
    private func cancelScroll() {
        guard let layer = scrollView.contentView.layer, layer.animationKeys()?.isEmpty == false else { return }
        let shown = layer.presentation()?.bounds.origin.y
        stopGlide()
        if let shown { scrollTo(min(max(shown, 0), maxScrollOffset)) }
    }

    private func stopGlide() {
        scrollView.contentView.layer?.removeAllAnimations()
    }

    private func scrollTo(_ offset: CGFloat) {
        isProgrammaticScroll = true
        scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        isProgrammaticScroll = false
    }

    private var maxScrollOffset: CGFloat {
        max(0, documentView.bounds.height - scrollView.contentView.bounds.height)
    }

    /// Words nobody timed, with every line set apart from the wrapped rest of the one before.
    private static func untimedWords(_ words: String, size: CGFloat) -> NSAttributedString {
        let paragraph = NSParagraphStyle.endingLinesLikeALabel()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 11
        return NSAttributedString(string: words, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ])
    }

    private func scrollToTop() {
        stopGlide()
        scrollTo(0)
    }

    /// Computes the note once for the document just applied and shows or hides
    /// the chip to match.
    private func showTimingNote(for document: LyricsDocument) {
        guard let kind = LyricsTimingNote.kind(for: document) else {
            hideTimingNote()
            return
        }
        timingNoteKind = kind
        timingNoteChip.attributedTitle = NSAttributedString(
            string: LyricsTimingNoteCopy.label(for: kind),
            attributes: [.font: Self.timingNoteFont, .foregroundColor: NSColor.secondaryLabelColor]
        )
        timingNoteChip.toolTip = LyricsTimingNoteCopy.title(for: kind)
        timingNoteChip.setAccessibilityLabel(LyricsTimingNoteCopy.label(for: kind))
        timingNoteChip.setAccessibilityHelp(LyricsTimingNoteCopy.accessibilityHint)
        timingNoteChip.isHidden = false
    }

    private func hideTimingNote() {
        timingNoteKind = nil
        timingNoteChip.isHidden = true
        timingNotePopover?.close()
    }

    @objc private func toggleTimingNote(_ sender: NSButton) {
        if let popover = timingNotePopover, popover.isShown {
            popover.close()
            return
        }
        guard let kind = timingNoteKind else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = TimingNoteViewController(kind: kind)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        timingNotePopover = popover
    }

    /// A menu under the clock button that shifts the lyrics earlier or later
    /// when they run ahead of or behind the singing.
    @objc private func showTimingMenu(_ sender: NSButton) {
        guard let lyrics else { return }
        let menu = NSMenu()
        let status = NSMenuItem(title: Self.offsetText(lyrics.offsetMs), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        let earlier = NSMenuItem(title: String(localized: "Show Lyrics Earlier"), action: #selector(nudgeEarlier), keyEquivalent: "")
        let later = NSMenuItem(title: String(localized: "Show Lyrics Later"), action: #selector(nudgeLater), keyEquivalent: "")
        let reset = NSMenuItem(title: String(localized: "Reset Timing"), action: #selector(resetTiming), keyEquivalent: "")
        for item in [earlier, later, reset] {
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func nudgeEarlier() {
        setOffset((lyrics?.offsetMs ?? 0) - Self.offsetStepMs)
    }

    @objc private func nudgeLater() {
        setOffset((lyrics?.offsetMs ?? 0) + Self.offsetStepMs)
    }

    @objc private func resetTiming() {
        setOffset(0)
    }

    private func setOffset(_ offsetMs: Int) {
        guard var lyrics, let track = player.currentTrack else { return }
        lyrics.offsetMs = min(max(offsetMs, -Self.offsetLimitMs), Self.offsetLimitMs)
        self.lyrics = lyrics
        LyricsService.shared.saveOffset(track: track.title, artist: track.artist, offsetMs: lyrics.offsetMs)
        needsLineRefresh = true
        syncDisplayLink()
    }

    /// "In sync", or how much earlier or later the lines are shown than their file says.
    private static func offsetText(_ offsetMs: Int) -> String {
        guard offsetMs != 0 else { return String(localized: "In sync") }
        let amount = Measurement(value: Double(abs(offsetMs)) / 1000, unit: UnitDuration.seconds).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
        return offsetMs > 0 ? String(localized: "Shown \(amount) later") : String(localized: "Shown \(amount) earlier")
    }

    private func showState(icon: String?, words: LyricsStatusCopy.Words?) {
        retryButton.isHidden = true
        timingButton.isHidden = true
        floatButton.isHidden = true
        shareButton.isHidden = true
        meaningButton.isHidden = true
        closeMeaningPopover()
        shareableLyrics = nil
        hideTimingNote()
        clearLines()
        document = LyricsDocument()
        lyrics = nil
        litLines = []
        stopGlide()
        stopDisplayLink()
        onWordsChange?()
        plainTextView.isHidden = true
        stateTitle.stringValue = words?.title ?? ""
        stateTitle.isHidden = words == nil
        stateLabel.stringValue = words?.body ?? ""
        stateLabel.isHidden = words == nil
        if let icon {
            stateIcon.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            stateIcon.isHidden = false
        } else {
            stateIcon.isHidden = true
        }
    }

    private func hideState() {
        defer { view.needsLayout = true }
        retryButton.isHidden = true
        stateTitle.isHidden = true
        stateLabel.isHidden = true
        stateIcon.isHidden = true
    }
}

/// The popover behind the timing note chip: what is missing from the lyrics'
/// timing and where better timing comes from.
final class TimingNoteViewController: NSViewController {

    private static let contentWidth: CGFloat = 280
    private static let padding: CGFloat = 14

    private let kind: LyricsTimingNoteKind

    init(kind: LyricsTimingNoteKind) {
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override func loadView() {
        let textWidth = Self.contentWidth - 2 * Self.padding

        let title = NSTextField(wrappingLabelWithString: LyricsTimingNoteCopy.title(for: kind))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .labelColor
        title.preferredMaxLayoutWidth = textWidth

        let body = NSTextField(wrappingLabelWithString: LyricsTimingNoteCopy.body(for: kind))
        body.font = .systemFont(ofSize: 12)
        body.textColor = .secondaryLabelColor
        body.preferredMaxLayoutWidth = textWidth

        let stack = NSStackView(views: [title, body])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: Self.padding, left: Self.padding, bottom: Self.padding, right: Self.padding)
        stack.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        view = stack
    }
}
