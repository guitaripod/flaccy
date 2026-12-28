import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// Every album and song with a volume of its own, louder or quieter than the rest, with a way to put one or
/// all of them back to 0 dB. The levels are set from Now Playing and an album's menu; this is
/// where they are found again.
final class SongVolumesViewController: UITableViewController {

    private static let reuseIdentifier = "SongVolume"

    private var volumes: [AdjustedVolume] = []
    private var observer: NSObjectProtocol?
    private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    private let notificationFeedback = UINotificationFeedbackGenerator()

    init() {
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.setFittingTitle(String(localized: "Song Volumes"))
        navigationItem.largeTitleDisplayMode = .never
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.reuseIdentifier)
        tableView.accessibilityIdentifier = "settings.songVolumes"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Reset All"), image: UIImage(systemName: "arrow.counterclockwise"),
            primaryAction: UIAction { [weak self] _ in self?.confirmResetAll() }
        )
        observer = NotificationCenter.default.addObserver(forName: SongVolumeStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    private func reload() {
        volumes = AdjustedVolume.all()
        navigationItem.rightBarButtonItem?.isEnabled = !volumes.isEmpty
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(volumes.count, 1)
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        String(localized: "Set a song’s own volume from Now Playing, and an album’s from its menu. Swipe one here to put it back.")
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        tableView.sectionFooter(section)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.reuseIdentifier, for: indexPath)
        var content = UIListContentConfiguration.valueCell()
        cell.selectionStyle = .none
        guard volumes.indices.contains(indexPath.row) else {
            content.text = String(localized: "Every song plays at its own level")
            content.textProperties.color = .flaccySecondaryLabel
            cell.contentConfiguration = content
            return cell
        }
        let volume = volumes[indexPath.row]
        content = .subtitleCell()
        content.text = volume.subject.name
        content.secondaryText = volume.detail
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        cell.contentConfiguration = content
        let level = UILabel()
        level.text = SongVolumeCopy.level(volume.tenths)
        level.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        level.textColor = volume.tenths > 0 ? UIColor.systemOrange.forWords : .flaccySecondaryLabel
        level.sizeToFit()
        cell.accessoryView = level
        cell.accessibilityLabel = "\(volume.subject.name), \(volume.detail)"
        cell.accessibilityValue = SongVolumeCopy.level(volume.tenths)
        return cell
    }

    override func tableView(
        _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard volumes.indices.contains(indexPath.row) else { return nil }
        let volume = volumes[indexPath.row]
        let reset = UIContextualAction(style: .destructive, title: String(localized: "Reset")) { [weak self] _, _, done in
            self?.reset([volume])
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [reset])
    }

    private func confirmResetAll() {
        guard !volumes.isEmpty else { return }
        impactMedium.impactOccurred()
        let alert = UIAlertController(
            title: String(localized: "Reset All Song Volumes?"),
            message: String(localized: "Every song plays at the level it was mastered at again."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Reset All"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.reset(self.volumes)
        })
        present(alert, animated: true)
    }

    private func reset(_ volumes: [AdjustedVolume]) {
        let failed = !AdjustedVolume.reset(volumes)
        notificationFeedback.notificationOccurred(failed ? .error : .success)
        if failed {
            ToastView.show(String(localized: "A song volume couldn't be reset. Try again."), in: view, style: .error)
        }
        reload()
    }
}
