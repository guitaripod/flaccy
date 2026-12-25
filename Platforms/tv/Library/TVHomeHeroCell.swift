import FlaccyCore
import FlaccyEngine
import UIKit

/// The top of Home: the one thing worth pressing first, with its cover, its words and its buttons.
final class TVHomeHeroCell: UICollectionViewCell {

    static let reuseID = "hero"
    static let height: CGFloat = 430
    private static let coverSide: CGFloat = 400
    private static let gap: CGFloat = 64

    struct Content {
        var cover: TVCover
        var isRound = false
        var kicker: String
        var title: String
        var subtitle: String
        var detail: String?
        /// How far the album or playlist in hand has played, from 0 to 1.
        var progress: Double?
        var actions: [TVStatusView.Action]
    }

    private let square = TVCoverView(side: TVHomeHeroCell.coverSide, corner: 22, liftsOnFocus: false)
    private let round = TVCoverView(side: TVHomeHeroCell.coverSide, corner: TVHomeHeroCell.coverSide / 2, liftsOnFocus: false)
    private let kicker = UILabel.tv(font: TVFont.kicker, color: TVColor.secondInk)
    private let title = UILabel.tv(font: TVFont.hero, lines: 2)
    private let subtitle = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, lines: 1)
    private let detail = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk, lines: 1)
    private let bar = UIProgressView(progressViewStyle: .default)
    private let buttons = TVButtonRow(spacing: 32)

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        for cover in [square, round] {
            cover.layer.shadowColor = UIColor.black.cgColor
            cover.layer.shadowOpacity = 0.45
            cover.layer.shadowRadius = 40
            cover.layer.shadowOffset = CGSize(width: 0, height: 24)
        }
        bar.progressTintColor = TVColor.ink
        bar.trackTintColor = TVColor.platter
        let words = UIStackView.tv(.vertical, spacing: 10, alignment: .leading, [kicker, title, subtitle, detail, bar, buttons])
        words.setCustomSpacing(16, after: kicker)
        words.setCustomSpacing(26, after: detail)
        words.setCustomSpacing(34, after: bar)
        contentView.add(square, round, words)
        NSLayoutConstraint.activate([
            square.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            square.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            round.leadingAnchor.constraint(equalTo: square.leadingAnchor),
            round.centerYAnchor.constraint(equalTo: square.centerYAnchor),
            words.leadingAnchor.constraint(equalTo: square.trailingAnchor, constant: Self.gap),
            words.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            words.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 520),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        buttons.first.map { [$0] } ?? []
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        buttons.room = contentView.bounds.width - Self.coverSide - Self.gap
    }

    func show(_ content: Content) {
        square.isHidden = content.isRound
        round.isHidden = !content.isRound
        (content.isRound ? round : square).show(content.cover, crossfades: true)
        kicker.text = content.kicker
        title.text = content.title
        subtitle.text = content.subtitle
        subtitle.isHidden = content.subtitle.isEmpty
        detail.text = content.detail
        detail.isHidden = content.detail?.isEmpty ?? true
        bar.isHidden = content.progress == nil
        bar.progress = Float(content.progress ?? 0)
        buttons.show(content.actions)
    }
}
