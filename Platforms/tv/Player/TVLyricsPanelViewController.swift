import FlaccyCore
import FlaccyEngine
import UIKit

/// The words of the song, big enough for the sofa. The line being sung is bright and stays in the middle; moving into the lyrics
/// with the remote stops that, and pressing a line plays from it.
final class TVLyricsPanelViewController: TVPlayerPanelViewController, UICollectionViewDelegate {

    private static let leadIn: TimeInterval = 0.15
    private var data: UICollectionViewDiffableDataSource<Int, Int>?
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: Self.layout())
    private var songKey: String?
    private var lyrics: Lyrics?
    private var lines: [LyricsLine] = []
    private var plain: [String] = []
    private var lit: Set<Int> = []
    private var primary: Int?
    private var load: LyricsLoad?
    private var generation = 0

    private static func layout() -> UICollectionViewLayout {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(90))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 14
        return TVLayout.page { _, _ in section }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.register(TVLyricCell.self, forCellWithReuseIdentifier: TVLyricCell.reuseID)
        collection.showsVerticalScrollIndicator = false
        view.insertSubview(collection, at: 0)
        collection.pin(to: view)
        data = UICollectionViewDiffableDataSource(collectionView: collection) { [weak self] view, index, _ in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVLyricCell.reuseID, for: index)
            if let content = self?.content(at: index.item) { (cell as? TVLyricCell)?.show(content) }
            return cell
        }
        songChanged()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let room = collection.bounds.height * 0.42
        guard collection.contentInset.top != room else { return }
        collection.contentInset = UIEdgeInsets(top: lines.isEmpty ? 40 : room, left: 0, bottom: room, right: 0)
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { status.isHidden ? [collection] : [status] }

    override func songChanged() {
        let track = AudioPlayer.shared.currentTrack
        let key = track.map { "\($0.fileURL)|\($0.title)|\($0.artist)" }
        guard key != songKey || track == nil else { return }
        songKey = key
        read()
    }

    private func read() {
        generation += 1
        let mine = generation
        show(nil)
        guard let track = AudioPlayer.shared.currentTrack else {
            load = nil
            say(LyricsStatusCopy.idle, symbol: "quote.bubble")
            return
        }
        say(LyricsStatusCopy.searching, symbol: nil)
        let updates = LyricsService.shared.lyricsUpdates(
            track: track.title, artist: track.artist, album: track.albumTitle, fileURL: track.fileURL, duration: track.duration
        )
        load = LyricsLoad(Task { [weak self] in
            for await outcome in updates {
                guard let self, mine == self.generation else { return }
                self.take(outcome, of: track)
            }
        })
    }

    private func take(_ outcome: LyricsOutcome, of track: Track) {
        switch outcome {
        case .found(let lyrics) where lyrics.document.instrumental: say(LyricsStatusCopy.instrumental, symbol: "pianokeys")
        case .found(let lyrics) where lyrics.document.isEmpty: sayMissing(track)
        case .found(let lyrics):
            status.isHidden = true
            show(lyrics)
        case .missing: sayMissing(track)
        case .failed(let failure):
            say(LyricsStatusCopy.failed(failure), symbol: "wifi.exclamationmark", actions: [
                .init(title: String(localized: "Try Again"), symbol: "arrow.clockwise") { [weak self] in self?.read() },
            ])
        }
    }

    private func sayMissing(_ track: Track) {
        status.isHidden = false
        status.show(
            symbol: "quote.bubble", title: LyricsStatusCopy.missing(song: track.title).title,
            body: String(localized: "Neither the song’s own tags nor lrclib.net have words for it.")
        )
    }

    private func say(_ words: LyricsStatusCopy.Words, symbol: String?, actions: [TVStatusView.Action] = []) {
        status.isHidden = false
        status.show(symbol: symbol, title: words.title, body: words.body, actions: actions)
    }

    private func show(_ lyrics: Lyrics?) {
        self.lyrics = lyrics
        lines = lyrics?.document.lines ?? []
        plain = lines.isEmpty ? Self.verses(lyrics?.document.plain ?? "") : []
        lit = []
        primary = nil
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems(Array(0..<max(lines.count, plain.count)))
        data?.applySnapshotUsingReloadData(snapshot)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        collection.setContentOffset(CGPoint(x: 0, y: -collection.contentInset.top), animated: false)
        timeChanged(AudioPlayer.shared.currentTime)
    }

    /// Words without times, in verses, so a press of the remote moves by a verse.
    private static func verses(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func content(at index: Int) -> TVLyricCell.Content? {
        if plain.indices.contains(index) { return .init(text: plain[index], state: .plain) }
        guard lines.indices.contains(index) else { return nil }
        let line = lines[index]
        let state: TVLyricCell.State = lit.contains(index) ? .sung : index < primary ?? 0 ? .past : .coming
        return .init(text: line.isInterlude ? "• • •" : line.text, state: state, isQuiet: line.background)
    }

    override func timeChanged(_ time: TimeInterval) {
        guard let lyrics, !lines.isEmpty else { return }
        let place = lyrics.songTime(at: time)
        let next = lyrics.document.primaryIndex(at: place)
        let nextLit = Set(lyrics.document.highlighted(at: place))
        guard next != primary || nextLit != lit else { return }
        let hasMoved = next != primary
        primary = next
        lit = nextLit
        for index in collection.indexPathsForVisibleItems {
            guard let content = content(at: index.item) else { continue }
            (collection.cellForItem(at: index) as? TVLyricCell)?.show(content, animated: true)
        }
        guard hasMoved, let next, !hasFocus else { return }
        collection.scrollToItem(at: IndexPath(item: next, section: 0), at: .centeredVertically, animated: true)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        primary.map { IndexPath(item: $0, section: 0) }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let lyrics, lines.indices.contains(indexPath.item) else { return }
        let target = lines[indexPath.item].start + lyrics.offsetSeconds
        AudioPlayer.shared.seek(to: max(0, target - Self.leadIn))
        if !AudioPlayer.shared.isPlaying { TVPlayPause.press() }
        timeChanged(target)
    }
}

/// One line of the lyrics.
final class TVLyricCell: UICollectionViewCell {

    static let reuseID = "lyric"

    nonisolated enum State: Hashable, Sendable {
        case past
        case sung
        case coming
        case plain
    }

    nonisolated struct Content: Hashable, Sendable {
        var text: String
        var state: State
        var isQuiet = false
    }

    private let label = UILabel.tv(font: TVFont.title, lines: 0)
    private let ground = UIView()
    private var content: Content?

    override init(frame: CGRect) {
        super.init(frame: frame)
        ground.backgroundColor = UIColor(white: 1, alpha: 0.14)
        ground.layer.cornerRadius = 16
        ground.alpha = 0
        contentView.addSubview(ground)
        contentView.add(label)
        ground.pin(to: contentView)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ content: Content, animated: Bool = false) {
        guard content != self.content else { return }
        let changesText = content.text != self.content?.text
        self.content = content
        if changesText {
            label.text = content.text
            label.font = content.state == .plain ? TVFont.body : TVFont.title
            accessibilityLabel = content.text
        }
        guard animated else { return paint() }
        UIView.animate(withDuration: TVMetrics.Duration.fade, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.paint() }
    }

    private func paint() {
        let alpha: CGFloat = switch content?.state {
        case .sung, .plain: 1
        case .past: 0.32
        case .coming, nil: 0.46
        }
        label.alpha = isFocused ? 1 : (content?.isQuiet == true ? alpha * 0.8 : alpha)
        ground.alpha = isFocused ? 1 : 0
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations { self.paint() }
    }
}
