import FlaccyCore
import UIKit

/// Get It: the places that sell or give an album, those that have a page for it before those that are searched, and files
/// before discs. Each opens in the browser; Flaccy names no price and sells nothing. Above them stands the way to say that
/// nothing has to be got, for an album that is on a disc or somewhere else the library does not see.
final class DiscoverOffersViewController: UITableViewController {

    private enum Part {
        case own
        case files
        case discs
    }

    private let model: DiscoverAlbumModel
    private let place: Discover.Place
    private let onOwn: (Bool) -> Void
    private var parts: [(part: Part, offers: [Discover.Offer])] = []

    /// Shows the sheet, or a popover at `source` where there is room for one, dark over a page that is always dark.
    /// `onOwn` is told, once it is gone, that the person owns the album already, or that this is taken back.
    static func present(_ album: Discover.Album, from host: UIViewController, at source: UIView?, onOwn: @escaping (Bool) -> Void) {
        let offers = DiscoverOffersViewController(album, onOwn: onOwn)
        let navigation = UINavigationController(rootViewController: offers)
        navigation.modalPresentationStyle = .popover
        navigation.preferredContentSize = CGSize(width: 400, height: 520)
        navigation.anchorPopover(at: source, fallback: host.view)
        navigation.popoverPresentationController?.backgroundColor = .flaccyGroupedBackground
        let sheet = navigation.popoverPresentationController?.adaptiveSheetPresentationController
        sheet?.opensAtHalf()
        sheet?.prefersGrabberVisible = true
        sheet?.prefersEdgeAttachedInCompactHeight = true
        if host.overrideUserInterfaceStyle != .unspecified {
            navigation.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
            navigation.popoverPresentationController?.traitOverrides.userInterfaceStyle = host.overrideUserInterfaceStyle
            sheet?.traitOverrides.userInterfaceStyle = host.overrideUserInterfaceStyle
        }
        host.present(navigation, animated: true)
    }

    init(_ album: Discover.Album, onOwn: @escaping (Bool) -> Void) {
        model = DiscoverAlbumModel(album)
        place = model.standing
        self.onOwn = onOwn
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.setFittingTitle(DiscoverCopy.getIt)
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        tableView.backgroundColor = .flaccyGroupedBackground
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "offer")
        tableView.tableHeaderView = heading()
        model.onChange = { [weak self] in self?.arrange() }
        arrange()
        model.read()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let header = tableView.tableHeaderView else { return }
        header.layoutMargins = UIEdgeInsets(top: 0, left: tableView.layoutMargins.left, bottom: 0, right: tableView.layoutMargins.right)
        let height = header.systemLayoutSizeFitting(
            CGSize(width: tableView.bounds.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        guard abs(header.frame.height - height) > 0.5 else { return }
        header.frame.size.height = height
        tableView.tableHeaderView = header
    }

    private func heading() -> UIView {
        let cover = DiscoverCoverView(radius: 8)
        cover.show(model.album, side: 60)
        let (name, artist) = (UILabel(), UILabel())
        name.text = model.album.title
        name.font = .scaled(.headline, size: 17, weight: .semibold)
        name.setLines(2, large: 4)
        artist.text = model.album.credit
        artist.font = .scaled(.subheadline, size: 15, weight: .regular)
        artist.textColor = .flaccySecondaryLabel
        artist.setLines()
        for label in [name, artist] { label.adjustsFontForContentSizeCategory = true }
        let words = UIStackView(arrangedSubviews: [name, artist])
        words.axis = .vertical
        words.spacing = 2
        let row = UIStackView(arrangedSubviews: [cover, words])
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        let header = UIView()
        header.insetsLayoutMarginsFromSafeArea = false
        header.addSubview(row)
        let foot = row.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -12)
        foot.priority = .defaultHigh
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: 60), cover.heightAnchor.constraint(equalToConstant: 60),
            row.topAnchor.constraint(equalTo: header.topAnchor, constant: 8), foot,
            row.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor),
        ])
        return header
    }

    private func arrange() {
        let offers = model.offers
        let fresh = [(Part.files, offers.filter { $0.store.gives != .discs }), (Part.discs, offers.filter { $0.store.gives == .discs })].filter { !$0.1.isEmpty }
        guard parts.isEmpty || fresh.map(\.1) != parts.filter({ $0.part != .own }).map(\.offers) else { return }
        parts = (place == .owned ? [] : [(part: .own, offers: [])]) + fresh.map { (part: $0.0, offers: $0.1) }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { parts.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        parts[section].part == .own ? 1 : parts[section].offers.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch parts[section].part {
        case .own: nil
        case .files: String(localized: "Files to Keep")
        case .discs: String(localized: "CDs and Vinyl")
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if parts[section].part == .own { return place == .held ? nil : DiscoverCopy.ownLine }
        return section == parts.count - 1 ? DiscoverCopy.offersNote : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "offer", for: indexPath)
        cell.backgroundColor = .flaccySecondaryGroupedBackground
        guard parts[indexPath.section].part != .own else {
            dressOwn(cell)
            return cell
        }
        let offer = parts[indexPath.section].offers[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = offer.store.name
        content.secondaryText = DiscoverCopy.line(of: offer)
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        content.image = UIImage(systemName: Self.symbol(offer.store.gives))
        content.imageProperties.tintColor = .tintColor
        content.imageProperties.reservedLayoutSize.width = 28
        cell.contentConfiguration = content
        let arrow = UIImageView(image: UIImage(systemName: offer.isExact ? "arrow.up.forward" : "magnifyingglass"))
        arrow.tintColor = .flaccyTertiaryLabel
        cell.accessoryView = arrow
        cell.accessibilityTraits = .link
        return cell
    }

    private func dressOwn(_ cell: UITableViewCell) {
        let deed = DiscoverDeeds.Deed.own(place != .held)
        var content = cell.defaultContentConfiguration()
        content.text = deed.title
        content.image = UIImage(systemName: deed.symbol)
        content.imageProperties.tintColor = .tintColor
        content.imageProperties.reservedLayoutSize.width = 28
        cell.contentConfiguration = content
        cell.accessoryView = nil
        cell.accessibilityTraits = .button
    }

    private static func symbol(_ gives: Discover.Gives) -> String {
        switch gives {
        case .lossless: "waveform"
        case .compressed: "music.note"
        case .free: "gift"
        case .discs: "opticaldisc"
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard parts[indexPath.section].part != .own else {
            return dismiss(animated: true) { [onOwn, place] in onOwn(place != .held) }
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.open(parts[indexPath.section].offers[indexPath.row].url)
    }
}
