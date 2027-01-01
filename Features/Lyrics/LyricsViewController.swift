import FlaccyCore
import MidgarCore
import UIKit

final class LyricsViewController: UIViewController {

    /// How far ahead of the clock a line lights up. The player reports the
    /// position it has rendered, not the one you are hearing, and the emphasis
    /// still has to animate in — without a lead the line always arrives late.
    static let lyricLead: TimeInterval = 0.22
    /// Where the active line sits in the viewport — slightly above center, the
    /// way every good lyrics view frames the line you are about to sing.
    static let activeLineAnchor: CGFloat = 0.42
    /// Angular frequency of the critically damped follow spring, in rad/s.
    static let scrollResponse: CGFloat = 15
    /// Frame deltas are clamped before integrating so a stalled frame can't
    /// blow the spring up.
    static let maxFrameDelta: CFTimeInterval = 1.0 / 30
    /// How far a tap on a line seeks before the line's own start, so the first
    /// syllable is not clipped.
    static let seekLeadIn: TimeInterval = 0.15
    /// One step of Earlier or Later, and the most the correction may reach.
    static let offsetStepMs = 100
    static let offsetLimitMs = 10_000

    /// What fades at the page's edges: the lines, timed or not, but none of the buttons over them.
    private let words = UIView()
    private let edgeMask = PageEdgeMask()
    private var fittedFade: LyricsEdgeFade?
    private var maskStrip = PageEdgeMask.topFade
    var tableView: UITableView!
    private let untimedWords = UntimedLyricsView()
    var statusLabel: UILabel!
    var spinner: UIActivityIndicatorView!
    var document = LyricsDocument()
    var lyrics: Lyrics?
    var currentLineIndex: Int = -1
    var litLines: [Int] = []
    var trackTitle: String
    var artistName: String
    var albumName: String
    var progressObserver: NSObjectProtocol?
    var trackObserver: NSObjectProtocol?
    var loadGeneration = 0
    var lyricsLoad: LyricsLoad?
    var isUserScrolling = false
    var scrollResumeWorkItem: DispatchWorkItem?
    weak var host: PlayerPageHost?
    /// Called when words arrive, or leave for another song's.
    var onWordsChange: (() -> Void)?
    private(set) var isShown = true
    private(set) var textSize: CGFloat = 24
    private var footRest: CGFloat = 0
    private var footShowing: CGFloat = 0
    private var statusCenter: NSLayoutConstraint?
    let lineSelectionFeedback = UIImpactFeedbackGenerator(style: .light)
    var displayLink: CADisplayLink?
    var lastFrameTime: CFTimeInterval = 0
    var needsLineRefresh = false
    var lastLyricTime: TimeInterval = 0
    var scrollTarget: CGFloat?
    var scrollVelocity: CGFloat = 0
    lazy var retryButton: UIButton = makeRetryButton()
    lazy var timingButton: UIButton = makeTimingButton()
    lazy var shareButton: UIButton = makeShareButton()
    lazy var meaningButton: UIButton = makeMeaningButton()
    lazy var floatButton: UIButton = makeFloatButton()
    lazy var timingNoteChip: UIButton = makeTimingNoteChip()
    lazy var timingControls: UIStackView = makeTimingControls()
    var timingNoteKind: LyricsTimingNoteKind?

    init(track: String, artist: String, album: String) {
        self.trackTitle = track
        self.artistName = artist
        self.albumName = album
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if host == nil { FlaccyLifestream.opened(.lyrics) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(modelRegionDidChange), name: FlaccyModelRegion.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFloatButton), name: FloatingLyrics.didChange, object: nil)
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        setupContent()
        startTrackObservation()
        loadLyrics()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopDisplayLink()
        guard host == nil else { return }
        if let observer = progressObserver {
            NotificationCenter.default.removeObserver(observer)
            progressObserver = nil
        }
        if let observer = trackObserver {
            NotificationCenter.default.removeObserver(observer)
            trackObserver = nil
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncDisplayLink()
    }

    /// End padding scales with the viewport so the first and last lines can
    /// reach the anchor instead of being pinned to an edge.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitEdgeMask()
        fitTextSize()
        guard !document.lines.isEmpty, view.bounds.height > 1 else { return }
        let inset = UIEdgeInsets(top: anchorLine, left: 0, bottom: view.bounds.height - anchorLine, right: 0)
        guard tableView.contentInset != inset else { return }
        tableView.contentInset = inset
        settleOnCurrentLine()
    }

    /// Where the sung line stands: a share of the page the controls leave free where they usually are, so it keeps its
    /// place while they come and go.
    private var anchorLine: CGFloat {
        max(view.bounds.height - footRest, 0) * Self.activeLineAnchor
    }

    /// Draws the top of the page's mask again only when the page or the buttons over it have another size, and lays
    /// its foot where the controls begin.
    private func fitEdgeMask() {
        let fade = LyricsEdgeFade(size: words.bounds.size, buttons: coveredCorner)
        if fade != fittedFade {
            fittedFade = fade
            maskStrip = fade.topStrip
            edgeMask.setTop(fade.mask(strip: maskStrip).map { UIImage(cgImage: $0) })
        }
        edgeMask.fit(words.bounds.size, strip: maskStrip, covered: footShowing)
    }

    /// The corner of the page the lines must not be read through: its buttons, and the iPhone Duo's clock and battery above
    /// them where the page rises that far.
    private var coveredCorner: CGRect? {
        let buttons = words.convert(timingControls.bounds, from: timingControls)
        let status = words.activeOcclusionFrames.filter { $0.minY < words.bounds.midY && $0.intersects(words.bounds) }
        let covered = ([buttons] + status).filter { $0.width > 0 && $0.height > 0 }
        return covered.first.map { covered.dropFirst().reduce($0) { $0.union($1) } }
    }

    /// Sings larger on a wider page.
    private func fitTextSize() {
        let size = PlayerPageMotion.lyricSize(pageWidth: view.bounds.width)
        guard size != textSize else { return }
        textSize = size
        tableView.reloadData()
        settleOnCurrentLine()
    }

    /// Puts the line being sung in its place at once, for a page that comes into sight or takes another shape.
    private func settleOnCurrentLine() {
        guard document.hasSynced, !isUserScrolling, view.bounds.height > 1 else { return }
        updateLitLines(at: AudioPlayer.shared.currentTime + Self.lyricLead)
        guard currentLineIndex >= 0 else { return }
        aimScroll(atRow: currentLineIndex)
        if let scrollTarget { tableView.contentOffset.y = scrollTarget }
        cancelScroll()
    }

    @objc private func modelRegionDidChange() {
        refreshMeaningButton()
    }

    func startTrackObservation() {
        trackObserver = NotificationCenter.default.addObserver(
            forName: AudioPlayer.trackDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShown else { return }
                self.handleTrackChange()
            }
        }
    }

    func handleTrackChange() {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        guard track.title != trackTitle || track.artist != artistName || track.albumTitle != albumName else { return }
        trackTitle = track.title
        artistName = track.artist
        albumName = track.albumTitle
        resetContent()
        loadLyrics()
    }

    func resetContent() {
        stopDisplayLink()
        cancelScroll()
        retryButton.isHidden = true
        timingButton.isHidden = true
        shareButton.isHidden = true
        meaningButton.isHidden = true
        floatButton.isHidden = true
        hideTimingNote()
        document = LyricsDocument()
        lyrics = nil
        currentLineIndex = -1
        litLines = []
        tableView.isHidden = true
        tableView.reloadData()
        untimedWords.isHidden = true
        statusLabel.isHidden = true
        onWordsChange?()
    }

    func setupContent() {
        spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])

        statusLabel = UILabel()
        statusLabel.font = .scaled(.title3, size: 20, weight: .medium)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .white.withAlphaComponent(0.5)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        let statusCenter = statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        self.statusCenter = statusCenter

        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusCenter,
            statusLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 40),
            statusLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -40),
        ])

        spinner.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor).isActive = true

        words.mask = edgeMask
        words.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(words)

        tableView = UITableView(frame: .zero, style: .plain)
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.accessibilityIdentifier = "nowplaying.lyrics"
        tableView.showsVerticalScrollIndicator = false
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(LyricCell.self, forCellReuseIdentifier: LyricCell.reuseID)
        tableView.register(InterludeCell.self, forCellReuseIdentifier: InterludeCell.reuseID)
        tableView.isHidden = true
        tableView.translatesAutoresizingMaskIntoConstraints = false
        words.addSubview(tableView)

        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: view.topAnchor),
            words.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            words.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.topAnchor.constraint(equalTo: words.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: words.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: words.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: words.bottomAnchor),
        ])

        untimedWords.isHidden = true
        untimedWords.delegate = self
        untimedWords.translatesAutoresizingMaskIntoConstraints = false
        words.addSubview(untimedWords)

        NSLayoutConstraint.activate([
            untimedWords.topAnchor.constraint(equalTo: words.topAnchor),
            untimedWords.leadingAnchor.constraint(equalTo: words.leadingAnchor),
            untimedWords.trailingAnchor.constraint(equalTo: words.trailingAnchor),
            untimedWords.bottomAnchor.constraint(equalTo: words.bottomAnchor),
        ])

        view.bringSubviewToFront(timingControls)
    }

    func loadLyrics() {
        loadGeneration += 1
        let generation = loadGeneration
        spinner.startAnimating()

        let current = AudioPlayer.shared.currentTrack
        let matchesCurrent = current?.title == trackTitle && current?.artist == artistName
        let updates = LyricsService.shared.lyricsUpdates(
            track: trackTitle,
            artist: artistName,
            album: albumName,
            fileURL: matchesCurrent ? current?.fileURL : nil,
            duration: matchesCurrent ? (current?.duration ?? 0) : 0
        )
        lyricsLoad = LyricsLoad(Task { [weak self] in
            for await outcome in updates {
                guard let self, generation == self.loadGeneration else { return }
                self.show(outcome)
            }
        })
    }

    /// Puts one answer on screen. A failure that outlasted the quiet retries
    /// is followed, when lrclib comes back, by the lyrics themselves, which
    /// replace the message and the button.
    func show(_ outcome: LyricsOutcome) {
        defer {
            refreshFloatButton()
            onWordsChange?()
        }
        let found: Lyrics
        switch outcome {
        case .found(let result):
            found = result
        case .missing:
            spinner.stopAnimating()
            retryButton.isHidden = true
            showStatus(LyricsStatusCopy.missing(song: trackTitle), symbol: "quote.bubble")
            return
        case .failed(let failure):
            spinner.stopAnimating()
            showStatus(LyricsStatusCopy.failed(failure), symbol: Self.symbol(for: failure))
            retryButton.isHidden = false
            return
        }
        spinner.stopAnimating()
        retryButton.isHidden = true
        statusLabel.isHidden = true

        if found.document.instrumental {
            showStatus(LyricsStatusCopy.instrumental, symbol: "music.note")
            return
        }

        if found.document.hasSynced || found.document.plain != nil {
            lyrics = found
            shareButton.isHidden = !isCurrentTrack
            refreshMeaningButton()
        }
        if found.document.hasSynced {
            showSyncedLyrics(found)
            showTimingNote(for: found.document)
        } else if let plain = found.document.plain, !plain.isEmpty {
            showPlainLyrics(plain)
            showTimingNote(for: found.document)
        } else {
            showStatus(LyricsStatusCopy.missing(song: trackTitle), symbol: "quote.bubble")
        }
    }

    /// Sharing reads the song's audio, so it is offered only for the track
    /// that is playing.
    var isCurrentTrack: Bool {
        guard let track = AudioPlayer.shared.currentTrack else { return false }
        return track.title == trackTitle && track.artist == artistName
    }

    func showStatus(_ words: LyricsStatusCopy.Words, symbol: String) {
        let centered = NSParagraphStyle.endingLinesLikeALabel()
        centered.alignment = .center
        centered.paragraphSpacing = 8

        let attachment = NSTextAttachment()
        attachment.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 32, weight: .medium)
        )?.withTintColor(.white.withAlphaComponent(0.5), renderingMode: .alwaysOriginal)

        let attributed = NSMutableAttributedString(attachment: attachment)
        attributed.append(NSAttributedString(
            string: "\n" + words.title,
            attributes: [
                .font: UIFont.scaled(.title3, size: 20, weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.8),
            ]
        ))
        attributed.append(NSAttributedString(
            string: "\n" + words.body,
            attributes: [
                .font: UIFont.scaled(.subheadline, size: 15, weight: .regular),
                .foregroundColor: UIColor.white.withAlphaComponent(0.55),
            ]
        ))
        attributed.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: attributed.length))

        statusLabel.attributedText = attributed
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = false
    }

    static func symbol(for failure: LyricsFailure) -> String {
        switch failure {
        case .unreachable: return "wifi.exclamationmark"
        case .timedOut: return "hourglass"
        case .busy: return "tortoise"
        case .server, .rejected: return "exclamationmark.triangle"
        }
    }

    /// A network failure is recoverable, so it gets a way to recover — a miss
    /// is permanent until lrclib grows the song and gets none.
    func makeRetryButton() -> UIButton {
        var config = UIButton.Configuration.borderedProminent()
        config.title = String(localized: "Try Again")
        config.cornerStyle = .capsule
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.retryButton.isHidden = true
            self?.statusLabel.isHidden = true
            self?.loadLyrics()
        })
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            button.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 16),
        ])
        return button
    }

    func showSyncedLyrics(_ found: Lyrics) {
        lyrics = found
        document = found.document
        currentLineIndex = -1
        litLines = []
        refreshTimingControls(offsetMs: found.offsetMs)
        timingButton.isHidden = false
        tableView.isHidden = false
        tableView.reloadData()

        view.setNeedsLayout()
        view.layoutIfNeeded()

        startProgressObservation()
        needsLineRefresh = true
        syncDisplayLink()
        animateContentAppearance(tableView)
    }

    func showPlainLyrics(_ text: String) {
        untimedWords.show(text)
        untimedWords.isHidden = false
        animateContentAppearance(untimedWords)
    }

    /// Springs freshly-loaded lyric content in with a short fade-and-rise,
    /// skipped under Reduce Motion.
    func animateContentAppearance(_ content: UIView) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        content.alpha = 0
        content.transform = CGAffineTransform(translationX: 0, y: 14)
        let animator = UIViewPropertyAnimator(duration: 0.32, dampingRatio: 0.84) {
            content.alpha = 1
            content.transform = .identity
        }
        animator.startAnimation()
    }

    /// A seek moves the clock without a frame of playback behind it, so the
    /// line has to be re-found even while paused.
    func startProgressObservation() {
        guard progressObserver == nil else { return }
        progressObserver = NotificationCenter.default.addObserver(
            forName: AudioPlayer.playbackProgressDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.needsLineRefresh = true
                self?.syncDisplayLink()
            }
        }
    }

    /// Re-evaluates the lit lines and advances the follow spring once per
    /// displayed frame rather than on the player's quarter-second tick — a line
    /// change is only ever a frame late, and the scroll is a glide instead of a
    /// hop per line.
    @objc func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let previous = lastFrameTime
        lastFrameTime = now
        let delta = previous == 0
            ? Self.maxFrameDelta
            : min(max(MidgarFilmPace.appTime(now - previous), 0), Self.maxFrameDelta)

        let playing = AudioPlayer.shared.isPlaying
        if playing || needsLineRefresh {
            needsLineRefresh = false
            updateLitLines(at: AudioPlayer.shared.currentTime + Self.lyricLead)
        }
        advanceScroll(by: CGFloat(delta))
        if !playing, scrollTarget == nil {
            stopDisplayLink()
        }
    }

    /// The link runs only while there is something to animate, so a paused or
    /// backgrounded lyrics view costs nothing.
    func syncDisplayLink() {
        let wanted = document.hasSynced && isShown && view.window != nil
            && (AudioPlayer.shared.isPlaying || scrollTarget != nil || needsLineRefresh)
        if wanted { startDisplayLink() } else { stopDisplayLink() }
    }

    func startDisplayLink() {
        guard displayLink == nil else { return }
        lastFrameTime = 0
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = MidgarFrameRate.motion.range(on: view)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Lights the lines the clock is on and moves the fill inside them. The
    /// listener's timing correction is applied to the clock, not to the lines.
    func updateLitLines(at position: TimeInterval) {
        guard document.hasSynced, let lyrics else { return }
        let time = lyrics.songTime(at: position)
        lastLyricTime = time
        let primary = document.primaryIndex(at: time) ?? -1
        let lit = document.highlighted(at: time)
        if primary != currentLineIndex || lit != litLines {
            let previous = currentLineIndex
            currentLineIndex = primary
            litLines = lit
            applyEmphasisToVisibleCells(animated: true)
            if primary != previous, primary >= 0, !isUserScrolling {
                aimScroll(atRow: primary)
            }
        }
        for index in lit {
            guard let cell = tableView.cellForRow(at: IndexPath(row: index, section: 0)) else { continue }
            show(document.lines[index], time: time, in: cell)
        }
    }

    func show(_ line: LyricsLine, time: TimeInterval, in cell: UITableViewCell) {
        if let cell = cell as? LyricCell {
            cell.showProgress(line.progress(at: time))
        } else if let cell = cell as? InterludeCell {
            cell.setLitBeats(line.litBeats(at: time))
        }
    }

    /// Aims the follow spring so the line lands on the anchor. Retargeting
    /// mid-flight keeps the current velocity, so consecutive lines read as one
    /// continuous glide rather than a restart each time.
    func aimScroll(atRow row: Int) {
        guard row < document.lines.count, tableView.bounds.height > 1 else { return }
        let rect = tableView.rectForRow(at: IndexPath(row: row, section: 0))
        let lowest = -tableView.adjustedContentInset.top
        let highest = max(
            lowest,
            tableView.contentSize.height + tableView.adjustedContentInset.bottom - tableView.bounds.height
        )
        scrollTarget = min(max(rect.midY - anchorLine, lowest), highest)
        syncDisplayLink()
    }

    /// One frame of a critically damped spring toward the aimed-at offset.
    func advanceScroll(by delta: CGFloat) {
        guard let target = scrollTarget else { return }
        let value = tableView.contentOffset.y
        let distance = target - value
        if abs(distance) < 0.5, abs(scrollVelocity) < 4 {
            tableView.contentOffset.y = target
            cancelScroll()
            return
        }
        let response = Self.scrollResponse
        scrollVelocity += (response * response * distance - 2 * response * scrollVelocity) * delta
        tableView.contentOffset.y = value + scrollVelocity * delta
    }

    func cancelScroll() {
        scrollTarget = nil
        scrollVelocity = 0
    }

    func applyEmphasisToVisibleCells(animated: Bool) {
        for indexPath in tableView.indexPathsForVisibleRows ?? [] {
            applyEmphasis(to: tableView.cellForRow(at: indexPath), row: indexPath.row, animated: animated)
        }
    }

    func applyEmphasis(to cell: UITableViewCell?, row: Int, animated: Bool) {
        let lit = litLines.contains(row)
        if let cell = cell as? LyricCell {
            cell.setCurrent(lit, animated: animated)
            if !lit { cell.showProgress(nil) }
        } else if let cell = cell as? InterludeCell {
            cell.setCurrent(lit, animated: animated)
            if !lit { cell.setLitBeats(0) }
        }
    }
}

extension LyricsViewController: PlayerPage {

    var pageScrolls: [UIScrollView] { [tableView, untimedWords] }

    /// Whether words are on the page at all, timed or not, rather than a word about why there are none.
    var hasWords: Bool { !tableView.isHidden || !untimedWords.isHidden }

    /// Whether the page keeps up with the song by itself.
    var showsTimedLines: Bool { document.hasSynced && !tableView.isHidden }

    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        guard isViewLoaded else { return }
        guard shown else {
            stopDisplayLink()
            cancelScroll()
            scrollResumeWorkItem?.cancel()
            isUserScrolling = false
            return
        }
        catchUpWithSong()
        settleOnCurrentLine()
        needsLineRefresh = true
        syncDisplayLink()
    }

    /// Turns to the song playing now, for a page that slept through the change.
    func catchUpWithSong() {
        guard isViewLoaded else { return }
        handleTrackChange()
    }

    func setFoot(rest: CGFloat, showing: CGFloat) {
        footShowing = showing
        guard isViewLoaded else {
            footRest = rest
            return
        }
        if rest != footRest {
            footRest = rest
            statusCenter?.constant = -rest / 2
            untimedWords.textContainerInset.bottom = 48 + rest
            view.setNeedsLayout()
        }
        edgeMask.fit(words.bounds.size, strip: maskStrip, covered: showing)
        showCornerButtons(rest > 0 ? PlayerPageMotion.ramp(showing / rest, from: 0.3, to: 1) : 1)
    }

    /// The buttons in the corner leave and come back with the controls, and the words take their place.
    private func showCornerButtons(_ share: CGFloat) {
        timingControls.alpha = share
        edgeMask.openCorner(1 - share)
    }
}
