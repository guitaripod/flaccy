#if FLACCY_MUSIC_VIDEO
import FlaccyEngine
import UIKit

/// The player with a video behind it. The picture takes the whole screen, and the song with its controls moves to the foot: a
/// small cover beside its name, the line of time across the screen and every button in one row, or in the leading half while a
/// panel is open. Left alone, nothing but the picture stays, and a new song shows its name for a moment.
extension TVPlayerViewController {

    /// What the video layout holds on to.
    final class Film {
        let view: TVVideoView
        var layout: [NSLayoutConstraint] = []
        var width: NSLayoutConstraint?
        var isLaidOut = false
        var naming: Task<Void, Never>?

        init(hasTabs: Bool) {
            view = TVVideoView(hasTabs: hasTabs)
        }
    }

    private static let filmCover: CGFloat = 168
    private static let names: Duration = .seconds(6)
    private static var filmWidth: CGFloat { TVMetrics.room }

    var isFilm: Bool { film.isLaidOut }

    func buildFilm() {
        let film = film
        view.insertSubview(film.view, belowSubview: column)
        film.view.pin(to: view)
        let width = column.widthAnchor.constraint(equalToConstant: Self.filmWidth)
        film.width = width
        film.layout = [
            width,
            column.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: TVMetrics.side),
            column.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -40),
            cover.topAnchor.constraint(equalTo: column.topAnchor),
            cover.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            cover.widthAnchor.constraint(equalToConstant: Self.filmCover),
            cover.bottomAnchor.constraint(equalTo: scrubber.topAnchor, constant: -30),
            words.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 32),
            words.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            words.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            controls.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: column.trailingAnchor),
        ]
    }

    func showFilm() {
        let video = TVMusicVideo.shared
        video.onStage = { [weak self] in self?.stageChanged() }
        video.attach(to: film.view)
        stageChanged()
    }

    func leaveFilm() {
        film.naming?.cancel()
        TVMusicVideo.shared.detach(film.view)
        if isFilm { lay(film: false) }
    }

    private func stageChanged() {
        controls.refresh()
        let isOnStage = TVMusicVideo.shared.isOnStage
        guard isOnStage != isFilm else { return }
        film.naming?.cancel()
        let rests = isResting
        if rests { setResting(false, duration: 0) }
        let change = {
            self.lay(film: isOnStage)
            self.view.layoutIfNeeded()
            if rests { self.setResting(true, duration: 0.9) }
        }
        guard view.window != nil else { return change() }
        UIView.transition(with: words, duration: 0.6, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.align() }
        UIView.animate(withDuration: 0.9, delay: 0, usingSpringWithDamping: 0.95, initialSpringVelocity: 0, options: .allowUserInteraction, animations: change)
        keepAwake()
    }

    private func lay(film isFilm: Bool) {
        film.isLaidOut = isFilm
        NSLayoutConstraint.deactivate(isFilm ? centred : film.layout)
        NSLayoutConstraint.activate(isFilm ? film.layout : centred)
        align()
        settleFilm()
        film.view.alpha = isFilm ? 1 : 0
        cover.alpha = 1
        words.alpha = 1
        for part in [scrubber, controls] as [UIView] { part.mask = nil }
    }

    private func align() {
        for label in [device, titleLabel, artistLabel, quality] { label.textAlignment = isFilm ? .natural : .center }
    }

    /// Gives the foot of the screen to the controls, or its leading half when a panel has the rest.
    func settleFilm() {
        film.width?.constant = panel == nil ? Self.filmWidth : Self.narrow
        controls.isInOneRow = isFilm && panel == nil
        film.view.shade(foot: !isResting, side: panel != nil)
    }

    /// Nothing but the picture, and the lyrics when they are open.
    func restFilm(_ rests: Bool, duration: TimeInterval) {
        film.naming?.cancel()
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
            self.showName(!rests)
            self.sink(rests)
            for part in [self.scrubber, self.controls] as [UIView] { part.mask?.alpha = rests ? 0 : 1 }
            if self.isPlace { self.tabBarController?.tabBar.alpha = rests ? 0 : 1 }
        } completion: { [weak self] _ in
            guard let self, !self.isResting else { return }
            for part in [self.scrubber, self.controls] as [UIView] { part.mask = nil }
        }
    }

    /// Without the controls under it the song's name stands at the foot of the screen.
    private func sink(_ sinks: Bool) {
        let move = CGAffineTransform(translationX: 0, y: sinks ? column.bounds.height - cover.bounds.height : 0)
        cover.transform = move
        words.transform = move
    }

    private func showName(_ shows: Bool) {
        cover.alpha = shows ? 1 : 0
        words.alpha = shows ? 1 : 0
        film.view.shade(foot: shows, side: panel != nil)
    }

    /// Says what has begun while the player rests, and goes again.
    func nameSong() {
        guard isFilm, isResting else { return }
        film.naming?.cancel()
        UIView.animate(withDuration: 0.5, delay: 0, options: .allowUserInteraction) { self.showName(true) }
        film.naming = Task { [weak self] in
            try? await Task.sleep(for: Self.names)
            guard let self, !Task.isCancelled, self.isResting, self.isFilm else { return }
            UIView.animate(withDuration: 1.2, delay: 0, options: .allowUserInteraction) { self.showName(false) }
        }
    }
}

extension TVTrackMenu {

    /// Turns the videos behind the player on and off; empty for a server that has none.
    static func videoSwitch() -> [UIMenuElement] {
        let video = TVMusicVideo.shared
        guard video.isOffered else { return [] }
        return [UIAction(title: String(localized: "Music Video"), image: UIImage(systemName: "film"), state: video.isOn ? .on : .off) { _ in
            video.isOn.toggle()
        }]
    }
}
#endif
