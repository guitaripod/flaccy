import UIKit

/// The compact header changes the song under a sideways swipe, the way the cover does in the middle of the player.
extension NowPlayingViewController {

    private static let headerCommitShare: CGFloat = 0.26
    private static let headerFlick: CGFloat = 500

    func setupHeaderSwipe() {
        headerPan.addTarget(self, action: #selector(handleHeaderPan(_:)))
        headerPan.delegate = self
        headerPan.maximumNumberOfTouches = 1
        compactHeader.addGestureRecognizer(headerPan)
    }

    @objc func handleHeaderPan(_ pan: UIPanGestureRecognizer) {
        let travel = pan.translation(in: view).x
        let width = max(compactHeader.bounds.width, 1)
        let direction: CGFloat = travel < 0 ? -1 : 1
        let blocked = isTrackChangeBlocked(direction: direction)
        switch pan.state {
        case .began:
            thresholdTickGenerator.prepare()
            headerPastCommit = false
        case .changed:
            let shown = blocked ? direction * CGFloat(BehindTheSongSwipe.stretch(Double(abs(travel)), limit: 40)) : travel
            compactRow.transform = CGAffineTransform(translationX: shown, y: 0)
            compactRow.alpha = blocked ? 1 : 1 - min(abs(shown) / width, 0.6)
            tickHeader(past: !blocked && abs(travel) > width * Self.headerCommitShare)
        case .ended:
            let speed = pan.velocity(in: view).x * direction
            let commits = !blocked && speed > -Self.headerFlick
                && (abs(travel) > width * Self.headerCommitShare || speed > Self.headerFlick)
            commits ? carryHeader(direction: direction, width: width) : returnHeader()
        case .cancelled, .failed:
            returnHeader()
        default:
            break
        }
    }

    private func tickHeader(past: Bool) {
        guard past != headerPastCommit else { return }
        headerPastCommit = past
        thresholdTickGenerator.impactOccurred(intensity: past ? 1 : 0.6)
    }

    /// Sends the song on its way out with the finger and brings the next one in from the other side.
    private func carryHeader(direction: CGFloat, width: CGFloat) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard !UIAccessibility.isReduceMotionEnabled else {
            fireTrackChange(direction: direction)
            returnHeader()
            return
        }
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.compactRow.transform = CGAffineTransform(translationX: direction * width * 0.7, y: 0)
            self.compactRow.alpha = 0
        } completion: { [weak self] _ in
            guard let self else { return }
            fireTrackChange(direction: direction)
            compactRow.transform = CGAffineTransform(translationX: -direction * width * 0.4, y: 0)
            returnHeader()
        }
    }

    private func returnHeader() {
        UIView.animate(
            springDuration: 0.4, bounce: 0.12, initialSpringVelocity: 0, delay: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.compactRow.transform = .identity
            self.compactRow.alpha = 1
        }
    }
}
