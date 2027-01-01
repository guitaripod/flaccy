import MidgarCore
import UIKit

/// Lyrics and the queue as the single column shows them: under the compact header down to the foot of the screen, a
/// swipe apart from each other, with the cover flying between its place and the header as they open and close.
extension NowPlayingViewController {

    func setupPages() {
        pagePan.addTarget(self, action: #selector(handlePagePan(_:)))
        pagePan.delegate = self
        pagePan.maximumNumberOfTouches = 1
        stateContentContainer.addGestureRecognizer(pagePan)
        view.insertSubview(coverFlight, aboveSubview: centerContainer)
        setupHeaderSwipe()
        setupControlsLevels()
    }

    /// Whether the player's middle takes the single column for itself, down to the foot of the screen. Beside the
    /// cover, or where the window rearranges itself for them, the pages take the cover's place alone and the controls
    /// stay where they are.
    var pagesTakeColumn: Bool {
        layoutMode == .portrait && !(isPaneMode && AdaptiveLayout.centerStateSpreadsPane(style: paneStyle))
    }

    /// Whether moves between the cover and the pages follow the finger: wherever the pages take the column, unless
    /// Reduce Motion asks for a crossfade. Elsewhere a swipe does what a tap does.
    var pagesFollowFinger: Bool {
        pagesTakeColumn && !UIAccessibility.isReduceMotionEnabled
    }

    /// Whether lyrics or the queue have the column now, with the controls out of their way.
    var pageHasColumn: Bool {
        pagesTakeColumn && (centerState == .lyrics || centerState == .queue)
    }

    /// What the player is on its way to showing, or shows.
    var headedState: CenterState {
        guard let pageMove, let pageMoveEnds else { return centerState }
        return pageMove.progress >= 0.5 ? pageMoveEnds.goal : pageMoveEnds.start
    }

    /// Whether anyone could see a page: a player behind its mini player keeps its pages asleep.
    var pagesAreAwake: Bool {
        !isMorphEmbedded || morphBackdropActive
    }

    func page(for state: CenterState) -> UIViewController? {
        switch state {
        case .artwork:
            return nil
        case .notes:
            return behindTheSong.controller
        case .lyrics:
            if let lyricsPage { return lyricsPage }
            guard let track = AudioPlayer.shared.currentTrack else { return nil }
            let page = LyricsViewController(track: track.title, artist: track.artist, album: track.albumTitle)
            page.host = self
            page.setShown(false)
            page.onWordsChange = { [weak self] in self?.lyricsChanged() }
            lyricsPage = page
            return page
        case .queue:
            if let queuePage { return queuePage }
            let page = QueueViewController()
            page.leavesOutNowPlaying = true
            page.host = self
            page.setShown(false)
            page.onPushRequest = { [weak self] viewController in self?.dismissAndPush(viewController) }
            queuePage = page
            return page
        }
    }

    /// Puts a page in the middle of the player, out of sight until it is shown. It stays there from then on.
    func embedPage(_ child: UIViewController) {
        guard child.parent == nil else { return }
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        child.view.isHidden = true
        stateContentContainer.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: stateContentContainer.topAnchor),
            child.view.leadingAnchor.constraint(equalTo: stateContentContainer.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: stateContentContainer.trailingAnchor),
            child.view.bottomAnchor.constraint(equalTo: stateContentContainer.bottomAnchor),
        ])
        child.didMove(toParent: self)
        for scroll in (child as? PlayerPage)?.pageScrolls ?? [] {
            scroll.panGestureRecognizer.addTarget(self, action: #selector(pageScrollPanChanged(_:)))
        }
    }

    /// Shows these pages and no other, and lets every page that went out of sight sleep.
    func showOnly(_ shown: [UIViewController]) {
        for child in [lyricsPage, queuePage, behindTheSong.controller] {
            guard let child, child.parent === self else { continue }
            let isShown = shown.contains { $0 === child }
            child.view.isHidden = !isShown
            if !isShown {
                child.view.transform = .identity
                child.view.alpha = 1
            }
            (child as? PlayerPage)?.setShown(isShown && pagesAreAwake)
        }
        stateChildController = shown.first
    }

    /// Wakes the page in sight as the player opens, and puts it to sleep once the player is away.
    func wakePagesInSight() {
        (stateChildController as? PlayerPage)?.setShown(pagesAreAwake)
    }

    /// Lays the pages out under the cover once the player has settled, a moment apart, so the first frame of a move
    /// has nothing left to build and a song that has just begun already has its words.
    func prewarmPagesSoon() {
        prewarmRound += 1
        let round = prewarmRound
        for (state, delay) in [(CenterState.notes, 0.7), (.lyrics, 1.0), (.queue, 1.3)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, round == prewarmRound else { return }
                prewarm(state)
            }
        }
    }

    private func prewarm(_ state: CenterState) {
        guard pagesAreAwake, notesMove == nil, pageMove == nil, view.window != nil else { return }
        if state == .lyrics, let lyricsPage {
            lyricsPage.catchUpWithSong()
            return
        }
        if state == .queue, let queuePage, queuePage.parent != nil {
            queuePage.catchUpWithQueue()
            return
        }
        guard state != .notes || behindTheSong.hasSong, let child = page(for: state), child.parent == nil else { return }
        let started = CACurrentMediaTime()
        embedPage(child)
        view.layoutIfNeeded()
        (child as? QueueViewController)?.catchUpWithQueue()
        MidgarLog.debug("Player page \(state) laid out ahead in \(Int((CACurrentMediaTime() - started) * 1_000)) ms", category: .ui)
    }

    /// Opens or closes lyrics or the queue with the move a pull makes, from a tap.
    func glidePage(to goal: CenterState) {
        clearWater()
        guard let move = beginPageMove(to: goal, byFinger: false) else { return }
        pageMove = move
        move.glide(finishes: true, after: waterClears)
        updateStateCapsules()
    }

    /// Turns from lyrics to the queue or back with the move a swipe makes, from a tap.
    func turnPage(to goal: CenterState) {
        guard let move = beginPageTurn(to: goal, byFinger: false) else { return }
        pageMove = move
        move.glide(finishes: true)
        updateStateCapsules()
    }

    /// A move between the cover and lyrics or the queue, ready for a finger or a glide to carry. `sideways` lets the
    /// page leave under a sideways finger instead of a downward one.
    func beginPageMove(to goal: CenterState, byFinger: Bool, sideways: Bool = false) -> SwipeMove? {
        let started = CACurrentMediaTime()
        let start = centerState
        let opens = start == .artwork
        guard let child = page(for: opens ? goal : start) else { return nil }
        cancelControlsRest()
        stopCenterAnimations()
        embedPage(child)
        if opens { controlsLevel = .slim }
        showOnly([child])
        stateContentContainer.transform = .identity
        artworkGroup.transform = .identity
        coverPart.stir()
        stirControls()
        view.layoutIfNeeded()
        coverFlight.takeOff(
            as: artworkView,
            middle: artworkView.convert(artworkView.bounds, to: view),
            header: compactArtworkView.convert(compactArtworkView.bounds, to: view)
        )
        artworkView.alpha = 0
        compactArtworkView.alpha = 0
        artworkGroup.isUserInteractionEnabled = false
        compactHeader.isUserInteractionEnabled = false
        stateContentContainer.isUserInteractionEnabled = false
        pageMoveEnds = (start, goal)
        let distance = sideways ? stateContentContainer.bounds.width : notesRise
        let move = SwipeMove(distance: distance, byFinger: byFinger) { [weak self] progress in
            self?.applyPageLook(opens ? progress : 1 - progress, distance: distance, sideways: sideways)
        } landed: { [weak self] finished in
            self?.landPage(on: finished ? goal : start)
        }
        MidgarLog.debug("Player page move ready in \(Int((CACurrentMediaTime() - started) * 1_000)) ms", category: .ui)
        return move
    }

    /// Draws the player between the cover, 0, and a page, 1: the page rises or slides exactly as far as the finger
    /// goes while the cover flies to the header and the controls step down to where the page wants them.
    private func applyPageLook(_ page: CGFloat, distance: CGFloat, sideways: Bool) {
        let look = BehindTheSongSwipe.look(notes: Double(page))
        let settled = CGFloat(look.settled)
        let lift = CGFloat(BehindTheSongSwipe.lift(notes: Double(page), distance: Double(distance)))
        artworkGroup.alpha = CGFloat(look.cover)
        artworkGroup.transform = CGAffineTransform(translationX: 0, y: -28 * settled)
        backdropView.setPage(settled)
        laptopQueueHost.alpha = CGFloat(look.cover)
        compactHeader.alpha = CGFloat(look.header)
        stateContentContainer.alpha = sideways ? PlayerPageMotion.ramp(page, from: 0, to: 0.5) : CGFloat(look.notes)
        stateContentContainer.transform = CGAffineTransform(
            translationX: sideways ? distance - lift : 0, y: sideways ? 0 : distance - lift
        )
        coverFlight.fly(
            settled, middleRadius: artworkView.layer.cornerRadius, headerRadius: compactArtworkView.layer.cornerRadius
        )
        drawControls(at: settled * controlsLevel.place, handle: settled)
    }

    /// A move between lyrics and the queue, side by side in the order their buttons stand in, the same in every
    /// language because the transport row they stand in is.
    func beginPageTurn(to goal: CenterState, byFinger: Bool) -> SwipeMove? {
        let start = centerState
        guard let lyrics = page(for: .lyrics), let queue = page(for: .queue) else { return nil }
        cancelControlsRest()
        stopCenterAnimations()
        embedPage(lyrics)
        embedPage(queue)
        showOnly([lyrics, queue])
        layPageFeet()
        view.layoutIfNeeded()
        pageMoveEnds = (start, goal)
        let width = stateContentContainer.bounds.width
        let reachesEdges = width >= view.bounds.width - 1
        return SwipeMove(distance: width, byFinger: byFinger, duration: 0.38) { progress in
            let lift = CGFloat(BehindTheSongSwipe.lift(notes: Double(progress), distance: Double(width)))
            let turned = goal == .queue ? lift : width - lift
            lyrics.view.transform = CGAffineTransform(translationX: -turned, y: 0)
            queue.view.transform = CGAffineTransform(translationX: width - turned, y: 0)
            guard !reachesEdges else { return }
            lyrics.view.alpha = 1 - PlayerPageMotion.ramp(turned / width, from: 0.2, to: 0.9)
            queue.view.alpha = PlayerPageMotion.ramp(turned / width, from: 0.1, to: 0.8)
        } landed: { [weak self] finished in
            self?.landPage(on: finished ? goal : start)
        }
    }

    /// Ends a move on the state it came to rest at. One a finger carried there taps as it lands.
    private func landPage(on state: CenterState) {
        let byFinger = pageMove?.byFinger ?? false
        pageMove = nil
        pageMoveEnds = nil
        pullingScroll = nil
        coverFlight.land()
        coverPart.stir()
        stirControls()
        artworkView.alpha = 1
        compactArtworkView.alpha = 1
        let changed = state != centerState
        centerState = state
        showOnly([page(for: state)].compactMap { $0 })
        if state == .artwork { controlsLevel = .full }
        refreshCenterVisibility()
        updateStateCapsules()
        if changed {
            if byFinger { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            centerStateDidChange(to: state)
        }
        restControlsSoon()
    }

    /// Ends whatever is moving in the middle of the player at once, for something that changes it from outside.
    func settleMovesAtOnce() {
        settleNotesMoveAtOnce()
        pageMove?.landAtOnce()
        controlsMove?.landAtOnce()
    }

    func stopCenterAnimations() {
        let views = [
            artworkGroup, compactHeader, stateContentContainer, bottomControls, controlsHandle, coverFlight,
            laptopQueueHost, volumeRowView, actionRowContainer,
        ]
        for view in views { view.layer.stopMoving() }
    }

    /// Whether a sideways drag may turn the page or a downward one close it. Lyrics take a sideways drag anywhere; the
    /// queue, whose rows have swipes of their own, from the edge of the screen and from the line above its songs.
    func pagePanShouldBegin(_ pan: UIPanGestureRecognizer) -> Bool {
        guard centerState == .lyrics || centerState == .queue, notesMove == nil, controlsMove == nil,
              pageMove == nil || isTurningFreely, !scrubber.isScrubbing else { return false }
        let translation = pan.translation(in: view)
        let drag = hypot(translation.x, translation.y) > 2 ? translation : pan.velocity(in: view)
        guard abs(drag.x) > abs(drag.y) else {
            return drag.y > 0 && pagesFollowFinger && pageMove == nil && centerState == .lyrics && lyricsPage?.hasWords == false
        }
        guard centerState == .queue, pageMove == nil else { return true }
        let location = pan.location(in: stateContentContainer)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        return drag.x > 0 && AudioPlayer.shared.currentTrack != nil
            && (start.x <= Self.pageTurnEdge || queuePage?.isAboveSongs(start) == true)
    }

    /// How far in from the edge of the screen a drag may begin and still turn the queue back to the lyrics.
    static let pageTurnEdge: CGFloat = 36

    /// Whether a page is gliding between lyrics and the queue with no finger on it, so the next swipe can catch it.
    private var isTurningFreely: Bool {
        guard let pageMove, let pageMoveEnds, !pageMove.isHeld else { return false }
        return pageMoveEnds.start != .artwork && pageMoveEnds.goal != .artwork
    }

    @objc func handlePagePan(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: view)
        switch pan.state {
        case .began:
            beginPagePan(pan, translation: translation)
        case .changed:
            pageMove?.follow(pagePanTravel(translation))
        case .ended:
            pageMove?.release(velocity: pagePanTravel(pan.velocity(in: view)))
        case .cancelled, .failed:
            pageMove?.release(velocity: 0)
        default:
            break
        }
    }

    private func beginPagePan(_ pan: UIPanGestureRecognizer, translation: CGPoint) {
        let sideways = abs(translation.x) > abs(translation.y)
        let goal: CenterState = !sideways ? .artwork
            : centerState == .queue ? .lyrics
            : translation.x < 0 ? .queue : .artwork
        guard pagesFollowFinger else {
            pan.isEnabled = false
            pan.isEnabled = true
            setCenterState(goal)
            return
        }
        if isTurningFreely, let pageMove {
            catchPageTurn(pageMove)
        } else if goal == .artwork {
            pagePanDirection = sideways ? CGVector(dx: 1, dy: 0) : CGVector(dx: 0, dy: 1)
            pageMove = beginPageMove(to: .artwork, byFinger: true, sideways: sideways)
        } else {
            pagePanDirection = CGVector(dx: goal == .queue ? -1 : 1, dy: 0)
            pageMove = beginPageTurn(to: goal, byFinger: true)
        }
        pageMove?.follow(pagePanTravel(translation))
    }

    /// Takes hold of a page turn where it is on screen, so quick swipes back and forth never wait for one to land.
    private func catchPageTurn(_ move: SwipeMove) {
        guard let ends = pageMoveEnds, let queue = queuePage else { return }
        let width = max(stateContentContainer.bounds.width, 1)
        let shown = queue.view.layer.presentation()?.affineTransform().tx ?? queue.view.transform.tx
        let turned = min(max(1 - shown / width, 0), 1)
        for page in [lyricsPage, queuePage] { page?.view.layer.removeAllAnimations() }
        pagePanDirection = CGVector(dx: ends.goal == .queue ? -1 : 1, dy: 0)
        move.grasp(at: ends.goal == .queue ? turned : 1 - turned)
    }

    /// How far, or how fast, a drag went toward where its move goes.
    private func pagePanTravel(_ drag: CGPoint) -> CGFloat {
        drag.x * pagePanDirection.dx + drag.y * pagePanDirection.dy
    }

    /// Whether a downward drag at `point` belongs to the page rather than the player's collapse: over lyrics, the
    /// queue or the notes, where a pull from their top brings the cover back.
    func pagesTakePull(at point: CGPoint) -> Bool {
        guard centerState != .artwork, pagesFollowFinger else { return false }
        return stateContentContainer.bounds.contains(stateContentContainer.convert(point, from: view))
    }

    /// Lets go of a pull when the scroll view's own drag ends in a way its delegate never hears, such as a touch the
    /// system cancels.
    @objc private func pageScrollPanChanged(_ pan: UIPanGestureRecognizer) {
        guard [.ended, .cancelled, .failed].contains(pan.state), let pullingScroll, pullingScroll === pan.view else { return }
        pageMove?.release(velocity: pan.state == .ended ? pan.velocity(in: view).y : 0)
    }

    private func lyricsChanged() {
        guard centerState == .lyrics else { return }
        if lyricsPage?.showsTimedLines != true { wakeControls() }
        restControlsSoon()
    }
}

extension NowPlayingViewController: PlayerPageHost {

    /// Follows a page's own scroll: a drag that pulls it down past its first line becomes a move back to the cover, with
    /// the page held at its top while the finger carries it. Only a drag under way may start one, since a bounce at the
    /// top would start a move that no release ends.
    func pageDidScroll(_ scroll: UIScrollView) {
        let top = -scroll.adjustedContentInset.top
        let pan = scroll.panGestureRecognizer
        let dragging = [.began, .changed].contains(pan.state)
        if let pageMove, pullingScroll === scroll, pageMove.isHeld {
            guard dragging else {
                pageMove.release(velocity: 0)
                return
            }
            if scroll.contentOffset.y != top { scroll.contentOffset.y = top }
            pageMove.follow(pan.translation(in: view).y - pagePullStart)
            return
        }
        guard dragging, pageMove == nil, notesMove == nil, pageHasColumn, pagesFollowFinger,
              scroll.contentOffset.y < top - 0.5 else { return }
        let pulled = top - scroll.contentOffset.y
        pagePullStart = pan.translation(in: view).y - pulled
        scroll.contentOffset.y = top
        pageMove = beginPageMove(to: .artwork, byFinger: true)
        pullingScroll = scroll
        pageMove?.follow(pulled)
    }

    /// A pull let go: it brings the cover back or settles on the page, and the page stays at its top.
    func pageWillEndDragging(_ scroll: UIScrollView, target: inout CGPoint) {
        guard let pageMove, pullingScroll === scroll, pageMove.isHeld else { return }
        target.y = -scroll.adjustedContentInset.top
        pageMove.release(velocity: scroll.panGestureRecognizer.velocity(in: view).y)
    }

    func pageDidEndDragging(_ scroll: UIScrollView) {
        guard let pageMove, pullingScroll === scroll, pageMove.isHeld else { return }
        pageMove.release(velocity: 0)
    }
}
