import AppKit
import FlaccyCore

/// How the song reaches the person, in three stops under the Sound settings' one-sentence verdict.
final class MacBehindTheSongSoundCard: MacBehindTheSongCardView {

    private let verdict = MacBehindTheSongCardView.label(size: 14, weight: .semibold)
    private let stops = NSStackView()
    private var icons: [NSImageView] = []
    var onOpen: (() -> Void)?

    init() {
        super.init(card: .sound)
        stops.orientation = .vertical
        stops.alignment = .leading
        stops.spacing = 8
        addLabel(verdict)
        content.addArrangedSubview(stops)
        stops.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(10, after: verdict)
        setFooter(EqualizerCopy.title) { [weak self] in self?.onOpen?() }
    }

    func show(_ path: SignalPathSummary) {
        verdict.stringValue = SignalPathSummary.sentence(for: path.verdict)
        stops.arrangedSubviews.forEach { $0.removeFromSuperview() }
        icons.removeAll()
        let rows: [(String, String, String?)] = [
            ("waveform", path.source, path.sourceDetail),
            (path.isUntouched ? "checkmark.seal" : "slider.vertical.3", path.processing, path.processingDetail),
            (SignalPathSummary.symbolName(for: path.outputKind), path.output, path.outputDetail),
        ]
        for (symbol, title, detail) in rows {
            let row = stop(symbol: symbol, title: title, detail: detail)
            stops.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stops.widthAnchor).isActive = true
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(([verdict.stringValue] + rows.map { [$0.1, $0.2].compactMap { $0 }.joined(separator: ", ") }).joined(separator: ". "))
    }

    private func stop(symbol: String, title: String, detail: String?) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        icon.contentTintColor = accent
        icon.translatesAutoresizingMaskIntoConstraints = false
        icons.append(icon)
        let titleLabel = Self.label(size: 13, weight: .semibold)
        titleLabel.stringValue = title
        let detailLabel = Self.label(size: 11, weight: .regular, color: .secondaryLabelColor)
        detailLabel.stringValue = detail ?? ""
        detailLabel.isHidden = detail == nil
        let texts = NSStackView(views: [titleLabel, detailLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        let row = NSStackView(views: [icon, texts])
        row.alignment = .top
        row.spacing = 10
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.widthAnchor.constraint(equalTo: texts.widthAnchor),
            detailLabel.widthAnchor.constraint(equalTo: texts.widthAnchor),
        ])
        return row
    }

    override func accentDidChange() {
        for icon in icons { icon.contentTintColor = accent }
    }
}

/// The artist: their picture and who they are, where they stand in the person's listening and library, the opening
/// of their Wikipedia article, and the way to their page.
final class MacBehindTheSongArtistCard: MacBehindTheSongCardView {

    private let portrait = NSImageView()
    private let name = MacBehindTheSongCardView.label(size: 17, weight: .bold, lines: 2)
    private let eyebrow = MacBehindTheSongCardView.label(size: 10, weight: .bold, color: .secondaryLabelColor, lines: 1)
    private let life = MacBehindTheSongCardView.label(size: 11, weight: .medium, color: .secondaryLabelColor)
    private let standing = MacBehindTheSongCardView.label(size: 13, weight: .semibold)
    private let library = MacBehindTheSongCardView.label(size: 11, weight: .medium, color: .secondaryLabelColor)
    private let story = MacBehindTheSongCardView.label(size: 12, weight: .regular, color: .secondaryLabelColor, lines: 7)
    private var imageTask: Task<Void, Never>?
    private var shownArtist: String?
    private var shownName = ""
    var onOpen: ((String) -> Void)?

    init() {
        super.init(card: .artist)
        portrait.wantsLayer = true
        portrait.layer?.cornerRadius = 26
        portrait.layer?.masksToBounds = true
        portrait.imageScaling = .scaleProportionallyUpOrDown
        portrait.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            portrait.widthAnchor.constraint(equalToConstant: 52),
            portrait.heightAnchor.constraint(equalToConstant: 52),
        ])
        let names = NSStackView(views: [eyebrow, name, life])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 1
        let top = NSStackView(views: [portrait, names])
        top.spacing = 12
        top.alignment = .centerY
        content.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        for label in [eyebrow, name, life] { label.widthAnchor.constraint(equalTo: names.widthAnchor).isActive = true }
        addLabel(standing)
        addLabel(library)
        addLabel(story)
        content.setCustomSpacing(10, after: top)
        content.setCustomSpacing(1, after: standing)
        content.setCustomSpacing(8, after: library)
        setFooter(BehindTheSongCopy.openArtist) { [weak self] in
            guard let self else { return }
            onOpen?(shownName)
        }
    }

    func show(_ notes: BehindTheSongArtist) {
        shownName = notes.name
        name.stringValue = notes.name
        eyebrow.stringValue = notes.eyebrow?.localizedUppercase ?? ""
        eyebrow.isHidden = notes.eyebrow == nil
        life.stringValue = notes.lifeLine ?? ""
        life.isHidden = notes.lifeLine == nil
        standing.stringValue = BehindTheSongCopy.artistStanding(notes) ?? ""
        standing.isHidden = standing.stringValue.isEmpty
        library.stringValue = BehindTheSongCopy.artistLibrary(notes) ?? ""
        library.isHidden = library.stringValue.isEmpty
        story.stringValue = notes.story ?? ""
        story.isHidden = notes.story == nil
        loadPortrait(of: notes.name)
    }

    private func loadPortrait(of artist: String) {
        guard artist != shownArtist else { return }
        shownArtist = artist
        imageTask?.cancel()
        portrait.image = NSImage(systemSymbolName: "music.microphone", accessibilityDescription: nil)
        portrait.imageScaling = .scaleNone
        portrait.contentTintColor = .tertiaryLabelColor
        imageTask = Task { [weak self] in
            let image = await MacArtistImageService.shared.image(for: artist)
            guard let self, !Task.isCancelled, self.shownArtist == artist, let image else { return }
            self.portrait.imageScaling = .scaleProportionallyUpOrDown
            self.portrait.image = image
        }
    }

    override func layout() {
        super.layout()
        portrait.layer?.backgroundColor = MacColors.fill(0.1, light: 0.06).cgColor(for: effectiveAppearance)
    }
}

/// The song's facts as the library has them, each a quiet name over its value, and the way into Get Info.
final class MacBehindTheSongCreditsCard: MacBehindTheSongCardView {

    var onOpen: (() -> Void)?

    init() {
        super.init(card: .credits)
        content.spacing = 8
        setFooter(BehindTheSongCopy.getInfo) { [weak self] in self?.onOpen?() }
    }

    func show(_ credits: [CreditLine]) {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in credits {
            let role = Self.label(size: 10, weight: .semibold, color: .secondaryLabelColor, lines: 1)
            role.stringValue = BehindTheSongCopy.role(line.role)
            let value = Self.label(size: 13, weight: .medium)
            value.stringValue = BehindTheSongCopy.value(line.value)
            value.isSelectable = true
            let pair = NSStackView(views: [role, value])
            pair.orientation = .vertical
            pair.alignment = .leading
            pair.spacing = 1
            content.addArrangedSubview(pair)
            NSLayoutConstraint.activate([
                pair.widthAnchor.constraint(equalTo: content.widthAnchor),
                role.widthAnchor.constraint(equalTo: pair.widthAnchor),
                value.widthAnchor.constraint(equalTo: pair.widthAnchor),
            ])
        }
    }
}

/// What plays after this song: the next few, each a click away, and the rest of the queue counted.
final class MacBehindTheSongUpNextCard: MacBehindTheSongCardView {

    var onPlay: ((Int) -> Void)?
    var onOpen: (() -> Void)?

    init() {
        super.init(card: .upNext)
        content.spacing = 2
        setFooter(BehindTheSongCopy.openQueue) { [weak self] in self?.onOpen?() }
    }

    func show(_ tracks: [Track], total: Int) {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (offset, track) in tracks.enumerated() {
            let row = MacBehindTheSongTrackRow(track: track) { [weak self] in self?.onPlay?(offset) }
            content.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        let rest = total - tracks.count
        guard rest > 0 else { return }
        let more = Self.label(size: 11, weight: .medium, color: .secondaryLabelColor)
        more.stringValue = BehindTheSongCopy.moreInQueue(rest)
        addLabel(more)
    }
}

/// One song in Up Next: its cover, title and artist, lit under the pointer, played on a click.
final class MacBehindTheSongTrackRow: NSControl {

    private let handler: () -> Void
    private var hovering = false { didSet { needsDisplay = true } }

    init(track: Track, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        let art = NSImageView()
        art.wantsLayer = true
        art.layer?.cornerRadius = 5
        art.layer?.masksToBounds = true
        art.imageScaling = .scaleProportionallyUpOrDown
        art.image = track.artwork ?? AlbumArtworkCache.shared.thumbnail(forAlbum: track.albumTitle, artist: track.artist)
        if art.image == nil {
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak art] image in
                guard let art, art.image == nil else { return }
                art.image = image
            }
        }
        art.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: track.title)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let artist = NSTextField(labelWithString: BehindTheSongCopy.upNextLine(track))
        artist.font = .systemFont(ofSize: 11)
        artist.textColor = .secondaryLabelColor
        artist.lineBreakMode = .byTruncatingTail
        artist.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let texts = NSStackView(views: [title, artist])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 0
        let stack = NSStackView(views: [art, texts])
        stack.spacing = 10
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            art.widthAnchor.constraint(equalToConstant: 34),
            art.heightAnchor.constraint(equalToConstant: 34),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(track.title), \(track.artist)")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = hovering ? MacColors.fill(0.08, light: 0.06).cgColor(for: effectiveAppearance) : NSColor.clear.cgColor
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        handler()
    }

    override func accessibilityPerformPress() -> Bool {
        handler()
        return true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
