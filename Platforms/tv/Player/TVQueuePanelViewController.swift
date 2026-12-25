import FlaccyCore
import FlaccyEngine
import UIKit

/// The song that plays and what comes after it.
final class TVQueuePanelViewController: TVPlayerPanelViewController, UICollectionViewDelegate {

    private nonisolated struct Row: Hashable, Sendable {
        let path: String
        /// Which of the same song in a queue that holds it more than once.
        let turn: Int
    }

    /// A queue may hold the whole library; this many songs of it are listed.
    private static let limit = 200
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: TVLayout.page { _, _ in
        TVLayout.rows(height: TVMetrics.trackRowHeight, spacing: 6, inset: 24)
    })
    private var data: UICollectionViewDiffableDataSource<Int, Row>?
    private var first = 0
    private var rows: [Row] = []
    private var observers: [NSObjectProtocol] = []
    private lazy var clearButton = TVButton(String(localized: "Clear"), symbol: "xmark") { AudioPlayer.shared.clearUpNext() }

    override func viewDidLoad() {
        super.viewDidLoad()
        heading.text = String(localized: "Up Next")
        let head = UIStackView.tv(.horizontal, spacing: 24, alignment: .center, [top, clearButton])
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.register(TVTrackCell.self, forCellWithReuseIdentifier: TVTrackCell.reuseID)
        view.add(head)
        view.insertSubview(collection, at: 0)
        collection.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: view.topAnchor),
            head.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 42),
            head.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -42),
            head.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
            collection.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 18),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        data = UICollectionViewDiffableDataSource(collectionView: collection) { [weak self] view, index, _ in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVTrackCell.reuseID, for: index)
            if let content = self?.content(at: index.item) { (cell as? TVTrackCell)?.show(content) }
            return cell
        }
        for name in [
            AudioPlayer.queueDidChange, AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, AudioPlayer.shuffleRepeatDidChange,
            LovedTracksService.didChange, PlayOnService.didChange,
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            })
        }
        render()
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { status.isHidden ? [collection] : [status] }

    private func render() {
        let player = AudioPlayer.shared
        let queue = player.queue
        first = max(player.currentIndex, 0)
        var turns: [String: Int] = [:]
        rows = queue.dropFirst(first).prefix(Self.limit).map { track in
            let path = track.fileURL.absoluteString
            turns[path, default: 0] += 1
            return Row(path: path, turn: turns[path] ?? 0)
        }
        let coming = max(queue.count - first - 1, 0)
        note.text = coming > 0 ? HomeCopy.songCount(coming) : player.autoplaySimilarWhenQueueEnds
            ? String(localized: "Similar music follows when this song ends") : String(localized: "Nothing after this song")
        clearButton.isHidden = coming == 0
        status.isHidden = !queue.isEmpty
        collection.isHidden = queue.isEmpty
        top.isHidden = queue.isEmpty
        if queue.isEmpty { status.show(symbol: "music.note.list", title: String(localized: "Queue is empty"), body: LyricsStatusCopy.idle.title) }
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        snapshot.appendSections([0])
        snapshot.appendItems(rows)
        snapshot.reconfigureItems(rows.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: view.window != nil && !known.isEmpty)
    }

    private func track(at place: Int) -> Track? {
        let queue = AudioPlayer.shared.queue
        return queue.indices.contains(first + place) ? queue[first + place] : nil
    }

    private func content(at place: Int) -> TVTrackCell.Content? {
        guard let track = track(at: place) else { return nil }
        var content = TVTrackCell.Content(track, cover: .album(.init(title: track.albumTitle, artist: track.credit)), subtitle: track.artist)
        content.isCurrent = place == 0
        content.isPlaying = place == 0 && AudioPlayer.shared.isPlaying
        return content
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item > 0 else { return TVPlayPause.press() }
        guard let track = track(at: indexPath.item) else { return }
        guard !track.isUnavailableOffline else { return TVRouter.shared.sayServerIsAway() }
        AudioPlayer.shared.jumpToIndex(first + indexPath.item)
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let place = indexPaths.first?.item, let track = track(at: place) else { return nil }
        let path = track.fileURL
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            var lines = TVTrackMenu.menu(for: track).children
            if place > 0 {
                lines.append(UIAction(
                    title: String(localized: "Remove from Queue"), image: UIImage(systemName: "minus.circle"), attributes: .destructive
                ) { _ in self?.remove(path, near: place) })
            }
            return UIMenu(title: track.title, children: lines)
        })
    }

    /// Takes the song out, if it is still where it was when the menu opened.
    private func remove(_ path: URL, near place: Int) {
        guard track(at: place)?.fileURL == path else { return }
        AudioPlayer.shared.removeFromQueue(at: first + place)
    }
}
