import FlaccyCore
import MidgarCore
import UIKit

extension SettingsViewController {

    func observeServers() {
        serversModel.onChange = { [weak self] in
            self?.applySnapshot(animated: true)
        }
        serversModel.start()
    }

    func serverRows() -> [Row] {
        serversModel.rows.map { Row.server($0) } + [.addFlaccyServer, .addServer]
    }

    func configureServerRow(_ row: Row, cell: UITableViewCell, content: inout UIListContentConfiguration) {
        switch row {
        case .server(let server):
            content.image = RowIcon.image(systemName: "server.rack", tint: .systemIndigo)
            content.text = server.name
            content.secondaryTextProperties.numberOfLines = 0
            cell.accessibilityLabel = server.name
            if let flaccy = server.flaccy {
                configureFlaccyServerRow(flaccy, cell: cell, content: &content)
            } else {
                content.secondaryText = RemoteCopy.detail(for: server)
                content.secondaryTextProperties.color = server.lastFailure == nil ? .flaccySecondaryLabel : .systemRed
                cell.selectionStyle = .none
                cell.accessoryView = makeServerMenuButton(for: server)
                cell.accessibilityTraits = []
                cell.accessibilityValue = RemoteCopy.detail(for: server)
                cell.accessibilityIdentifier = "settings.row.server"
            }

        case .addFlaccyServer:
            content.image = RowIcon.image(systemName: "plus", tint: .systemGreen)
            content.text = String(localized: "Add Flaccy Server")
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = String(localized: "Add Flaccy Server")
            cell.accessibilityIdentifier = "settings.row.addFlaccyServer"

        case .addServer:
            content.image = RowIcon.image(systemName: "plus", tint: .systemGray)
            content.text = String(localized: "Add Other Server")
            content.textProperties.color = .tintColor
            cell.accessibilityLabel = String(localized: "Add Other Server")
            cell.accessibilityIdentifier = "settings.row.addServer"

        case .downloadQuality(let quality):
            content.image = RowIcon.image(systemName: "arrow.down.circle.fill", tint: .systemBlue)
            content.text = RemoteCopy.downloadQualityTitle
            cell.selectionStyle = .none
            cell.accessibilityTraits = []
            cell.accessoryView = makeDownloadQualityButton(selected: quality)
            cell.accessibilityIdentifier = "settings.row.downloadQuality"

        case .cacheLimit:
            content.image = RowIcon.image(systemName: "externaldrive.fill", tint: .systemTeal)
            content.text = String(localized: "Cache Limit")
            cell.selectionStyle = .none
            cell.accessibilityTraits = []
            cell.accessoryView = makeCacheLimitStepper(gigabytes: serversModel.cacheLimitGigabytes)
            cell.accessibilityIdentifier = "settings.row.cacheLimit"

        case .cacheUsage(let caption):
            content = .cell()
            content.text = caption.isEmpty ? "\u{2026}" : caption
            content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
            content.textProperties.color = .flaccySecondaryLabel
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
            cell.accessibilityIdentifier = "settings.row.cacheUsage"

        case .clearCache:
            content.image = RowIcon.image(systemName: "trash.fill", tint: .systemRed)
            content.text = String(localized: "Clear Cache")
            content.textProperties.color = .systemRed
            cell.accessibilityLabel = String(localized: "Clear Cache")
            cell.accessibilityHint = String(localized: "Removes cached songs and keeps your downloads")
            cell.accessibilityIdentifier = "settings.row.clearCache"

        case .removeDownloads:
            content.image = RowIcon.image(systemName: "arrow.down.circle.fill", tint: .systemOrange)
            content.text = RemoteCopy.removeAllDownloads
            content.secondaryText = RemoteCopy.downloadsFooter(serversModel.downloadsUsage)
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 0
            content.textProperties.color = .systemOrange.forWords
            cell.accessibilityLabel = RemoteCopy.removeAllDownloads
            cell.accessibilityHint = String(localized: "Deletes every downloaded song from this device")
            cell.accessibilityIdentifier = "settings.row.removeDownloads"

        default:
            break
        }
    }

    private func configureFlaccyServerRow(
        _ flaccy: FlaccyServerRowModel, cell: UITableViewCell, content: inout UIListContentConfiguration
    ) {
        content.secondaryText = flaccy.statusLine
        content.secondaryTextProperties.color = flaccy.needsPro ? .tintColor : .flaccySecondaryLabel
        cell.accessoryView = makeSyncBadge()
        cell.accessibilityTraits = [.button, .updatesFrequently]
        cell.accessibilityValue = flaccy.accessibilityValue
        cell.accessibilityHint = String(localized: "Opens the server\u{2019}s settings")
        cell.accessibilityIdentifier = "settings.row.flaccyServer"
    }

    private func makeSyncBadge() -> UIView {
        let label = PaddedBadgeLabel()
        label.text = String(localized: "Sync")
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .semibold))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .tintColor
        label.backgroundColor = UIColor.tintColor.withAlphaComponent(0.14)
        label.layer.themedCornerRadius = 9
        label.layer.masksToBounds = true
        label.accessibilityIdentifier = "settings.row.flaccyServer.badge"
        return makeBadgeAndChevron(label)
    }

    /// What stands at the end of a row that opens something and has a word to say about it.
    func makeBadgeAndChevron(_ label: PaddedBadgeLabel) -> UIView {
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.tintColor = .flaccyTertiaryLabel
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        let stack = UIStackView(arrangedSubviews: [label, chevron])
        stack.spacing = 10
        stack.alignment = .center
        stack.frame = CGRect(origin: .zero, size: stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize))
        return stack
    }

    func makeServerMenuButton(for server: RemoteServerRow) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "ellipsis.circle")
        let button = UIButton(configuration: configuration)
        button.menu = UIMenu(children: [
            UIAction(title: String(localized: "Refresh"), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                self?.refreshServer(server)
            },
            UIAction(title: ServerMoveCopy.menuAction(server: server.name), image: UIImage(systemName: "arrow.down.right.and.arrow.up.left")) { [weak self] _ in
                guard let self else { return }
                self.impactLight.impactOccurred()
                ServerMoveViewController.present(serverID: server.id, from: self.presenter)
            },
            UIAction(title: String(localized: "Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.promptRename(server)
            },
            UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.confirmRemove(server)
            },
        ])
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "Actions for \(server.name)")
        button.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        return button
    }

    /// A pull-down of the download qualities, each with what it costs in space.
    func makeDownloadQualityButton(selected: RemoteDownloadQuality) -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.title = RemoteCopy.downloadQualityName(selected)
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 4
        configuration.baseForegroundColor = .flaccySecondaryLabel
        configuration.sitFlush(vertical: 6)
        let button = UIButton(configuration: configuration)
        button.menu = UIMenu(children: RemoteDownloadQuality.allCases.map { quality in
            UIAction(
                title: RemoteCopy.downloadQualityName(quality),
                subtitle: RemoteCopy.downloadQualityDetail(quality),
                state: quality == selected ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.selectionFeedback.selectionChanged()
                self.serversModel.downloadQuality = quality
                self.applySnapshot(animated: false)
            }
        })
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = RemoteCopy.downloadQualityTitle
        button.accessibilityValue = RemoteCopy.downloadQualityName(selected)
        button.accessibilityIdentifier = "settings.downloadQuality"
        button.fitToPullDownTitle()
        return button
    }

    func makeCacheLimitStepper(gigabytes: Int) -> UIView {
        let stepper = UIStepper()
        stepper.minimumValue = Double(RemoteServersViewModel.cacheLimitRange.lowerBound)
        stepper.maximumValue = Double(RemoteServersViewModel.cacheLimitRange.upperBound)
        stepper.stepValue = 1
        stepper.value = Double(gigabytes)
        stepper.accessibilityLabel = String(localized: "Cache Limit")
        stepper.accessibilityValue = RemoteCopy.cacheLimit(gigabytes: gigabytes)
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 17, weight: .regular)
        label.textColor = .flaccySecondaryLabel
        label.text = RemoteCopy.cacheLimit(gigabytes: gigabytes)
        label.setContentHuggingPriority(.required, for: .horizontal)
        stepper.addAction(UIAction { [weak self, weak stepper, weak label] _ in
            guard let self, let stepper else { return }
            let value = Int(stepper.value)
            self.selectionFeedback.selectionChanged()
            label?.text = RemoteCopy.cacheLimit(gigabytes: value)
            stepper.accessibilityValue = RemoteCopy.cacheLimit(gigabytes: value)
            self.serversModel.cacheLimitGigabytes = value
        }, for: .valueChanged)
        let stack = UIStackView(arrangedSubviews: [label, stepper])
        stack.spacing = 12
        stack.alignment = .center
        stack.frame = CGRect(origin: .zero, size: stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize))
        return stack
    }

    /// Remove, Rename and Refresh for a server that is not a Flaccy Server, whose own page has them.
    func swipeActions(for row: Row) -> UISwipeActionsConfiguration? {
        guard case .server(let server) = row, server.flaccy == nil else { return nil }
        let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { [weak self] _, _, done in
            self?.confirmRemove(server)
            done(true)
        }
        let rename = UIContextualAction(style: .normal, title: String(localized: "Rename")) { [weak self] _, _, done in
            self?.promptRename(server)
            done(true)
        }
        rename.backgroundColor = .systemBlue
        let refresh = UIContextualAction(style: .normal, title: String(localized: "Refresh")) { [weak self] _, _, done in
            self?.refreshServer(server)
            done(true)
        }
        refresh.backgroundColor = .systemIndigo
        return UISwipeActionsConfiguration(actions: [remove, rename, refresh])
    }

    /// Three steps from a computer to this device, from Settings rather than the first run.
    func openServerGuide() {
        impactLight.impactOccurred()
        let guide = ServerSetupGuideViewController()
        let navigation = presenter.navigationController
        guide.onConnected = { [weak navigation] in
            navigation?.popToRootViewController(animated: true)
        }
        navigation?.pushViewController(guide, animated: true)
    }

    func handleAddFlaccyServerTap() {
        impactLight.impactOccurred()
        AddFlaccyServerViewController.present(from: presenter)
    }

    func handleAddServerTap() {
        impactLight.impactOccurred()
        AddServerViewController.present(from: presenter, servers: serversModel)
    }

    func handleServerTap(_ server: RemoteServerRow) {
        guard server.flaccy != nil, let record = try? DatabaseManager.shared.fetchRemoteServer(id: server.id) else { return }
        impactLight.impactOccurred()
        navigationController?.pushViewController(FlaccyServerDetailViewController(record: record), animated: true)
    }

    /// Whether the Flaccy Server suggestion stands under the server list, until it is closed or a server is added. The
    /// section then has no words of its own: the table writes those into the suggestion's footer, across what it shows.
    var suggestsFlaccyServer: Bool {
        FlaccyServerNudge.isVisible(serverCount: serversModel.rows.count)
    }

    func footerView(for section: Section) -> UIView? {
        guard section == .servers, suggestsFlaccyServer else { return nil }
        let close: () -> Void = { [weak self] in
            self?.impactLight.impactOccurred()
            FlaccyServerNudge.dismiss()
            guard let self else { return }
            for page in self.livePages.allObjects where page.page == .servers {
                guard let source = page.dataSource else { continue }
                var snapshot = source.snapshot()
                snapshot.reloadSections([.servers])
                source.apply(snapshot, animatingDifferences: true)
            }
        }
        return FlaccyServerNudgeView(onClose: close) { [weak self] in self?.openServerGuide() }
    }

    func refreshServer(_ server: RemoteServerRow) {
        impactLight.impactOccurred()
        serversModel.refresh(serverID: server.id)
    }

    func promptRename(_ server: RemoteServerRow) {
        impactLight.impactOccurred()
        let alert = UIAlertController(
            title: String(localized: "Rename Server"),
            message: String(localized: "The name shows in the library\u{2019}s source filter and in messages. Its songs stay where they are."),
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.text = server.name
            field.placeholder = String(localized: "Name")
            field.autocapitalizationType = .words
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Rename"), style: .default) { [weak self, weak alert] _ in
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self?.rename(server, to: name)
        })
        presenter.present(alert, animated: true)
    }

    private func rename(_ server: RemoteServerRow, to name: String) {
        guard !name.isEmpty else {
            notificationFeedback.notificationOccurred(.warning)
            ToastView.show(String(localized: "A server needs a name. Type one and try again."), in: presenter.view, style: .error)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.serversModel.rename(serverID: server.id, to: name)
                self.notificationFeedback.notificationOccurred(.success)
            } catch {
                let host = server.address
                self.notificationFeedback.notificationOccurred(.error)
                ToastView.show(RemoteFailure.from(error, host: host).errorDescription ?? "", in: self.presenter.view, style: .error)
            }
        }
    }

    func confirmRemove(_ server: RemoteServerRow) {
        impactMedium.impactOccurred()
        let alert = UIAlertController(
            title: String(localized: "Remove \u{201C}\(server.name)\u{201D}?"),
            message: RemoteCopy.removalMessage(songCount: server.songCount),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Remove Server"), style: .destructive) { [weak self] _ in
            self?.remove(server)
        })
        presenter.present(alert, animated: true)
    }

    private func remove(_ server: RemoteServerRow) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let sentence = try await self.serversModel.remove(serverID: server.id)
                self.notificationFeedback.notificationOccurred(.success)
                ToastView.show(sentence, in: self.presenter.view, style: .info)
            } catch {
                self.notificationFeedback.notificationOccurred(.error)
                ToastView.show(RemoteFailure.from(error, host: server.address).errorDescription ?? "", in: self.presenter.view, style: .error)
            }
        }
    }

    func handleClearCacheTap() {
        impactMedium.impactOccurred()
        let alert = UIAlertController(
            title: String(localized: "Clear Cache?"),
            message: String(localized: "Songs you streamed are fetched from the server again the next time you play them. Songs you downloaded are not touched."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Clear Cache"), style: .destructive) { [weak self] _ in
            Task { [weak self] in
                guard let self else { return }
                let freed = await self.serversModel.clearCache()
                self.notificationFeedback.notificationOccurred(.success)
                ToastView.show(RemoteCopy.cacheCleared(bytes: freed), in: self.presenter.view, style: .success)
            }
        })
        presenter.present(alert, animated: true)
    }

    /// Every download back at once. The sentence names both what went and what it freed, because
    /// "removed" a thousand songs at a time is only credible with the space beside it.
    func handleRemoveDownloadsTap() {
        impactMedium.impactOccurred()
        let usage = serversModel.downloadsUsage
        let alert = UIAlertController(
            title: RemoteCopy.removeAllDownloads,
            message: RemoteCopy.downloadsFooter(usage),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: RemoteCopy.removeAllDownloads, style: .destructive) { [weak self] _ in
            Task { [weak self] in
                guard let self else { return }
                let outcome = await RemoteDownloads.removeAll()
                self.serversModel.refreshCacheUsage()
                self.notificationFeedback.notificationOccurred(.success)
                ToastView.show(
                    RemoteCopy.downloadsRemoved(songs: outcome.songs, bytes: outcome.bytes),
                    in: self.presenter.view, style: .success)
            }
        })
        presenter.present(alert, animated: true)
    }
}
