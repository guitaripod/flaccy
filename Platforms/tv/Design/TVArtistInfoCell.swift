import FlaccyCore
import UIKit

/// A block of reading on an artist page: the story of listening, or the About facts and bio. It stands as tall as its
/// words. It takes the focus although nothing opens from it, because the remote scrolls a page only as far as the focus
/// goes, and these are the last things on it.
final class TVArtistInfoCell: UICollectionViewCell {

    static let reuseID = "artistInfo"

    struct Content: Hashable, Sendable {
        var paragraphs: [String]
        var facts: [ArtistPageCopy.Fact]
    }

    private let platter = UIView()
    private let paragraphLabels: [UILabel] = (0..<3).map { _ in UILabel.tv(font: TVFont.body, lines: 5) }
    private let factRows: [UIStackView] = (0..<8).map { _ in
        let label = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk)
        let value = UILabel.tv(font: TVFont.body, lines: 0)
        label.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let row = UIStackView.tv(.horizontal, spacing: 24, alignment: .firstBaseline, [label, value])
        row.distribution = .fill
        return row
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        platter.backgroundColor = TVColor.platter
        platter.layer.cornerRadius = 18
        platter.layer.cornerCurve = .continuous
        platter.alpha = 0
        let stack = UIStackView.tv(.vertical, spacing: 14, alignment: .fill, paragraphLabels + factRows)
        contentView.add(platter, stack)
        platter.pin(to: contentView, insets: NSDirectionalEdgeInsets(top: 0, leading: -28, bottom: 0, trailing: -28))
        stack.pin(to: contentView, insets: NSDirectionalEdgeInsets(top: 20, leading: 0, bottom: 20, trailing: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = isFocused
        coordinator.addCoordinatedAnimations { self.platter.alpha = focused ? 1 : 0 }
    }

    /// Asks the words for the least height they need. The cell's own answer starts from the height it is offered, and a
    /// stack stretches to that, which leaves a gap in a short block.
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let fitted = super.preferredLayoutAttributesFitting(layoutAttributes)
        fitted.size.height = contentView.systemLayoutSizeFitting(
            CGSize(width: layoutAttributes.size.width, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return fitted
    }

    func show(_ content: Content) {
        for (label, paragraph) in zip(paragraphLabels, content.paragraphs) {
            label.text = paragraph
            label.isHidden = false
        }
        paragraphLabels.dropFirst(content.paragraphs.count).forEach { $0.isHidden = true }
        for (row, fact) in zip(factRows, content.facts) {
            guard let label = row.arrangedSubviews.first as? UILabel, let value = row.arrangedSubviews.last as? UILabel else { continue }
            label.text = fact.label
            value.text = fact.value
            row.isHidden = false
        }
        factRows.dropFirst(content.facts.count).forEach { $0.isHidden = true }
        accessibilityLabel = (content.paragraphs + content.facts.map { "\($0.label): \($0.value)" }).joined(separator: ". ")
    }
}
