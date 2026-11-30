import UIKit

/// What a screen keeps under the thumb while the bars run down a side edge: its
/// own two ways to start music, at the width a person holds the phone. A bar
/// shapes an album page, a playlist and an artist page the same way on purpose,
/// so the same two places under the thumb mean the same two things.
extension AlbumDetailViewController {

    func makeBarFoot() -> BarFoot {
        let play = BarFoot.item(String(localized: "Play"), "play.fill", rank: .keep) { [weak self] in
            self?.playTapped()
        }
        let shuffle = BarFoot.item(String(localized: "Shuffle"), "shuffle", rank: .first) { [weak self] in
            self?.shuffleTapped()
        }
        let foot = BarFoot([shuffle, play])
        foot.watch(self) { [weak self] in self?.view.setNeedsLayout() }
        return foot
    }

    func applyBarFoot() {
        if barFoot == nil { barFoot = makeBarFoot() }
        barFoot?.read(showsVerticalBar)
        barFoot?.apply(to: navigationController, on: self)
    }
}

extension PlaylistDetailViewController {

    func makeBarFoot() -> BarFoot {
        let play = BarFoot.item(String(localized: "Play"), "play.fill", rank: .keep) { [weak self] in
            self?.playTapped(shuffled: false)
        }
        let shuffle = BarFoot.item(String(localized: "Shuffle"), "shuffle", rank: .first) { [weak self] in
            self?.playTapped(shuffled: true)
        }
        let foot = BarFoot([shuffle, play])
        foot.watch(self) { [weak self] in self?.view.setNeedsLayout() }
        return foot
    }

    func applyBarFoot() {
        if barFoot == nil { barFoot = makeBarFoot() }
        barFoot?.read(showsVerticalBar)
        barFoot?.apply(to: navigationController, on: self)
    }
}

extension ArtistDetailViewController {

    func makeBarFoot() -> BarFoot {
        let play = BarFoot.item(String(localized: "Play"), "play.fill", rank: .keep) { [weak self] in
            self?.playAll(shuffled: false)
        }
        let shuffle = BarFoot.item(String(localized: "Shuffle"), "shuffle", rank: .first) { [weak self] in
            self?.playAll(shuffled: true)
        }
        let foot = BarFoot([shuffle, play])
        foot.watch(self) { [weak self] in self?.view.setNeedsLayout() }
        return foot
    }

    func applyBarFoot() {
        if barFoot == nil { barFoot = makeBarFoot() }
        barFoot?.read(showsVerticalBar)
        barFoot?.apply(to: navigationController, on: self)
    }
}

extension ChartsViewController {

    /// The Recap's one press under the thumb: this period's most played songs,
    /// which the page otherwise offers only beside its Top Songs heading. Share
    /// and Year in Music stay at the top of the bar, where they already are.
    func makeBarFoot() -> BarFoot {
        let play = BarFoot.item(String(localized: "Play"), "play.fill", rank: .keep) { [weak self] in
            self?.playTopSongsFromBar()
        }
        let foot = BarFoot([play])
        foot.watch(self) { [weak self] in self?.view.setNeedsLayout() }
        return foot
    }

    func applyBarFoot() {
        if barFoot == nil { barFoot = makeBarFoot() }
        barFoot?.read(showsVerticalBar)
        barFoot?.apply(to: navigationController, on: self)
    }

    /// Plays this period's most played songs, the one thing the Recap can start
    /// without a trip to a section's own Play button.
    func playTopSongsFromBar() {
        playList(.tracks, shuffled: false)
    }
}
