import FlaccyCore
import FlaccyEngine
import UIKit

/// Every song the person hid, with a way to show one or all of them again. A song is hidden from its menu; this is where it is
/// found afterwards.
final class HiddenSongsViewController: UITableViewController {

    private static let reuseIdentifier = "HiddenSong"

    private var songs: [HiddenSong] = []
    private var observer: NSObjectProtocol?
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let notificationFeedback = UINotificationFeedbackGenerator()

    init() {
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.setFittingTitle(HiddenSongsCopy.title)
        navigationItem.largeTitleDisplayMode = .never
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.reuseIdentifier)
        tableView.accessibilityIdentifier = "settings.hiddenSongs"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: HiddenSongsCopy.showAll,
            primaryAction: UIAction(title: HiddenSongsCopy.showAll) { [weak self] _ in
                guard let self else { return }
                self.show(self.songs)
            }
        )
        observer = NotificationCenter.default.addObserver(
            forName: Library.didUpdateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    private func reload() {
        songs = HiddenSongs.all()
        navigationItem.rightBarButtonItem?.isEnabled = !songs.isEmpty
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(songs.count, 1)
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        HiddenSongsCopy.footer
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        tableView.sectionFooter(section)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.reuseIdentifier, for: indexPath)
        cell.selectionStyle = .none
        cell.accessoryView = nil
        cell.accessibilityCustomActions = nil
        guard songs.indices.contains(indexPath.row) else {
            var content = UIListContentConfiguration.valueCell()
            content.text = HiddenSongsCopy.none
            content.textProperties.color = .flaccySecondaryLabel
            cell.contentConfiguration = content
            return cell
        }
        let hidden = songs[indexPath.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.text = hidden.song.title
        content.secondaryText = HiddenSongsCopy.detail(hidden.song)
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        cell.contentConfiguration = content
        cell.accessoryView = showButton(for: hidden)
        cell.accessibilityCustomActions = [UIAccessibilityCustomAction(name: HiddenSongsCopy.showAgain) { [weak self] _ in
            self?.show([hidden])
            return true
        }]
        return cell
    }

    private func showButton(for hidden: HiddenSong) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "eye")) { [weak self] _ in
            self?.show([hidden])
        })
        button.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        button.accessibilityLabel = HiddenSongsCopy.showAgain
        return button
    }

    override func tableView(
        _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard songs.indices.contains(indexPath.row) else { return nil }
        let hidden = songs[indexPath.row]
        let show = UIContextualAction(style: .normal, title: HiddenSongsCopy.showAgain) { [weak self] _, _, done in
            self?.show([hidden])
            done(true)
        }
        show.backgroundColor = .tintColor
        return UISwipeActionsConfiguration(actions: [show])
    }

    private func show(_ hidden: [HiddenSong]) {
        guard !hidden.isEmpty else { return }
        impactLight.impactOccurred()
        Task { [weak self] in
            guard await !HiddenSongs.show(keys: hidden.map(\.key)), let self else { return }
            self.notificationFeedback.notificationOccurred(.error)
            ToastView.show(HiddenSongsCopy.failed, in: self.view, style: .error)
        }
    }
}
