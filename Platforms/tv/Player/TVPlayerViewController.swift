import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The player: the cover, the song and its controls in the middle of the light, moving aside when the lyrics, the queue or the
/// devices open next to them. Left alone it rests: the controls go and the cover stays, until any press brings them back.
final class TVPlayerViewController: UIViewController {

    private static let rests: Duration = .seconds(12)
    private static let panelKey = "flaccy.tv.playerShowsLyrics"

    /// The player is also a place among the library's tabs, under the bar and over the library's own light.
    let isPlace: Bool
    private let backdrop = TVBackdropView()
    let column = UIView()
    lazy var cover = TVCoverView(side: coverSide, corner: 24, liftsOnFocus: false)
    let device = UILabel.tv(font: TVFont.kicker, color: TVColor.accent, alignment: .center)
    let titleLabel = UILabel.tv(font: TVFont.title, alignment: .center)
    let artistLabel = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, alignment: .center)
    let quality = UILabel.tv(font: TVFont.small, color: TVColor.secondInk, alignment: .center)
    let scrubber = TVScrubberView()
    let controls = TVPlayerControls()
    private let panelHost = UIView()
    private let status = TVStatusView()
    lazy var words = UIStackView.tv(.vertical, spacing: 4, alignment: .fill, [device, titleLabel, artistLabel, quality])
    /// What holds the column together in the middle of the screen.
    private(set) var centred: [NSLayoutConstraint] = []
    #if FLACCY_MUSIC_VIDEO
    lazy var film = Film(hasTabs: isPlace)
    #endif
    private var columnCentre: NSLayoutConstraint?
    private var columnWidth: NSLayoutConstraint?
    private let towardsPanel = UIFocusGuide()
    private let towardsControls = UIFocusGuide()

    var panel: TVPlayerPanel?
    private var panelPage: TVPlayerPanelViewController?
    private var shownTrack: URL?
    private var observers: [NSObjectProtocol] = []
    private var resting: Task<Void, Never>?
    private var ticking: Task<Void, Never>?
    private(set) var isResting = false
    private var lastTime: TimeInterval = -1
    private var stillSince: ContinuousClock.Instant?
    private var waitingWords: String?

    private var coverSide: CGFloat { isPlace ? 400 : 480 }

    init(isPlace: Bool = false) {
        self.isPlace = isPlace
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        build()
        closePanelsOnBack()
        observe()
        scrubber.onSeek = { AudioPlayer.shared.seek(to: $0) }
        scrubber.onScrubbing = { [weak self] _ in self?.restLater() }
        controls.onPanel = { [weak self] in self?.toggle($0) }
        showTrack(animated: false)
        if UserDefaults.standard.bool(forKey: Self.panelKey), !isPlace { open(.lyrics, animated: false) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showTrack(animated: false)
        startTicking()
        #if FLACCY_MUSIC_VIDEO
        showFilm()
        #endif
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        restLater()
        keepAwake()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        ticking?.cancel()
        resting?.cancel()
        wake(animated: false)
        #if FLACCY_MUSIC_VIDEO
        leaveFilm()
        #endif
        UIApplication.shared.isIdleTimerDisabled = false
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if !status.isHidden { return [status] }
        return [controls]
    }

    // swiftlint:disable:next function_body_length
    private func build() {
        view.backgroundColor = .clear
        quality.adjustsFontSizeToFitWidth = true
        quality.minimumScaleFactor = 0.75
        if !isPlace {
            view.addSubview(backdrop)
            backdrop.pin(to: view)
        }
        cover.layer.shadowColor = UIColor.black.cgColor
        cover.layer.shadowOpacity = 0.5
        cover.layer.shadowRadius = 50
        cover.layer.shadowOffset = CGSize(width: 0, height: 30)
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] { cover.setContentCompressionResistancePriority(.defaultLow, for: axis) }
        column.add(cover, words, scrubber, controls)
        view.add(column, panelHost)
        view.addSubview(status)
        status.pin(to: view)
        status.isHidden = true
        view.addLayoutGuide(towardsPanel)
        column.addLayoutGuide(towardsControls)
        let centre = column.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        let width = column.widthAnchor.constraint(equalToConstant: Self.wide)
        columnCentre = centre
        columnWidth = width
        centred = [
            centre, width,
            column.topAnchor.constraint(equalTo: view.topAnchor, constant: isPlace ? 150 : 56),
            column.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -30),
            cover.topAnchor.constraint(equalTo: column.topAnchor),
            cover.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            words.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 28),
            words.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            words.bottomAnchor.constraint(lessThanOrEqualTo: scrubber.topAnchor, constant: -16),
            controls.centerXAnchor.constraint(equalTo: column.centerXAnchor),
        ]
        NSLayoutConstraint.activate(centred + [
            cover.widthAnchor.constraint(equalTo: cover.heightAnchor),
            scrubber.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            scrubber.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            scrubber.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -14),
            controls.bottomAnchor.constraint(equalTo: column.bottomAnchor),
            panelHost.topAnchor.constraint(equalTo: view.topAnchor, constant: isPlace ? 150 : 76),
            panelHost.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -40),
            panelHost.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -70),
            panelHost.widthAnchor.constraint(equalToConstant: 900),
            towardsPanel.leadingAnchor.constraint(equalTo: column.trailingAnchor),
            towardsPanel.trailingAnchor.constraint(equalTo: panelHost.leadingAnchor),
            towardsPanel.topAnchor.constraint(equalTo: view.topAnchor),
            towardsPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            towardsControls.leadingAnchor.constraint(equalTo: cover.leadingAnchor),
            towardsControls.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
            towardsControls.topAnchor.constraint(equalTo: cover.topAnchor),
            towardsControls.bottomAnchor.constraint(equalTo: words.bottomAnchor),
        ])
        towardsPanel.isEnabled = false
        towardsControls.isEnabled = false
        towardsControls.preferredFocusEnvironments = [controls.play]
        #if FLACCY_MUSIC_VIDEO
        buildFilm()
        #endif
    }

    private static let wide: CGFloat = 1080
    static let narrow: CGFloat = 760

    private func observe() {
        let track: [Notification.Name] = [
            AudioPlayer.trackDidChange, AudioPlayer.queueDidChange, PlayOnService.didChange, Library.didUpdateNotification,
            AudioPlayer.queueRestoreDidFinish,
        ]
        let state: [Notification.Name] = [
            AudioPlayer.playbackStateDidChange, AudioPlayer.shuffleRepeatDidChange, AudioPlayer.sleepTimerDidUpdate, LovedTracksService.didChange,
            TVFloatingLyrics.didChange,
        ]
        for (names, isTrack) in [(track, true), (state, false)] {
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { isTrack ? self?.showTrack() : self?.showState() }
                })
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: AudioPlayer.playbackProgressDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showTime() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AudioPlayer.volumeDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.controls.refreshVolume() }
        })
    }

    private func showTrack(animated: Bool = true) {
        let player = AudioPlayer.shared
        let isEmpty = player.currentTrack == nil
        let wasEmpty = !status.isHidden
        status.isHidden = !isEmpty
        column.isHidden = isEmpty
        panelHost.isHidden = isEmpty
        if isEmpty { showNothing() }
        if isEmpty != wasEmpty, view.window != nil { setNeedsFocusUpdate() }
        showState()
        guard let track = player.currentTrack else {
            shownTrack = nil
            return
        }
        let service = PlayOnService.shared
        device.text = service.target.map { PlayOnCopy.playingOn(service.name(of: $0)) }
        device.isHidden = device.text == nil
        let change = {
            self.titleLabel.text = track.title
            self.artistLabel.text = [track.artist, track.albumTitle].filter { !$0.isEmpty }.joinedByDots()
            self.showDetail()
        }
        if animated, shownTrack != track.fileURL, view.window != nil {
            UIView.transition(with: words, duration: TVMetrics.Duration.fade, options: [.transitionCrossDissolve, .allowUserInteraction], animations: change)
        } else {
            change()
        }
        cover.show(.album(.init(title: track.albumTitle, artist: track.credit)), crossfades: animated)
        light(track)
        if shownTrack != track.fileURL {
            songStopsWaiting()
            #if FLACCY_MUSIC_VIDEO
            nameSong()
            #endif
        }
        shownTrack = track.fileURL
        panelPage?.songChanged()
        showTime()
    }

    private func light(_ track: Track) {
        if isPlace {
            guard view.window != nil else { return }
            TVRouter.shared.light(.init(title: track.albumTitle, artist: track.credit))
        } else {
            backdrop.show(albumTitle: track.albumTitle, artist: track.credit)
        }
    }

    private func showNothing() {
        guard !Library.shared.albums.isEmpty else {
            let words = TVLibraryState.words()
            status.show(symbol: words == nil ? "music.note" : words?.symbol, title: words?.title ?? LyricsStatusCopy.idle.title, body: words?.body, actions: words?.actions ?? [])
            return
        }
        status.show(
            symbol: "music.note", title: LyricsStatusCopy.idle.title, body: nil,
            actions: [
                .init(title: HomeCopy.shuffleLibrary, symbol: "shuffle") { TVPlay.shuffleLibrary() },
                .init(title: HomeCopy.libraryRadio, symbol: "dot.radiowaves.left.and.right") { TVPlay.libraryRadio() },
            ]
        )
    }

    private func showState() {
        controls.refresh()
        controls.show(panel: panel)
        keepAwake()
        restLater()
    }

    private func showTime() {
        let player = AudioPlayer.shared
        guard !scrubber.isScrubbing else { return }
        scrubber.show(time: player.currentTime, duration: player.duration)
        panelPage?.timeChanged(player.currentTime)
    }

    /// Looks at the clock a few times a second while the page is up: the lyrics follow it closely, and a song that is asked for
    /// and does not come is noticed.
    private func startTicking() {
        ticking?.cancel()
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        let player = AudioPlayer.shared
        let time = player.currentTime
        if player.isPlaying { panelPage?.timeChanged(time) }
        if !player.isPlaying || abs(time - lastTime) > 0.01 {
            stillSince = nil
        } else if stillSince == nil {
            stillSince = .now
        }
        lastTime = time
        let waited = stillSince.map { .now - $0 } ?? .zero
        controls.isWaiting = waited > .seconds(1.5)
        let line = waited > .seconds(4) ? waitingLine : removedLine
        guard line != waitingWords else { return }
        waitingWords = line
        UIView.transition(with: quality, duration: TVMetrics.Duration.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.showDetail()
        }
        restLater()
    }

    /// What the song in hand waits for, when that is a server.
    private var waitingLine: String? {
        guard let track = AudioPlayer.shared.currentTrack, let song = RemoteTrackPath(assetURL: track.fileURL),
              let server = TVServerKeeper.shared.serverName
        else { return nil }
        return TVServerCopy.waitingLine(server, isAway: RemoteAvailability.shared.isUnreachable(serverID: song.serverID))
    }

    /// Why a song that stands still cannot play: its server no longer knows this Apple TV.
    private var removedLine: String? {
        let player = AudioPlayer.shared
        guard !player.isPlaying, let track = player.currentTrack, RemoteTrackPath(assetURL: track.fileURL) != nil else { return nil }
        return TVServerKeeper.shared.removedFrom.map(TVServerCopy.removedTitle)
    }

    /// The line under the artist: how good the file is, or why nothing is heard yet.
    private func showDetail() {
        let text = waitingWords ?? AudioPlayer.shared.currentTrack?.qualityBadge
        quality.text = text
        quality.isHidden = text == nil
        quality.textColor = waitingWords == nil ? TVColor.secondInk : TVColor.warning
    }

    private func songStopsWaiting() {
        stillSince = nil
        waitingWords = removedLine
        showDetail()
    }

    func showLyrics() {
        loadViewIfNeeded()
        if panel != .lyrics { open(.lyrics, animated: view.window != nil) }
    }

    private func toggle(_ next: TVPlayerPanel) {
        panel == next ? close() : open(next)
    }

    private func open(_ next: TVPlayerPanel, animated: Bool = true) {
        let page: TVPlayerPanelViewController = switch next {
        case .lyrics: TVLyricsPanelViewController()
        case .queue: TVQueuePanelViewController()
        case .devices: TVDevicesPanelViewController()
        }
        removePanelPage()
        panel = next
        panelPage = page
        addChild(page)
        panelHost.addSubview(page.view)
        page.view.pin(to: panelHost)
        page.didMove(toParent: self)
        page.view.alpha = 0
        towardsPanel.preferredFocusEnvironments = [page]
        towardsPanel.isEnabled = true
        settle(animated: animated) { page.view.alpha = 1 }
        remember()
    }

    private func close() {
        let hadFocus = panelPage?.hasFocus ?? false
        removePanelPage()
        panel = nil
        towardsPanel.isEnabled = false
        settle(animated: true) {}
        remember()
        if hadFocus {
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
    }

    private func remember() {
        controls.show(panel: panel)
        UserDefaults.standard.set(panel == .lyrics, forKey: Self.panelKey)
        keepAwake()
        restLater()
    }

    private func removePanelPage() {
        guard let page = panelPage else { return }
        panelPage = nil
        page.willMove(toParent: nil)
        page.view.removeFromSuperview()
        page.removeFromParent()
    }

    /// Moves the column to where the open panel leaves it room.
    private func settle(animated: Bool, along: @escaping () -> Void) {
        columnWidth?.constant = panel == nil ? Self.wide : Self.narrow
        columnCentre?.constant = panel == nil ? 0 : -(960 - 70 - Self.narrow / 2) * (view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1)
        let along = {
            along()
            #if FLACCY_MUSIC_VIDEO
            self.settleFilm()
            #endif
        }
        guard animated, view.window != nil else {
            along()
            view.layoutIfNeeded()
            return
        }
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: .allowUserInteraction) {
            along()
            self.view.layoutIfNeeded()
        }
    }

    /// The queue and the devices were opened to do one thing, so Back closes them wherever the focus is. The lyrics are left open
    /// for a whole evening, and Back closes them only from inside.
    private var backClosesPanel: Bool {
        guard let panelPage else { return false }
        return panel != .lyrics || panelPage.hasFocus
    }

    /// The remote's Back button closes an open panel first, then the player. Only a recognizer hears it before the system's own,
    /// which puts the whole player away whatever `pressesBegan` did with the press.
    private func closePanelsOnBack() {
        let back = UITapGestureRecognizer(target: self, action: #selector(goBack))
        back.allowedPressTypes = [UIPress.PressType.menu.rawValue as NSNumber]
        back.delegate = self
        view.addGestureRecognizer(back)
    }

    @objc private func goBack() {
        close()
    }

    /// The Apple TV stays awake for lyrics that are being followed, and may otherwise turn to its screen saver as for any music.
    func keepAwake() {
        var isWatched = panel == .lyrics
        #if FLACCY_MUSIC_VIDEO
        isWatched = isWatched || isFilm
        #endif
        UIApplication.shared.isIdleTimerDisabled = view.window != nil && isWatched && AudioPlayer.shared.isPlaying
    }

    var placeForMessages: TVToast.Place {
        panel == nil ? .init() : .init(offset: columnCentre?.constant ?? 0, width: Self.narrow)
    }

    /// True when the player was resting and the press has only woken it.
    func noteActivity() -> Bool {
        let wasResting = isResting
        wake()
        restLater()
        return wasResting
    }

    private func restLater() {
        resting?.cancel()
        guard view.window != nil, AudioPlayer.shared.isPlaying, waitingWords == nil, !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else {
            if isResting { wake() }
            return
        }
        resting = Task { [weak self] in
            try? await Task.sleep(for: Self.rests)
            guard !Task.isCancelled else { return }
            self?.rest()
        }
    }

    private func rest() {
        guard !isResting, presentedViewController == nil, !scrubber.isScrubbing, panel != .queue, panel != .devices, !column.isHidden,
              panelPage?.hasFocus != true
        else { return }
        isResting = true
        setResting(true, duration: 1.2)
    }

    private func wake(animated: Bool = true) {
        guard isResting else { return }
        isResting = false
        setResting(false, duration: animated ? 0.3 : 0)
    }

    /// The controls stay where they are behind a mask that lets nothing through, since a view that is gone or has no alpha
    /// cannot keep the focus, and one that is only very faint still shows on a dark screen.
    func setResting(_ rests: Bool, duration: TimeInterval) {
        let fading: [UIView] = [scrubber, controls]
        for part in fading where part.mask == nil {
            let mask = UIView(frame: part.bounds.insetBy(dx: -400, dy: -400))
            mask.backgroundColor = .black
            mask.alpha = rests ? 1 : 0
            part.mask = mask
        }
        #if FLACCY_MUSIC_VIDEO
        if isFilm { return restFilm(rests, duration: duration) }
        #endif
        let height = view.bounds.height
        let grown: CGFloat = isPlace ? 1.35 : 1.3
        let middle = height / 2 - 60 - column.frame.minY
        let move = CGAffineTransform(translationX: 0, y: middle - coverSide / 2).scaledBy(x: grown, y: grown)
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
            for part in fading { part.mask?.alpha = rests ? 0 : 1 }
            self.cover.transform = rests ? move : .identity
            self.words.transform = rests ? CGAffineTransform(translationX: 0, y: middle + self.coverSide * grown / 2 + 34 - self.coverSide - 28) : .identity
            if self.isPlace { self.tabBarController?.tabBar.alpha = rests ? 0 : 1 }
        } completion: { [weak self] _ in
            guard self?.isResting == false else { return }
            for part in fading { part.mask = nil }
        }
    }
}

extension TVPlayerViewController: UIGestureRecognizerDelegate {

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { backClosesPanel }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool { backClosesPanel }
}
