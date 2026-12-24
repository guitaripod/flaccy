import AppKit

/// Glass metadata pills for the detail headers — the AppKit counterpart
/// of the iOS DetailChip capsules.
enum MacDetailChip {

    static func pill(text: String, systemImage: String?) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = MacColors.primaryLabel

        var views: [NSView] = []
        if let systemImage {
            let icon = NSImageView(image: NSImage(
                systemSymbolName: systemImage, accessibilityDescription: nil
            ) ?? NSImage())
            icon.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
            icon.contentTintColor = NSColor.flaccyLabel
            views.append(icon)
        }
        views.append(label)

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        stack.keepInsetsAcross()

        let host = MacLiquidGlass.surface(hosting: stack, cornerRadius: 14)
        host.setAccessibilityLabel(text)
        return host
    }

    static func row(_ chips: [NSView]) -> NSStackView {
        let stack = NSStackView(views: chips)
        stack.orientation = .horizontal
        stack.spacing = 8
        return stack
    }
}

/// One track line inside album detail: number or playing indicator, title,
/// hover-revealed loved heart, duration, hover highlight, double-click plays.
final class DetailTrackRowView: NSView {

    var onDoubleClick: (() -> Void)?
    var onToggleLove: (() -> Void)?
    var onMenu: (() -> NSMenu?)?

    /// What VoiceOver's press does in a row whose double clicks its table answers.
    var onPress: (() -> Void)?

    private let numberLabel = NSTextField(labelWithString: "")
    private let playingIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badges = MacTitleBadges()
    private lazy var titleStack = NSStackView(views: [titleLabel, badges])
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let heartButton = NSButton()
    private let durationLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var loved = false
    private var newMix = false
    private var isPlaying = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.themedCornerRadius = 8
        layer?.cornerCurve = .continuous

        numberLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        numberLabel.textColor = MacColors.secondaryLabel
        numberLabel.alignment = .trailing

        playingIcon.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: String(localized: "Now playing"))
        playingIcon.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        playingIcon.contentTintColor = NSColor.flaccyLabel
        playingIcon.isHidden = true

        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleStack.orientation = .horizontal
        titleStack.spacing = 6
        titleStack.alignment = .centerY

        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = MacColors.secondaryLabel
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        heartButton.isBordered = false
        heartButton.imagePosition = .imageOnly
        heartButton.target = self
        heartButton.action = #selector(heartClicked)

        durationLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        durationLabel.textColor = MacColors.secondaryLabel

        for view in [numberLabel, playingIcon, titleStack, subtitleLabel, heartButton, durationLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),
            numberLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            numberLabel.widthAnchor.constraint(equalToConstant: 24),
            numberLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            playingIcon.centerXAnchor.constraint(equalTo: numberLabel.centerXAnchor),
            playingIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleStack.leadingAnchor.constraint(equalTo: numberLabel.trailingAnchor, constant: 12),
            titleStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: heartButton.leadingAnchor, constant: -8),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleStack.trailingAnchor, constant: 10),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: heartButton.leadingAnchor, constant: -8),
            subtitleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            heartButton.trailingAnchor.constraint(equalTo: durationLabel.leadingAnchor, constant: -12),
            heartButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            durationLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            durationLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        number: Int,
        title: String,
        duration: TimeInterval,
        loved: Bool,
        isPlaying: Bool,
        subtitle: String? = nil,
        newMix: Bool = false,
        download: RemoteDownloadMark? = nil,
        unavailable: Bool = false
    ) {
        numberLabel.stringValue = number.formatted()
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle?.isEmpty ?? true
        numberLabel.isHidden = isPlaying
        playingIcon.isHidden = !isPlaying
        titleLabel.stringValue = title
        titleLabel.toolTip = title
        badges.apply(newMix: newMix, download: download)
        alphaValue = unavailable ? 0.45 : 1
        titleLabel.font = .systemFont(ofSize: 13, weight: isPlaying ? .semibold : .regular)
        durationLabel.stringValue = PlaybackFormat.duration(duration)
        self.isPlaying = isPlaying
        self.loved = loved
        refreshHeart()
        self.newMix = newMix
        speakSong(download: download)
        speakState()
    }

    /// Changes the song's download mark and nothing else.
    func setDownload(_ download: RemoteDownloadMark?) {
        badges.apply(newMix: newMix, download: download)
        speakSong(download: download)
    }

    private func speakSong(download: RemoteDownloadMark?) {
        let title = titleLabel.stringValue
        let spokenTitle = TrackVersionCopy.accessibilityLabel(title, newMix: newMix, download: download) ?? title
        speak(as: .button, [spokenTitle, subtitleLabel.stringValue, durationLabel.stringValue]
            .filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// Tells VoiceOver whether the song is playing and loved, and offers the heart, which is only drawn under the pointer.
    private func speakState() {
        let state = [isPlaying ? String(localized: "Now playing") : nil, loved ? String(localized: "Loved") : nil]
        setAccessibilityValue(state.compactMap(\.self).joined(separator: ", "))
        offer(loved ? String(localized: "Unlove") : String(localized: "Love")) { [weak self] in self?.onToggleLove?() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let open = onPress ?? onDoubleClick else { return false }
        return press(open)
    }

    func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        numberLabel.isHidden = playing
        playingIcon.isHidden = !playing
        titleLabel.font = .systemFont(ofSize: 13, weight: playing ? .semibold : .regular)
        speakState()
    }

    func setLoved(_ loved: Bool) {
        guard loved != self.loved else { return }
        self.loved = loved
        refreshHeart()
        speakState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = MacColors.fill(0.09).cgColor
        refreshHeart()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard isHovered else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = MacColors.fill(0.09).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = nil
        refreshHeart()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?() ?? super.menu(for: event)
    }

    @objc private func heartClicked() {
        onToggleLove?()
    }

    private func refreshHeart() {
        heartButton.isHidden = !loved && !isHovered
        heartButton.image = NSImage(
            systemSymbolName: loved ? "heart.fill" : "heart",
            accessibilityDescription: loved ? String(localized: "Unlove") : String(localized: "Love")
        )
        heartButton.contentTintColor = loved
            ? NSColor(red: 1, green: 0.28, blue: 0.42, alpha: 1)
            : MacColors.tertiaryLabel
    }
}

/// The line over a disc's or vinyl side's songs: its name, in small capitals
/// tinted with the accent, and how many songs and minutes it holds.
final class DiscHeaderView: NSView {

    init(label: String, count: Int, duration: TimeInterval) {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(
            systemSymbolName: "opticaldisc", accessibilityDescription: nil
        ) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        icon.contentTintColor = .flaccyAccent

        let name = NSTextField(labelWithString: DiscCopy.name(label).localizedUppercase)
        name.font = .systemFont(ofSize: 11, weight: .bold)
        name.textColor = .flaccyAccent

        let minutes = max(Int((duration / 60).rounded()), 1)
        let meta = NSTextField(labelWithString: count == 1
            ? String(localized: "1 song · \(minutes) min").dotsKept
            : String(localized: "\(count) songs · \(minutes) min").dotsKept)
        meta.font = .systemFont(ofSize: 11)
        meta.textColor = MacColors.secondaryLabel
        meta.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [icon, name, spacer, meta])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A rounded surface behind a run of song rows, the Columns layout's block.
final class RoundedRowsView: NSView {

    let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.themedCornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        stack.orientation = .vertical
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        refreshFill()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshFill()
    }

    private func refreshFill() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = MacColors.card(0.06).cgColor
            layer?.borderColor = MacColors.cardEdge().cgColor
        }
    }
}

/// Horizontal shelf of circular similar-artist bubbles that exist in the
/// local library, shared by both detail screens.
final class SimilarArtistsRowView: NSView {

    var onSelectArtist: ((String) -> Void)?

    private let titleLabel = NSTextField(labelWithString: String(localized: "Similar Artists in Your Library"))
    private let stack = NSStackView()
    private var titleLeading: NSLayoutConstraint?
    private var stackLeading: NSLayoutConstraint?

    /// How far the shelf's content sits in from its leading edge.
    var contentInset: CGFloat = 0 {
        didSet {
            titleLeading?.constant = contentInset
            stackLeading?.constant = contentInset
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true

        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        stack.orientation = .horizontal
        stack.spacing = 18
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let titleLeading = titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor)
        let stackLeading = stack.leadingAnchor.constraint(equalTo: leadingAnchor)
        self.titleLeading = titleLeading
        self.stackLeading = stackLeading
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLeading,
            stack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            stackLeading,
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func load(artist: String) {
        Task { [weak self] in
            let similar = await SimilarArtistService.shared.similarArtistsInLibrary(toArtist: artist)
            guard let self else { return }
            self.populate(names: similar.prefix(8).map(\.name))
        }
    }

    private func populate(names: [String]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !names.isEmpty else {
            isHidden = true
            return
        }
        isHidden = false
        for name in names {
            let bubble = ArtistBubbleView(name: name)
            bubble.onClick = { [weak self] in self?.onSelectArtist?(name) }
            stack.addArrangedSubview(bubble)
        }
    }
}

private final class ArtistBubbleView: NSView {

    var onClick: (() -> Void)?

    private let tile = ArtworkTileView()
    private let label = NSTextField(labelWithString: "")

    init(name: String) {
        super.init(frame: .zero)

        tile.followsCoverShape = false
        tile.cornerRadius = 32
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.showPlaceholder(seed: name, shimmering: false)

        label.stringValue = name
        label.toolTip = name
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = MacColors.primaryLabel
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        speak(as: .button, name)

        addSubview(tile)
        addSubview(label)
        NSLayoutConstraint.activate([
            tile.topAnchor.constraint(equalTo: topAnchor),
            tile.centerXAnchor.constraint(equalTo: centerXAnchor),
            tile.widthAnchor.constraint(equalToConstant: 64),
            tile.heightAnchor.constraint(equalToConstant: 64),
            label.topAnchor.constraint(equalTo: tile.bottomAnchor, constant: 6),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: 76),
        ])

        Task { [weak self] in
            if let photo = await ArtistImageService.shared.image(for: name) {
                self?.tile.showImage(photo)
            } else if let album = Library.shared.albums.first(where: { ArtistNames.key($0.artist) == ArtistNames.key(name) }) {
                AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
                    if let image { self?.tile.showImage(image) }
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.onClick?() }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
