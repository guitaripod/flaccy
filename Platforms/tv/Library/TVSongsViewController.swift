import FlaccyCore
import FlaccyEngine
import UIKit

/// Every song, by title.
final class TVSongsViewController: TVLibraryPage {

    private nonisolated struct Listed: Sendable {
        var tracks: [Track] = []
        var letters = TVLetters()
    }

    private var data: TVLetteredData<Int>?
    private var listed = Listed()
    private var working: Task<Void, Never>?
    private lazy var shuffleButton = TVButton(HomeCopy.shuffle, symbol: "shuffle") { TVPlay.shuffleLibrary() }
    private lazy var radioButton = TVButton(HomeCopy.libraryRadio, symbol: "dot.radiowaves.left.and.right") { TVPlay.libraryRadio() }

    override var sources: [Notification.Name] {
        [AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, LovedTracksService.didChange, RemoteAvailability.didChange]
    }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { _, _ in
            let section = TVLayout.rows(height: TVMetrics.trackRowHeight, spacing: 6)
            section.boundarySupplementaryItems = [TVLayout.header(height: TVToolbarView.height)]
            return section
        }
    }

    override func viewDidLoad() {
        collection.register(TVTrackCell.self, forCellWithReuseIdentifier: TVTrackCell.reuseID)
        collection.register(TVToolbarView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVToolbarView.reuseID)
        let data = TVLetteredData<Int>(collectionView: collection) { [weak self] view, index, place in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVTrackCell.reuseID, for: index)
            if let content = self?.content(at: place) { (cell as? TVTrackCell)?.show(content) }
            return cell
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let bar = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVToolbarView.reuseID, for: index)
            if let self { (bar as? TVToolbarView)?.show(HomeCopy.songCount(self.listed.tracks.count), buttons: [self.shuffleButton, self.radioButton]) }
            return bar
        }
        self.data = data
        super.viewDidLoad()
    }

    private func content(at place: Int) -> TVTrackCell.Content? {
        guard listed.tracks.indices.contains(place) else { return nil }
        let track = listed.tracks[place]
        return .init(
            track, cover: .album(.init(title: track.albumTitle, artist: track.credit)),
            subtitle: [track.artist, track.albumTitle].filter { !$0.isEmpty }.joinedByDots()
        )
    }

    override func refresh() {
        let tracks = Library.shared.allTracks
        working?.cancel()
        working = Task { [weak self] in
            let listed = await Self.listed(tracks)
            guard !Task.isCancelled else { return }
            self?.show(listed)
        }
    }

    @concurrent
    private static func listed(_ tracks: [Track]) async -> Listed {
        let sorted = LibraryCollation.current.sorted(tracks) { [$0.title, $0.artist] }
        return Listed(tracks: sorted, letters: TVLetters(sorted.map(\.title)))
    }

    private func show(_ listed: Listed) {
        let isSame = listed.tracks.map(\.fileURL) == self.listed.tracks.map(\.fileURL)
        self.listed = listed
        guard let data else { return }
        data.letters = listed.letters
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        if isSame, data.snapshot().numberOfItems > 0 {
            snapshot = data.snapshot()
            snapshot.reconfigureItems(collection.indexPathsForVisibleItems.map(\.item))
            data.apply(snapshot, animatingDifferences: false)
            return
        }
        snapshot.appendSections([0])
        snapshot.appendItems(Array(listed.tracks.indices))
        data.applySnapshotUsingReloadData(snapshot)
    }

    override func cover(at index: IndexPath) -> TVCover? { content(at: index.item)?.cover }

    override func open(at index: IndexPath) {
        TVPlay.start(listed.tracks, at: index.item, context: nil)
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        guard listed.tracks.indices.contains(index.item) else { return nil }
        return TVTrackMenu.menu(for: listed.tracks[index.item])
    }
}
