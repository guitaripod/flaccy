import AppKit
import FlaccyCore

/// Get It on the Mac: the places that sell or give an album in a popover at the button that asked, those that have a page
/// for it before those that are searched, and files before discs. Each opens in the browser; Flaccy names no price and
/// sells nothing. Above them stands the way to say that nothing has to be got, for an album that is on a disc or somewhere
/// else the library does not see.
final class MacDiscoverOffersViewController: NSViewController {

    private static let width: CGFloat = 340
    private static let pad: CGFloat = 16

    private let model: DiscoverAlbumModel
    private let onOwn: (Bool) -> Void
    private let ground = MacKeysGround(frame: NSRect(x: 0, y: 0, width: MacDiscoverOffersViewController.width, height: 100))
    private let cover = MacDiscoverCoverView(radius: 8)
    private let titleLabel = MacDiscoverText.label(14.5, .semibold, lines: 2)
    private let artistLabel = MacDiscoverText.label(12.5, .regular, .secondaryLabelColor)
    private let note = MacDiscoverText.label(11.5, .regular, .secondaryLabelColor, lines: 6)
    private let stores = MacKeyGroup()
    private var made: [(view: NSView, height: CGFloat, gap: CGFloat)] = []
    private var shown: [Discover.Offer] = []

    /// `onOwn` is told that the person owns the album already, or that this is taken back.
    static func present(_ album: Discover.Album, at source: NSView, onOwn: @escaping (Bool) -> Void) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = MacDiscoverOffersViewController(album) { [weak popover] isHeld in
            popover?.close()
            onOwn(isHeld)
        }
        popover.show(relativeTo: source.bounds, of: source, preferredEdge: source.isFlipped ? .maxY : .minY)
    }

    init(_ album: Discover.Album, onOwn: @escaping (Bool) -> Void) {
        model = DiscoverAlbumModel(album)
        self.onOwn = onOwn
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = ground
        cover.show(model.album, side: 52)
        titleLabel.stringValue = model.album.title
        artistLabel.stringValue = model.album.credit
        note.stringValue = DiscoverCopy.offersNote
        for part in [cover, titleLabel, artistLabel, note, stores] { view.addSubview(part) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.onChange = { [weak self] in self?.arrange() }
        arrange()
        model.read()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        ground.takeKeysOfPopover()
    }

    private func arrange() {
        let offers = model.offers
        guard made.isEmpty || offers != shown else { return }
        shown = offers
        made.forEach { $0.view.removeFromSuperview() }
        made = []
        let place = model.standing
        if place != .owned {
            let deed = DiscoverDeeds.Deed.own(place != .held)
            let row = MacDiscoverOfferRow(symbol: deed.symbol, name: deed.title, line: place == .held ? DiscoverCopy.youOwnThis : DiscoverCopy.ownLine)
            row.onClick = { [onOwn] in onOwn(place != .held) }
            add(row, MacDiscoverOfferRow.height, gap: 14)
        }
        let parts = [
            (String(localized: "Files to Keep"), offers.filter { $0.store.gives != .discs }),
            (String(localized: "CDs and Vinyl"), offers.filter { $0.store.gives == .discs }),
        ]
        for (name, offers) in parts where !offers.isEmpty {
            let heading = MacDiscoverText.label(11.5, .semibold, .secondaryLabelColor)
            heading.stringValue = name
            add(heading, MacDiscoverText.height(heading.font), gap: 4)
            for (index, offer) in offers.enumerated() {
                add(MacDiscoverOfferRow(offer), MacDiscoverOfferRow.height, gap: index == offers.count - 1 ? 14 : 0)
            }
        }
        arrangeFrames()
    }

    private func add(_ part: NSView, _ height: CGFloat, gap: CGFloat) {
        stores.addSubview(part)
        made.append((part, height, gap))
    }

    private func arrangeFrames() {
        let isReversed = view.userInterfaceLayoutDirection == .rightToLeft
        let inner = Self.width - 2 * Self.pad
        cover.frame = NSRect(x: isReversed ? Self.width - Self.pad - 52 : Self.pad, y: Self.pad, width: 52, height: 52)
        let words = inner - 52 - 12
        let x = isReversed ? Self.pad : Self.pad + 64
        let (title, artist) = (MacDiscoverText.height(of: titleLabel, in: words), MacDiscoverText.height(artistLabel.font))
        let top = Self.pad + max((52 - title - artist - 2) / 2, 0)
        titleLabel.place(x: x, y: top, width: words, height: title)
        artistLabel.place(x: x, y: top + title + 2, width: words, height: artist)
        var y = Self.pad + max(52, title + artist + 2) + 16
        for part in made {
            if let label = part.view as? NSTextField {
                label.place(x: Self.pad, y: y, width: inner, height: part.height)
            } else {
                part.view.frame = NSRect(x: Self.pad - 8, y: y, width: inner + 16, height: part.height)
            }
            y += part.height + part.gap
        }
        stores.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        let foot = MacDiscoverText.height(of: note, in: inner)
        note.place(x: Self.pad, y: y, width: inner, height: foot)
        preferredContentSize = NSSize(width: Self.width, height: y + foot + Self.pad)
    }
}

/// A place that sells or gives an album, with what one gets there and whether it is searched for, or something else that
/// can be done with it.
private final class MacDiscoverOfferRow: MacDiscoverTile {

    static let height: CGFloat = 46
    private let icon = NSImageView()
    private let nameLabel = MacDiscoverText.label(13.5, .semibold)
    private let lineLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)
    private let arrow = NSImageView()

    convenience init(_ offer: Discover.Offer) {
        self.init(symbol: Self.symbol(offer.store.gives), name: offer.store.name, line: DiscoverCopy.line(of: offer))
        arrow.image = MacSymbolImage.configured(offer.isExact ? "arrow.up.forward" : "magnifyingglass", pointSize: 12, weight: .semibold)
        arrow.isHidden = false
        onClick = { NSWorkspace.shared.open(offer.url) }
        setAccessibilityRole(.link)
    }

    init(symbol: String, name: String, line: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        icon.image = MacSymbolImage.configured(symbol, pointSize: 15, weight: .medium)
        icon.contentTintColor = .flaccyAccent
        arrow.contentTintColor = .tertiaryLabelColor
        arrow.isHidden = true
        nameLabel.stringValue = name
        lineLabel.stringValue = line
        for view in [icon, arrow] { view.imageScaling = .scaleNone }
        for view in [icon, nameLabel, lineLabel, arrow] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(name), \(line)")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func symbol(_ gives: Discover.Gives) -> String {
        switch gives {
        case .lossless: "waveform"
        case .compressed: "music.note"
        case .free: "gift"
        case .discs: "opticaldisc"
        }
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        func put(_ x: CGFloat, _ width: CGFloat) -> CGFloat { isReversed ? bounds.width - x - width : x }
        icon.frame = NSRect(x: put(8, 24), y: (bounds.height - 24) / 2, width: 24, height: 24)
        arrow.frame = NSRect(x: put(bounds.width - 26, 18), y: (bounds.height - 18) / 2, width: 18, height: 18)
        let words = bounds.width - 42 - 34
        let (tall, low) = (MacDiscoverText.height(nameLabel.font), MacDiscoverText.height(lineLabel.font))
        nameLabel.place(x: put(42, words), y: bounds.midY, width: words, height: tall)
        lineLabel.place(x: put(42, words), y: bounds.midY - low, width: words, height: low)
    }

    override func stateDidChange() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isPressed ? MacColors.fill(0.16, light: 0.1).cgColor : isHovered ? MacColors.fill(0.1, light: 0.06).cgColor : nil
        }
    }
}
