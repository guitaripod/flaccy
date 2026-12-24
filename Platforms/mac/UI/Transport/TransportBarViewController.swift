import AppKit
import AVFoundation
import AVKit

/// The floating glass transport bar pinned to the bottom of the main window:
/// transport cluster on the left, now-playing card with scrubber in the
/// center, volume / AirPlay / panel toggles on the right. Seeks while
/// dragging chase the pointer through `seekSmooth`, mirroring the iOS
/// scrubber's in-flight coalescing so the audio pipeline never queues seeks.
final class TransportBarViewController: NSViewController {

    private let player: AudioPlaying = AudioPlayer.shared

    private var shuffleButton: TransportButton!
    private var previousButton: TransportButton!
    private var playPauseButton: TransportButton!
    private var nextButton: TransportButton!
    private var repeatButton: TransportButton!
    private var loveButton: TransportButton!
    private var queueButton: TransportButton!
    private var lyricsButton: TransportButton!
    private var notesButton: TransportButton!
    private var nowPlayingButton: TransportButton!
    private var sleepTimerButton: TransportButton!
    private var equalizerButton: TransportButton!
    private var equalizerPopover: NSPopover?
    private var playOnButton: TransportButton!
    private var playOnPopover: NSPopover?
    private let sleepCountdownLabel = NSTextField(labelWithString: "")

    private let artworkView = NSImageView()
    private let artworkContainer = NSView()
    private let artworkPlaceholder = CAGradientLayer()
    private let titleLabel = MacMarqueeLabel()
    private let artistLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let badgeContainer = NSView()
    private let scrubber = MacScrubberView()
    private let elapsedLabel = NSTextField(labelWithString: "0:00")
    private let remainingLabel = NSTextField(labelWithString: "-0:00")
    private let volumeSlider = VolumeSlider()
    private let songVolumePill = MacSongVolumePill()
    private let routePicker = AVRoutePickerView()

    private var chaseInFlight = false
    private var pendingChaseTime: TimeInterval?
    private var chaseGeneration = 0
    private var chaseRequest = 0
    private var currentArtworkKey: String?
    private var artworkObserver: ArtworkChangeObserver?

    override func loadView() {
        let content = NSView()
        buildControls()

        let transportCluster = NSStackView(views: [
            shuffleButton, previousButton, playPauseButton, nextButton, repeatButton,
        ])
        transportCluster.orientation = .horizontal
        transportCluster.spacing = 2
        transportCluster.keepPlaybackOrder()

        configureArtwork()
        configureNowPlayingCard()

        let timeline = NSStackView(views: [elapsedLabel, scrubber, remainingLabel])
        timeline.orientation = .horizontal
        timeline.spacing = 8
        timeline.keepPlaybackOrder()

        let trackText = NSStackView(views: [titleRow(), artistLabel])
        trackText.orientation = .vertical
        trackText.alignment = .leading
        trackText.spacing = 0

        let cardTop = NSStackView(views: [artworkContainer, trackText, loveButton])
        cardTop.orientation = .horizontal
        cardTop.spacing = 10
        cardTop.alignment = .centerY

        let card = NSStackView(views: [cardTop, timeline])
        card.orientation = .vertical
        card.spacing = 2
        card.alignment = .leading

        configureVolume()
        let volumeIcon = NSImageView(image: NSImage(
            systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: String(localized: "Volume")
        ) ?? NSImage())
        volumeIcon.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        volumeIcon.contentTintColor = .flaccySecondaryLabel

        sleepCountdownLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        sleepCountdownLabel.textColor = .secondaryLabelColor
        sleepCountdownLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        sleepCountdownLabel.isHidden = true

        let rightCluster = NSStackView(views: [
            volumeIcon, volumeSlider, routePicker, playOnButton, equalizerButton, songVolumePill, sleepTimerButton, sleepCountdownLabel,
            queueButton, lyricsButton, notesButton, nowPlayingButton,
        ])
        rightCluster.orientation = .horizontal
        rightCluster.spacing = 6
        rightCluster.alignment = .centerY

        transportCluster.setHuggingPriority(.defaultHigh, for: .horizontal)
        rightCluster.setHuggingPriority(.defaultHigh, for: .horizontal)
        card.setHuggingPriority(.defaultLow, for: .horizontal)

        let bar = NSStackView(views: [transportCluster, card, rightCluster])
        bar.orientation = .horizontal
        bar.spacing = 20
        bar.alignment = .centerY
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        bar.keepInsetsAcross()
        bar.setHuggingPriority(.defaultLow, for: .horizontal)

        let glass = MacLiquidGlass.surface(hosting: bar, cornerRadius: 20)
        glass.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: content.topAnchor),
            glass.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            artworkContainer.widthAnchor.constraint(equalToConstant: 44),
            artworkContainer.heightAnchor.constraint(equalToConstant: 44),
            volumeSlider.widthAnchor.constraint(equalToConstant: 90),
            routePicker.widthAnchor.constraint(equalToConstant: 30),
            routePicker.heightAnchor.constraint(equalToConstant: 24),
        ])
        giveWay(card, atLeast: 178, preferably: 320)
        giveWay(trackText, atLeast: 84, preferably: 160)
        giveWay(scrubber, atLeast: 60, preferably: 200)
        view = content
    }

    /// Lets the song's card narrow before the buttons on either side of it do.
    /// They come and go with a sleep timer, a song volume and other devices to
    /// play on, and in the smallest window there is room for all of them only
    /// once the card gives some up; buttons that shrink lie over each other.
    private func giveWay(_ view: NSView, atLeast floor: CGFloat, preferably width: CGFloat) {
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: floor).isActive = true
        let wish = view.widthAnchor.constraint(greaterThanOrEqualToConstant: width)
        wish.priority = .defaultLow
        wish.isActive = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        observePlayback()
        refreshEverything()
        playOnChanged()
        MacSongVolumePresenter.register(anchor: volumeSlider)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func buildControls() {
        shuffleButton = TransportButton(
            symbolName: "shuffle", pointSize: 13, accessibilityLabel: String(localized: "Shuffle"),
            target: self, action: #selector(toggleShuffle)
        )
        previousButton = TransportButton(
            symbolName: "backward.fill", pointSize: 15, accessibilityLabel: String(localized: "Previous"),
            target: self, action: #selector(previousTrack)
        )
        playPauseButton = TransportButton(
            symbolName: "play.fill", pointSize: 22, accessibilityLabel: String(localized: "Play or pause"),
            target: self, action: #selector(togglePlayPause)
        )
        playPauseButton.isProminent = true
        nextButton = TransportButton(
            symbolName: "forward.fill", pointSize: 15, accessibilityLabel: String(localized: "Next"),
            target: self, action: #selector(nextTrack)
        )
        repeatButton = TransportButton(
            symbolName: "repeat", pointSize: 13, accessibilityLabel: String(localized: "Repeat"),
            target: self, action: #selector(cycleRepeat)
        )
        loveButton = TransportButton(
            symbolName: "heart", pointSize: 13, accessibilityLabel: String(localized: "Love on Last.fm"),
            target: self, action: #selector(toggleLove)
        )
        queueButton = TransportButton(
            symbolName: "list.bullet", pointSize: 13, accessibilityLabel: String(localized: "Toggle queue"),
            target: self, action: #selector(toggleQueue)
        )
        lyricsButton = TransportButton(
            symbolName: "quote.bubble", pointSize: 13, accessibilityLabel: String(localized: "Toggle lyrics"),
            target: self, action: #selector(toggleLyrics)
        )
        notesButton = TransportButton(
            symbolName: "text.below.photo", pointSize: 13, accessibilityLabel: BehindTheSongCopy.sectionTitle,
            target: self, action: #selector(toggleBehindTheSong)
        )
        notesButton.toolTip = BehindTheSongCopy.sectionTitle
        notesButton.setAccessibilityIdentifier("transport.behindTheSong")
        nowPlayingButton = TransportButton(
            symbolName: "arrow.up.left.and.arrow.down.right", pointSize: 12,
            accessibilityLabel: String(localized: "Now Playing"),
            target: self, action: #selector(toggleNowPlaying)
        )
        sleepTimerButton = TransportButton(
            symbolName: "moon.zzz", pointSize: 13, accessibilityLabel: String(localized: "Sleep timer"),
            target: self, action: #selector(showSleepTimerMenu)
        )
        equalizerButton = TransportButton(
            symbolName: "slider.vertical.3", pointSize: 13, accessibilityLabel: EqualizerCopy.title,
            target: self, action: #selector(showEqualizerPanel)
        )
        equalizerButton.isActiveToggle = EqualizerEngine.shared.isRunning
        playOnButton = TransportButton(
            symbolName: PlayOnCopy.buttonSymbol, pointSize: 13, accessibilityLabel: PlayOnCopy.title,
            target: self, action: #selector(showPlayOn)
        )
        playOnButton.setAccessibilityIdentifier("transport.playOn")
        playOnButton.setAccessibilityHelp(PlayOnCopy.buttonHint)
    }

    private func configureArtwork() {
        artworkContainer.wantsLayer = true
        artworkContainer.shapeAsCover(radius: 8)
        artworkContainer.layer?.cornerCurve = .continuous
        artworkContainer.layer?.masksToBounds = true
        artworkContainer.translatesAutoresizingMaskIntoConstraints = false
        artworkPlaceholder.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        artworkContainer.layer?.addSublayer(artworkPlaceholder)
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(artworkView)
        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: artworkContainer.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkContainer.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkContainer.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkContainer.bottomAnchor),
        ])
    }

    private func configureNowPlayingCard() {
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.heightAnchor.constraint(equalToConstant: 17).isActive = true

        artistLabel.font = .systemFont(ofSize: 11)
        artistLabel.textColor = .secondaryLabelColor
        artistLabel.lineBreakMode = .byTruncatingTail

        badgeLabel.font = .systemFont(ofSize: 9, weight: .semibold)
        badgeLabel.textColor = .secondaryLabelColor
        badgeContainer.wantsLayer = true
        badgeContainer.layer?.borderColor = NSColor.flaccyTertiaryLabel.cgColor
        badgeContainer.layer?.borderWidth = 1
        badgeContainer.layer?.themedCornerRadius = 6
        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 5),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -5),
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2),
        ])

        for label in [elapsedLabel, remainingLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.keepNumberOrder()
        }

        scrubber.onScrub = { [weak self] time in
            self?.chaseSeek(to: time)
        }
        scrubber.onCommit = { [weak self] time in
            self?.player.seek(to: time)
        }
    }

    /// The song's title with its quality beside it. The title narrows first;
    /// once it is down to a few letters the quality leaves the row, before any
    /// button of the bar has to shrink.
    private func titleRow() -> NSView {
        let row = NSStackView(views: [titleLabel, badgeContainer])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        row.setVisibilityPriority(.detachOnlyIfNecessary, for: badgeContainer)
        row.setClippingResistancePriority(.init(rawValue: 400), for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        return row
    }

    private func configureVolume() {
        volumeSlider.minValue = 0
        volumeSlider.maxValue = 1
        volumeSlider.controlSize = .small
        volumeSlider.doubleValue = Double(player.volume)
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeChanged)
        volumeSlider.toolTip = String(localized: "Volume")
        volumeSlider.translatesAutoresizingMaskIntoConstraints = false
        routePicker.translatesAutoresizingMaskIntoConstraints = false
    }

    private func observePlayback() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(trackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(stateChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(progressChanged), name: AudioPlayer.playbackProgressDidChange, object: nil)
        center.addObserver(self, selector: #selector(modesChanged), name: AudioPlayer.shuffleRepeatDidChange, object: nil)
        center.addObserver(self, selector: #selector(queueChanged), name: AudioPlayer.queueDidChange, object: nil)
        center.addObserver(self, selector: #selector(lovedChanged), name: LovedTracksService.didChange, object: nil)
        center.addObserver(self, selector: #selector(volumeDidChangeExternally), name: AudioPlayer.volumeDidChange, object: nil)
        center.addObserver(self, selector: #selector(sleepTimerChanged), name: AudioPlayer.sleepTimerDidUpdate, object: nil)
        center.addObserver(self, selector: #selector(equalizerChanged), name: EqualizerEngine.stateDidChange, object: nil)
        center.addObserver(self, selector: #selector(playOnChanged), name: PlayOnService.didChange, object: nil)
        center.addObserver(self, selector: #selector(playOnChanged), name: FlaccyServerStatusStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(equalizerOutputChanged(_:)), name: EqualizerEngine.outputDidChange, object: nil)
    }

    private func refreshEverything() {
        trackChanged()
        stateChanged()
        modesChanged()
        queueChanged()
        sleepTimerChanged()
    }

    @objc private func sleepTimerChanged() {
        if let remaining = AudioPlayer.shared.sleepTimerRemaining {
            let total = Int(remaining)
            sleepCountdownLabel.stringValue = String(format: "%d:%02d", total / 60, total % 60)
            sleepCountdownLabel.isHidden = false
            sleepTimerButton.isActiveToggle = true
            sleepTimerButton.setSymbol("moon.zzz.fill", pointSize: 13)
        } else if AudioPlayer.shared.sleepAtEndOfTrack {
            sleepCountdownLabel.stringValue = "end"
            sleepCountdownLabel.isHidden = false
            sleepTimerButton.isActiveToggle = true
            sleepTimerButton.setSymbol("moon.zzz.fill", pointSize: 13)
        } else {
            sleepCountdownLabel.isHidden = true
            sleepTimerButton.isActiveToggle = false
            sleepTimerButton.setSymbol("moon.zzz", pointSize: 13)
        }
    }

    @objc private func equalizerChanged() {
        equalizerButton.isActiveToggle = EqualizerEngine.shared.isRunning
    }

    @objc private func equalizerOutputChanged(_ notification: Notification) {
        guard let profile = notification.userInfo?[EqualizerEngine.outputProfileKey] as? String,
              let output = EqualizerEngine.shared.output, let window = view.window else { return }
        MacToast.show(EqualizerCopy.outputChanged(name: output.name, profile: profile), in: window)
    }

    @objc private func showEqualizerPanel() {
        if let popover = equalizerPopover, popover.isShown {
            popover.close()
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = MacEqualizerQuickPanel()
        popover.show(relativeTo: equalizerButton.bounds, of: equalizerButton, preferredEdge: .maxY)
        equalizerPopover = popover
    }

    @objc private func showSleepTimerMenu() {
        let menu = SleepTimerMenuBuilder.build()
        menu.popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: sleepTimerButton.bounds.height + 6),
            in: sleepTimerButton
        )
    }

    @objc private func trackChanged() {
        chaseGeneration += 1
        chaseRequest += 1
        chaseInFlight = false
        pendingChaseTime = nil
        scrubber.abortScrub()

        guard let track = player.currentTrack else {
            titleLabel.text = String(localized: "Nothing Playing")
            artistLabel.stringValue = String(localized: "Pick an album to start listening")
            badgeContainer.isHidden = true
            loveButton.isEnabled = false
            applyArtworkPlaceholder(seed: "flaccy")
            progressChanged()
            return
        }
        loveButton.isEnabled = true
        titleLabel.text = track.title
        artistLabel.toolTip = "\(track.artist) — \(track.albumTitle)"
        showArtistLine()
        badgeLabel.stringValue = track.qualityBadge ?? ""
        badgeContainer.isHidden = track.qualityBadge == nil
        refreshArtwork(for: track)
        refreshLove()
        progressChanged()
    }

    @objc private func stateChanged() {
        playPauseButton.setSymbol(player.isPlaying ? "pause.fill" : "play.fill", pointSize: 22)
    }

    @objc private func progressChanged() {
        let current = player.currentTime
        let duration = player.duration
        scrubber.setProgress(current: current, duration: duration)
        elapsedLabel.stringValue = Self.format(current)
        remainingLabel.stringValue = "-\(Self.format(max(0, duration - current)))"
    }

    @objc private func modesChanged() {
        shuffleButton.isActiveToggle = player.shuffleEnabled
        repeatButton.isActiveToggle = player.repeatMode != .off
        repeatButton.setSymbol(player.repeatMode == .one ? "repeat.1" : "repeat", pointSize: 13)
    }

    @objc private func queueChanged() {
        let hasQueue = !player.queue.isEmpty
        previousButton.isEnabled = hasQueue
        nextButton.isEnabled = hasQueue
        playPauseButton.isEnabled = hasQueue
        shuffleButton.isEnabled = hasQueue
        repeatButton.isEnabled = hasQueue
        if player.currentTrack == nil { trackChanged() }
    }

    @objc private func lovedChanged() {
        refreshLove()
    }

    @objc private func volumeDidChangeExternally() {
        volumeSlider.doubleValue = Double(player.volume)
    }

    private func refreshLove() {
        guard let track = player.currentTrack else {
            loveButton.setSymbol("heart", pointSize: 13)
            loveButton.isActiveToggle = false
            return
        }
        let loved = LovedTracksService.shared.isLoved(track: track)
        loveButton.setSymbol(loved ? "heart.fill" : "heart", pointSize: 13)
        loveButton.contentTintColor = loved
            ? NSColor(red: 1.0, green: 0.28, blue: 0.42, alpha: 1)
            : .secondaryLabelColor
    }

    private func refreshArtwork(for track: Track) {
        let key = "\(track.albumTitle)\u{0}\(track.artist)"
        currentArtworkKey = key
        if let cached = track.artwork
            ?? AlbumArtworkCache.shared.thumbnail(forAlbum: track.albumTitle, artist: track.artist) {
            showArtwork(cached)
            return
        }
        applyArtworkPlaceholder(seed: "\(track.albumTitle)|\(track.artist)")
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
            guard let self, self.currentArtworkKey == key, let image else { return }
            self.showArtwork(image)
        }
    }

    /// Asks the cache again for the playing track's cover after the person
    /// changed it, keeping the old picture up until the new one arrives.
    private func coverChanged(_ change: CoverChange) {
        guard let track = player.currentTrack, change.concerns(track.albumTitle) else { return }
        let key = "\(track.albumTitle)\u{0}\(track.artist)"
        currentArtworkKey = key
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
            guard let self, self.currentArtworkKey == key else { return }
            if let image {
                self.showArtwork(image)
            } else {
                self.applyArtworkPlaceholder(seed: "\(track.albumTitle)|\(track.artist)")
            }
        }
    }

    private func showArtwork(_ image: NSImage) {
        artworkView.image = image
        artworkPlaceholder.isHidden = true
    }

    private func applyArtworkPlaceholder(seed: String) {
        artworkView.image = nil
        artworkPlaceholder.isHidden = false
        let (base, second) = PlaceholderGradient.colors(seed: seed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artworkPlaceholder.colors = [base.cgColor, second.cgColor]
        artworkPlaceholder.startPoint = CGPoint(x: 0, y: 1)
        artworkPlaceholder.endPoint = CGPoint(x: 1, y: 0)
        artworkPlaceholder.frame = artworkContainer.bounds
        CATransaction.commit()
    }

    /// Coalesces drag-seeks: at most one seek is in flight, the newest target
    /// waits as the single pending value, and a track change invalidates the
    /// generation so a stale completion can never fire a leftover seek.
    private func chaseSeek(to time: TimeInterval) {
        guard !chaseInFlight else {
            pendingChaseTime = time
            return
        }
        chaseInFlight = true
        chaseRequest += 1
        let request = chaseRequest
        let generation = chaseGeneration
        let target = CMTime(seconds: time, preferredTimescale: 600)
        let tolerance = CMTime(seconds: 0.12, preferredTimescale: 600)
        player.seekSmooth(to: target, tolerance: tolerance) { [weak self] finished in
            guard let self, request == self.chaseRequest else { return }
            self.chaseInFlight = false
            guard generation == self.chaseGeneration else { return }
            if !finished, self.pendingChaseTime == nil, self.scrubber.isScrubbing {
                self.pendingChaseTime = time
            }
            guard let pending = self.pendingChaseTime else { return }
            self.pendingChaseTime = nil
            self.chaseSeek(to: pending)
        }
    }

    @objc private func togglePlayPause() { player.togglePlayPause() }
    @objc private func nextTrack() { player.nextTrack() }
    @objc private func previousTrack() { player.previousTrack() }
    @objc private func toggleShuffle() { player.toggleShuffle() }
    @objc private func cycleRepeat() { player.cycleRepeatMode() }

    @objc private func toggleLove() {
        guard let track = player.currentTrack else { return }
        Task { _ = await LovedTracksService.shared.toggleLove(track: track) }
    }

    @objc private func volumeChanged() {
        player.volume = Float(volumeSlider.doubleValue)
    }

    /// The window of the Play On popover while it shows.
    var playOnPopoverWindow: NSWindow? {
        playOnPopover?.isShown == true ? playOnPopover?.contentViewController?.view.window : nil
    }

    /// Opens or closes the Play On popover above its button.
    @objc func showPlayOn() {
        if let shown = playOnPopover, shown.isShown {
            shown.performClose(nil)
            return
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = MacPlayOnViewController()
        popover.show(relativeTo: playOnButton.bounds, of: playOnButton, preferredEdge: .maxY)
        playOnPopover = popover
    }

    /// The Play On button shows once a Flaccy Server is connected and lights with the other device's symbol while the music
    /// plays there; the volume slider follows that device, and stands still when it has no level of its own.
    @objc private func playOnChanged() {
        let service = PlayOnService.shared
        playOnButton.isHidden = service.serverName == nil
        let target = service.target
        playOnButton.isActiveToggle = target != nil
        playOnButton.setSymbol(target.map { PlayOnCopy.symbol(for: service.kind(of: $0)) } ?? PlayOnCopy.buttonSymbol, pointSize: 13)
        playOnButton.toolTip = target.map { PlayOnCopy.playingOn(service.name(of: $0)) } ?? PlayOnCopy.title
        volumeSlider.isEnabled = target == nil || service.remoteVolume != nil
        volumeSlider.doubleValue = Double(player.volume)
        showArtistLine()
    }

    /// The line under the title: the artist, or while another device plays, that device in the accent.
    private func showArtistLine() {
        guard let track = player.currentTrack else { return }
        let service = PlayOnService.shared
        guard let target = service.target else {
            artistLabel.textColor = .secondaryLabelColor
            artistLabel.stringValue = track.artist
            return
        }
        artistLabel.textColor = .controlAccentColor
        artistLabel.stringValue = PlayOnCopy.playingOn(service.name(of: target))
    }

    @objc private func toggleQueue() {
        NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
    }

    @objc private func toggleLyrics() {
        NotificationCenter.default.post(name: .flaccyToggleLyrics, object: nil)
    }

    @objc private func toggleBehindTheSong() {
        NotificationCenter.default.post(name: .flaccyToggleBehindTheSong, object: nil)
    }

    @objc private func toggleNowPlaying() {
        NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
    }

    private static func format(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let total = Int(time.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
