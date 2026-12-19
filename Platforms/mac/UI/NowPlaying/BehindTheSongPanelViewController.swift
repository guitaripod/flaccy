import AppKit
import FlaccyCore
import MidgarCore

/// Behind the Song for the song playing as a column of cards: in the window's inspector beside the library, where
/// Spotify keeps its Now Playing view, and as a column of the immersive Now Playing. The same six cards as on the
/// iPhone, read from the same source, in the window's own appearance.
final class BehindTheSongPanelViewController: NSViewController {

    var onOpenLyrics: (() -> Void)?
    var onOpenQueue: (() -> Void)?
    var onOpenArtist: ((String) -> Void)?

    private let source = BehindTheSongSource()
    private let scrollView = NSScrollView()
    private let stack = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: String(localized: "Nothing playing"))
    private let lyricsCard = MacBehindTheSongLyricsCard()
    private let youCard = MacBehindTheSongYouCard()
    private let soundCard = MacBehindTheSongSoundCard()
    private let artistCard = MacBehindTheSongArtistCard()
    private let creditsCard = MacBehindTheSongCreditsCard()
    private let upNextCard = MacBehindTheSongUpNextCard()
    private var shownCards: [BehindTheSongCard] = []
    private var lyricsShownFor: String?
    private var isActive = false
    private var observing = false

    override func loadView() {
        view = NSView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 24, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let document = BehindTheSongFlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        wireCards()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        keepLastCardAboveTransport()
    }

    /// The inspector runs under the window's floating transport bar, so the column's bottom safe area becomes the
    /// scroll view's bottom inset and the last card can always scroll clear of the bar.
    private func keepLastCardAboveTransport() {
        let bottom = view.safeAreaInsets.bottom
        guard scrollView.contentInsets.bottom != bottom else { return }
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
    }

    #if DEBUG
    /// Scrolls to the last card, for a capture that proves it clears the transport bar.
    func scrollToEndForCapture() {
        view.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let end = (scrollView.documentView?.bounds.height ?? 0) + scrollView.contentInsets.bottom - clip.bounds.height
        clip.scroll(to: NSPoint(x: 0, y: max(0, end)))
        scrollView.reflectScrolledClipView(clip)
    }
    #endif

    override func viewDidLoad() {
        super.viewDidLoad()
        source.onChange = { [weak self] snapshot in self?.apply(snapshot) }
    }

    /// Reads and follows the song only while the panel can be seen; a hidden panel costs nothing.
    func setActive(_ active: Bool) {
        loadViewIfNeeded()
        guard active != isActive else { return }
        isActive = active
        if active {
            source.start()
            source.activate()
            observe()
        } else {
            source.stop()
        }
    }

    private func observe() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(progressChanged), name: AudioPlayer.playbackProgressDidChange, object: nil)
        for name in [EqualizerEngine.stateDidChange, EqualizerEngine.outputDidChange, SongVolumeStore.didChange] {
            center.addObserver(self, selector: #selector(soundChanged), name: name, object: nil)
        }
    }

    private func wireCards() {
        lyricsCard.onOpen = { [weak self] in self?.onOpenLyrics?() }
        soundCard.onOpen = { MacEqualizerWindowController.shared.toggle() }
        artistCard.onOpen = { [weak self] name in self?.onOpenArtist?(name) }
        creditsCard.onOpen = { [weak self] in
            guard let track = AudioPlayer.shared.currentTrack else { return }
            MacTrackInfoViewController.present(tracks: [track], in: self?.view.window)
        }
        upNextCard.onPlay = { offset in
            let player = AudioPlayer.shared
            let index = player.currentIndex + 1 + offset
            guard index < player.queue.count else { return }
            player.jumpToIndex(index)
        }
        upNextCard.onOpen = { [weak self] in self?.onOpenQueue?() }
    }

    private func card(_ card: BehindTheSongCard) -> MacBehindTheSongCardView {
        switch card {
        case .lyrics: lyricsCard
        case .you: youCard
        case .sound: soundCard
        case .artist: artistCard
        case .credits: creditsCard
        case .upNext: upNextCard
        }
    }

    private func apply(_ snapshot: BehindTheSongSnapshot?) {
        guard isActive else { return }
        emptyLabel.isHidden = snapshot != nil
        scrollView.isHidden = snapshot == nil
        guard let snapshot else { return }
        if snapshot.cards != shownCards {
            shownCards = snapshot.cards
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            for view in snapshot.cards.map(card) {
                stack.addArrangedSubview(view)
                view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
            }
        }
        let lyricsKey = "\(snapshot.trackKey)\u{0}\(snapshot.lyrics != nil)"
        if lyricsKey != lyricsShownFor {
            lyricsShownFor = lyricsKey
            lyricsCard.show(snapshot.lyrics)
        }
        youCard.show(snapshot.listening, seconds: snapshot.songSeconds, artist: snapshot.artist)
        soundCard.show(SignalPathSummary.current())
        if let notes = snapshot.artistNotes { artistCard.show(notes) }
        creditsCard.show(snapshot.credits)
        upNextCard.show(snapshot.upNext, total: snapshot.upNextCount)
    }

    @objc private func progressChanged() {
        guard isActive, shownCards.contains(.lyrics), view.window != nil else { return }
        lyricsCard.update(time: AudioPlayer.shared.currentTime, animated: true)
    }

    @objc private func soundChanged() {
        guard isActive, shownCards.contains(.sound) else { return }
        soundCard.show(SignalPathSummary.current())
    }

    /// The accent the cards draw their highlights in: the cover's colour inside the immersive Now Playing, the
    /// system's accent in the inspector.
    func setAccent(_ color: NSColor) {
        for card in [lyricsCard, youCard, soundCard, artistCard, creditsCard, upNextCard] as [MacBehindTheSongCardView] {
            card.setAccent(color)
        }
    }
}

/// A document view that lays its content out from the top, as a reading column should.
final class BehindTheSongFlippedView: NSView {
    override var isFlipped: Bool { true }
}
