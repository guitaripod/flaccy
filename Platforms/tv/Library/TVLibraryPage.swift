import FlaccyCore
import UIKit

/// A page of the library: a collection that fills the screen, and in its place the reason when there is nothing to show.
class TVLibraryPage: UIViewController, UICollectionViewDelegate {

    private(set) lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    private let status = TVStatusView()
    private var observers: [NSObjectProtocol] = []
    private var pendingRefresh: Task<Void, Never>?
    private var isShown = false
    private var isStale = false

    /// What, besides the library, this page is made from.
    var sources: [Notification.Name] { [] }

    func makeLayout() -> UICollectionViewLayout { TVLayout.page { _, _ in TVLayout.grid() } }

    /// Reads what the page shows and applies it.
    func refresh() {}

    /// What the page says when it is empty although the library is not.
    var emptyWords: TVLibraryState.Words? { nil }

    /// Whether the page is still reading what it will show, so `showStatus()` waits instead of showing nothing.
    var isWaiting: Bool { false }

    /// The cover whose colours the screen takes while `index` has the focus.
    func cover(at index: IndexPath) -> TVCover? { nil }

    /// The cover this page belongs to, whose colours the screen takes again when the person comes back to it.
    var lead: TVCover.Key? { nil }

    /// What pressing select on a cell does.
    func open(at index: IndexPath) {}

    /// Whether the focus may rest on a cell.
    func mayFocus(at index: IndexPath) -> Bool { true }

    /// What holding select on a cell offers.
    func menu(at index: IndexPath) -> UIMenu? { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        collection.backgroundColor = .clear
        collection.remembersLastFocusedIndexPath = true
        collection.delegate = self
        collection.clipsToBounds = false
        view.addSubview(collection)
        collection.pin(to: view)
        collection.contentInsetAdjustmentBehavior = .scrollableAxes
        view.addSubview(status)
        status.pin(to: view, insets: NSDirectionalEdgeInsets(top: 140, leading: TVMetrics.side, bottom: 60, trailing: TVMetrics.side))
        status.isHidden = true
        setContentScrollView(collection, for: .top)
        for name in TVLibraryState.changes + sources {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
        refresh()
        showStatus()
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isShown = true
        TVRouter.shared.light(lead)
        guard isStale else { return }
        isStale = false
        refresh()
        showStatus()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isShown = false
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        status.isHidden ? [collection] : [status]
    }

    /// Reads the page again a moment after the last of a burst of changes, and only once it is on the screen.
    func refreshSoon() {
        guard isShown || !isViewLoaded || view.window != nil else {
            isStale = true
            return
        }
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.refresh()
            self?.showStatus()
        }
    }

    func showStatus() {
        let words = TVLibraryState.words() ?? emptyWords ?? (isWaiting ? TVLibraryState.waitingWords() : nil)
        let wasHidden = status.isHidden
        status.isHidden = words == nil
        collection.isHidden = words != nil
        if let words { status.show(symbol: words.symbol, title: words.title, body: words.body, actions: words.actions) }
        if wasHidden != status.isHidden { setNeedsFocusUpdate() }
        if words != nil { (tabBarController as? TVTabController)?.focusOnPage() }
    }

    func collectionView(
        _ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        guard let index = context.nextFocusedIndexPath, let cover = cover(at: index) else { return }
        TVFocusLight.shared.rest(on: cover)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        open(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        mayFocus(at: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let index = indexPaths.first, let menu = menu(at: index) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }
}

/// Lets the light behind the library follow the focus, once it has rested on something for a moment.
@MainActor
final class TVFocusLight {

    static let shared = TVFocusLight()
    private var pending: Task<Void, Never>?

    func rest(on cover: TVCover) {
        pending?.cancel()
        guard let lead = cover.lead else { return }
        pending = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            TVRouter.shared.light(lead)
        }
    }
}

/// The shapes of the library's pages.
@MainActor
enum TVLayout {

    static let columns = 6

    /// A page whose sections keep the margins they name themselves, instead of adding the screen's own to them.
    static func page(_ section: @escaping UICollectionViewCompositionalLayoutSectionProvider) -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.contentInsetsReference = .none
        return UICollectionViewCompositionalLayout(sectionProvider: section, configuration: configuration)
    }

    /// The side of a cover in a row of `columns` across the screen.
    static func side(columns: Int = columns, width: CGFloat = 1920 - TVMetrics.side * 2) -> CGFloat {
        ((width - TVMetrics.itemSpacing * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
    }

    static func header(height: CGFloat = 76) -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
            elementKind: TVHeaderView.kind, alignment: .top
        )
    }

    /// Covers in rows, as many across as fit.
    static func grid(columns: Int = columns, header: Bool = false) -> NSCollectionLayoutSection {
        let side = side(columns: columns)
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(side), heightDimension: .absolute(side + TVMetrics.captionHeight)))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side + TVMetrics.captionHeight)),
            repeatingSubitem: item, count: columns
        )
        group.interItemSpacing = .fixed(TVMetrics.itemSpacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = TVMetrics.rowSpacing
        section.contentInsets = .init(top: 12, leading: TVMetrics.side, bottom: TVMetrics.sectionSpacing, trailing: TVMetrics.side)
        if header { section.boundarySupplementaryItems = [Self.header()] }
        return section
    }

    /// Covers in one row that scrolls sideways.
    static func shelf(columns: Int = columns) -> NSCollectionLayoutSection {
        let side = side(columns: columns)
        let size = NSCollectionLayoutSize(widthDimension: .absolute(side), heightDimension: .absolute(side + TVMetrics.captionHeight))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = TVMetrics.itemSpacing
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsets = .init(top: 12, leading: TVMetrics.side, bottom: TVMetrics.sectionSpacing, trailing: TVMetrics.side)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    /// Full rows, one under the other.
    static func rows(height: CGFloat, spacing: CGFloat = 8, header: Bool = false, inset: CGFloat = TVMetrics.side) -> NSCollectionLayoutSection {
        rows(height: .absolute(height), spacing: spacing, header: header, inset: inset)
    }

    /// A block of words under its header, as tall as the words need.
    static func reading() -> NSCollectionLayoutSection {
        rows(height: .estimated(320), spacing: 0, header: true, inset: TVMetrics.side)
    }

    private static func rows(height: NSCollectionLayoutDimension, spacing: CGFloat, header: Bool, inset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = spacing
        section.contentInsets = .init(top: 8, leading: inset, bottom: TVMetrics.sectionSpacing, trailing: inset)
        if header { section.boundarySupplementaryItems = [Self.header()] }
        return section
    }
}
