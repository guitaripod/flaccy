import FlaccyCore
import MidgarCore
import MidgarUI
import UIKit

/// One picture on a shelf of the artwork sheet: a square with its title and a paler second line beneath. The one in the
/// frame wears a ring and a checkmark in the accent, which read on a white cover and on a black one. Without a picture it
/// is a blank place that breathes until one arrives.
final class ArtworkTileCell: UICollectionViewCell {

    private static let side: CGFloat = 120
    private static let gap: CGFloat = 6
    private static let shelfGap: CGFloat = 12
    private static let titleFont = UIFont.scaled(.caption1, size: 12, weight: .medium)
    private static let detailFont = UIFont.scaled(.caption1, size: 11, weight: .regular)
    private static let breath = "breath"

    static var size: CGSize {
        CGSize(width: side, height: side + gap + ceil(titleFont.lineHeight) + ceil(detailFont.lineHeight))
    }

    private let imageView = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let ring = UIView()
    private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        ring.isUserInteractionEnabled = false
        ring.layer.borderWidth = 3
        ring.alpha = 0
        check.alpha = 0
        check.layer.shadowColor = UIColor.black.cgColor
        check.layer.shadowOpacity = 0.35
        check.layer.shadowRadius = 3
        check.layer.shadowOffset = .zero
        check.translatesAutoresizingMaskIntoConstraints = false
        for square in [imageView, ring] {
            square.layer.themedCornerRadius = 12
            square.layer.cornerCurve = .continuous
        }
        titleLabel.font = Self.titleFont
        titleLabel.textColor = UIColor.white.withAlphaComponent(0.9)
        detailLabel.font = Self.detailFont
        detailLabel.textColor = UIColor.white.withAlphaComponent(0.6)

        for part in [imageView, ring, titleLabel, detailLabel] {
            part.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                part.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ])
        }
        contentView.addSubview(check)
        NSLayoutConstraint.activate([
            check.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: -8),
            check.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: -8),
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor),
            ring.topAnchor.constraint(equalTo: imageView.topAnchor),
            ring.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),
            titleLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: Self.gap),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor),
        ])
        wearAccent()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        wearAccent()
    }

    private func wearAccent() {
        ring.layer.borderColor = tintColor.cgColor
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.flaccyOnAccent, tintColor]))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageView.layer.removeAnimation(forKey: Self.breath)
    }

    func configure(image: UIImage?, title: String, detail: String?, accessibilityLabel: String, isSelected: Bool) {
        imageView.layer.removeAnimation(forKey: Self.breath)
        imageView.image = image
        titleLabel.text = title
        detailLabel.text = detail
        UIView.animate(withDuration: 0.18) {
            for mark in [self.ring, self.check] { mark.alpha = isSelected ? 1 : 0 }
        }
        isAccessibilityElement = true
        self.accessibilityLabel = accessibilityLabel
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    /// Holds the place of a cover that is on its way.
    func configureAsPlaceholder() {
        configure(image: nil, title: "", detail: nil, accessibilityLabel: "", isSelected: false)
        isAccessibilityElement = false
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let breath = CABasicAnimation(keyPath: "opacity")
        breath.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        breath.fromValue = 1
        breath.toValue = 0.45
        breath.duration = 0.8
        breath.autoreverses = true
        breath.repeatCount = .infinity
        imageView.layer.add(breath, forKey: Self.breath)
    }

    /// As many columns as fit the width, each an even share of it, with every line of tiles in sight.
    static func makeGrid() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let columns = max(Int((width + shelfGap) / (side + shelfGap)), 1)
            let share = (width - CGFloat(columns - 1) * shelfGap) / CGFloat(columns)
            let item = NSCollectionLayoutItem(
                layoutSize: .init(widthDimension: .absolute(share), heightDimension: .fractionalHeight(1))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(
                    widthDimension: .fractionalWidth(1), heightDimension: .absolute(share + size.height - side)
                ),
                repeatingSubitem: item, count: columns
            )
            group.interItemSpacing = .fixed(shelfGap)
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 16
            return section
        }
    }

    static func makeRow() -> UICollectionViewLayout {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = size
        layout.minimumLineSpacing = shelfGap
        return layout
    }

    /// A row of tiles that scrolls sideways.
    static func makeShelf(delegate: any UICollectionViewDelegate) -> UICollectionView {
        let shelf = UICollectionView(frame: .zero, collectionViewLayout: makeRow())
        shelf.backgroundColor = .clear
        shelf.showsHorizontalScrollIndicator = false
        shelf.clipsToBounds = false
        shelf.delegate = delegate
        shelf.translatesAutoresizingMaskIntoConstraints = false
        return shelf
    }
}
