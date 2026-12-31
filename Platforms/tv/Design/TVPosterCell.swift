import UIKit

/// A cover with a title and a line under it, the shape of every shelf and grid. Under the focus the cover lifts, and the words
/// move down out of its way and brighten.
final class TVPosterCell: UICollectionViewCell {

    static let reuseID = "poster"

    nonisolated struct Content: Hashable, Sendable {
        var cover: TVCover
        var title: String
        var subtitle: String?
        var isRound = false
        /// Words for VoiceOver when the two lines do not say what pressing it does.
        var hint: String?
    }

    private let titleLabel = UILabel.tv(font: TVFont.card, color: TVColor.secondInk, lines: 2)
    private let subtitleLabel = UILabel.tv(font: TVFont.small, color: TVColor.secondInk)
    private lazy var words = UIStackView.tv(.vertical, spacing: 2, [titleLabel, subtitleLabel])
    private var cover: TVCoverView?
    private var coverKind: (side: CGFloat, round: Bool)?
    private var wordsTop: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.add(words)
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        NSLayoutConstraint.activate([
            words.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ content: Content) {
        let side = contentView.bounds.width.rounded()
        if coverKind?.side != side || coverKind?.round != content.isRound { makeCover(side: side, round: content.isRound) }
        cover?.show(content.cover)
        titleLabel.text = content.title
        subtitleLabel.text = content.subtitle
        subtitleLabel.isHidden = content.subtitle?.isEmpty ?? true
        let alignment: NSTextAlignment = content.isRound ? .center : .natural
        titleLabel.textAlignment = alignment
        subtitleLabel.textAlignment = alignment
        accessibilityLabel = [content.title, content.subtitle].compactMap { $0 }.joined(separator: ", ")
        accessibilityHint = content.hint
    }

    private func makeCover(side: CGFloat, round: Bool) {
        cover?.removeFromSuperview()
        let made = TVCoverView(side: side, corner: round ? side / 2 : TVMetrics.coverCorner)
        contentView.insertSubview(made, at: 0)
        wordsTop?.isActive = false
        let top = words.topAnchor.constraint(equalTo: made.bottomAnchor, constant: Self.restingGap)
        NSLayoutConstraint.activate([
            made.topAnchor.constraint(equalTo: contentView.topAnchor),
            made.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            made.widthAnchor.constraint(equalToConstant: side),
            made.heightAnchor.constraint(equalToConstant: side),
            top,
        ])
        wordsTop = top
        cover = made
        coverKind = (side, round)
    }

    private static let restingGap: CGFloat = 14

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = isFocused
        coordinator.addCoordinatedAnimations {
            self.words.transform = focused ? CGAffineTransform(translationX: 0, y: self.contentView.bounds.width * 0.075) : .identity
            self.titleLabel.textColor = focused ? TVColor.ink : TVColor.secondInk
            self.subtitleLabel.textColor = focused ? TVColor.ink : TVColor.secondInk
        }
    }
}

/// The heading over a shelf.
final class TVHeaderView: UICollectionReusableView {

    static let reuseID = "header"
    static let kind = UICollectionView.elementKindSectionHeader
    private let label = UILabel.tv(font: TVFont.section)

    override init(frame: CGRect) {
        super.init(frame: frame)
        add(label)
        label.accessibilityTraits = .header
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ title: String) {
        label.text = title
    }
}
