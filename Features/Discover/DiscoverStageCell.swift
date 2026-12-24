import FlaccyCore
import UIKit

/// The top of Discover's page: today's album alone, or in a big window a stage with a ranking beside it, the calendar of
/// what is coming and, on the biggest displays, more lists.
final class DiscoverStageCell: UICollectionViewCell {

    static let reuseID = "DiscoverStageCell"

    struct Content {
        let album: Discover.Album
        let words: DiscoverTodayWords
        /// What stands beside the album.
        let beside: [Discover.Shelf]
        let world: Discover.World
        let person: Discover.Person
        let day: Discover.Day
        let metrics: DiscoverMetrics
        let height: CGFloat
    }

    private(set) var today: DiscoverTodayView?
    private var lists: [(view: DiscoverListView, width: NSLayoutConstraint)] = []
    private let row = UIStackView()
    private var sides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!

    weak var delegate: DiscoverShelfDelegate? {
        didSet { for list in lists { list.view.delegate = delegate } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        sides = (
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        )
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor), row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sides.leading, sides.trailing,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the day's album and what stands beside it, and answers the card for the page to wire up.
    func show(_ content: Content) -> DiscoverTodayView {
        let metrics = content.metrics
        sides.leading.constant = metrics.leading
        sides.trailing.constant = -metrics.trailing
        row.spacing = metrics.front.gap
        while lists.count < content.beside.count { addList() }
        for (place, list) in lists.enumerated() {
            list.view.isHidden = place >= content.beside.count
            list.width.constant = metrics.front.list
            guard place < content.beside.count else { continue }
            let shelf = content.beside[place]
            list.view.show(
                shelf, most: metrics.front.places, title: DiscoverCopy.title(of: shelf.kind, in: content.world), in: content.world, content.person, content.day
            )
        }
        let width = metrics.usable - CGFloat(content.beside.count) * (metrics.front.list + metrics.front.gap)
        let view = card(DiscoverTodayView.Stance(in: CGSize(width: width, height: content.height), on: metrics.front, fold: metrics.foldAcrossToday))
        view.show(content.words, of: content.album)
        return view
    }

    private func addList() {
        let view = DiscoverListView()
        view.delegate = delegate
        let width = view.widthAnchor.constraint(equalToConstant: 0)
        width.isActive = true
        row.addArrangedSubview(view)
        lists.append((view, width))
    }

    /// The card in the stance it needs now; one that already stands so is kept, with its cover on it.
    private func card(_ stance: DiscoverTodayView.Stance) -> DiscoverTodayView {
        if let today, today.stance == stance { return today }
        today?.removeFromSuperview()
        let fresh = DiscoverTodayView(stance)
        fresh.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        fresh.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        row.insertArrangedSubview(fresh, at: 0)
        today = fresh
        return fresh
    }
}

/// Where today's album will stand, while the catalogue it is picked from is still on its way.
final class DiscoverWaitingCell: UICollectionViewCell {

    static let reuseID = "DiscoverWaitingCell"
    private let card = UIView()
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var sides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.backgroundColor = .flaccyQuaternaryFill
        card.layer.cornerRadius = 24
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        label.font = .scaled(.subheadline, size: 15, weight: .medium, maxSize: 23)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = String(localized: "Getting the catalog. Today's Album is picked from it.")
        let column = UIStackView(arrangedSubviews: [spinner, label])
        column.axis = .vertical
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        card.addSubview(column)
        sides = (
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        )
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor), card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sides.leading, sides.trailing,
            column.centerXAnchor.constraint(equalTo: card.centerXAnchor), column.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            column.widthAnchor.constraint(lessThanOrEqualTo: card.widthAnchor, constant: -48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ metrics: DiscoverMetrics) {
        sides.leading.constant = metrics.leading
        sides.trailing.constant = -metrics.trailing
        spinner.startAnimating()
    }
}
