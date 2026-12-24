import AppKit
import FlaccyCore

/// Everything the hero shows for one of its three faces, prepared by the page
/// so the view only lays it out.
struct MacHomeHeroModel {

    struct Action {
        enum Kind {
            case primary(title: String, symbol: String)
            case secondary(title: String, symbol: String)
            case circle(symbol: String, label: String)
            case menu(symbol: String, label: String)
        }

        var kind: Kind
        var run: (() -> Void)?
        var menu: (() -> NSMenu?)?
    }

    /// A quieter offer on a line of its own under the buttons.
    struct Link {
        var title: String
        var symbol: String
        var run: () -> Void
    }

    var cover: MacHomeCoverView.Subject
    var onCoverClick: (() -> Void)?
    var kicker: String
    var title: String
    var subtitle: String?
    var onSubtitleClick: (() -> Void)?
    var badge: String?
    var metaText: String?
    var lines: [String] = []
    var segments: [Double]?
    var trackLine: String?
    var remaining: String?
    var actions: [Action] = []
    var link: Link?
}

/// The top-left of Home: a cover with a column of words and buttons beside it.
final class MacHomeHeroView: NSView {

    static let coverSide: CGFloat = 260
    static let textWidth: CGFloat = 360
    static let spacing: CGFloat = 28
    private static let smallestCoverSide: CGFloat = 150
    private static let titleSizes: [CGFloat] = [36, 32, 28, 24]
    private static let titleLines = 2

    private let cover = MacHomeCoverView(cornerRadius: 12, tier: .large, shadow: true)
    private let coverButton = MacHomeInteractiveView()
    private let column = NSStackView()
    private var buttons: MacCapsuleRow?
    private var title = NSTextField()
    private var widestTitleWord: CGFloat = 0
    private lazy var coverWidth = coverButton.widthAnchor.constraint(equalToConstant: Self.coverSide)
    private lazy var columnWidth = column.widthAnchor.constraint(equalToConstant: Self.textWidth)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cover.translatesAutoresizingMaskIntoConstraints = false
        coverButton.translatesAutoresizingMaskIntoConstraints = false
        coverButton.addSubview(cover)
        addSubview(coverButton)

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        columnWidth.priority = NSLayoutConstraint.Priority(749)
        let columnBesideCover = column.centerYAnchor.constraint(equalTo: coverButton.centerYAnchor)
        columnBesideCover.priority = .defaultLow
        let asHighAsCover = heightAnchor.constraint(equalTo: coverButton.heightAnchor)
        asHighAsCover.priority = NSLayoutConstraint.Priority(260)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: coverButton.topAnchor),
            cover.leadingAnchor.constraint(equalTo: coverButton.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: coverButton.trailingAnchor),
            cover.bottomAnchor.constraint(equalTo: coverButton.bottomAnchor),
            coverButton.topAnchor.constraint(equalTo: topAnchor),
            coverButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            coverButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            coverWidth,
            coverButton.heightAnchor.constraint(equalTo: coverButton.widthAnchor),
            column.leadingAnchor.constraint(equalTo: coverButton.trailingAnchor, constant: Self.spacing),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            columnBesideCover, asHighAsCover, columnWidth,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    /// Shares `room` points out. The cover gives way first, so that the buttons keep their words and no word of the title
    /// is cut in two, and the words get everything the cover leaves.
    func fit(in room: CGFloat) {
        let beside = room - Self.spacing
        let wanted = max(buttons?.fullWidth ?? 0, widestTitleWord)
        let side = min(Self.coverSide, max(Self.smallestCoverSide, (beside - max(wanted, Self.textWidth / 2)).rounded(.down)))
        coverWidth.constant = side
        columnWidth.constant = min(max(wanted, Self.textWidth), max(beside - side, 0))
        fitTitle()
    }

    /// Writes the title as large as lets all of it stand in its two lines.
    private func fitTitle() {
        let words = title.stringValue, room = NSSize(width: columnWidth.constant, height: .greatestFiniteMagnitude)
        let sizes = Self.titleSizes.map { Self.title(words, size: $0) }
        let fitting = sizes.first { text in
            let lines = text.boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading]).height / Self.lineHeight(of: text)
            return lines < CGFloat(Self.titleLines) + 0.5 && WholeWords.widestPiece(of: text) <= room.width
        }
        title.attributedStringValue = fitting ?? sizes[sizes.count - 1]
    }

    func configure(_ model: MacHomeHeroModel) {
        cover.show(model.cover)
        coverButton.onClick = model.onCoverClick
        coverButton.speak(as: .button, model.title)
        coverButton.setAccessibilityElement(model.onCoverClick != nil)
        column.arrangedSubviews.forEach {
            column.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let kicker = label(model.kicker, size: 13, weight: .semibold, color: .secondaryLabelColor)
        addFull(kicker)
        column.setCustomSpacing(6, after: kicker)
        addFull(titleLabel(model.title))
        if let subtitle = model.subtitle, !subtitle.isEmpty {
            addSubtitle(subtitle, onClick: model.onSubtitleClick)
        }
        if model.badge != nil || model.metaText != nil {
            column.addArrangedSubview(metaRow(badge: model.badge, text: model.metaText))
        }
        for line in model.lines {
            addFull(label(line, size: 13, weight: .regular, color: .secondaryLabelColor))
        }
        if let segments = model.segments {
            addProgress(segments, trackLine: model.trackLine, remaining: model.remaining)
        }
        if !model.actions.isEmpty {
            let row = buttonRow(model.actions)
            buttons = row
            column.addArrangedSubview(row)
            if let previous = column.arrangedSubviews.dropLast().last {
                column.setCustomSpacing(18, after: previous)
            }
        }
        if let link = model.link { addLink(link) }
        fitTitle()
    }

    private func addLink(_ link: MacHomeHeroModel.Link) {
        let button = MacHomeLinkButton(title: link.title, symbol: link.symbol)
        button.onClick = link.run
        if let previous = column.arrangedSubviews.last { column.setCustomSpacing(14, after: previous) }
        column.addArrangedSubview(button)
        button.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor).isActive = true
    }

    private func addFull(_ view: NSView) {
        column.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, lines: Int = 2) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.wrap(atMost: lines)
        field.isSelectable = false
        return field
    }

    private func titleLabel(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: "")
        field.wrap(atMost: Self.titleLines)
        let largest = Self.title(text, size: Self.titleSizes[0])
        field.attributedStringValue = largest
        widestTitleWord = WholeWords.widestPiece(of: largest).rounded(.up) + 1
        field.isSelectable = false
        field.setAccessibilityRole(.staticText)
        title = field
        return field
    }

    private static func title(_ text: String, size: CGFloat) -> NSAttributedString {
        let style = NSParagraphStyle.endingLinesLikeALabel()
        style.minimumLineHeight = (size * 7 / 6).rounded()
        style.maximumLineHeight = style.minimumLineHeight
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .heavy),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
            .baselineOffset: 0,
        ])
    }

    private static func lineHeight(of title: NSAttributedString) -> CGFloat {
        guard title.length > 0 else { return 1 }
        return (title.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.minimumLineHeight ?? 1
    }

    private func addSubtitle(_ text: String, onClick: (() -> Void)?) {
        if let onClick {
            let link = MacHomeLinkButton(title: text, size: 17, weight: .medium, color: .secondaryLabelColor)
            link.onClick = onClick
            column.addArrangedSubview(link)
            link.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor).isActive = true
        } else {
            addFull(label(text, size: 17, weight: .medium, color: .secondaryLabelColor))
        }
    }

    private func metaRow(badge: String?, text: String?) -> NSView {
        var views: [NSView] = []
        if let badge { views.append(MacHomeBadge(text: badge)) }
        if let text {
            views.append(label(text, size: 13, weight: .regular, color: .secondaryLabelColor))
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func addProgress(_ segments: [Double], trackLine: String?, remaining: String?) {
        let bar = MacHomeSegmentedBar()
        bar.segments = segments
        bar.translatesAutoresizingMaskIntoConstraints = false
        addFull(bar)
        if let previous = column.arrangedSubviews.dropLast().last {
            column.setCustomSpacing(16, after: previous)
        }
        guard trackLine != nil || remaining != nil else { return }
        let left = label(trackLine ?? "", size: 13, weight: .semibold, color: .labelColor, lines: 1)
        left.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let right = label(remaining ?? "", size: 13, weight: .regular, color: .secondaryLabelColor, lines: 1)
        right.setContentCompressionResistancePriority(.required, for: .horizontal)
        right.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [left, right])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 12
        addFull(row)
    }

    private func buttonRow(_ actions: [MacHomeHeroModel.Action]) -> MacCapsuleRow {
        var views: [NSView] = []
        for action in actions {
            switch action.kind {
            case .primary(let title, let symbol):
                let button = MacHomeFilledButton(title: title, symbol: symbol)
                button.onClick = action.run
                views.append(button)
            case .secondary(let title, let symbol):
                let button = GlassCapsuleButton(title: title, symbolName: symbol)
                button.onClick = { action.run?() }
                views.append(button)
            case .circle(let symbol, let label):
                let button = MacHomeCircleButton(symbol: symbol, label: label, style: .glass)
                button.onClick = action.run
                views.append(button)
            case .menu(let symbol, let label):
                let button = MacHomeCircleButton(symbol: symbol, label: label, style: .glass)
                button.menuOnClick = action.menu
                views.append(button)
            }
        }
        return MacCapsuleRow(views, spacing: 10)
    }
}

/// A small solid capsule carrying the quality of a hi-res album. One that lies on a cover brings its own dark ground and
/// white letters, since a cover may be as dark as the letters of the light look.
final class MacHomeBadge: NSView {

    private let label: NSTextField
    private let liesOnCover: Bool

    init(text: String, liesOnCover: Bool = false) {
        label = NSTextField(labelWithString: text)
        self.liesOnCover = liesOnCover
        super.init(frame: .zero)
        wantsLayer = true
        layer?.themedCornerRadius = 7
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        restyle()
        setAccessibilityLabel(text)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    private func restyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (liesOnCover ? .black.withAlphaComponent(0.55) : MacColors.fill(0.16, light: 0.1)).cgColor
            label.textColor = liesOnCover ? MacColors.onArtwork() : .labelColor
        }
    }
}
