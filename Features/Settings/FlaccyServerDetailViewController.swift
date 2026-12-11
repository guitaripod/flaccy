import FlaccyCore
import MidgarCore
import UIKit

/// The screen of one Flaccy Server (docs/server/UX.md section 4): a hero with its status and what it looked up for every
/// device, then Library, Sync, Devices and Disconnect.
final class FlaccyServerDetailViewController: UITableViewController {

    nonisolated enum Section: Int, Hashable, CaseIterable {
        case library
        case onThisDevice
        case sync
        case devices
        case disconnect
    }

    nonisolated enum Row: Hashable {
        case libraryToggle(title: String, isOn: Bool)
        case move(title: String, value: String, isMoving: Bool)
        case syncToggle(title: String, isOn: Bool)
        case proSync(String)
        case devicesLoading
        case devicesFailed(String)
        case device(FlaccyServerDetailViewModel.DeviceRow)
        case disconnect(String)
    }

    private let model: FlaccyServerDetailViewModel
    private lazy var dataSource = DataSource(tableView: tableView) { [weak self] tableView, indexPath, row in
        self?.cell(for: row, at: indexPath, in: tableView) ?? UITableViewCell()
    }
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let heavy = UIImpactFeedbackGenerator(style: .medium)
    private let notification = UINotificationFeedbackGenerator()
    private var lastStatusLine = ""
    private let hero = FlaccyServerHeroView()

    init(record: RemoteServerRecord) {
        model = FlaccyServerDetailViewModel(record: record)
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        tableView.accessibilityIdentifier = "flaccyServer.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        dataSource.titles = { section in Self.header(for: section) }
        refreshControl = UIRefreshControl()
        refreshControl?.addAction(UIAction { [weak self] _ in self?.refreshDevices() }, for: .valueChanged)
        hero.apply(model)
        tableView.tableHeaderView = hero
        model.onChange = { [weak self] in self?.modelChanged() }
        model.onProRequested = { [weak self] in self?.presentPaywall() }
        model.start()
        applySnapshot(animated: false)
    }

    deinit {
        MainActor.assumeIsolated { model.stop() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizeHeroToFit()
        followScroll()
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        followScroll()
    }

    /// Stretches the hero's gradient up to the top of the screen however far the table is pulled, and puts the server's
    /// name in the navigation bar only once the hero's own name has scrolled under it, so the name never shows twice.
    private func followScroll() {
        let top = tableView.adjustedContentInset.top
        let scrolled = tableView.contentOffset.y + top
        hero.topBleed = top + max(0, -scrolled)
        if tableView.subviews.first !== hero { tableView.sendSubviewToBack(hero) }
        let title = scrolled > hero.nameBottom ? model.name : nil
        if navigationItem.title != title { navigationItem.title = title }
    }

    /// A `tableHeaderView` is frame-driven, so the hero's Auto Layout height is measured whenever the width or content
    /// changes and the header assigned again for the table to adopt it.
    private func sizeHeroToFit() {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        let height = hero.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        guard abs(hero.frame.height - height) > 0.5 || abs(hero.frame.width - width) > 0.5 else { return }
        hero.frame = CGRect(x: 0, y: 0, width: width, height: height)
        tableView.tableHeaderView = hero
    }

    private final class DataSource: UITableViewDiffableDataSource<Section, Row> {
        var titles: ((Section) -> String?)?

        override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
            sectionIdentifier(for: section).flatMap { titles?($0) }
        }
    }

    private static func header(for section: Section) -> String? {
        switch section {
        case .library: String(localized: "Library")
        case .onThisDevice: ServerMoveCopy.sectionHeader
        case .sync: String(localized: "Sync")
        case .devices: String(localized: "Devices")
        case .disconnect: nil
        }
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .library:
            return [.libraryToggle(title: model.libraryToggleTitle, isOn: model.isLibraryShown)]
        case .onThisDevice:
            switch model.moveRow {
            case .hidden: return []
            case .offer: return [.move(title: model.moveTitle, value: model.moveValue, isMoving: false)]
            case .moving: return [.move(title: model.moveTitle, value: model.moveValue, isMoving: true)]
            }
        case .sync:
            return model.isPro ? [.syncToggle(title: model.syncToggleTitle, isOn: model.isSyncOn)] : [.proSync(model.proRowTitle)]
        case .devices:
            switch model.devices {
            case .loading: return [.devicesLoading]
            case .failed(let message): return [.devicesFailed(message)]
            case .loaded(let devices): return devices.map(Row.device)
            }
        case .disconnect:
            return [.disconnect(model.disconnectTitle)]
        }
    }

    private func applySnapshot(animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        for section in Section.allCases {
            let items = rows(in: section)
            guard !items.isEmpty else { continue }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    private func modelChanged() {
        guard isViewLoaded else { return }
        refreshControl?.endRefreshing()
        hero.apply(model)
        sizeHeroToFit()
        applySnapshot(animated: false)
        let line = model.statusLine
        if line != lastStatusLine {
            lastStatusLine = line
            UIAccessibility.post(notification: .announcement, argument: line)
        }
    }

    private func cell(for row: Row, at indexPath: IndexPath, in tableView: UITableView) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = UIListContentConfiguration.valueCell()
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .none
        cell.accessibilityTraits = .staticText
        cell.accessibilityValue = nil
        cell.accessibilityLabel = nil
        switch row {
        case .libraryToggle(let title, let isOn):
            content = .cell()
            content.text = title
            content.textProperties.numberOfLines = 0
            cell.accessoryView = makeSwitch(isOn: isOn, label: title, identifier: "flaccyServer.library") { [weak self] on in
                self?.libraryChanged(on)
            }
            cell.accessibilityIdentifier = "flaccyServer.libraryRow"
        case .syncToggle(let title, let isOn):
            content = .cell()
            content.text = title
            cell.accessoryView = makeSwitch(isOn: isOn, label: title, identifier: "flaccyServer.sync") { [weak self] on in
                self?.syncChanged(on)
            }
            cell.accessibilityIdentifier = "flaccyServer.syncRow"
        case .move(let title, let value, let isMoving):
            content = .subtitleCell()
            content.text = title
            content.secondaryText = value
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.image = UIImage(systemName: isMoving ? "arrow.triangle.2.circlepath" : "arrow.down.right.and.arrow.up.left")
            content.imageProperties.tintColor = .systemIndigo
            cell.accessoryType = isMoving ? .none : .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityTraits = isMoving ? [.staticText, .updatesFrequently] : .button
            cell.accessibilityIdentifier = "flaccyServer.move"
        case .proSync(let title):
            content = .cell()
            content.text = title
            content.textProperties.numberOfLines = 0
            content.textProperties.color = .tintColor
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityTraits = .button
            cell.accessibilityHint = String(localized: "Opens Flaccy Pro")
            cell.accessibilityIdentifier = "flaccyServer.proSync"
        case .devicesLoading:
            content = .cell()
            content.text = String(localized: "Loading devices\u{2026}")
            content.textProperties.color = .flaccySecondaryLabel
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
        case .devicesFailed(let message):
            content = .cell()
            content.text = message
            content.textProperties.numberOfLines = 0
            content.textProperties.color = .flaccySecondaryLabel
            cell.accessibilityIdentifier = "flaccyServer.devicesFailed"
        case .device(let device):
            content = .subtitleCell()
            content.text = device.name
            content.secondaryText = device.isCurrent ? model.thisDeviceLabel : device.lastSeen
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            if device.isCurrent {
                cell.selectionStyle = .default
                cell.accessoryView = Self.pencil()
                cell.accessibilityTraits = .button
                cell.accessibilityHint = String(localized: "Renames this device")
            }
            cell.accessibilityIdentifier = "flaccyServer.device"
        case .disconnect(let title):
            content = .cell()
            content.text = title
            content.textProperties.color = .systemRed
            content.textProperties.alignment = .center
            cell.selectionStyle = .default
            cell.accessibilityTraits = .button
            cell.accessibilityIdentifier = "flaccyServer.disconnect"
        }
        cell.contentConfiguration = content
        return cell
    }

    private static func pencil() -> UIView {
        let image = UIImageView(image: UIImage(systemName: "pencil"))
        image.tintColor = .flaccySecondaryLabel
        image.sizeToFit()
        return image
    }

    private func makeSwitch(isOn: Bool, label: String, identifier: String, onChange: @escaping (Bool) -> Void) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.accessibilityLabel = label
        toggle.accessibilityIdentifier = identifier
        toggle.addAction(UIAction { [weak toggle] _ in
            guard let toggle else { return }
            onChange(toggle.isOn)
        }, for: .valueChanged)
        return toggle
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .proSync, .disconnect: true
        case .move?: true
        case .device(let device)?: device.isCurrent
        default: false
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .proSync: presentPaywall()
        case .move?: presentMove()
        case .disconnect: confirmDisconnect()
        case .device(let device)?: promptRename(device)
        default: break
        }
    }

    override func tableView(
        _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard case .device(let device)? = dataSource.itemIdentifier(for: indexPath), !device.isCurrent else { return nil }
        let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { [weak self] _, _, done in
            self?.confirmRemove(device)
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [remove])
    }

    private func presentMove() {
        impact.impactOccurred()
        ServerMoveViewController.present(serverID: model.serverID, from: self)
    }

    private func presentPaywall() {
        impact.impactOccurred()
        PaywallViewController.presentSheet(from: self)
    }

    private func refreshDevices() {
        impact.impactOccurred()
        Task { await model.loadDevices() }
        Task { await model.loadLookups() }
    }

    private func libraryChanged(_ shown: Bool) {
        impact.impactOccurred()
        Task {
            do {
                try await model.setLibraryShown(shown)
                notification.notificationOccurred(.success)
            } catch {
                notification.notificationOccurred(.error)
                ToastView.show(RemoteFailure.from(error, host: model.address).errorDescription ?? "", in: view, style: .error)
                applySnapshot(animated: false)
            }
        }
    }

    private func syncChanged(_ on: Bool) {
        impact.impactOccurred()
        Task { await model.setSyncOn(on) }
    }

    private func promptRename(_ device: FlaccyServerDetailViewModel.DeviceRow) {
        impact.impactOccurred()
        let alert = UIAlertController(
            title: String(localized: "Rename This Device"),
            message: String(localized: "This is the name \(model.name) shows for this device."),
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.text = device.name
            field.placeholder = String(localized: "Name")
            field.autocapitalizationType = .words
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Rename"), style: .default) { [weak self, weak alert] _ in
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self?.rename(device, to: name)
        })
        present(alert, animated: true)
    }

    private func rename(_ device: FlaccyServerDetailViewModel.DeviceRow, to name: String) {
        guard !name.isEmpty else {
            notification.notificationOccurred(.warning)
            ToastView.show(String(localized: "A device needs a name. Type one and try again."), in: view, style: .error)
            return
        }
        Task {
            do {
                try await model.rename(device: device, to: name)
                notification.notificationOccurred(.success)
            } catch {
                notification.notificationOccurred(.error)
                ToastView.show(FlaccyServerDetailViewModel.devicesFailure(error, server: model.name), in: view, style: .error)
            }
        }
    }

    private func confirmRemove(_ device: FlaccyServerDetailViewModel.DeviceRow) {
        heavy.impactOccurred()
        let alert = UIAlertController(
            title: String(localized: "Remove \u{201C}\(device.name)\u{201D}?"),
            message: String(localized: "It stops syncing with \(model.name) and needs a new code to be added again."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Remove"), style: .destructive) { [weak self] _ in
            self?.remove(device)
        })
        present(alert, animated: true)
    }

    private func remove(_ device: FlaccyServerDetailViewModel.DeviceRow) {
        Task {
            do {
                try await model.remove(device: device)
                notification.notificationOccurred(.success)
            } catch {
                notification.notificationOccurred(.error)
                ToastView.show(FlaccyServerDetailViewModel.devicesFailure(error, server: model.name), in: view, style: .error)
            }
        }
    }

    private func confirmDisconnect() {
        heavy.impactOccurred()
        let alert = UIAlertController(title: model.disconnectTitle, message: model.disconnectMessage, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Disconnect"), style: .destructive) { [weak self] _ in
            self?.disconnect()
        })
        present(alert, animated: true)
    }

    private func disconnect() {
        Task {
            do {
                try await model.disconnect()
                ServerSyncLifecycle.shared.disconnected()
                notification.notificationOccurred(.success)
                navigationController?.popViewController(animated: true)
            } catch {
                notification.notificationOccurred(.error)
                ToastView.show(
                    String(localized: "Couldn't disconnect from \(model.name). Try again in a moment."), in: view, style: .error
                )
            }
        }
    }
}
