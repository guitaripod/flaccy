import UIKit

/// What the Library keeps under the thumb while the bars run down a side edge:
/// the room a thumb opens most and the one thing it does on a library with
/// nothing open, a shuffle of everything in it. Two items, because the bar of
/// an outer display held sideways holds the tab bar and two more and nothing
/// else. Every item stands on its own; none opens a menu, which would close
/// itself at the foot of a vertical bar.
extension LibraryViewController {

    func makeBarFoot() -> BarFoot {
        let songs = BarFoot.item(String(localized: "Songs"), "music.note.list") { [weak self] in
            self?.select(segmentFromBar: .songs)
        }
        let shuffle = BarFoot.item(String(localized: "Shuffle"), "shuffle", rank: .keep) { [weak self] in
            self?.shuffleFromBar()
        }
        let foot = BarFoot([songs, shuffle])
        foot.watch(self) { [weak self] in
            guard let self else { return }
            self.updateRightBarButton(for: self.viewModel.currentSegment)
            self.view.setNeedsLayout()
        }
        return foot
    }

    /// Opens one of the Library's rooms from the foot of the bar, with the same
    /// feedback the picker at the top gives.
    private func select(segmentFromBar segment: LibraryViewModel.Segment) {
        selectionFeedback.selectionChanged()
        select(segment: segment)
        collectionView.setContentOffset(.zero, animated: false)
    }

    /// Plays everything in the library in a different order every time, the one
    /// action the Library's root has that does not need a song picked first.
    private func shuffleFromBar() {
        let tracks = CleanLibrarySetting.uniquePool(Library.shared.allTracks).shuffled()
        guard !tracks.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AudioPlayer.shared.play(tracks, startingAt: 0)
    }
}
