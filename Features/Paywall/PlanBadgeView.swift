import UIKit

/// The small filled capsule beside a plan's name, or below it where the two do not fit into one line. Its words sit
/// inside real padding and its ends are half a line high, so it stays a capsule at every text size instead of a label
/// squeezed between two spaces.
final class PlanBadgeView: UIView {

    private let label = WholeWordLabel()

    var text: String? {
        didSet { label.attributedText = text.map(Self.spaced) }
    }

    init(tint: UIColor) {
        super.init(frame: .zero)
        backgroundColor = tint
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset.height),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset.height),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset.width),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset.width),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// One line where the words fit into it, more only at the largest text sizes.
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let room = CGSize(width: size.width - 2 * Self.inset.width, height: .greatestFiniteMagnitude)
        let words = label.sizeThatFits(room)
        return CGSize(width: words.width + 2 * Self.inset.width, height: words.height + 2 * Self.inset.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.themedCornerRadius = min(bounds.height, label.font.lineHeight + 2 * Self.inset.height) / 2
    }

    /// Capital letters this small read as a block without a little air between them.
    private static func spaced(_ words: String) -> NSAttributedString {
        NSAttributedString(string: words, attributes: [
            .font: UIFont.scaled(.caption2, size: 10, weight: .bold),
            .foregroundColor: UIColor.black,
            .kern: 0.5,
        ])
    }

    private static let inset = CGSize(width: 8, height: 3)
}
