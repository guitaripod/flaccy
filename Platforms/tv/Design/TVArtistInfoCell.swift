import FlaccyCore
import UIKit

/// A block of reading on an artist page: the story of listening, or the About facts and bio. It scrolls past with the
/// page and takes no focus of its own, as the hero does; its words stay whole at the leading edge.
final class TVArtistInfoCell: UICollectionViewCell {

    static let reuseID = "artistInfo"

    struct Content: Hashable, Sendable {
        var heading: String?
        var paragraphs: [String]
        var facts: [ArtistPageCopy.Fact]
    }

    private let headingLabel = UILabel.tv(font: TVFont.kicker, color: TVColor.secondInk)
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
        let stack = UIStackView.tv(.vertical, spacing: 14, alignment: .fill, [headingLabel] + paragraphLabels + factRows)
        contentView.add(stack)
        stack.pin(to: contentView, insets: NSDirectionalEdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var canBecomeFocused: Bool { false }

    func show(_ content: Content) {
        headingLabel.text = content.heading?.localizedUppercase
        headingLabel.isHidden = content.heading == nil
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
        accessibilityLabel = ([content.heading] + content.paragraphs + content.facts.map { "\($0.label): \($0.value)" })
            .compactMap { $0 }.joined(separator: ". ")
    }
}
