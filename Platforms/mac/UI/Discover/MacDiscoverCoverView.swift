import AppKit
import FlaccyCore

/// A cover of Discover's on the Mac: the colour it is mostly in until it comes, then the picture, decoded to the pixels it
/// takes. An album without one shows its name on a colour of its own.
final class MacDiscoverCoverView: NSView {

    private let radius: CGFloat
    private let clip = CALayer()
    private var blank: MacDiscoverBlankCover?
    private var loading: Task<Void, Never>?
    private var album: Discover.Album?
    private var shown: String?
    private var shownPixels = 0

    private(set) var picture: CGImage?
    /// Called with the picture once it is there, for a page that takes its colours from it.
    var onPicture: ((CGImage) -> Void)? {
        didSet { picture.map { onPicture?($0) } }
    }

    init(radius: CGFloat, hasShadow: Bool = false) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        clip.contentsGravity = .resizeAspectFill
        layer?.addSublayer(clip)
        if hasShadow {
            layer?.masksToBounds = false
            layer?.shadowColor = NSColor.black.cgColor
        }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = bounds
        clip.cornerRadius = ThemeShape.coverRadius(radius, side: min(bounds.width, bounds.height))
        if layer?.shadowColor != nil {
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: clip.cornerRadius, cornerHeight: clip.cornerRadius, transform: nil)
        }
        blank?.frame = bounds
        CATransaction.commit()
        if let album, bounds.width > 0 { show(album, side: bounds.width) }
    }

    /// How deep the cover's shadow falls: 0 at rest and 1 lifted under the pointer.
    func cast(_ depth: CGFloat) {
        layer?.shadowOpacity = Float(0.2 + 0.22 * depth)
        layer?.shadowRadius = 6 + 8 * depth
        layer?.shadowOffset = CGSize(width: 0, height: -3 - 5 * depth)
    }

    /// Shows the cover of `album` where it is `side` points wide. As the cover grows the picture it has stands, and a sharper
    /// one is asked for only once it is needed.
    func show(_ album: Discover.Album, side: CGFloat) {
        let pixels = Int((side * (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)).rounded(.up))
        let wanted = album.art.isEmpty ? album.id : album.art
        let isSame = wanted == shown
        if isSame, album.art.isEmpty ? pixels == shownPixels : pixels * 10 <= shownPixels * 11 && shownPixels * 5 <= pixels * 9 { return }
        if isSame { loading?.cancel() } else { reset() }
        (self.album, shown, shownPixels) = (album, wanted, pixels)
        clip.backgroundColor = album.colour == 0 ? MacColors.fill(0.12).cgColor : NSColor(cover: album.colour).cgColor
        guard !album.art.isEmpty else { return showBlank(album, side: side) }
        blank?.isHidden = true
        if let held = DiscoverCovers.shared.held(album.art, pixels: pixels) { return take(held, of: wanted, fades: false) }
        loading = Task { [weak self] in
            guard let cover = await DiscoverCovers.shared.cover(album.art, pixels: pixels), !Task.isCancelled else { return }
            self?.take(cover, of: wanted, fades: !isSame)
        }
    }

    private func showBlank(_ album: Discover.Album, side: CGFloat) {
        let view = blank ?? MacDiscoverBlankCover()
        if blank == nil {
            blank = view
            addSubview(view)
            view.frame = bounds
        }
        view.isHidden = false
        view.show(album, side: side, radius: radius)
    }

    private func take(_ cover: CGImage, of wanted: String, fades: Bool) {
        guard shown == wanted else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fades, window != nil {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.2
            clip.add(transition, forKey: "cover")
        }
        clip.contents = cover
        CATransaction.commit()
        picture = cover
        onPicture?(cover)
    }

    func reset() {
        loading?.cancel()
        loading = nil
        album = nil
        shown = nil
        picture = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.contents = nil
        CATransaction.commit()
    }
}

extension NSColor {

    /// The colour a cover is mostly in, as the catalogue writes it: 0xRRGGBB.
    convenience init(cover packed: UInt32) {
        self.init(
            srgbRed: CGFloat(packed >> 16 & 0xFF) / 255, green: CGFloat(packed >> 8 & 0xFF) / 255, blue: CGFloat(packed & 0xFF) / 255, alpha: 1
        )
    }
}

/// The cover of an album nobody has a picture of: its name and its artist on a colour of its own, so a wall of albums has no
/// holes. Too small for words it carries a note.
final class MacDiscoverBlankCover: NSView {

    /// The narrowest cover words are read on.
    private static let leastForWords: CGFloat = 96

    private var gradient: CAGradientLayer?
    private let words = NSTextField(wrappingLabelWithString: "")
    private let note = NSImageView()
    private var radius: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        words.isSelectable = false
        words.wrap(atMost: 6)
        note.imageScaling = .scaleProportionallyUpOrDown
        note.image = MacSymbolImage.image("music.note")
        note.contentTintColor = .white.withAlphaComponent(0.5)
        addSubview(words)
        addSubview(note)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = ThemeShape.coverRadius(radius, side: min(bounds.width, bounds.height))
        gradient?.frame = bounds
        CATransaction.commit()
        let height = min(words.sizeThatFits(NSSize(width: bounds.width - 20, height: .greatestFiniteMagnitude)).height, bounds.height - 42)
        words.frame = NSRect(x: 10, y: bounds.height - 12 - height, width: bounds.width - 20, height: height)
        let side = bounds.width * 0.36
        note.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    }

    func show(_ album: Discover.Album, side: CGFloat, radius: CGFloat) {
        self.radius = radius
        gradient?.removeFromSuperlayer()
        let fresh = PlaceholderGradient.layer(seed: album.id)
        layer?.insertSublayer(fresh, at: 0)
        gradient = fresh
        words.isHidden = side < Self.leastForWords
        note.isHidden = !words.isHidden
        let text = NSMutableAttributedString(string: album.title, attributes: [
            .font: NSFont.systemFont(ofSize: (side * 0.105).rounded(), weight: .bold), .foregroundColor: NSColor.white,
        ])
        text.append(NSAttributedString(string: "\n\(album.credit)", attributes: [
            .font: NSFont.systemFont(ofSize: (side * 0.08).rounded(), weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.72),
        ]))
        words.attributedStringValue = text
        needsLayout = true
    }
}
