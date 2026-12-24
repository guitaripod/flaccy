import FlaccyCore
import MidgarUI
import UIKit

/// Find Online in the artwork sheet: the words to search by and a shelf of the covers found, a row that scrolls sideways or,
/// where there is the width for it, a grid of all of them. The row keeps its height whatever it holds, covers, blank places
/// or a word on why there are none.
final class OnlineCoverSection: UIStackView {

    /// The cover that was picked, with the small picture the shelf already has of it.
    var onPick: ((ArtworkCandidate, UIImage) -> Void)?

    private nonisolated enum Item: Hashable, Sendable {
        case cover(ArtworkCandidate.ID)
        case placeholder(Int)
    }

    private static let gridWidth: CGFloat = 560

    /// How many places there are at least, blank ones too, while pictures are on their way.
    private var places: Int { isGrid ? 10 : 4 }

    let searchField = UISearchTextField()
    private let session: CoverSearchSession
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let message = UILabel()
    private let retryButton = UIButton(configuration: .tinted())
    private lazy var messageStack = UIStackView(arrangedSubviews: [message, retryButton])
    private lazy var shelf = ArtworkTileCell.makeShelf(delegate: self)
    private lazy var dataSource = makeDataSource()
    private lazy var shelfHeight = shelf.heightAnchor.constraint(equalToConstant: ArtworkTileCell.size.height)
    private var isGrid = false
    private var shelfGrowth: NSKeyValueObservation?
    private var announced: CoverSearchSession.Status?

    init(subject: ArtworkSubject) {
        session = CoverSearchSession(subject: subject)
        super.init(frame: .zero)
        axis = .vertical
        spacing = 12
        addArrangedSubview(makeHeader())
        setUpSearchField()
        addArrangedSubview(searchField)
        addArrangedSubview(makeShelfHolder())
        session.onChange = { [weak self] in self?.refresh() }
        shelfGrowth = shelf.observe(\.contentSize) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.setNeedsLayout() }
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let fitsGrid = bounds.width >= Self.gridWidth
        if fitsGrid != isGrid {
            isGrid = fitsGrid
            shelf.isScrollEnabled = !isGrid
            shelf.setCollectionViewLayout(isGrid ? ArtworkTileCell.makeGrid() : ArtworkTileCell.makeRow(), animated: false)
            refresh()
        }
        fitShelf()
    }

    /// Gives the grid the height of all it holds; the page it lies on scrolls.
    private func fitShelf() {
        let row = ArtworkTileCell.size.height
        let height = isGrid ? max(shelf.collectionViewLayout.collectionViewContentSize.height, row) : row
        if abs(shelfHeight.constant - height) > 0.5 { shelfHeight.constant = height }
    }

    func start() {
        searchField.text = session.defaultQuery
        session.start(session.defaultQuery)
    }

    /// Marks the cover in the frame, or none when the picture there came from somewhere else.
    func choose(_ id: ArtworkCandidate.ID?) {
        session.choose(id)
    }

    private func makeHeader() -> UIView {
        let title = UILabel()
        title.text = String(localized: "Find Online")
        title.font = .scaled(.headline, size: 17, weight: .semibold)
        title.textColor = .white
        title.numberOfLines = 0
        title.accessibilityTraits = .header
        spinner.color = .white
        spinner.hidesWhenStopped = true
        let row = UIStackView(arrangedSubviews: [title, spinner, UIView()])
        row.spacing = 8
        row.alignment = .center
        return row
    }

    private func setUpSearchField() {
        searchField.placeholder = String(localized: "Search for a cover")
        searchField.accessibilityLabel = String(localized: "Search for a cover")
        searchField.returnKeyType = .search
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)
    }

    private func makeShelfHolder() -> UIView {
        message.font = .scaled(.footnote, size: 13, weight: .regular)
        message.textColor = UIColor.white.withAlphaComponent(0.7)
        message.textAlignment = .center
        message.numberOfLines = 0
        retryButton.configuration?.title = String(localized: "Try Again")
        retryButton.configuration?.cornerStyle = .capsule
        retryButton.configuration?.baseForegroundColor = .white
        retryButton.configuration?.baseBackgroundColor = .white
        retryButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        messageStack.axis = .vertical
        messageStack.alignment = .center
        messageStack.spacing = 12
        messageStack.translatesAutoresizingMaskIntoConstraints = false

        let holder = UIView()
        holder.addSubview(shelf)
        holder.addSubview(messageStack)
        let snug = holder.heightAnchor.constraint(equalTo: shelf.heightAnchor)
        snug.priority = .defaultHigh
        NSLayoutConstraint.activate([
            shelfHeight,
            shelf.topAnchor.constraint(equalTo: holder.topAnchor),
            shelf.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            shelf.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            holder.heightAnchor.constraint(greaterThanOrEqualTo: shelf.heightAnchor),
            holder.heightAnchor.constraint(greaterThanOrEqualTo: messageStack.heightAnchor),
            snug,
            messageStack.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            messageStack.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 12),
            messageStack.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -12),
        ])
        return holder
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Int, Item> {
        let registration = UICollectionView.CellRegistration<ArtworkTileCell, Item> { [weak self] cell, _, item in
            guard let self, case .cover(let id) = item,
                  let cover = session.covers.first(where: { $0.candidate.id == id })
            else { return cell.configureAsPlaceholder() }
            cell.configure(
                image: cover.picture, title: cover.candidate.title, detail: cover.detail,
                accessibilityLabel: cover.accessibilityLabel, isSelected: id == session.chosen
            )
        }
        return UICollectionViewDiffableDataSource(collectionView: shelf) { shelf, indexPath, item in
            shelf.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: item)
        }
    }

    private func submit() {
        searchField.resignFirstResponder()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if searchField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            searchField.text = session.defaultQuery
        }
        shelf.setContentOffset(CGPoint(x: -shelf.adjustedContentInset.left, y: 0), animated: false)
        session.start(searchField.text ?? "")
    }

    private func refresh() {
        let blanks = session.expectsPictures ? max(0, places - session.covers.count) : 0
        let covers = session.covers.map { Item.cover($0.candidate.id) }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(covers + (0..<blanks).map(Item.placeholder))
        snapshot.reconfigureItems(covers.filter(dataSource.snapshot().itemIdentifiers.contains))
        dataSource.apply(snapshot, animatingDifferences: window != nil && !UIAccessibility.isReduceMotionEnabled)
        if session.isSearching { spinner.startAnimating() } else { spinner.stopAnimating() }
        showMessage()
    }

    private func showMessage() {
        let status = session.status
        message.text = switch status {
        case .waiting: String(localized: "Search Apple Music, Deezer and Cover Art Archive")
        case .nothing: String(localized: "No matching covers found online. Try Photos or Files instead.")
        case .unreachable: String(localized: "Couldn't reach the cover catalogs. Check your connection and try again.")
        case .searching, .found: nil
        }
        messageStack.isHidden = message.text == nil
        retryButton.isHidden = status != .unreachable
        guard announced != status else { return }
        announced = status
        if status == .nothing || status == .unreachable {
            UIAccessibility.post(notification: .announcement, argument: message.text)
        }
    }
}

extension OnlineCoverSection: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .cover = dataSource.itemIdentifier(for: indexPath) { true } else { false }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard case .cover(let id) = dataSource.itemIdentifier(for: indexPath),
              let cover = session.covers.first(where: { $0.candidate.id == id })
        else { return }
        onPick?(cover.candidate, cover.picture)
    }
}

#if DEBUG
extension OnlineCoverSection {

    var debugStatus: CoverSearchSession.Status { session.status }

    var debugCovers: [CoverSearchSession.Cover] { session.covers }

    func debugSearch(_ words: String) {
        searchField.text = words
        submit()
    }

    func debugPick(_ index: Int) {
        guard session.covers.indices.contains(index) else { return }
        onPick?(session.covers[index].candidate, session.covers[index].picture)
    }
}
#endif
