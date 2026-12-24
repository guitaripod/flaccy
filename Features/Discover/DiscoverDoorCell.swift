import FlaccyCore
import MidgarUI
import UIKit

/// A door to a prize or a decade: four of its covers, and for a decade its years written over them.
final class DiscoverDoorCell: UICollectionViewCell {

    static let reuseID = "DiscoverDoorCell"

    private let covers = (0..<4).map { _ in DiscoverCoverView(radius: 0) }
    private let mosaic = UIView()
    private let shade = UIView()
    private let yearsLabel = UILabel()
    private let titleLabel = UILabel()
    private let lineLabel = UILabel()

    private static func titleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 24, compatibleWith: traits) }
    private static func lineFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.caption1, size: 12, weight: .regular, maxSize: 20, compatibleWith: traits) }

    /// How tall its words are at the text size of `traits`: a name on two lines and how many there are.
    static func wordsHeight(_ traits: UITraitCollection) -> CGFloat {
        (8 + 2 * titleFont(traits).lineHeight + 2 + lineFont(traits).lineHeight).rounded(.up)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        mosaic.clipsToBounds = true
        mosaic.layer.cornerRadius = 12
        mosaic.layer.cornerCurve = .continuous
        mosaic.liftsUnderPointer(cornerRadius: 12)
        shade.backgroundColor = .black.withAlphaComponent(0.42)
        yearsLabel.font = .systemFont(ofSize: 44, weight: .heavy)
        yearsLabel.textColor = .white
        yearsLabel.textAlignment = .center
        yearsLabel.adjustsFontSizeToFitWidth = true
        yearsLabel.minimumScaleFactor = 0.5
        titleLabel.font = Self.titleFont()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 2
        lineLabel.font = Self.lineFont()
        lineLabel.adjustsFontForContentSizeCategory = true
        lineLabel.textColor = .flaccySecondaryLabel
        let rows = [covers[0...1], covers[2...3]].map { pair in
            let row = UIStackView(arrangedSubviews: Array(pair))
            row.distribution = .fillEqually
            return row
        }
        let wall = UIStackView(arrangedSubviews: rows)
        wall.axis = .vertical
        wall.distribution = .fillEqually
        let words = UIStackView(arrangedSubviews: [titleLabel, lineLabel])
        words.axis = .vertical
        words.spacing = 2
        for view in [wall, shade, yearsLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            mosaic.addSubview(view)
        }
        for view in [mosaic, words] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([wall, shade].flatMap { view in
            [
                view.topAnchor.constraint(equalTo: mosaic.topAnchor), view.leadingAnchor.constraint(equalTo: mosaic.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: mosaic.trailingAnchor), view.bottomAnchor.constraint(equalTo: mosaic.bottomAnchor),
            ]
        } + [
            mosaic.topAnchor.constraint(equalTo: contentView.topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mosaic.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mosaic.heightAnchor.constraint(equalTo: mosaic.widthAnchor),
            yearsLabel.leadingAnchor.constraint(equalTo: mosaic.leadingAnchor, constant: 10),
            yearsLabel.trailingAnchor.constraint(equalTo: mosaic.trailingAnchor, constant: -10),
            yearsLabel.centerYAnchor.constraint(equalTo: mosaic.centerYAnchor),
            words.topAnchor.constraint(equalTo: mosaic.bottomAnchor, constant: 8),
            words.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    func show(_ door: Discover.Door, in world: Discover.World, side: CGFloat) {
        for (view, album) in zip(covers, door.covers + Array(door.covers.prefix(4 - door.covers.count))) { view.show(world.album(album), side: side / 2) }
        let title = DiscoverCopy.title(of: door.leads, in: world)
        if case .decade(let decade) = door.leads {
            yearsLabel.text = decade.asYear()
            shade.isHidden = false
        } else {
            yearsLabel.text = nil
            shade.isHidden = true
        }
        titleLabel.text = title
        lineLabel.text = DiscoverCopy.line(of: door)
        lineLabel.textColor = door.owned > 0 ? .tintColor : .flaccySecondaryLabel
        accessibilityLabel = "\(title), \(DiscoverCopy.line(of: door))"
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        covers.forEach { $0.reset() }
    }
}
