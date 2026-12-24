import AppKit
import FlaccyCore

extension NSButton {

    /// The filled button that brings another device's music to this Mac.
    static func playHere(controlSize: NSControl.ControlSize) -> NSButton {
        let button = NSButton(title: PlayOnCopy.playHere, target: nil, action: nil)
        button.bezelStyle = .push
        button.bezelColor = .flaccyAccent
        button.controlSize = controlSize
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }
}

/// The strip over the transport while another device plays and this Mac is quiet: the cover, the song, where it plays, Play Here
/// to bring it over, Control to work it from here, and a cross that puts the strip away until that music stops.
final class MacPlayOnOfferStrip: NSView {

    /// Called as the strip comes and goes, so the pages under it keep clear of it.
    var onShown: ((Bool) -> Void)?

    private let cover = ArtworkTileView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let deviceLabel = NSTextField(labelWithString: "")
    private let playHere = NSButton.playHere(controlSize: .large)
    private let control = NSButton(title: PlayOnCopy.control, target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private var close: TransportButton!
    private var observers: [NSObjectProtocol] = []
    private var card: PlayOnOfferCard?
    private var coverKey: String?
    private var isShown = false
    private var service: PlayOnService { .shared }

    init() {
        super.init(frame: .zero)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityIdentifier("playOn.offer")
        isHidden = true
        alphaValue = 0
        cover.cornerRadius = 7
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        deviceLabel.font = .systemFont(ofSize: 11)
        deviceLabel.textColor = .secondaryLabelColor
        for label in [titleLabel, deviceLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        let labels = NSStackView(views: [titleLabel, deviceLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        playHere.target = self
        playHere.action = #selector(playHerePressed)
        playHere.setAccessibilityIdentifier("playOn.offer.playHere")
        control.bezelStyle = .push
        control.controlSize = .large
        control.toolTip = PlayOnCopy.controlAction
        control.target = self
        control.action = #selector(controlPressed)
        control.setAccessibilityIdentifier("playOn.offer.control")
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        close = TransportButton(
            symbolName: "xmark", pointSize: 11, accessibilityLabel: PlayOnCopy.notNow, target: self, action: #selector(closePressed)
        )
        close.setAccessibilityIdentifier("playOn.offer.notNow")

        let row = NSStackView(views: [cover, labels, spinner, control, playHere, close])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.setCustomSpacing(10, after: cover)
        row.setCustomSpacing(2, after: playHere)
        row.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 8)
        row.keepInsetsAcross()
        let glass = MacLiquidGlass.surface(hosting: row, cornerRadius: 18)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            cover.widthAnchor.constraint(equalToConstant: 38),
            cover.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    /// Starts following Play On.
    func start() {
        for name in [PlayOnService.didChange, AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    private func refresh() {
        guard let offer = service.offerCard else { return show(false) }
        apply(offer)
        show(true)
    }

    private func apply(_ offer: PlayOnOfferCard) {
        guard offer != card else { return }
        card = offer
        let song = offer.artist.isEmpty ? offer.title : [offer.title, offer.artist].joinedByDots()
        titleLabel.stringValue = song
        titleLabel.toolTip = song
        deviceLabel.stringValue = PlayOnCopy.playingOn(offer.deviceName)
        if offer.isMovingHere { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        for button in [playHere, control] { button.isEnabled = !offer.isMovingHere }
        close.isHidden = offer.isMovingHere
        showCover(of: offer)
    }

    private func showCover(of offer: PlayOnOfferCard) {
        let key = "\(offer.album)\u{0}\(offer.artist)"
        guard key != coverKey else { return }
        coverKey = key
        cover.showPlaceholder(seed: key, shimmering: false)
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: offer.album, artist: offer.artist) { [weak self] image in
            guard let self, self.coverKey == key, let image else { return }
            self.cover.showImage(image)
        }
    }

    private func show(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        onShown?(shown)
        if shown { isHidden = false }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.25
            animator().alphaValue = shown ? 1 : 0
        }, completionHandler: {
            MainActor.assumeIsolated { [weak self] in
                guard let self, !self.isShown else { return }
                self.isHidden = true
            }
        })
    }

    @objc private func playHerePressed() {
        guard let device = service.offer else { return }
        service.bringHere(from: device)
    }

    @objc private func controlPressed() {
        guard let device = service.offer else { return }
        service.control(device)
    }

    @objc private func closePressed() {
        service.declineOffer()
    }
}
