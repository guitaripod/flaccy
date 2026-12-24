import FlaccyCore
import MidgarUI
import UIKit

/// One entry of Jump Back In: a cover as tall as the tile beside a two-line title.
final class HomeJumpTileCell: UICollectionViewCell, CoverZoomSource {

    static let reuseID = "HomeJumpTileCell"
    /// The tile stands higher at the accessibility text sizes, so that both lines of a title stay inside it.
    static func height(for traits: UITraitCollection) -> CGFloat {
        traits.preferredContentSizeCategory.isAccessibilityCategory ? 84 : 56
    }

    private let art = HomeArtView(cornerRadius: 0)
    private let titleLabel = WholeWordLabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.highlightsUnderPointer(cornerRadius: 10)
        contentView.backgroundColor = UIColor.flaccyLabel.withAlphaComponent(0.08)
        contentView.layer.themedCornerRadius = 10
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        art.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 32)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 2
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(art)
        contentView.addSubview(titleLabel)

        let height = art.heightAnchor.constraint(equalToConstant: Self.height(for: traitCollection))
        NSLayoutConstraint.activate([
            art.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            art.topAnchor.constraint(equalTo: contentView.topAnchor),
            art.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            art.widthAnchor.constraint(equalTo: art.heightAnchor),
            height,
            titleLabel.leadingAnchor.constraint(equalTo: art.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: HomeJumpTileCell, _) in
            height.constant = Self.height(for: cell.traitCollection)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    var zoomCover: UIView? { art.zoomCover }

    override func prepareForReuse() {
        super.prepareForReuse()
        art.reset()
    }

    func configure(with item: HomeFeed.Item) {
        titleLabel.text = item.context.title
        art.show(albums: item.coverAlbums, glyph: item.context.kind == .radio ? "dot.radiowaves.left.and.right" : nil)
        accessibilityLabel = item.context.subtitle.isEmpty
            ? item.context.title
            : "\(item.context.title), \(item.context.subtitle)"
    }
}
