import AppKit
import FlaccyCore

/// What the Mac hero shows, as the iPhone's does.
struct MacArtistHeroContent {
    var name: String
    var eyebrow: String?
    var lifeLine: String?
    var metaLine: String
    var standing: String?
    var photo: NSImage?
    var sleeve: NSImage?
    var accent: NSColor
}

/// The one margin of the artist page, so that the name, the sleeve beside it and everything below them share two edges.
enum MacArtistPageMargin {

    /// Below this width the page keeps a smaller margin and the hero a smaller sleeve, so that the name has room.
    static let narrowWidth: CGFloat = 720
    private static let widestBody: CGFloat = 1180

    /// How far the page's words and pictures stand from the sides of a page `width` points wide.
    static func inset(for width: CGFloat) -> CGFloat {
        width < narrowWidth ? 28 : max(40, ((width - widestBody) / 2).rounded(.down))
    }
}

/// The full-bleed top of the artist page: the photo across the window under the name, or a blurred field of the
/// signature sleeve with the sleeve itself at the trailing edge when there is no photo. Always dark, whatever the
/// system appearance, so the words stay readable over any picture.
final class MacArtistHeroView: NSView {

    var onPhotoClick: (() -> Void)?

    /// Lies over the photo without taking its clicks, so that VoiceOver finds the picture and can open it.
    private let photoButton = MacPressView()

    private static let nameSizes: [CGFloat] = [56, 52, 48, 44, 40, 36, 32, 28]
    private static let textBottom: CGFloat = 32
    private static let backButtonBottom: CGFloat = 104

    private let fieldLayer = CAGradientLayer()
    private let imageLayer = CALayer()
    private let blurLayer = CALayer()
    private let scrim = CAGradientLayer()
    private let sleeveTile = ArtworkTileView()
    private let eyebrowLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let lifeLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let standingLabel = NSTextField(labelWithString: "")
    private var heightConstraint: NSLayoutConstraint!
    private var tileSide: NSLayoutConstraint!
    private var tileTrailing: NSLayoutConstraint!
    private var textLeading: NSLayoutConstraint!
    private var textTrailing: NSLayoutConstraint!
    private var hasPhoto = false
    private var offset: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        blurLayer.contentsGravity = .resizeAspectFill
        blurLayer.filters = [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 48]) as Any].compactMap { $0 }
        blurLayer.opacity = 0.75
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        scrim.colors = [
            NSColor.black.withAlphaComponent(0.45).cgColor,
            NSColor.clear.cgColor,
            NSColor.black.withAlphaComponent(0.35).cgColor,
            NSColor.black.withAlphaComponent(0.85).cgColor,
        ]
        scrim.locations = [0, 0.3, 0.6, 1]
        fieldLayer.startPoint = CGPoint(x: 1, y: 0)
        fieldLayer.endPoint = CGPoint(x: 0, y: 1)
        layer?.addSublayer(fieldLayer)
        layer?.addSublayer(blurLayer)
        layer?.addSublayer(imageLayer)
        layer?.addSublayer(scrim)

        photoButton.speak(as: .button, String(localized: "Artist photo"))
        photoButton.onPress = { [weak self] in self?.onPhotoClick?() }
        photoButton.autoresizingMask = [.width, .height]
        photoButton.frame = bounds
        photoButton.isHidden = true
        addSubview(photoButton)

        sleeveTile.cornerRadius = 12
        sleeveTile.translatesAutoresizingMaskIntoConstraints = false
        sleeveTile.isHidden = true
        addSubview(sleeveTile)

        eyebrowLabel.font = .systemFont(ofSize: 12, weight: .bold)
        nameLabel.font = .systemFont(ofSize: 56, weight: .heavy)
        nameLabel.textColor = .white
        nameLabel.wrap(atMost: 2)
        for label in [lifeLabel, metaLabel] {
            label.font = .systemFont(ofSize: 14, weight: .medium)
            label.textColor = NSColor.white.withAlphaComponent(0.85)
        }
        for label in [eyebrowLabel, lifeLabel, metaLabel, standingLabel] { label.wrap(atMost: 2) }
        standingLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        standingLabel.textColor = NSColor.white.withAlphaComponent(0.7)
        let text = NSStackView(views: [eyebrowLabel, nameLabel, lifeLabel, metaLabel, standingLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4
        text.setCustomSpacing(8, after: nameLabel)
        text.keepInsetsAcross()
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)

        heightConstraint = heightAnchor.constraint(equalToConstant: 420)
        tileSide = sleeveTile.widthAnchor.constraint(equalToConstant: 260)
        tileTrailing = trailingAnchor.constraint(equalTo: sleeveTile.trailingAnchor, constant: 40)
        textLeading = text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 40)
        textTrailing = trailingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 40)
        NSLayoutConstraint.activate([
            heightConstraint, tileSide, tileTrailing, textLeading, textTrailing,
            sleeveTile.heightAnchor.constraint(equalTo: sleeveTile.widthAnchor),
            sleeveTile.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -40),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.textBottom),
            nameLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 900),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let height = min(560, max(340, bounds.width * 0.42))
        Self.set(heightConstraint, to: height)
        arrangeWords(heroHeight: height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fieldLayer.frame = bounds
        blurLayer.frame = bounds.insetBy(dx: -96, dy: -96)
        scrim.frame = bounds
        placeImage()
        CATransaction.commit()
    }

    /// Shares the hero's width out between the words and the sleeve, and gives the name the largest size at which no word
    /// of it is cut in two and the lines stay clear of the Back button above them.
    private func arrangeWords(heroHeight: CGFloat) {
        let narrow = bounds.width < MacArtistPageMargin.narrowWidth
        let inset = MacArtistPageMargin.inset(for: bounds.width)
        let side = narrow ? min(Self.tileSide(heroHeight: heroHeight), bounds.width * 0.3).rounded(.down) : Self.tileSide(heroHeight: heroHeight)
        let besideTile = sleeveTile.isHidden ? 0 : side + (narrow ? 20 : 32)
        Self.set(tileSide, to: side)
        Self.set(tileTrailing, to: inset)
        Self.set(textLeading, to: inset)
        Self.set(textTrailing, to: inset + besideTile)
        let size = nameSize(in: min(bounds.width - inset * 2 - besideTile, 900), heroHeight: heroHeight)
        if nameLabel.font?.pointSize != size { nameLabel.font = Self.nameFont(size) }
    }

    private func nameSize(in width: CGFloat, heroHeight: CGFloat) -> CGFloat {
        let others = [eyebrowLabel, lifeLabel, metaLabel, standingLabel].filter { !$0.isHidden }
        let taken = others.reduce(8) { $0 + Self.height(of: $1, in: width) + 4 }
        let room = heroHeight - Self.textBottom - Self.backButtonBottom - taken
        let fitting = Self.nameSizes.first { size in
            let name = NSAttributedString(string: nameLabel.stringValue, attributes: [.font: Self.nameFont(size)])
            let lines = name.boundingRect(with: NSSize(width: width - 4, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
            let row = name.size().height
            return WholeWords.widestPiece(of: name) <= width - 4 && lines.height <= max(min(room, row * 2), row) + 1
        }
        return fitting ?? Self.nameSizes[Self.nameSizes.count - 1]
    }

    private static func nameFont(_ size: CGFloat) -> NSFont {
        .systemFont(ofSize: size, weight: .heavy)
    }

    private static func height(of label: NSTextField, in width: CGFloat) -> CGFloat {
        label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? 0
    }

    private static func set(_ constraint: NSLayoutConstraint, to value: CGFloat) {
        if abs(constraint.constant - value) > 0.5 { constraint.constant = value }
    }

    /// The sleeve tile keeps clear of the toolbar that floats over the hero's top edge.
    private static func tileSide(heroHeight: CGFloat) -> CGFloat {
        min(260, max(140, heroHeight - 40 - 96))
    }

    /// The photo drifts down at half the scroll's pace, so it seems to sit behind the page.
    func follow(offset: CGFloat) {
        self.offset = max(0, offset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeImage()
        CATransaction.commit()
    }

    private func placeImage() {
        imageLayer.frame = CGRect(x: 0, y: offset * 0.5, width: bounds.width, height: bounds.height)
    }

    func configure(_ content: MacArtistHeroContent) {
        eyebrowLabel.attributedStringValue = NSAttributedString(
            string: (content.eyebrow ?? "").localizedUppercase,
            attributes: [.kern: 1.4, .foregroundColor: content.accent, .font: NSFont.systemFont(ofSize: 12, weight: .bold)]
        )
        eyebrowLabel.isHidden = content.eyebrow == nil
        nameLabel.stringValue = content.name
        lifeLabel.stringValue = content.lifeLine ?? ""
        lifeLabel.isHidden = content.lifeLine == nil
        metaLabel.stringValue = content.metaLine
        metaLabel.isHidden = content.metaLine.isEmpty
        standingLabel.stringValue = content.standing ?? ""
        standingLabel.isHidden = content.standing == nil
        hasPhoto = content.photo != nil
        imageLayer.contents = content.photo
        imageLayer.isHidden = !hasPhoto
        photoButton.isHidden = !hasPhoto
        blurLayer.contents = hasPhoto ? nil : content.sleeve
        sleeveTile.isHidden = hasPhoto || content.sleeve == nil
        if let sleeve = content.sleeve, !hasPhoto { sleeveTile.showImage(sleeve) }
        paintField(accent: content.accent, visible: !hasPhoto && content.sleeve == nil)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([content.eyebrow, content.name, content.lifeLine, content.metaLine, content.standing].compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
    }

    /// With neither a photo nor a sleeve the hero is a wash of the page's accent fading to black, never a flat void.
    private func paintField(accent: NSColor, visible: Bool) {
        let tint = accent.usingColorSpace(.sRGB) ?? accent
        fieldLayer.colors = [
            tint.blended(withFraction: 0.35, of: .black)?.cgColor ?? tint.cgColor,
            tint.blended(withFraction: 0.75, of: .black)?.cgColor ?? NSColor.black.cgColor,
            NSColor.black.cgColor,
        ]
        fieldLayer.locations = [0, 0.55, 1]
        fieldLayer.isHidden = !visible
    }

    override func mouseUp(with event: NSEvent) {
        guard hasPhoto, event.clickCount == 1 else { return }
        onPhotoClick?()
    }

    override func resetCursorRects() {
        if hasPhoto { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

/// A capsule that reads as selected in the page's accent: a Top Songs view or a discography shelf.
final class MacChoiceChip: NSControl {

    var onClick: (() -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var selected = false
    private var accent: NSColor = .flaccyAccent
    private var hovered = false

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        label.stringValue = title
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(selected: Bool, accent: NSColor) {
        self.selected = selected
        self.accent = accent
        setAccessibilityValue(selected ? 1 : 0)
        redraw()
    }

    /// The chosen chip's word is dark on the pale accent a cover gives the page and white on a deep one, a theme's or the
    /// system's own.
    private func redraw() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = selected ? accent.cgColor : MacColors.fill(hovered ? 0.16 : 0.1, light: hovered ? 0.1 : 0.06).cgColor
            label.textColor = selected ? NSColor(ThemeInk(ThemeColor(accent).legibleForeground)) : MacColors.primaryLabel
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; redraw() }
    override func mouseExited(with event: NSEvent) { hovered = false; redraw() }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// A section's title with optional chips beneath and a text button at the trailing end.
final class MacArtistHeading: NSView {

    var onChip: ((Int) -> Void)?
    var onTrailing: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let trailingButton = NSButton(title: "", target: nil, action: nil)
    private let chips = MacWrapView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.setAccessibilityRole(.staticText)
        titleLabel.wrap(atMost: 2)
        titleLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(740), for: .horizontal)
        trailingButton.isBordered = false
        trailingButton.font = .systemFont(ofSize: 13, weight: .semibold)
        trailingButton.contentTintColor = MacColors.secondaryLabel
        trailingButton.target = self
        trailingButton.action = #selector(trailingClicked)
        trailingButton.isHidden = true
        let titleRow = NSStackView(views: [titleLabel, NSView(), trailingButton])
        titleRow.orientation = .horizontal
        titleRow.alignment = .firstBaseline
        let column = NSStackView(views: [titleRow, chips])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            titleRow.widthAnchor.constraint(equalTo: column.widthAnchor),
            chips.widthAnchor.constraint(equalTo: column.widthAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, chips titles: [String] = [], selected: Int = 0, accent: NSColor = .flaccyAccent, trailing: String? = nil) {
        titleLabel.stringValue = title
        trailingButton.title = trailing ?? ""
        trailingButton.isHidden = trailing == nil
        chips.isHidden = titles.count < 2
        chips.set(titles.enumerated().map { index, chipTitle in
            let chip = MacChoiceChip(title: chipTitle)
            chip.set(selected: index == selected, accent: accent)
            chip.onClick = { [weak self] in self?.onChip?(index) }
            return chip
        })
    }

    @objc private func trailingClicked() {
        onTrailing?()
    }
}

/// Views of one width laid out in rows that wrap to the available width, as tall as their rows.
final class MacFlowGridView: NSView {

    var itemWidth: CGFloat = 150 { didSet { needsLayout = true } }
    var spacing: CGFloat = 20
    var rowSpacing: CGFloat = 22
    private var height: CGFloat = 0

    override var isFlipped: Bool { true }

    func set(_ views: [NSView]) {
        subviews.forEach { $0.removeFromSuperview() }
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func layout() {
        super.layout()
        let fromTheRight = userInterfaceLayoutDirection == .rightToLeft
        let columns = max(1, Int((bounds.width + spacing) / (itemWidth + spacing)))
        var y: CGFloat = 0
        var index = 0
        while index < subviews.count {
            let row = subviews[index..<min(index + columns, subviews.count)]
            let rowHeight = row.map { $0.fittingSize.height }.max() ?? 0
            for (column, view) in row.enumerated() {
                let start = CGFloat(column) * (itemWidth + spacing)
                view.frame = NSRect(x: fromTheRight ? bounds.width - start - itemWidth : start, y: y, width: itemWidth, height: rowHeight)
            }
            y += rowHeight + rowSpacing
            index += columns
        }
        let total = subviews.isEmpty ? 0 : y - rowSpacing
        if abs(total - height) > 0.5 {
            height = total
            invalidateIntrinsicContentSize()
        }
    }
}

/// Views at their own fitting size, left to right, wrapping onto a new line when the next one would overflow:
/// the About section's link chips.
final class MacWrapView: NSView {

    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8
    private var height: CGFloat = 0

    override var isFlipped: Bool { true }

    var isEmpty: Bool { subviews.isEmpty }

    func set(_ views: [NSView]) {
        subviews.forEach { $0.removeFromSuperview() }
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func layout() {
        super.layout()
        let rtl = userInterfaceLayoutDirection == .rightToLeft
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.fittingSize
            let width = min(size.width, bounds.width)
            if x > 0, x + width > bounds.width {
                x = 0
                y += lineHeight + rowSpacing
                lineHeight = 0
            }
            let originX = rtl ? bounds.width - x - width : x
            view.frame = NSRect(x: originX, y: y, width: width, height: size.height)
            x += width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        let total = subviews.isEmpty ? 0 : y + lineHeight
        if abs(total - height) > 0.5 {
            height = total
            invalidateIntrinsicContentSize()
        }
    }
}

/// Latest Release or Your Most Played: the cover beside an accent eyebrow, the title and a detail line.
final class MacArtistFeatureCard: NSView {

    var onOpen: (() -> Void)?

    private let album: Album
    private let tile = ArtworkTileView()

    init(album: Album, eyebrow: String, detail: String, accent: NSColor) {
        self.album = album
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.borderWidth = 0.5
        tile.cornerRadius = 8
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.showPlaceholder(seed: album.id, shimmering: true)
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            if let image { self?.tile.showImage(image) } else { self?.tile.stopShimmer() }
        }
        let eyebrowLabel = NSTextField(labelWithString: "")
        eyebrowLabel.attributedStringValue = NSAttributedString(
            string: eyebrow.localizedUppercase,
            attributes: [
                .kern: 1.0, .foregroundColor: MacColors.words(inAccent: accent), .font: NSFont.systemFont(ofSize: 11, weight: .bold),
            ]
        )
        let titleLabel = NSTextField(wrappingLabelWithString: album.title)
        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.wrap(atMost: 2)
        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = MacColors.secondaryLabel
        let words = NSStackView(views: [eyebrowLabel, titleLabel, detailLabel])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 4
        let row = NSStackView(views: [tile, words])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        row.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 16)
        row.keepInsetsAcross()
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 88),
            tile.heightAnchor.constraint(equalToConstant: 88),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(eyebrow): \(album.title), \(detail)")
        refreshFill()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func refreshFill() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = MacColors.card(0.07).cgColor
            layer?.borderColor = MacColors.cardEdge().cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshFill()
    }

    override func mouseUp(with event: NSEvent) { onOpen?() }
    override func accessibilityPerformPress() -> Bool { onOpen?(); return true }
    override func menu(for event: NSEvent) -> NSMenu? { MacTrackMenuFactory.menu(for: album, anchor: self) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// A member, a band a person plays in or an artist fans also like, as a round portrait over a few lines.
final class MacArtistPortraitView: NSView {

    static let width: CGFloat = 128
    static let side: CGFloat = 104

    var onOpen: (() -> Void)?

    /// `photo` is a member's Wikimedia Commons portrait; `searchesByName` asks the library's artist photo search
    /// instead, for an artist the library holds. With neither the placeholder stays, never a guessed face.
    init(name: String, detail: String?, years: String?, photo: URL? = nil, searchesByName: Bool = false) {
        super.init(frame: .zero)
        let tile = ArtworkTileView()
        tile.followsCoverShape = false
        tile.cornerRadius = Self.side / 2
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.showPlaceholder(seed: name, shimmering: false)
        if let photo {
            Task { [weak tile] in
                if let image = await ArtistPortraitService.shared.image(photo) { tile?.showImage(image) }
            }
        } else if searchesByName {
            Task { [weak tile] in
                if let image = await ArtistImageService.shared.image(for: name) { tile?.showImage(image) }
            }
        }
        let nameLabel = NSTextField(wrappingLabelWithString: name)
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.textColor = MacColors.primaryLabel
        nameLabel.alignment = .center
        nameLabel.wrap(atMost: 2)
        let lines = [nameLabel] + [detail, years].compactMap { text -> NSTextField? in
            guard let text else { return nil }
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 11.5)
            label.textColor = MacColors.secondaryLabel
            label.alignment = .center
            label.wrap(atMost: 2)
            return label
        }
        let stack = NSStackView(views: [tile] + lines)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 3
        stack.setCustomSpacing(10, after: tile)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            tile.widthAnchor.constraint(equalToConstant: Self.side),
            tile.heightAnchor.constraint(equalToConstant: Self.side),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ] + lines.map { $0.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor) })
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel([name, detail, years].compactMap { $0 }.joined(separator: ", "))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseUp(with event: NSEvent) { onOpen?() }
    override func accessibilityPerformPress() -> Bool { onOpen?(); return true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// One labelled fact of the About section.
final class MacArtistFactView: NSView {

    init(_ fact: ArtistPageCopy.Fact) {
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: "")
        label.attributedStringValue = NSAttributedString(
            string: fact.label.localizedUppercase,
            attributes: [.kern: 0.8, .foregroundColor: MacColors.secondaryLabel, .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold)]
        )
        let value = NSTextField(wrappingLabelWithString: fact.value)
        value.font = .systemFont(ofSize: 14, weight: .medium)
        value.textColor = MacColors.primaryLabel
        value.isSelectable = true
        let stack = NSStackView(views: [label, value])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            value.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// The story under About: six lines until Read More, the pages it opens beneath it, Grokipedia before Wikipedia,
/// each wearing its own mark. Its lines end where they are still easy to read, however wide the page is, so its wish to
/// fill the page must rank below the page's own wish for the window's width (999), or it holds the whole page at its width.
final class MacArtistStoryView: NSView {

    private static let longestLine: CGFloat = 760

    var onToggle: (() -> Void)?
    var onLink: ((URL) -> Void)?

    private let body = NSTextField(wrappingLabelWithString: "")
    private let moreButton = NSButton(title: "", target: nil, action: nil)
    private let linksStack = NSStackView()
    private var links: [ArtistStoryLink] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        body.font = .systemFont(ofSize: 14.5)
        body.textColor = MacColors.primaryLabel
        body.isSelectable = true
        moreButton.isBordered = false
        moreButton.font = .systemFont(ofSize: 13, weight: .semibold)
        moreButton.target = self
        moreButton.action = #selector(toggle)
        linksStack.orientation = .horizontal
        linksStack.spacing = 16
        let footer = NSStackView(views: [moreButton, NSView(), linksStack])
        footer.orientation = .horizontal
        let stack = NSStackView(views: [body, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let filling = stack.widthAnchor.constraint(equalTo: widthAnchor)
        filling.priority = NSLayoutConstraint.Priority(900)
        NSLayoutConstraint.activate([
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            body.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: Self.longestLine),
            filling,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, expanded: Bool, links: [ArtistStoryLink]) {
        let style = NSParagraphStyle.endingLinesLikeALabel()
        style.lineSpacing = 3
        style.paragraphSpacing = 10
        body.attributedStringValue = NSAttributedString(string: text, attributes: [
            .paragraphStyle: style, .font: NSFont.systemFont(ofSize: 14.5), .foregroundColor: MacColors.primaryLabel,
        ])
        body.maximumNumberOfLines = expanded ? 0 : 6
        moreButton.title = expanded ? String(localized: "Show Less") : String(localized: "Read More")
        moreButton.isHidden = !(text.count > 420 || text.contains("\n\n"))
        guard links != self.links else { return }
        self.links = links
        linksStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, link) in links.enumerated() { linksStack.addArrangedSubview(linkButton(link, tag: index)) }
        linksStack.isHidden = links.isEmpty
    }

    /// One page under the story: its brand mark before the name, or the name before an arrow for a page without one.
    private func linkButton(_ link: ArtistStoryLink, tag: Int) -> NSButton {
        let button = NSButton(title: link.label, target: self, action: #selector(openLink(_:)))
        button.isBordered = false
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        button.contentTintColor = MacColors.secondaryLabel
        button.tag = tag
        if let mark = link.mark.flatMap({ NSImage.brandMark($0, side: 15) }) {
            button.image = mark
            button.imagePosition = .imageLeading
        } else {
            button.image = NSImage(systemSymbolName: "arrow.up.forward", accessibilityDescription: nil)
            button.imagePosition = .imageTrailing
        }
        button.toolTip = link.url.absoluteString
        return button
    }

    @objc private func toggle() { onToggle?() }

    @objc private func openLink(_ sender: NSButton) {
        guard links.indices.contains(sender.tag) else { return }
        onLink?(links[sender.tag].url)
    }
}

extension NSImage {

    /// A brand mark from the asset catalog (`brand-grokipedia`, `brand-wikipedia`) at `side` points square, as a
    /// template so it takes the tint of the text beside it.
    static func brandMark(_ name: String, side: CGFloat) -> NSImage? {
        guard let source = NSImage(named: name)?.copy() as? NSImage else { return nil }
        source.size = NSSize(width: side, height: side)
        source.isTemplate = true
        return source
    }
}

/// A link out to the artist's own corners of the web.
final class MacArtistLinkChip: NSControl {

    var onClick: (() -> Void)?
    private let url: URL

    init(kind: ArtistLinkKind, url: URL) {
        self.url = url
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: ArtistPageCopy.linkSymbol(kind), accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        icon.contentTintColor = MacColors.primaryLabel
        let label = NSTextField(labelWithString: ArtistPageCopy.link(kind))
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = MacColors.primaryLabel
        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 14)
        stack.keepInsetsAcross()
        let host = MacLiquidGlass.surface(hosting: stack, cornerRadius: 15)
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        toolTip = url.absoluteString
        setAccessibilityElement(true)
        setAccessibilityRole(.link)
        setAccessibilityLabel(ArtistPageCopy.link(kind))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseUp(with event: NSEvent) { onClick?() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let copy = NSMenuItem(title: String(localized: "Copy Link"), action: #selector(copyLink), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        return menu
    }

    @objc private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }
}
