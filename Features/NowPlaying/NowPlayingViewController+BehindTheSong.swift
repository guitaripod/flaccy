import MidgarCore
import UIKit

/// A move between the cover and Behind the Song under way: which way it goes, how far it travels, how far it has come
/// (0 on the cover, 1 on the notes) and whether a finger still holds it.
@MainActor
final class NotesMove {

    let toNotes: Bool
    let distance: CGFloat
    let byFinger: Bool
    var notes: CGFloat
    var isHeld: Bool
    var lastMoved = CACurrentMediaTime()

    init(toNotes: Bool, distance: CGFloat, byFinger: Bool) {
        self.toNotes = toNotes
        self.distance = distance
        self.byFinger = byFinger
        notes = toNotes ? 0 : 1
        isHeld = byFinger
    }

    /// How far the move has come from where it started toward where it is going, 0 to 1.
    var progress: CGFloat {
        min(max(toNotes ? notes : 1 - notes, 0), 1)
    }
}

extension NowPlayingViewController {

    /// Sets Behind the Song up as the player's fourth centre state, opened by a swipe up on the cover, the More menu
    /// or VoiceOver's actions on the cover.
    func setupBehindTheSong() {
        behindTheSong.install(in: self)
        notesPan.addTarget(self, action: #selector(handleNotesPan(_:)))
        notesPan.delegate = self
        notesPan.maximumNumberOfTouches = 1
        artworkContainer.addGestureRecognizer(notesPan)
        behindTheSong.notesView.panGestureRecognizer.addTarget(self, action: #selector(notesScrollPanChanged(_:)))
        let open = UIAccessibilityCustomAction(name: BehindTheSongCopy.sectionTitle) { [weak self] _ in
            guard let self, behindTheSong.hasSong else { return false }
            setCenterState(.notes)
            return true
        }
        artworkContainer.accessibilityCustomActions = [open]
    }

    /// Whether the notes take the single column for themselves: the cover's place and the controls' below it, with
    /// play and pause kept in the compact header. Beside the cover, or where the window rearranges itself for them,
    /// they take the cover's place alone and the controls stay.
    var notesTakeColumn: Bool {
        layoutMode == .portrait && !(isPaneMode && AdaptiveLayout.centerStateSpreadsPane(style: paneStyle))
    }

    /// Whether the move between the cover and the notes follows the finger: wherever the notes take the column,
    /// unless Reduce Motion asks for a crossfade. Elsewhere a swipe opens them the way the menu does.
    var notesFollowFinger: Bool {
        notesTakeColumn && !UIAccessibility.isReduceMotionEnabled
    }

    /// How far the cover lifts and the notes rise between them, in points: about half the cover, so a short swipe
    /// carries it.
    var notesRise: CGFloat {
        min(max(artworkContainer.bounds.height * 0.55, 150), 260)
    }

    /// How long the cover and the notes take to settle once nothing holds them, before a release's speed shortens it.
    static let notesGlideDuration: TimeInterval = 0.42

    /// A swipe on the cover may open the notes when it heads upward more than sideways, the notes have a song, and
    /// nothing else has the cover's drag: the scrubber, a rearranging action row, a move already under way.
    func notesPanShouldBegin(_ pan: UIPanGestureRecognizer) -> Bool {
        guard centerState == .artwork, notesMove == nil, behindTheSong.hasSong, !scrubber.isScrubbing,
              actionRowEditor?.isEditing != true else { return false }
        let translation = pan.translation(in: view)
        let drag = hypot(translation.x, translation.y) > 2 ? translation : pan.velocity(in: view)
        return drag.y < 0 && abs(drag.y) > abs(drag.x)
    }

    @objc func handleNotesPan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            guard notesFollowFinger else {
                pan.isEnabled = false
                pan.isEnabled = true
                setCenterState(.notes)
                return
            }
            releaseCoverTilt()
            notesMove = beginNotesMove(toNotes: true, byFinger: true)
            followNotes(rise: -pan.translation(in: view).y)
        case .changed:
            followNotes(rise: -pan.translation(in: view).y)
        case .ended:
            releaseNotes(velocity: -pan.velocity(in: view).y)
        case .cancelled, .failed:
            releaseNotes(velocity: 0)
        default:
            break
        }
    }

    /// Lays the notes out under the cover a moment from now, hidden, so the first frame of a swipe has nothing to
    /// build: putting them in place and laying out their cards took 46 to 61 ms on an iPhone Air, three frames the
    /// cover stood still under the finger.
    func prewarmNotesSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.prewarmNotes() }
    }

    private func prewarmNotes() {
        guard notesTakeColumn, centerState == .artwork, notesMove == nil, behindTheSong.hasSong,
              stateChildController == nil, view.window != nil else { return }
        let started = CACurrentMediaTime()
        stateContentContainer.alpha = 0
        stateContentContainer.isUserInteractionEnabled = false
        stateContentContainer.accessibilityElementsHidden = true
        embedStateChild(behindTheSong.controller)
        setNotesFloor(true)
        view.layoutIfNeeded()
        MidgarLog.debug("Behind the Song laid out under the cover in \(Int((CACurrentMediaTime() - started) * 1_000)) ms", category: .ui)
    }

    /// Ends a tilt the resting finger started, so the cover lies flat as it lifts.
    private func releaseCoverTilt() {
        for tilt in artworkContainer.gestureRecognizers ?? [] where tilt.name == Self.coverTiltName {
            tilt.isEnabled = false
            tilt.isEnabled = true
        }
    }

    static let coverTiltName = "nowplaying.cover.tilt"

    /// Lays the notes in the cover's place when they are not there yet and puts the cover and the notes where a move
    /// starts from, for a finger or a glide to carry.
    func beginNotesMove(toNotes: Bool, byFinger: Bool) -> NotesMove {
        let started = CACurrentMediaTime()
        for layer in [artworkGroup.layer, compactHeader.layer, stateContentContainer.layer, bottomControls.layer] {
            layer.removeAllAnimations()
        }
        if behindTheSong.controller.parent == nil, let child = makeStateChild(for: .notes) {
            removeStateChild()
            embedStateChild(child)
        } else if toNotes {
            behindTheSong.prepareToShow()
        }
        setNotesFloor(true)
        applyControlsStepAside(true)
        artworkGroup.isUserInteractionEnabled = true
        compactHeader.isUserInteractionEnabled = false
        stateContentContainer.isUserInteractionEnabled = false
        let move = NotesMove(toNotes: toNotes, distance: notesRise, byFinger: byFinger)
        applyNotesLook(move.notes, distance: move.distance)
        MidgarLog.debug("Behind the Song move ready in \(Int((CACurrentMediaTime() - started) * 1_000)) ms", category: .ui)
        return move
    }

    /// Moves the cover and the notes with a finger that has travelled `rise` points along the move from where it
    /// began: upward from the cover, downward from the notes.
    private func followNotes(rise: CGFloat) {
        guard let move = notesMove, move.isHeld else { return }
        let travelled = rise / move.distance
        let notes = move.toNotes ? travelled : 1 - travelled
        if notes != move.notes { move.lastMoved = CACurrentMediaTime() }
        move.notes = notes
        applyNotesLook(move.notes, distance: move.distance)
    }

    /// Lets go of a move the finger held, `velocity` the finger's speed in points per second toward where the move
    /// was going: it finishes there or falls back, at the speed the finger let go at.
    func releaseNotes(velocity: CGFloat) {
        guard let move = notesMove, move.isHeld else { return }
        move.isHeld = false
        let progress = Double(move.progress)
        let speed = BehindTheSongSwipe.releaseVelocity(Double(velocity), restedFor: CACurrentMediaTime() - move.lastMoved)
        let finishes = BehindTheSongSwipe.finishes(progress: progress, velocity: speed)
        let spring = BehindTheSongSwipe.springVelocity(
            progress: progress, velocity: speed, distance: Double(move.distance), finishes: finishes
        )
        let factor = BehindTheSongSwipe.durationFactor(progress: progress, finishes: finishes)
        let onNotes = finishes == move.toNotes
        MidgarLog.debug(
            "Behind the Song let go at \(Int(progress * 100))% and \(Int(speed)) pt/s, to the \(onNotes ? "notes" : "cover")",
            category: .ui
        )
        glide(move, onNotes: onNotes, springVelocity: CGFloat(spring), durationFactor: factor)
    }

    /// Opens or closes the notes with the same move a swipe makes, from a tap: the menu, the compact header, a card.
    func glideNotes(onNotes: Bool) {
        let move = beginNotesMove(toNotes: onNotes, byFinger: false)
        notesMove = move
        glide(move, onNotes: onNotes, springVelocity: 0, durationFactor: 1)
    }

    private func glide(_ move: NotesMove, onNotes: Bool, springVelocity: CGFloat, durationFactor: Double) {
        let target: CGFloat = onNotes ? 1 : 0
        move.notes = target
        let duration = Self.notesGlideDuration * durationFactor
        UIView.animate(
            springDuration: duration, bounce: 0, initialSpringVelocity: springVelocity,
            delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.applyNotesLook(target, distance: move.distance)
        } completion: { [weak self] _ in
            self?.settleNotes(move, onNotes: onNotes)
        }
        settleIfGlideHangs(move, after: duration)
    }

    /// Lands a glide UIKit never reported finished, a moment after it should have: a move that never settles leaves
    /// the notes and the compact header deaf to every touch, with only the grabber left to put the player away.
    private func settleIfGlideHangs(_ move: NotesMove, after duration: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.3) { [weak self, weak move] in
            guard let self, let move, notesMove === move, !move.isHeld else { return }
            MidgarLog.error("Behind the Song glide never reported its end; landed it at once", category: .ui)
            settleNotesMoveAtOnce()
        }
    }

    /// Lets go of a pull on the notes when their scroll view's own drag ends in a way its delegate never hears, such
    /// as a touch the system cancels: an alert, a call or the app leaving the screen mid-pull.
    @objc private func notesScrollPanChanged(_ pan: UIPanGestureRecognizer) {
        guard [.ended, .cancelled, .failed].contains(pan.state), let move = notesMove, !move.toNotes, move.isHeld else { return }
        releaseNotes(velocity: pan.state == .ended ? pan.velocity(in: view).y : 0)
    }

    /// Puts the cover, the compact header and the notes where `notes` places them: 0 the cover in place, 1 the notes
    /// in place under the compact header, and in between both lifted by the same distance, so whatever is under the
    /// finger stays under it. Past either end they give a little, the way a scroll view's edge does.
    private func applyNotesLook(_ notes: CGFloat, distance: CGFloat) {
        let look = BehindTheSongSwipe.look(notes: Double(notes))
        let lift = CGFloat(BehindTheSongSwipe.lift(notes: Double(notes), distance: Double(distance)))
        let shrink = 1 - 0.04 * CGFloat(look.settled)
        artworkGroup.alpha = CGFloat(look.cover)
        artworkGroup.transform = CGAffineTransform(translationX: 0, y: -lift).scaledBy(x: shrink, y: shrink)
        bottomControls.alpha = CGFloat(look.controls)
        bottomControls.transform = CGAffineTransform(translationX: 0, y: Self.controlsStepAsideDrop * CGFloat(1 - look.controls))
        compactHeader.alpha = CGFloat(look.header)
        stateContentContainer.alpha = CGFloat(look.notes)
        stateContentContainer.transform = CGAffineTransform(translationX: 0, y: distance - lift)
    }

    /// Ends a move where it came to rest: on the notes as the player's centre state, or on the cover with the notes
    /// taken away. A move a finger carried to the other side taps as it lands.
    private func settleNotes(_ move: NotesMove, onNotes: Bool) {
        guard notesMove === move else { return }
        notesMove = nil
        artworkGroup.isUserInteractionEnabled = !onNotes
        compactHeader.isUserInteractionEnabled = onNotes
        stateContentContainer.isUserInteractionEnabled = onNotes
        stateContentContainer.accessibilityElementsHidden = !onNotes
        applyControlsStepAside(onNotes)
        if !onNotes {
            artworkGroup.transform = .identity
            stateContentContainer.transform = .identity
        }
        let target: CenterState = onNotes ? .notes : .artwork
        guard target != centerState else { return }
        centerState = target
        if move.byFinger { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        centerStateDidChange(to: target)
    }

    /// Ends a move at once wherever it was headed, for something that changes the centre or the pose mid-move.
    func settleNotesMoveAtOnce() {
        guard let move = notesMove else { return }
        if move.isHeld {
            move.isHeld = false
            notesPan.isEnabled = false
            notesPan.isEnabled = true
        }
        let onNotes = move.notes >= 0.5
        for layer in [artworkGroup.layer, compactHeader.layer, stateContentContainer.layer, bottomControls.layer] {
            layer.removeAllAnimations()
        }
        applyNotesLook(onNotes ? 1 : 0, distance: move.distance)
        settleNotes(move, onNotes: onNotes)
    }

    /// Whether a downward drag at `point` belongs to the notes rather than the player's collapse: over the notes,
    /// where a pull from their top brings the cover back.
    func notesTakePull(at point: CGPoint) -> Bool {
        guard centerState == .notes, notesFollowFinger else { return false }
        return stateContentContainer.bounds.contains(stateContentContainer.convert(point, from: view))
    }

    /// Follows the notes' own scroll: a drag that pulls them down past their first line becomes a move back to the
    /// cover, with the notes held at their top while the finger carries them down. Only a drag under way may start
    /// one: a finger that lands on the notes while they bounce at their top reads as dragging before any drag begins,
    /// and lifting it ends nothing, so a move started then waited for a release that never came.
    func notesDidScroll() {
        let notes = behindTheSong.notesView
        let dragging = [.began, .changed].contains(notes.panGestureRecognizer.state)
        if let move = notesMove, !move.toNotes, move.byFinger, move.isHeld {
            guard dragging else {
                releaseNotes(velocity: 0)
                return
            }
            if notes.contentOffset.y != notes.topOffset { notes.contentOffset.y = notes.topOffset }
            followNotes(rise: notes.panGestureRecognizer.translation(in: view).y - notesPullStart)
            return
        }
        guard notesMove == nil, centerState == .notes, notesFollowFinger, dragging,
              notes.contentOffset.y < notes.topOffset - 0.5 else { return }
        let pulled = notes.topOffset - notes.contentOffset.y
        notesPullStart = notes.panGestureRecognizer.translation(in: view).y - pulled
        notes.contentOffset.y = notes.topOffset
        notesMove = beginNotesMove(toNotes: false, byFinger: true)
        followNotes(rise: pulled)
    }

    /// A pull on the notes let go: it brings the cover back or settles on the notes, and the scroll stays at the top.
    func notesWillEndDragging(target: inout CGPoint) {
        guard let move = notesMove, !move.toNotes, move.isHeld else { return }
        let notes = behindTheSong.notesView
        target.y = notes.topOffset
        releaseNotes(velocity: notes.panGestureRecognizer.velocity(in: view).y)
    }

    func notesDidEndDragging() {
        guard let move = notesMove, !move.toNotes, move.isHeld else { return }
        releaseNotes(velocity: 0)
    }

    /// Lifts the cover a little and lets it drop back, once, so the person sees it moves upward.
    func nudgeCover() {
        guard centerState == .artwork, notesMove == nil, notesFollowFinger else { return }
        UIView.animate(springDuration: 0.32, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]) {
            self.artworkGroup.transform = CGAffineTransform(translationX: 0, y: -26)
        } completion: { [weak self] _ in
            guard let self, notesMove == nil, centerState == .artwork else { return }
            UIView.animate(springDuration: 0.55, bounce: 0.3, initialSpringVelocity: 0, delay: 0.08, options: [.allowUserInteraction]) {
                self.artworkGroup.transform = .identity
            }
        }
    }

    /// The round ••• beside the heart: everything the long press on the cover offers, a tap away and in sight, with
    /// Behind the Song first.
    func makeMoreButton() -> UIButton {
        moreButton.setImage(UIImage(systemName: "ellipsis.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)), for: .normal)
        moreButton.tintColor = UIColor.white.withAlphaComponent(0.82)
        moreButton.accessibilityLabel = String(localized: "More")
        moreButton.accessibilityIdentifier = "nowplaying.more"
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            moreButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            moreButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        moreButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let track = AudioPlayer.shared.currentTrack else {
                    completion([])
                    return
                }
                completion(playerMenu(for: track).children)
            },
        ])
        moreButton.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }, for: .menuActionTriggered)
        return moreButton
    }

    /// The song's whole menu as the player offers it: Behind the Song, then what every song's menu holds, with the
    /// cover to share when there is one.
    func playerMenu(for track: Track) -> UIMenu {
        var extras: [UIMenuElement] = []
        if let artwork = artworkView.image, artworkView.contentMode == .scaleAspectFill {
            extras.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Share Artwork"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                    self?.shareArtworkImage(artwork)
                },
            ]))
        }
        let menu = TrackContextMenu.build(
            for: track,
            in: self,
            push: { [weak self] viewController in self?.dismissAndPush(viewController) },
            context: TrackContextMenu.Context(includeQueueActions: false, hideLyrics: true, extraSections: extras)
        )
        let notes = UIAction(title: BehindTheSongCopy.sectionTitle, image: UIImage(systemName: "text.below.photo")) { [weak self] _ in
            self?.showBehindTheSong()
        }
        notes.accessibilityIdentifier = "nowplaying.menu.behindTheSong"
        let background = UIAction(title: PlayerBackdropCopy.menuTitle, image: UIImage(systemName: "photo.artframe")) { [weak self] _ in
            self?.presentBackdropPicker()
        }
        background.accessibilityIdentifier = "nowplaying.menu.background"
        return menu.replacingChildren([UIMenu(options: .displayInline, children: [notes, background])] + menu.children)
    }

    /// Shows the notes in the middle of the player, from the menu or a debug route.
    func showBehindTheSong() {
        setCenterState(.notes)
    }
}
