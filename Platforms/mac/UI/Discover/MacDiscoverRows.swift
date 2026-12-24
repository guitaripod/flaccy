import AppKit
import FlaccyCore

/// An album on a line of its own on the Mac: its place or its day, its cover, who and what, and its score beside a button.
final class MacDiscoverRowView: MacDiscoverTile {

    /// What stands before the cover.
    enum Lead: Hashable {
        case nothing
        /// Its place in the ranking and how it moved.
        case place
        /// The day it comes out, as a calendar shows it.
        case leaf
    }

    static let height: CGFloat = Discover.Board.placeHeight
    private static let side: CGFloat = 48
    private static let leadWidth: CGFloat = 36

    private let wash = NSView()
    private let cover = MacDiscoverCoverView(radius: 6)
    private let leadLabel = MacDiscoverText.label(19, .bold)
    private let underLabel = MacDiscoverText.label(10.5, .semibold)
    private let titleLabel = MacDiscoverText.label(13.5, .semibold)
    private let artistLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)
    private let badge = MacDiscoverScoreBadge()
    private let corner = MacDiscoverCornerButton(.want, standsOnPage: true)
    private var hear: MacDiscoverCornerButton?
    private var lead = Lead.nothing
    private var canHear = false

    var onCorner: (() -> Void)?
    var onHear: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wash.wantsLayer = true
        wash.layer?.cornerRadius = 10
        wash.layer?.cornerCurve = .continuous
        leadLabel.font = .monospacedDigitSystemFont(ofSize: 19, weight: .bold)
        underLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        for label in [leadLabel, underLabel] { label.alignment = .center }
        for view in [wash, cover, leadLabel, underLabel, titleLabel, artistLabel, badge, corner] { addSubview(view) }
        corner.onClick = { [weak self] in self?.onCorner?() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var ring: NSRect { bounds.insetBy(dx: -6, dy: 2) }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let middle = bounds.midY
        func place(_ view: NSView, at x: CGFloat, _ width: CGFloat, _ height: CGFloat, y: CGFloat? = nil) {
            let frame = NSRect(x: isReversed ? bounds.width - x - width : x, y: y ?? middle - height / 2, width: width, height: height)
            if let label = view as? NSTextField { label.place(x: frame.minX, y: frame.minY, width: width, height: height) } else { view.frame = frame }
        }
        wash.frame = bounds.insetBy(dx: -8, dy: 2)
        let start = lead == .nothing ? 0 : Self.leadWidth + 10
        let (tall, low) = (MacDiscoverText.height(leadLabel.font), MacDiscoverText.height(underLabel.font))
        let both = underLabel.isHidden ? tall : tall + low - 3
        place(leadLabel, at: 0, Self.leadWidth, tall, y: middle + both / 2 - tall)
        place(underLabel, at: 0, Self.leadWidth, low, y: middle - both / 2)
        place(cover, at: start, Self.side, Self.side)
        hear.map { place($0, at: start + (Self.side - MacDiscoverCornerButton.side) / 2, MacDiscoverCornerButton.side, MacDiscoverCornerButton.side) }
        let button = MacDiscoverCornerButton.side
        place(corner, at: bounds.width - button, button, button)
        let mark = badge.width
        place(badge, at: bounds.width - button - 10 - mark, mark, MacDiscoverScoreBadge.height)
        let words = start + Self.side + 12
        let room = bounds.width - words - button - 10 - (mark > 0 ? mark + 10 : 0)
        let (title, artist) = (MacDiscoverText.height(titleLabel.font), MacDiscoverText.height(artistLabel.font))
        place(titleLabel, at: words, room, title, y: middle + 0.5)
        place(artistLabel, at: words, room, artist, y: middle - 0.5 - artist)
    }

    func show(_ look: DiscoverCardLook, lead: Lead) {
        self.lead = lead
        cover.show(look.album, side: Self.side)
        titleLabel.stringValue = look.words.title
        artistLabel.stringValue = lead == .nothing && !look.words.line.isEmpty ? [look.words.artist, look.words.line].joinedByDots() : look.words.artist
        badge.score = look.album.score
        corner.job = MacDiscoverCornerButton.Job(look.place)
        canHear = look.album.apple > 0 && look.place != .owned
        leadLabel.isHidden = lead == .nothing
        underLabel.isHidden = true
        switch lead {
        case .nothing: break
        case .place:
            leadLabel.stringValue = look.card.rank.formatted()
            underLabel.show(look.card.moved)
        case .leaf: showLeaf(look.album.date)
        }
        toolTip = "\(look.words.title)\n\(look.words.artist)"
        dressHear()
        needsLayout = true
        speak(look, canHear: canHear, corner: { [weak self] in self?.onCorner?() }, hear: { [weak self] in self?.onHear?() })
    }

    private func showLeaf(_ date: String) {
        let leaf = DiscoverCopy.leaf(date)
        leadLabel.stringValue = leaf?.day ?? leaf?.month ?? String(date.prefix(4))
        leadLabel.font = leaf?.day == nil ? .systemFont(ofSize: 12, weight: .bold) : .monospacedDigitSystemFont(ofSize: 19, weight: .bold)
        underLabel.stringValue = leaf?.day == nil ? "" : leaf?.month.localizedUppercase ?? ""
        underLabel.isHidden = leaf?.day == nil
        underLabel.textColor = .discoverLoss
    }

    /// Whether half a minute of this album is on.
    var isHeard = false {
        didSet {
            if isHeard != oldValue { dressHear() }
        }
    }

    private func dressHear() {
        guard canHear, isHovered || isHeard else {
            hear?.isHidden = true
            return
        }
        let button = hear ?? MacDiscoverCornerButton(.hear)
        if hear == nil {
            hear = button
            button.onClick = { [weak self] in self?.onHear?() }
            addSubview(button)
            needsLayout = true
        }
        button.job = isHeard ? .stop : .hear
        button.isHidden = false
    }

    override func stateDidChange() {
        dressHear()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            wash.layer?.backgroundColor = isPressed ? MacColors.fill(0.13, light: 0.09).cgColor : isHovered ? MacColors.fill(0.08, light: 0.05).cgColor : nil
        }
    }

    override func reset() {
        super.reset()
        onCorner = nil
        onHear = nil
        cover.reset()
    }
}

/// A list beside today's album on a stage: exactly as many lines as the stage is tall, so it never scrolls.
final class MacDiscoverListView: NSView {

    static let headingHeight: CGFloat = 44
    private static let titleSize: CGFloat = 20

    private let titleLabel = MacDiscoverText.label(titleSize, .bold)
    private let seeAll = MacHomeLinkButton(title: DiscoverCopy.seeAll)
    private var rows: [MacDiscoverRowView] = []
    private var shelf: Discover.Shelf?
    private var fitted: [String] = []
    weak var delegate: MacDiscoverShelfDelegate?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(titleLabel)
        addSubview(seeAll)
        seeAll.onClick = { [weak self] in
            guard let self, let shelf else { return }
            delegate?.open(.shelf(shelf.kind))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let link = seeAll.fittingSize
        let tall = MacDiscoverText.height(.systemFont(ofSize: Self.titleSize, weight: .bold))
        let words = bounds.width - link.width - 12
        fitTitle(in: words)
        let line = MacDiscoverText.height(titleLabel.font)
        titleLabel.place(x: isReversed ? link.width + 12 : 0, y: 6 + (tall - line) * 0.8, width: words, height: line)
        seeAll.frame = NSRect(x: isReversed ? 0 : bounds.width - link.width, y: 6 + tall - link.height + 1, width: link.width, height: link.height)
        for (place, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: Self.headingHeight + CGFloat(place) * MacDiscoverRowView.height, width: bounds.width, height: MacDiscoverRowView.height)
        }
    }

    /// Lets a long name stand whole beside See All. A font set anew asks for another layout, so it is set only for other
    /// words, another width or another typeface.
    private func fitTitle(in width: CGFloat) {
        let place = [titleLabel.stringValue, titleLabel.font?.familyName ?? "", width.formatted()]
        guard place != fitted else { return }
        titleLabel.fit(width, size: Self.titleSize, weight: .bold)
        fitted = place
    }

    /// Shows the first `most` albums of a shelf.
    func show(_ shelf: Discover.Shelf, most: Int, in world: Discover.World, _ person: Discover.Person, _ day: Discover.Day) {
        self.shelf = shelf
        let title = DiscoverCopy.title(of: shelf.kind, in: world)
        titleLabel.stringValue = title
        seeAll.setAccessibilityLabel("\(DiscoverCopy.seeAll), \(title)")
        let cards = Array(shelf.cards.prefix(most))
        while rows.count < cards.count {
            let row = MacDiscoverRowView()
            rows.append(row)
            addSubview(row)
        }
        while rows.count > cards.count { rows.removeLast().removeFromSuperview() }
        for (place, card) in cards.enumerated() {
            let row = rows[place]
            let lead: MacDiscoverRowView.Lead = shelf.kind == .soon ? .leaf : card.rank > 0 ? .place : .nothing
            row.show(DiscoverCardLook(card, on: shelf.kind, in: world, person, day), lead: lead)
            row.isHeard = delegate?.isHeard(card.album) == true
            row.onClick = { [weak self] in self?.delegate?.open(card.album) }
            row.onCorner = { [weak self] in self?.delegate?.pressCorner(of: card.album) }
            row.onHear = { [weak self] in self?.delegate?.hear(card.album) }
            row.menuProvider = { [weak self, weak row] in row.flatMap { self?.delegate?.menu(for: card.album, from: $0) } }
            row.onStep = { [weak self] step in self?.walk(step, from: place) }
        }
        needsLayout = true
    }

    func followPreview() {
        guard let shelf else { return }
        for (row, card) in zip(rows, shelf.cards) { row.isHeard = delegate?.isHeard(card.album) == true }
    }

    private func walk(_ step: MacDiscoverTile.Step, from place: Int) {
        let next = step == .up || step == .back ? place - 1 : place + 1
        guard rows.indices.contains(next) else { return }
        window?.makeFirstResponder(rows[next])
    }
}
