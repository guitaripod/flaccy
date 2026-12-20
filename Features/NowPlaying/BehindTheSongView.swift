import FlaccyCore
import UIKit

/// Behind the Song in the middle of the player, where the cover was: a plain scroll view of the cards under the
/// compact header, with nothing between the finger and the scroll but UIKit itself.
final class BehindTheSongView: UIScrollView {

    static let columnWidth: CGFloat = 640
    static let wideColumnWidth: CGFloat = 980

    let kicker = UILabel()
    let cardsStack = UIStackView()
    private let column = UIStackView()
    private let leftColumn = UIStackView()
    private let rightColumn = UIStackView()
    private var columnWidth: NSLayoutConstraint!
    private var cards: [UIView] = []
    private var isWide = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        alwaysBounceVertical = true
        indicatorStyle = .white
        contentInset = UIEdgeInsets(top: BehindTheSongController.topFade, left: 0, bottom: BehindTheSongController.footFade, right: 0)
        accessibilityIdentifier = "nowplaying.behindTheSong"
        buildContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildContent() {
        kicker.text = BehindTheSongCopy.sectionTitle.localizedUppercase
        kicker.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .bold))
        kicker.textColor = UIColor.white.withAlphaComponent(0.6)
        kicker.adjustsFontForContentSizeCategory = true
        kicker.accessibilityTraits = .header

        for stack in [leftColumn, rightColumn] {
            stack.axis = .vertical
            stack.spacing = 14
            stack.alignment = .fill
        }
        cardsStack.axis = .horizontal
        cardsStack.spacing = 14
        cardsStack.alignment = .top
        cardsStack.distribution = .fillEqually
        cardsStack.addArrangedSubview(leftColumn)

        column.axis = .vertical
        column.spacing = 12
        column.alignment = .fill
        column.addArrangedSubview(kicker)
        column.addArrangedSubview(cardsStack)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        let fill = column.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor, constant: -32)
        fill.priority = .init(999)
        columnWidth = column.widthAnchor.constraint(lessThanOrEqualToConstant: Self.columnWidth)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            column.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            column.centerXAnchor.constraint(equalTo: frameLayoutGuide.centerXAnchor),
            fill,
            columnWidth,
            contentLayoutGuide.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
        ])
    }

    /// Lays the cards out in the given order: one column in a phone's player, two side by side once the middle of the
    /// player has the room, the left one taking every other card so the two stay about as tall.
    func setCards(_ views: [UIView]) {
        cards = views
        arrangeCards()
    }

    private func arrangeCards() {
        for stack in [leftColumn, rightColumn] {
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
        }
        if isWide {
            if rightColumn.superview == nil { cardsStack.addArrangedSubview(rightColumn) }
            for (index, card) in cards.enumerated() {
                (index.isMultiple(of: 2) ? leftColumn : rightColumn).addArrangedSubview(card)
            }
        } else {
            rightColumn.removeFromSuperview()
            for card in cards { leftColumn.addArrangedSubview(card) }
        }
    }

    override func layoutSubviews() {
        let wide = bounds.width >= 900
        if wide != isWide {
            isWide = wide
            columnWidth.constant = wide ? Self.wideColumnWidth : Self.columnWidth
            arrangeCards()
        }
        super.layoutSubviews()
    }

    /// The offset at which the first line of the notes sits at the top of the scroll.
    var topOffset: CGFloat { -adjustedContentInset.top }

    /// Whether the notes show from their first line, where a pull downward takes them back to the cover.
    var isAtTop: Bool { contentOffset.y <= topOffset + 0.5 }

    /// Scrolls back to the first line at once, for notes opened afresh.
    func scrollToTop() {
        setContentOffset(CGPoint(x: 0, y: topOffset), animated: false)
    }

    /// A drag that starts on a card's button scrolls the notes like a drag anywhere else.
    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }
}
