import UIKit

/// The row of the background sheet that has the player move with the music, as wide as the tiles above it together.
final class BackdropMotionCell: UICollectionViewCell {

    private let symbol = UIImageView(image: UIImage(systemName: "water.waves"))
    private let caption = WholeWordLabel()
    private lazy var row = UIStackView(arrangedSubviews: [symbol, caption])

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        contentView.layer.themedCornerRadius = 14
        contentView.layer.cornerCurve = .continuous
        symbol.tintColor = .white
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.setContentCompressionResistancePriority(.required, for: .horizontal)
        caption.text = PlayerWaterCopy.title
        caption.font = .scaled(.subheadline, size: 15, weight: .medium)
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = .white
        caption.numberOfLines = 0
        caption.isAccessibilityElement = false
        row.alignment = .center
        row.spacing = 12
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 14)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// - Parameter toggle: the switch, which the sheet keeps, since the row is made anew while pictures come in.
    func configure(with toggle: UISwitch) {
        guard toggle.superview !== row else { return }
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.accessibilityIdentifier = "playerBackdrop.reactsToMusic"
        row.addArrangedSubview(toggle)
    }
}
