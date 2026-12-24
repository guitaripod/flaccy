import FlaccyCore
import MidgarCore
import UIKit

extension HomeViewController {

    private var player: AudioPlaying { AudioPlayer.shared }

    func handle(hero action: HomeHeroAction) {
        let feed = model.feed
        switch action {
        case .resume: resume()
        case .shuffleResume: shuffleResume()
        case .goToContext: openLeadCard()
        case .playFromBeginning: playFromBeginning()
        case .playMix: feed.upNext.map { play(mix: $0.mix, shuffled: false) }
        case .playMixNext: feed.upNext.map { playNext(mix: $0.mix) }
        case .shuffleMix: feed.upNext.map { play(mix: $0.mix, shuffled: true) }
        case .shuffleLibrary: shuffleLibrary()
        case .libraryRadio: player.playLibraryRadio()
        }
    }

    func handle(promo action: HomePromoAction) {
        let library = self.library
        switch action {
        case .addMusic: library.performWhenVisible { library.importTapped() }
        case .wifiTransfer: library.performWhenVisible { library.presentWiFiTransfer() }
        case .playSample: library.performWhenVisible { library.sampleMusicTapped() }
        case .computerGuide: library.performWhenVisible { library.presentComputerTransferGuide() }
        case .seePlans, .getLifetime: PurchaseManager.shared.requestPaywall()
        case .restorePurchases: restorePurchases()
        case .playMyMusic: shuffleLibrary()
        }
    }

    /// Asks the App Store for what this Apple Account already owns, and says
    /// how it went in the paywall's own words.
    private func restorePurchases() {
        guard !isRestoring else { return }
        isRestoring = true
        Task { [weak self] in
            let outcome = await PurchaseManager.shared.restore()
            guard let self else { return }
            self.isRestoring = false
            self.report(restore: outcome)
        }
    }

    private func report(restore outcome: PurchaseManager.RestoreOutcome) {
        switch outcome {
        case .restored:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let thanks = PurchaseManager.shared.state == .purchased(.lifetime)
                ? String(localized: "You own Flaccy. Thank you.")
                : String(localized: "Purchase restored")
            ToastView.show(thanks, in: view, style: .success)
        case .nothingToRestore:
            presentInfoAlert(
                title: String(localized: "Nothing to Restore"),
                message: String(localized: "No previous purchase was found for this Apple Account.")
            )
        case .cancelled:
            break
        case .failed:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            presentInfoAlert(
                title: String(localized: "Restore Failed"),
                message: String(localized: "Couldn't reach the App Store. Check your connection and try again.")
            )
        }
    }

    private func presentInfoAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    private func resume() {
        guard !player.queue.isEmpty else {
            if let resume = model.feed.resume { playContext(resume.context, shuffled: false) }
            return
        }
        if !player.isPlaying { player.togglePlayPause() }
    }

    private func shuffleResume() {
        guard let resume = model.feed.resume else { return }
        if resume.context.kind == .queue || resume.context.kind == .radio {
            guard !player.queue.isEmpty else { return }
            player.play(player.queue.shuffled(), startingAt: 0, context: resume.context)
            return
        }
        playContext(resume.context, shuffled: true)
    }

    private func playFromBeginning() {
        guard !player.queue.isEmpty else { return }
        player.play(player.queue, startingAt: 0, context: player.playbackContext)
    }

    private func shuffleLibrary() {
        let tracks = CleanLibrarySetting.uniquePool(Library.shared.allTracks).shuffled()
        guard !tracks.isEmpty else { return }
        player.play(tracks, startingAt: 0)
    }

    /// The bar's own shuffle: the same library shuffle the hero offers, with
    /// the tap's feedback, so the foot of the bar means one thing wherever it
    /// is pressed.
    func shuffleLibraryFromHere() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        shuffleLibrary()
    }

    func play(mix: SuggestedPlaylist, shuffled: Bool) {
        guard !mix.tracks.isEmpty else { return }
        let context = PlaybackContext(kind: .mix, id: mix.id, title: mix.title, subtitle: mix.subtitle)
        player.play(shuffled ? mix.tracks.shuffled() : mix.tracks, startingAt: 0, context: context)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func playNext(mix: SuggestedPlaylist) {
        guard !mix.tracks.isEmpty else { return }
        for track in mix.tracks.reversed() { player.insertNext(track) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        ToastView.show(HomeCopy.playingNext, in: view, style: .success)
    }

    /// Starts the album, playlist, mix or radio a Jump Back In entry names.
    func playContext(_ context: PlaybackContext, shuffled: Bool) {
        switch context.kind {
        case .radio:
            player.startRadio(context: context.id)
        case .mix:
            if context.id == "crate-dig" {
                player.playCrateDig()
            } else if let mix = model.feed.mixes.first(where: { $0.id == context.id }) {
                play(mix: mix, shuffled: shuffled)
            }
        case .album:
            guard let album = model.feed.jumpBackIn.first(where: { $0.context == context })?.coverAlbums.first
                ?? model.feed.resume?.album else { return }
            start(album.tracks, context: context, shuffled: shuffled)
        case .playlist:
            guard let id = Int64(context.id) else { return }
            let tracks = HomeFeedBuilder.playlistTracks(id: id, library: Library.shared.allTracks, database: .shared)
            start(tracks, context: context, shuffled: shuffled)
        case .queue:
            break
        }
    }

    private func start(_ tracks: [Track], context: PlaybackContext, shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        player.play(shuffled ? tracks.shuffled() : tracks, startingAt: 0, context: context)
    }

    /// Opens the album or playlist a context names, out of the cover `item` shows when it was opened from one.
    func openContext(_ context: PlaybackContext?, album: Album?, from item: HomeItem? = nil) {
        guard let context else { return }
        switch context.kind {
        case .album:
            guard let album else { return }
            navigationController?.push(AlbumDetailViewController(album: album)) { [weak self] in self?.cover(of: item) }
        case .playlist:
            guard let id = Int64(context.id) else { return }
            let page = PlaylistDetailViewController(playlistId: id, playlistName: context.title)
            page.open(on: coversOnShow(for: context))
            navigationController?.push(page) { [weak self] in self?.cover(of: item) }
        default:
            break
        }
    }

    /// What the lead card opens when it is tapped beside its buttons: the album or playlist the song in hand comes from,
    /// or the player when it comes from neither. A mix plays, as the mixes below do, and a first day opens the albums.
    private func openLeadCard() {
        let feed = model.feed
        switch feed.hero {
        case .resume:
            guard let resume = feed.resume else { return }
            switch resume.context.kind {
            case .album where resume.album != nil, .playlist: openContext(resume.context, album: resume.album, from: .hero)
            default: tabController?.onMiniPlayerTap?()
            }
        case .upNext: handle(hero: .playMix)
        case .dayOne: tabController?.showLibrary(.albums)
        case .empty: break
        }
    }

    /// The covers Jump Back In already has in memory for a playlist.
    private func coversOnShow(for context: PlaybackContext) -> [UIImage] {
        let albums = model.feed.jumpBackIn.first { $0.context == context }?.coverAlbums ?? []
        return albums.compactMap { AlbumArtworkCache.shared.thumbnail(forAlbum: $0.title, artist: $0.artist) }
    }

    private func cover(of item: HomeItem?) -> UIView? {
        collectionView.zoomCover(at: item.flatMap { dataSource.indexPath(for: $0) })
    }

    func select(_ item: HomeItem) {
        let feed = model.feed
        switch item {
        case .hero:
            openLeadCard()
        case .jump(let context):
            let entry = feed.jumpBackIn.first { $0.context == context }
            switch context.kind {
            case .album, .playlist: openContext(context, album: entry?.coverAlbums.first, from: item)
            default: playContext(context, shuffled: false)
            }
        case .mix(let id):
            if let mix = feed.mixes.first(where: { $0.id == id }) { play(mix: mix, shuffled: false) }
        case .libraryRadio:
            player.playLibraryRadio()
        case .recent(let id):
            if let album = feed.recentlyAdded.first(where: { $0.id == id }) {
                navigationController?.push(AlbumDetailViewController(album: album)) { [weak self] in self?.cover(of: item) }
            }
        case .memory:
            guard let memory = feed.onThisDay else { return }
            let context = HomeFeedBuilder.albumContext(memory.album)
            start(memory.album.tracks, context: context, shuffled: false)
        case .week:
            tabController?.show(.recap)
        case .todaysAlbum:
            openTodaysAlbum()
        default:
            break
        }
    }

    func contextMenu(for item: HomeItem) -> UIMenu? {
        let feed = model.feed
        switch item {
        case .jump(let context):
            return UIMenu(children: [
                UIAction(title: HomeCopy.play, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    self?.playContext(context, shuffled: false)
                },
                UIAction(title: HomeCopy.shuffle, image: UIImage(systemName: "shuffle")) { [weak self] _ in
                    self?.playContext(context, shuffled: true)
                },
                UIAction(
                    title: HomeCopy.removeFromJumpBackIn, image: UIImage(systemName: "minus.circle"),
                    attributes: .destructive
                ) { _ in
                    RecentContextStore.shared.remove(key: context.key)
                },
            ])
        case .mix(let id):
            guard let mix = feed.mixes.first(where: { $0.id == id }) else { return nil }
            return UIMenu(children: [
                UIAction(title: HomeCopy.play, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    self?.play(mix: mix, shuffled: false)
                },
                UIAction(title: HomeCopy.shuffle, image: UIImage(systemName: "shuffle")) { [weak self] _ in
                    self?.play(mix: mix, shuffled: true)
                },
            ])
        case .recent(let id):
            guard let album = feed.recentlyAdded.first(where: { $0.id == id }) else { return nil }
            let context = HomeFeedBuilder.albumContext(album)
            return UIMenu(children: [
                UIAction(title: HomeCopy.play, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    self?.start(album.tracks, context: context, shuffled: false)
                },
                UIAction(title: HomeCopy.shuffle, image: UIImage(systemName: "shuffle")) { [weak self] _ in
                    self?.start(album.tracks, context: context, shuffled: true)
                },
            ])
        default:
            return nil
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .hero, .jump, .mix, .libraryRadio, .recent, .memory, .week, .todaysAlbum: true
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        select(item)
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let item = dataSource.itemIdentifier(for: indexPath),
              let menu = contextMenu(for: item) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }
}
