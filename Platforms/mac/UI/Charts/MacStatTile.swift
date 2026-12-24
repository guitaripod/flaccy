import AppKit

/// One headline of Recap on a card: a symbol, the value with how it moved since the period before, and what it counts.
final class MacStatTile: NSView {

    private static let inset: CGFloat = 14
    private static let chipGap: CGFloat = 8
    private static let valueSizes: [CGFloat] = [24, 22, 20, 18, 16, 14]

    private let valueLabel: NSTextField
    private let chipRoom: CGFloat
    private let valueWidths: [CGFloat]

    /// The narrowest the tile may be with its value, its chip and its caption whole.
    let leastWidth: CGFloat

    init(value: String, caption: String, symbol: String, chip: NSView?, accent: NSColor) {
        let valueLabel = NSTextField(labelWithString: value)
        valueWidths = Self.valueSizes.map { size in
            valueLabel.font = Self.font(size: size)
            return valueLabel.intrinsicContentSize.width
        }
        self.valueLabel = valueLabel
        chipRoom = chip.map { $0.fittingSize.width + Self.chipGap } ?? 0
        let captionLabel = NSTextField(labelWithString: caption)
        captionLabel.font = .systemFont(ofSize: 10, weight: .bold)
        captionLabel.textColor = MacColors.secondaryLabel
        leastWidth = Self.inset * 2 + max((valueWidths.min() ?? 0) + chipRoom, captionLabel.intrinsicContentSize.width)
        super.init(frame: .zero)

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = accent
        valueLabel.font = Self.font(size: Self.valueSizes[0])
        valueLabel.textColor = MacColors.primaryLabel
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let valueRow = NSStackView(views: [valueLabel] + (chip.map { [$0] } ?? []))
        valueRow.orientation = .horizontal
        valueRow.alignment = .centerY
        valueRow.spacing = Self.chipGap
        valueRow.heightAnchor.constraint(equalToConstant: valueLabel.intrinsicContentSize.height).isActive = true
        let stack = NSStackView(views: [icon, valueRow, captionLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        let card = RecapCard.host(stack, cornerRadius: 16)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Draws the value as large as a tile `width` points wide allows. The name of a kind of listener is a long word in many
    /// languages, and beside the numbers it has no more room than they do.
    func fit(in width: CGFloat) {
        let room = width - Self.inset * 2 - chipRoom
        let fitting = valueWidths.firstIndex { $0 <= room } ?? Self.valueSizes.count - 1
        valueLabel.font = Self.font(size: Self.valueSizes[fitting])
    }

    private static func font(size: CGFloat) -> NSFont {
        .systemFont(ofSize: size, weight: .heavy)
    }
}
