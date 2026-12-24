#if canImport(UIKit)
import UIKit

/// The line under the paywall's hero that names the album whose cover is in front: its title and how many of its
/// plays Flaccy has counted for the listener, or its artist while none is counted. It follows the hero's hand, a
/// tap moves the hand on, and it keeps its height while it has nothing to say, so the headline never moves. The
/// words change without an animation, since the hero's light is drawn behind them.
final class PaywallFrontAlbumView: UIControl {
    /// The one line stops growing here, so the largest text sizes still fit the album's name beside its plays.
    private static let maxSize: CGFloat = 22
    private let titleLabel = UILabel()
    private let separatorLabel = UILabel()
    private let detailLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .scaled(.subheadline, size: 15, weight: .semibold, maxSize: Self.maxSize)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        separatorLabel.text = "·"
        for label in [separatorLabel, detailLabel] {
            label.font = .scaled(.subheadline, size: 15, weight: .regular, maxSize: Self.maxSize)
            label.textColor = UIColor.white.withAlphaComponent(0.68)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let row = UIStackView(arrangedSubviews: [titleLabel, separatorLabel, detailLabel])
        row.axis = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 6
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        for label in row.arrangedSubviews.compactMap({ $0 as? UILabel }) {
            label.adjustsFontForContentSizeCategory = true
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
        }
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        show(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Names `album`, or says nothing and keeps the line's height.
    func show(_ album: PaywallCover.Art?) {
        let words = album.map(Self.words)
        titleLabel.text = words?.title ?? " "
        detailLabel.text = words?.detail
        separatorLabel.isHidden = words == nil
        detailLabel.isHidden = words == nil
        isUserInteractionEnabled = words != nil
        accessibilityLabel = words.map { "\($0.title), \($0.detail)" }
        accessibilityTraits = words == nil ? .notEnabled : .button
        isAccessibilityElement = words != nil
    }

    /// What the line says about `album`: its title, then its counted plays in as few words as the language has for them,
    /// since every word more is taken from the title on a small phone, or its artist while no play is counted.
    static func words(for album: PaywallCover.Art) -> (title: String, detail: String) {
        (album.albumTitle, album.playCount > 0 ? HomeCopy.plays(album.playCount) : album.artist)
    }
}
#endif
