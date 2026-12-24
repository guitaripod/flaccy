import Combine
import MidgarCore
import FlaccyCore
import UIKit
import UniformTypeIdentifiers

extension LibraryViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        impactLight.impactOccurred()

        switch item {
        case .album(let album), .recentAlbum(let album):
            let detail = AlbumDetailViewController(album: album)
            navigationController?.push(detail, from: { [weak self] in self?.cover(of: item) })
        case .song(let track):
            let queue = viewModel.visibleSongs
            AudioPlayer.shared.play(queue, startingAt: queue.firstIndex(of: track) ?? 0)
        case .artist(let artist):
            navigationController?.pushViewController(ArtistDetailViewController(artist: artist.name), animated: true)
        case .genre(let genre):
            let page = GenreDetailViewController(genreKey: genre.key, name: genre.name)
            navigationController?.pushViewController(page, animated: true)
        case .playlist(let playlist):
            let vc = PlaylistDetailViewController(playlistId: playlist.id, playlistName: playlist.name)
            vc.open(on: [(collectionView.cellForItem(at: indexPath) as? PlaylistListCell)?.thumbnail.cover].compactMap { $0 })
            navigationController?.push(vc, from: { [weak self] in self?.cover(of: item) })
        case .smartPlaylist(let playlist):
            let page = SmartPlaylistViewController(playlistID: playlist.id, name: playlist.name)
            navigationController?.pushViewController(page, animated: true)
        case .suggestedPlaylist(let suggestion):
            guard !suggestion.tracks.isEmpty else { return }
            AudioPlayer.shared.play(suggestion.tracks, startingAt: 0)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            ToastView.show(String(localized: "Playing \(suggestion.title)"), in: view, style: .success)
        case .charts:
            let vc = ChartsViewController()
            navigationController?.pushViewController(vc, animated: true)
        case .wantlist:
            let vc = WantlistViewController()
            navigationController?.pushViewController(vc, animated: true)
        }
    }

    private func cover(of item: LibraryItem) -> UIView? {
        collectionView.zoomCover(at: dataSource.indexPath(for: item))
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let item = dataSource.itemIdentifier(for: indexPath) else { return nil }

        switch item {
        case .album(let album), .recentAlbum(let album):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return AlbumContextMenu.build(for: album, in: self)
            }
        case .song(let track):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.buildSongContextMenu(for: track)
            }
        case .suggestedPlaylist(let suggestion):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.buildSuggestedPlaylistMenu(for: suggestion)
            }
        case .playlist(let playlist):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.buildPlaylistContextMenu(for: playlist)
            }
        case .smartPlaylist(let playlist):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return SmartPlaylistCommands.menu(id: playlist.id, name: playlist.name, from: self)
            }
        case .genre(let genre):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                let albums = LibraryGenres.genre(key: genre.key, in: self.viewModel.library.albums)?.albums ?? []
                return GenreContextMenu.build(name: genre.name, tracks: LibraryGenres.tracks(of: albums), in: self)
            }
        default:
            return nil
        }
    }
}

extension LibraryViewController {

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        header.listDidScroll()
    }

    /// The carousel stands between the bars, so it is laid out again when one of them grows or goes.
    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, viewModel.currentSegment == .albums, viewModel.currentLayoutMode == .carousel else { return }
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === collectionView, !decelerate else { return }
        header.listDidRest()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        header.listDidRest()
    }
}

extension LibraryViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController is LibraryDebutSheetController else { return }
        noteDebutSheetSwipedAway()
    }
}

extension LibraryViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            switch dataSource.itemIdentifier(for: indexPath) {
            case .album(let album), .recentAlbum(let album):
                AlbumArtworkCache.shared.preloadThumbnail(forAlbum: album.title, artist: album.artist)
            case .song(let track):
                AlbumArtworkCache.shared.preloadThumbnail(forAlbum: track.albumTitle, artist: track.artist)
            case .artist(let artist):
                if let album = viewModel.firstAlbum(forArtist: artist.name) {
                    AlbumArtworkCache.shared.preloadThumbnail(forAlbum: album.title, artist: album.artist)
                }
            case .genre(let genre):
                for cover in genre.covers {
                    AlbumArtworkCache.shared.preloadThumbnail(forAlbum: cover.title, artist: cover.artist)
                }
            default:
                break
            }
        }
    }
}

extension LibraryViewController: UISearchResultsUpdating {

    func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        viewModel.search(query: query)
    }
}

extension LibraryViewController: UIDocumentPickerDelegate {

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        importFiles(at: urls)
    }

    /// Closing the picker with nothing chosen and no music of their own means the person did not find their music in
    /// Files, so the ways it does get in are offered once a launch.
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard controller !== playlistPicker else { return }
        FunnelSignals.shared.notePickerCancelled()
        guard !libraryHoldsOwnMusic, !ImportHelpViewController.offeredAfterCancel else { return }
        ImportHelpViewController.noteOfferedAfterCancel()
        presentImportHelp(explaining: nil)
    }

    /// Imports files picked in Files or dropped on the window, reporting
    /// progress and the outcome in `host` (the Library when nil) and running
    /// `finished` with that outcome once the import has let go of the files.
    func importFiles(
        at urls: [URL], reportingIn host: UIView? = nil, finished: (@MainActor (LibraryImportOutcome) -> Void)? = nil
    ) {
        let (playlists, music) = PlaylistImporter.split(urls)
        guard !music.isEmpty else {
            importPlaylists(at: playlists, reportingIn: host ?? view) { finished?(.empty) }
            return
        }
        guard !playlists.isEmpty else {
            Task { _ = await importMusic(at: music, reportingIn: host ?? view) { finished?($0) } }
            return
        }
        importFiles(music, and: playlists, reportingIn: host ?? tabBarController?.view ?? view) { finished?($0) }
    }

    /// Imports playlists together with music. They are read beside it and saved after it, so they find what they came with.
    /// `host` is a view that outlasts the page a playlist opens, which would cover what is said about the music.
    private func importFiles(
        _ music: [URL], and playlists: [URL], reportingIn host: UIView, finished: @escaping (LibraryImportOutcome) -> Void
    ) {
        let reading = Task { await PlaylistImporter.read(playlists) }
        Task {
            let isStranded = await importMusic(at: music, reportingIn: host) { outcome in
                _ = await reading.value
                finished(outcome)
            }
            let report = await PlaylistImporter.save(await reading.value)
            await Self.untilActive()
            guard !isStranded || !report.saved.isEmpty else { return }
            show(report)
        }
    }

    /// Answers whether none of the music came in, which is what the person then has to deal with first.
    private func importMusic(
        at urls: [URL], reportingIn host: UIView, finished: (LibraryImportOutcome) async -> Void
    ) async -> Bool {
        let toast = ToastView.showLive(ImportOutcomeCopy.scanning, in: host)
        let presenter: UIViewController = view.window != nil ? self : (host.window?.rootViewController ?? self)
        let outcome = await viewModel.importFiles(
            from: urls,
            progress: { toast.update(ImportOutcomeCopy.progress($0)) },
            decideReplacements: { prompt in await ImportReplacementAlert.ask(prompt, from: presenter) }
        )
        await finished(outcome)
        await Self.untilActive()
        let report = ImportOutcomeCopy.report(outcome)
        presentImportReport(report, closing: toast, in: host)
        return report.isDeadEnd
    }

    /// Says how the import ended. A pick that added nothing gets the reason and the ways music does get in: the whole
    /// help when the library has no music of its own yet, otherwise a toast that opens it.
    private func presentImportReport(_ report: ImportOutcomeCopy.Report, closing toast: ToastView.Live, in host: UIView) {
        UINotificationFeedbackGenerator().notificationOccurred(report.isFailure ? .error : (report.isNoOp ? .warning : .success))
        guard report.isDeadEnd else {
            toast.finish(report.message, style: report.isFailure ? .error : (report.isNoOp ? .info : .success))
            return
        }
        guard libraryHoldsOwnMusic else {
            toast.dismiss()
            presentImportHelp(explaining: report)
            return
        }
        toast.dismiss()
        ToastView.showAction(
            report.message, actionTitle: String(localized: "Help"), in: host, style: report.isFailure ? .error : .info
        ) { [weak self] in
            self?.presentImportHelp(explaining: report)
        }
    }

    /// An import can finish while the app is in the background, carried by its continued processing task; its result
    /// waits until the person is back to read it.
    static func untilActive() async {
        guard UIApplication.shared.applicationState != .active else { return }
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
            return
        }
    }

    var libraryHoldsOwnMusic: Bool {
        let sampleNames = SampleMusicService.sampleFileNames
        return Library.shared.allTracks.contains { !SampleMusicService.isSample($0.fileURL, among: sampleNames) }
    }

    /// Opens the help over the Library, bringing the Library forward first when an iPad drop finished elsewhere, so
    /// every way in it offers starts from where music lands.
    func presentImportHelp(explaining report: ImportOutcomeCopy.Report?) {
        performWhenVisible { [weak self] in self?.showImportHelpSheet(explaining: report) }
    }

    /// Presents over whatever already sits on the Library.
    private func showImportHelpSheet(explaining report: ImportOutcomeCopy.Report?) {
        withTopScreen { [weak self] screen in
            let offersSample = !SampleMusicService.shared.isDownloading && !Library.shared.allTracks.contains {
                SampleMusicService.isSample($0.fileURL)
            }
            let help = ImportHelpViewController.sheet(report: report, offersSample: offersSample) { self?.carryOut($0) }
            screen.present(help, animated: true)
        }
    }

    /// The help may have opened over another sheet the Library had up; that sheet goes first, so the way in the person
    /// chose is presented from the Library itself.
    private func carryOut(_ action: ImportHelpViewController.Action) {
        guard presentedViewController == nil else {
            dismiss(animated: true) { [weak self] in self?.carryOut(action) }
            return
        }
        switch action {
        case .chooseFiles: importTapped()
        case .wifiTransfer: presentWiFiTransfer()
        case .flaccyServer: presentServerGuide()
        case .musicServer: AddServerViewController.present(from: self, servers: RemoteServersViewModel())
        case .sample: sampleMusicTapped()
        }
    }
}
