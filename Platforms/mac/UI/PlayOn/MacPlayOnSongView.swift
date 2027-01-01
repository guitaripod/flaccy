import AppKit

/// A song and the device it is on, in the Play On popover: the cover, the title and artist, and under them the device with
/// moving bars while it plays.
final class MacPlayOnSongView: NSView {

    struct Model: Equatable {
        var title: String
        var artist: String
        var album: String
        var place: String
        var symbol: String
        var isPlaying: Bool
    }

    private let cover = ArtworkTileView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private let placeIcon = NSImageView()
    private let placeLabel = NSTextField(labelWithString: "")
    private let bars = PlayingBarsView()
    private var model: Model?
    private var coverKey: String?

    init(coverSide: CGFloat) {
        super.init(frame: .zero)
        cover.cornerRadius = coverSide > 50 ? 10 : 7
        titleLabel.font = .systemFont(ofSize: coverSide > 50 ? 15 : 13, weight: .semibold)
        artistLabel.font = .systemFont(ofSize: 12)
        artistLabel.textColor = .secondaryLabelColor
        placeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        placeLabel.textColor = .flaccyAccent
        placeIcon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        placeIcon.contentTintColor = .flaccyAccent
        bars.tint = .flaccyAccent
        for label in [titleLabel, artistLabel, placeLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let place = NSStackView(views: [placeIcon, placeLabel, bars])
        place.spacing = 5
        place.alignment = .centerY
        let words = NSStackView(views: [titleLabel, artistLabel, place])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        words.setCustomSpacing(4, after: artistLabel)
        words.setHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [cover, words])
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: coverSide),
            cover.heightAnchor.constraint(equalToConstant: coverSide),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ model: Model) {
        guard model != self.model else { return }
        let wasPlaying = self.model?.isPlaying ?? false
        self.model = model
        titleLabel.stringValue = model.title
        titleLabel.toolTip = model.title
        artistLabel.stringValue = model.artist
        artistLabel.isHidden = model.artist.isEmpty
        placeLabel.stringValue = model.place
        placeIcon.image = NSImage(systemSymbolName: model.symbol, accessibilityDescription: nil)
        bars.isHidden = !model.isPlaying
        if model.isPlaying != wasPlaying { bars.setPlaying(model.isPlaying) }
        showCover(of: model)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { bars.setPlaying(model?.isPlaying ?? false) }
    }

    private func showCover(of model: Model) {
        let key = "\(model.album)\u{0}\(model.artist)"
        guard key != coverKey else { return }
        coverKey = key
        cover.showPlaceholder(seed: key, shimmering: false)
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: model.album, artist: model.artist) { [weak self] image in
            guard let self, self.coverKey == key, let image else { return }
            self.cover.showImage(image)
        }
    }
}

/// Music that is on another device, with the two things that can be done with it under it: working it from here, or moving it
/// to this Mac.
final class MacPlayOnElsewhereCard: NSView {

    var onControl: (() -> Void)?
    var onPlayHere: (() -> Void)?
    let song = MacPlayOnSongView(coverSide: 46)
    private let control = NSButton(title: PlayOnCopy.control, target: nil, action: nil)
    private let playHere = NSButton(title: PlayOnCopy.playHere, target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    init(device: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        for (button, symbol, action) in [
            (control, PlayOnCopy.controlSymbol, #selector(controlPressed)), (playHere, PlayOnCopy.playHereSymbol, #selector(playHerePressed)),
        ] {
            button.bezelStyle = .push
            button.controlSize = .large
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.target = self
            button.action = action
        }
        control.setAccessibilityIdentifier("playOn.control.\(device)")
        playHere.setAccessibilityIdentifier("playOn.playHere.\(device)")
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let buttons = NSStackView(views: [control, playHere])
        buttons.distribution = .fillEqually
        buttons.spacing = 8
        let stack = NSStackView(views: [song, buttons])
        stack.orientation = .vertical
        stack.spacing = 10
        for view in [stack, spinner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            song.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            spinner.trailingAnchor.constraint(equalTo: song.trailingAnchor),
            spinner.centerYAnchor.constraint(equalTo: song.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
    }

    func show(isComing: Bool, canAct: Bool) {
        if isComing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        for button in [control, playHere] { button.isEnabled = canAct }
    }

    @objc private func controlPressed() { onControl?() }

    @objc private func playHerePressed() { onPlayHere?() }
}
