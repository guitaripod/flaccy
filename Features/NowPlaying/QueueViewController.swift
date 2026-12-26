import MidgarCore
import UIKit

final class QueueViewController: UIViewController, SonglinkShareable {

    private enum Section: Int, CaseIterable {
        case history
        case nowPlaying
        case upNext
    }

    private let tableView = UITableView(frame: .zero, style: .grouped)
    private let edgeMask = PageEdgeMask()
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private lazy var carrier = QueueRowCarrier(tableView: tableView, section: Section.upNext.rawValue, stage: view)
    private let sectionCrossingFeedback = UISelectionFeedbackGenerator()
    private lazy var upNextHeader = makeUpNextHeader()
    private var upNextDuration: TimeInterval = 0
    private var keyboardFocus: ListKeyboardFocus?
    private var shownHistory = 0
    private var footRest: CGFloat = 0
    private var footShowing: CGFloat = 0
    private var isShown = true
    private var isStale = false
    private var needsPlacing = true
    private var isAtRest = true
    private var placedSize = CGSize.zero
    weak var host: PlayerPageHost?
    private var lastTopSection: Section?

    var onPushRequest: ((UIViewController) -> Void)?

    /// Lists only what plays next, for a place beside a player that already
    /// shows the song playing now.
    var listsUpNextOnly = false

    /// Leaves the song playing now out of the list, for the player's own page, which stands under that song's cover or
    /// its compact header. The page then rests on what comes next, with everything played before it a scroll up.
    var leavesOutNowPlaying = false

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear

        setupTableView()
        carrier.onDrop = { from, to in
            let first = AudioPlayer.shared.currentIndex + 1
            AudioPlayer.shared.moveInQueue(from: first + from, to: first + to)
        }
        keyboardFocus = ListKeyboardFocus(
            tableView: tableView, cornerRadius: 14,
            skipping: { $0.section == Section.nowPlaying.rawValue }
        )
        view.mask = edgeMask
        reload()

        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: AudioPlayer.queueDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(trackDidChange), name: AudioPlayer.trackDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(playbackStateDidChange), name: AudioPlayer.playbackStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateUpNextSummary), name: AudioPlayer.playbackProgressDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: LovedTracksService.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(shuffleRepeatDidChange), name: AudioPlayer.shuffleRepeatDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: Library.tracksRevised, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: RemoteAvailability.didChange, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        edgeMask.fit(view.bounds.size, covered: footShowing)
        fitFoot()
        guard needsPlacing || (isAtRest && placedSize != view.bounds.size), view.bounds.height > 0 else { return }
        needsPlacing = false
        placeAtRest()
    }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + ListKeyboardFocus.keyCommands(action: #selector(keyboardFocusCommand(_:)))
    }

    @objc private func keyboardFocusCommand(_ command: UIKeyCommand) {
        keyboardFocus?.handle(command)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupTableView() {
        tableView.delegate = self
        tableView.dropDelegate = self
        tableView.dataSource = self
        tableView.register(QueueTrackCell.self, forCellReuseIdentifier: QueueTrackCell.reuseID)
        fitRowHeight()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.fitRowHeight()
            self.reload()
        }
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        if leavesOutNowPlaying { tableView.accessibilityIdentifier = "nowplaying.queue" }
        tableView.showsVerticalScrollIndicator = false
        tableView.contentInset.bottom = 12
        if leavesOutNowPlaying { tableView.contentInsetAdjustmentBehavior = .never }
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Gives every row one height, so a queue of thousands knows where its songs stand without measuring them. Only an
    /// accessibility text size, whose titles may take two lines, measures each row.
    private func fitRowHeight() {
        guard !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else {
            tableView.rowHeight = UITableView.automaticDimension
            tableView.estimatedRowHeight = 96
            return
        }
        let height = QueueTrackCell.height(compatibleWith: traitCollection)
        tableView.rowHeight = height
        tableView.estimatedRowHeight = height
    }

    private var historyTracks: ArraySlice<Track> {
        let player = AudioPlayer.shared
        guard player.currentTrack != nil, player.currentIndex > 0 else { return [] }
        return player.queue[..<player.currentIndex]
    }

    private var upNextTracks: ArraySlice<Track> { AudioPlayer.shared.upNext }

    private var nowPlayingIndexPath: IndexPath {
        IndexPath(row: 0, section: Section.nowPlaying.rawValue)
    }

    /// Where the list stands when nobody has scrolled it: on what comes next in the player's own page, and on the song
    /// playing now elsewhere, with everything played before it above.
    private var restingOffset: CGFloat {
        let top = -tableView.adjustedContentInset.top
        guard !listsUpNextOnly, AudioPlayer.shared.currentTrack != nil, !historyTracks.isEmpty else { return top }
        let wanted = leavesOutNowPlaying
            ? tableView.rect(forSection: Section.upNext.rawValue).minY
            : tableView.rectForRow(at: nowPlayingIndexPath).minY
        let end = tableView.contentSize.height + tableView.adjustedContentInset.bottom - tableView.bounds.height
        return min(max(wanted + top, top), max(end, top))
    }

    private func placeAtRest() {
        tableView.layoutIfNeeded()
        fitFoot()
        tableView.contentOffset.y = restingOffset
        placedSize = view.bounds.size
        isAtRest = true
    }

    /// Keeps the room under the last song that lets what comes next rest at the top of the page, clear of the controls.
    private func fitFoot() {
        guard leavesOutNowPlaying, tableView.bounds.height > 0 else { return }
        let upNext = tableView.contentSize.height - tableView.rect(forSection: Section.upNext.rawValue).minY
        let foot = PlayerPageMotion.queueFoot(page: tableView.bounds.height, upNext: upNext, covered: max(footRest, footShowing) + 12)
        if abs(tableView.contentInset.bottom - foot) > 0.5 { tableView.contentInset.bottom = foot }
    }

    /// Reads the queue again. A list at rest stays at rest and lets its songs slide a place as the song changes; one
    /// the person has scrolled keeps showing them the songs they were looking at.
    @objc private func reload() {
        guard isShown else {
            isStale = true
            return
        }
        refill()
    }

    /// Lists a queue that changed while the page slept, ahead of the move that brings the page into sight.
    func catchUpWithQueue() {
        guard isViewLoaded, !isShown, isStale || shownHistory != historyTracks.count else { return }
        refill()
        upNextHeader.refreshModes()
        view.layoutIfNeeded()
        placeAtRest()
        tableView.layoutIfNeeded()
    }

    private func refill() {
        isStale = false
        carrier.letGo()
        let history = listsUpNextOnly ? 0 : historyTracks.count
        let moved = history - shownHistory
        let songs = tableView.rowHeight > 0 ? tableView.rowHeight : tableView.estimatedRowHeight
        shownHistory = history
        upNextDuration = upNextTracks.reduce(0) { $0 + $1.duration }
        tableView.reloadData()
        updateUpNextSummary()
        updateEmptyState()
        guard !needsPlacing, moved != 0, tableView.bounds.height > 0 else { return }
        guard isAtRest, !tableView.isDragging else {
            tableView.layoutIfNeeded()
            fitFoot()
            tableView.contentOffset.y = max(tableView.contentOffset.y + CGFloat(moved) * songs, -tableView.adjustedContentInset.top)
            return
        }
        placeAtRest()
        if abs(moved) == 1 { slideSongs(by: CGFloat(moved) * songs) }
    }

    /// Lets the songs in sight glide from the place they had before the song changed.
    private func slideSongs(by distance: CGFloat) {
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        tableView.layoutIfNeeded()
        let cells = tableView.visibleCells.filter { tableView.indexPath(for: $0)?.section == Section.upNext.rawValue }
        for cell in cells { cell.contentView.transform = CGAffineTransform(translationX: 0, y: distance) }
        UIView.animate(springDuration: 0.45, bounce: 0.12, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]) {
            for cell in cells { cell.contentView.transform = .identity }
        }
    }

    @objc private func trackDidChange() {
        keyboardFocus?.clear()
        reload()
    }

    @objc private func shuffleRepeatDidChange() {
        guard isShown else { return }
        upNextHeader.refreshModes()
    }

    @objc private func playbackStateDidChange() {
        guard !leavesOutNowPlaying, AudioPlayer.shared.currentTrack != nil,
              let cell = tableView.cellForRow(at: nowPlayingIndexPath) as? QueueTrackCell else { return }
        cell.setPlaying(AudioPlayer.shared.isPlaying)
    }

    @objc private func updateUpNextSummary() {
        guard isShown else { return }
        upNextHeader.setSummary(upNextSummaryText())
    }

    private func upNextSummaryText() -> String? {
        let upNext = upNextTracks
        guard !upNext.isEmpty else { return leavesOutNowPlaying ? String(localized: "Nothing after this song") : nil }
        let player = AudioPlayer.shared
        let currentRemaining = max(0, player.duration - player.currentTime)
        return [
            String(localized: "\(upNext.count) tracks"),
            HomeCopy.remaining(currentRemaining + upNextDuration),
        ].joinedByDots()
    }

    private func updateEmptyState() {
        let isEmpty = AudioPlayer.shared.queue.isEmpty && AudioPlayer.shared.currentTrack == nil
        tableView.backgroundView = isEmpty && !listsUpNextOnly ? makeEmptyBackgroundView() : nil
    }

    private func makeEmptyBackgroundView() -> UIView {
        let container = UIView()

        let iconView = UIImageView(image: UIImage(systemName: "list.bullet"))
        iconView.tintColor = .white.withAlphaComponent(0.3)
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .thin)
        iconView.contentMode = .scaleAspectFit

        let label = UILabel()
        label.text = String(localized: "Queue is empty")
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white.withAlphaComponent(0.55)
        label.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [iconView, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -40),
        ])

        return container
    }

    private func makeSectionHeaderLabel(_ title: String) -> UILabel {
        let label = UILabel()
        label.text = title.localizedUppercase
        label.font = .scaled(.caption1, size: 12, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white.withAlphaComponent(0.5)
        return label
    }

    private func makeUpNextHeader() -> QueueUpNextHeader {
        let header = QueueUpNextHeader(isRoomy: leavesOutNowPlaying)
        header.setSummary(upNextSummaryText())
        return header
    }

    private func makePlainHeader(_ title: String) -> UIView {
        let label = makeSectionHeaderLabel(title)
        label.translatesAutoresizingMaskIntoConstraints = false
        let container = UIView()
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -28),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])
        return container
    }
}

extension QueueViewController: UITableViewDropDelegate {

    func tableView(_ tableView: UITableView, canHandle session: UIDropSession) -> Bool {
        TrackDrag.carriesTracks(session)
    }

    func tableView(
        _ tableView: UITableView,
        dropSessionDidUpdate session: UIDropSession,
        withDestinationIndexPath destinationIndexPath: IndexPath?
    ) -> UITableViewDropProposal {
        guard TrackDrag.carriesTracks(session) else { return UITableViewDropProposal(operation: .cancel) }
        return UITableViewDropProposal(operation: .copy, intent: .insertAtDestinationIndexPath)
    }

    /// Songs dropped on the queue join Up Next where they land: above the
    /// first waiting song when dropped on what is playing or already played,
    /// at the end when dropped below the list.
    func tableView(_ tableView: UITableView, performDropWith coordinator: UITableViewDropCoordinator) {
        let tracks = TrackDrag.tracks(in: coordinator.session)
        guard !tracks.isEmpty else { return }
        let position: Int
        switch coordinator.destinationIndexPath.flatMap({ Section(rawValue: $0.section) }) {
        case .upNext: position = coordinator.destinationIndexPath?.row ?? upNextTracks.count
        case .history, .nowPlaying: position = 0
        case nil: position = upNextTracks.count
        }
        TrackDrag.insertInUpNext(tracks, at: position)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        MidgarLog.info("Dropped \(tracks.count) songs into Up Next at \(position)", category: .ui)
    }
}

extension QueueViewController: UITableViewDataSource {

    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let section = Section(rawValue: section) else { return 0 }
        switch section {
        case .history: return listsUpNextOnly ? 0 : historyTracks.count
        case .nowPlaying: return !listsUpNextOnly && !leavesOutNowPlaying && AudioPlayer.shared.currentTrack != nil ? 1 : 0
        case .upNext: return upNextTracks.count
        }
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let section = Section(rawValue: section), let title = headerTitle(for: section) else { return nil }
        guard section == .upNext else { return makePlainHeader(title) }
        upNextHeader.canClear = !upNextTracks.isEmpty
        return upNextHeader
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard let section = Section(rawValue: section), headerTitle(for: section) != nil else { return .leastNonzeroMagnitude }
        return section == .upNext ? upNextHeader.height(compatibleWith: traitCollection) : 34
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        .leastNonzeroMagnitude
    }

    private func headerTitle(for section: Section) -> String? {
        switch section {
        case .history: return listsUpNextOnly || historyTracks.isEmpty ? nil : String(localized: "History")
        case .nowPlaying:
            return !listsUpNextOnly && !leavesOutNowPlaying && AudioPlayer.shared.currentTrack != nil ? String(localized: "Now Playing") : nil
        case .upNext:
            let stays = leavesOutNowPlaying && AudioPlayer.shared.currentTrack != nil
            return upNextTracks.isEmpty && !stays ? nil : String(localized: "Up Next")
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: QueueTrackCell.reuseID, for: indexPath) as! QueueTrackCell
        guard let section = Section(rawValue: indexPath.section), let track = track(at: indexPath) else { return cell }
        switch section {
        case .history:
            cell.configure(with: track, style: .history)
        case .nowPlaying:
            cell.configure(with: track, style: .nowPlaying(isPlaying: AudioPlayer.shared.isPlaying))
        case .upNext:
            cell.configure(with: track, style: .upcoming)
            cell.onGrip = { [weak self] press, cell in self?.carrier.handle(press, in: cell) }
            cell.isHidden = carrier.isCarrying(indexPath)
            cell.accessibilityCustomActions = moveActions(for: indexPath.row)
        }
        return cell
    }

    /// What the grip does, for someone who cannot drag it.
    private func moveActions(for row: Int) -> [UIAccessibilityCustomAction] {
        let count = upNextTracks.count
        func action(_ name: String, to target: Int) -> UIAccessibilityCustomAction? {
            guard (0..<count).contains(target) else { return nil }
            return UIAccessibilityCustomAction(name: name) { _ in
                let first = AudioPlayer.shared.currentIndex + 1
                AudioPlayer.shared.moveInQueue(from: first + row, to: first + target)
                return true
            }
        }
        return [action(String(localized: "Move Up"), to: row - 1), action(String(localized: "Move Down"), to: row + 1)].compactMap { $0 }
    }

    func track(at indexPath: IndexPath) -> Track? {
        guard let section = Section(rawValue: indexPath.section) else { return nil }
        switch section {
        case .history:
            let history = historyTracks
            let index = history.startIndex + indexPath.row
            return index < history.endIndex ? history[index] : nil
        case .nowPlaying:
            return AudioPlayer.shared.currentTrack
        case .upNext:
            let upNext = upNextTracks
            let index = upNext.startIndex + carrier.source(of: indexPath.row)
            return index < upNext.endIndex ? upNext[index] : nil
        }
    }
}

extension QueueViewController: UITableViewDelegate {

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let section = Section(rawValue: indexPath.section) else { return }
        switch section {
        case .history:
            impactLight.impactOccurred()
            AudioPlayer.shared.jumpToIndex(indexPath.row)
        case .nowPlaying:
            break
        case .upNext:
            impactLight.impactOccurred()
            let queueIndex = AudioPlayer.shared.currentIndex + 1 + indexPath.row
            AudioPlayer.shared.jumpToIndex(queueIndex)
        }
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let section = Section(rawValue: indexPath.section), section == .upNext,
              let track = track(at: indexPath) else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let remove = UIAction(
                title: String(localized: "Remove from Queue"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                let queueIndex = AudioPlayer.shared.currentIndex + 1 + indexPath.row
                AudioPlayer.shared.removeFromQueue(at: queueIndex)
            }
            let sooner = indexPath.row == 0 ? [] : [
                UIAction(title: String(localized: "Play Next"), image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { _ in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let first = AudioPlayer.shared.currentIndex + 1
                    AudioPlayer.shared.moveInQueue(from: first + indexPath.row, to: first)
                },
            ]
            return TrackContextMenu.build(
                for: track,
                in: self,
                push: { [weak self] viewController in
                    self?.onPushRequest?(viewController)
                },
                context: TrackContextMenu.Context(
                    includeQueueActions: false,
                    extraSections: [UIMenu(options: .displayInline, children: sooner + [remove])]
                )
            )
        }
    }

    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let track = track(at: indexPath) else { return nil }
        let loved = LovedTracksService.shared.isLoved(track: track)

        let love = UIContextualAction(style: .normal, title: loved ? String(localized: "Unlove") : String(localized: "Love")) { _, _, completion in
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            Task { await LovedTracksService.shared.toggleLove(track: track) }
            completion(true)
        }
        love.image = UIImage(systemName: loved ? "heart.slash.fill" : "heart.fill")
        love.backgroundColor = LoveButton.lovedTint

        let config = UISwipeActionsConfiguration(actions: [love])
        config.performsFirstActionWithFullSwipe = true
        return config
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard Section(rawValue: indexPath.section) == .upNext else { return nil }

        let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { _, _, completion in
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            let queueIndex = AudioPlayer.shared.currentIndex + 1 + indexPath.row
            AudioPlayer.shared.removeFromQueue(at: queueIndex)
            completion(true)
        }
        remove.image = UIImage(systemName: "trash.fill")

        return UISwipeActionsConfiguration(actions: [remove])
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        sectionCrossingFeedback.prepare()
        lastTopSection = topVisibleSection()
    }

    /// Ticks a subtle selection haptic whenever user-driven scrolling carries a
    /// different section (History / Now Playing / Up Next) past the top edge.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        host?.pageDidScroll(scrollView)
        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        isAtRest = abs(scrollView.contentOffset.y - restingOffset) < 24
        guard let section = topVisibleSection() else { return }
        if let last = lastTopSection, last != section {
            sectionCrossingFeedback.selectionChanged()
            sectionCrossingFeedback.prepare()
        }
        lastTopSection = section
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        host?.pageWillEndDragging(scrollView, target: &targetContentOffset.pointee)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        host?.pageDidEndDragging(scrollView)
    }

    private func topVisibleSection() -> Section? {
        let probe = CGPoint(x: tableView.bounds.midX, y: tableView.contentOffset.y + tableView.adjustedContentInset.top + 24)
        guard let indexPath = tableView.indexPathForRow(at: probe) else { return nil }
        return Section(rawValue: indexPath.section)
    }
}

extension QueueViewController: PlayerPage {

    var pageScrolls: [UIScrollView] { [tableView] }

    /// A page out of sight reads nothing; one that comes back reads what it missed and rests on what comes next.
    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        guard isViewLoaded, shown else { return }
        if isStale || shownHistory != historyTracks.count { refill() }
        updateUpNextSummary()
        upNextHeader.refreshModes()
        if view.bounds.height > 0 { placeAtRest() }
    }

    func setFoot(rest: CGFloat, showing: CGFloat) {
        let moves = rest != footRest
        footRest = rest
        footShowing = showing
        carrier.coveredFoot = showing
        guard isViewLoaded else { return }
        edgeMask.fit(view.bounds.size, covered: showing)
        if moves { view.setNeedsLayout() }
    }

    /// Whether `point` lies above the songs themselves, over the line that names what comes next, where a sideways
    /// drag has no row to swipe.
    func isAboveSongs(_ point: CGPoint) -> Bool {
        let header = tableView.rectForHeader(inSection: Section.upNext.rawValue)
        return header.contains(tableView.convert(point, from: view))
    }
}

/// Three vertical bars that bounce while playback is active — the queue's
/// now-playing indicator. Freezes at a low, static level while paused and
/// under Reduce Motion.
final class PlayingBarsView: UIView {

    private let barLayers: [CALayer] = (0..<3).map { _ in CALayer() }
    private var isAnimating = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        for bar in barLayers {
            bar.backgroundColor = UIColor.white.cgColor
            bar.cornerRadius = 1.25
            layer.addSublayer(bar)
        }
        isAccessibilityElement = false
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: 16, height: 14)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let barWidth: CGFloat = 2.5
        let gap = (bounds.width - barWidth * 3) / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in barLayers.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: bounds.height)
            bar.position = CGPoint(x: barWidth / 2 + CGFloat(index) * (barWidth + gap), y: bounds.height / 2)
            bar.anchorPoint = CGPoint(x: 0.5, y: 1)
            bar.position.y = bounds.height
        }
        CATransaction.commit()
        if isAnimating {
            restartAnimation()
        } else {
            applyIdleScale()
        }
    }

    func setPlaying(_ playing: Bool) {
        let shouldAnimate = playing && !UIAccessibility.isReduceMotionEnabled
        guard shouldAnimate != isAnimating else { return }
        isAnimating = shouldAnimate
        if shouldAnimate {
            restartAnimation()
        } else {
            stopAnimation()
        }
    }

    @objc private func applicationDidBecomeActive() {
        if isAnimating { restartAnimation() }
    }

    private func restartAnimation() {
        let durations: [CFTimeInterval] = [0.55, 0.42, 0.62]
        let peaks: [CGFloat] = [0.95, 0.7, 0.85]
        for (index, bar) in barLayers.enumerated() {
            bar.removeAnimation(forKey: "bounce")
            let bounce = CABasicAnimation(keyPath: "transform.scale.y")
            bounce.preferredFrameRateRange = MidgarFrameRate.drift.range()
            bounce.fromValue = 0.25
            bounce.toValue = peaks[index]
            bounce.duration = durations[index]
            bounce.autoreverses = true
            bounce.repeatCount = .infinity
            bounce.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(bounce, forKey: "bounce")
        }
    }

    private func stopAnimation() {
        for bar in barLayers {
            bar.removeAnimation(forKey: "bounce")
        }
        applyIdleScale()
    }

    private func applyIdleScale() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in barLayers {
            bar.transform = CATransform3DMakeScale(1, 0.3, 1)
        }
        CATransaction.commit()
    }
}

final class QueueTrackCell: UITableViewCell {

    enum Style {
        case history
        case nowPlaying(isPlaying: Bool)
        case upcoming
    }

    static let reuseID = "QueueTrackCell"

    private let highlightView = UIView()
    private let artworkView = CoverImageView()
    private let trackTitleLabel = UILabel()
    private lazy var titleRow = TitleWithChipView(titleLabel: trackTitleLabel)
    private let trackArtistLabel = UILabel()
    private let durationLabel = UILabel()
    private let playingBars = PlayingBarsView()
    private let lovedIndicator = UIImageView()
    private let grip = UIImageView()
    private var rowTrailing: NSLayoutConstraint?
    /// Called as a finger takes the grip, carries the row and lets it go.
    var onGrip: ((UILongPressGestureRecognizer, UITableViewCell) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        highlightView.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        highlightView.layer.themedCornerRadius = 14
        highlightView.layer.cornerCurve = .continuous
        highlightView.isHidden = true
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(highlightView)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.shapeAsCover(radius: 8)
        artworkView.layer.cornerCurve = .continuous
        artworkView.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        artworkView.tintColor = UIColor.white.withAlphaComponent(0.35)

        playingBars.isHidden = true
        playingBars.setContentHuggingPriority(.required, for: .horizontal)

        trackTitleLabel.font = .preferredFont(forTextStyle: .body)
        trackTitleLabel.adjustsFontForContentSizeCategory = true
        trackTitleLabel.textColor = .white
        trackTitleLabel.setLines()

        trackArtistLabel.font = .preferredFont(forTextStyle: .caption1)
        trackArtistLabel.adjustsFontForContentSizeCategory = true
        trackArtistLabel.textColor = .white.withAlphaComponent(0.55)
        trackArtistLabel.setLines()
        trackArtistLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        durationLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        durationLabel.textColor = .white.withAlphaComponent(0.4)
        durationLabel.keepOwnWidth()

        lovedIndicator.image = UIImage(
            systemName: "heart.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        lovedIndicator.tintColor = LoveButton.lovedTint
        lovedIndicator.contentMode = .center
        lovedIndicator.isHidden = true
        lovedIndicator.isAccessibilityElement = false
        lovedIndicator.keepOwnWidth()

        let textStack = UIStackView(arrangedSubviews: [titleRow, trackArtistLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        setupGrip()
        let mainStack = UIStackView(arrangedSubviews: [
            artworkView, playingBars, textStack, lovedIndicator, durationLabel, grip,
        ])
        mainStack.spacing = 10
        mainStack.alignment = .center
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(mainStack)
        let rowTrailing = mainStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28)
        self.rowTrailing = rowTrailing

        NSLayoutConstraint.activate([
            artworkView.widthAnchor.constraint(equalToConstant: 44),
            artworkView.heightAnchor.constraint(equalToConstant: 44),
            playingBars.widthAnchor.constraint(equalToConstant: 16),
            playingBars.heightAnchor.constraint(equalToConstant: 14),

            highlightView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            highlightView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            highlightView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            highlightView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),

            mainStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            rowTrailing,
            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The grip answers at once, wide enough for a thumb, and keeps the list from scrolling under it.
    private func setupGrip() {
        grip.image = UIImage(
            systemName: "line.3.horizontal", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        )
        grip.tintColor = .white.withAlphaComponent(0.35)
        grip.contentMode = .center
        grip.isUserInteractionEnabled = true
        grip.isHidden = true
        let press = UILongPressGestureRecognizer(target: self, action: #selector(gripPressed(_:)))
        press.minimumPressDuration = 0.06
        press.allowableMovement = .greatestFiniteMagnitude
        grip.addGestureRecognizer(press)
        NSLayoutConstraint.activate([
            grip.widthAnchor.constraint(equalToConstant: 44),
            grip.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    @objc private func gripPressed(_ press: UILongPressGestureRecognizer) {
        onGrip?(press, self)
    }

    private func showGrip(_ shows: Bool) {
        grip.isHidden = !shows
        rowTrailing?.constant = shows ? -14 : -28
    }

    /// How tall a row stands with one line of title and one of artist at the reader's text size.
    static func height(compatibleWith traits: UITraitCollection) -> CGFloat {
        let title = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).lineHeight
        let artist = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).lineHeight
        return max((title + artist).rounded(.up) + 2, 44) + 20
    }

    private lazy var cover = CoverFeed { [weak self] image in self?.showCover(image) }

    func configure(with track: Track, style: Style) {
        trackTitleLabel.text = track.title
        trackArtistLabel.text = track.artist
        let newMix = track.showsNewMix
        let download = track.downloadMark
        titleRow.setNewMix(newMix)
        titleRow.setDownload(download)
        showCover(cover.follow(title: track.albumTitle, artist: track.artist) ?? track.artwork)

        let loved = LovedTracksService.shared.isLoved(track: track)
        lovedIndicator.isHidden = !loved

        let total = Int(track.duration)
        durationLabel.text = String(format: "%d:%02d", total / 60, total % 60)
        durationLabel.isHidden = traitCollection.preferredContentSizeCategory.isAccessibilityCategory

        var stateValue: String?
        showGrip(false)
        accessibilityCustomActions = nil
        switch style {
        case .history:
            contentView.highlightsUnderPointer(cornerRadius: 14)
            highlightView.isHidden = true
            playingBars.isHidden = true
            playingBars.setPlaying(false)
            contentView.alpha = 0.45
            stateValue = String(localized: "Played earlier")
            accessibilityHint = String(localized: "Plays this track again")
        case .nowPlaying(let isPlaying):
            contentView.hoverStyle = nil
            highlightView.isHidden = false
            playingBars.isHidden = false
            playingBars.setPlaying(isPlaying)
            contentView.alpha = 1
            stateValue = isPlaying ? String(localized: "Now playing") : String(localized: "Paused")
            accessibilityHint = nil
        case .upcoming:
            showGrip(true)
            contentView.highlightsUnderPointer(cornerRadius: 14)
            highlightView.isHidden = true
            playingBars.isHidden = true
            playingBars.setPlaying(false)
            contentView.alpha = track.isUnavailableOffline ? 0.45 : 1
            stateValue = nil
            accessibilityHint = String(localized: "Plays this track")
        }
        let spokenTitle = "\(track.title), \(track.artist)"
        accessibilityLabel = TrackVersionCopy.accessibilityLabel(spokenTitle, newMix: newMix, download: download) ?? spokenTitle
        accessibilityValue = [stateValue, loved ? String(localized: "Loved") : nil]
            .compactMap { $0 }
            .joined(separator: ", ")
        isAccessibilityElement = true
    }

    func setPlaying(_ playing: Bool) {
        playingBars.setPlaying(playing)
        accessibilityValue = playing ? String(localized: "Now playing") : String(localized: "Paused")
    }

    private func showCover(_ image: UIImage?) {
        artworkView.contentMode = image == nil ? .center : .scaleAspectFill
        artworkView.image = image ?? UIImage(systemName: "music.note")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.stop()
        artworkView.image = nil
        lovedIndicator.isHidden = true
        highlightView.isHidden = true
        playingBars.isHidden = true
        playingBars.setPlaying(false)
        contentView.alpha = 1
        contentView.transform = .identity
        isHidden = false
        onGrip = nil
    }
}
