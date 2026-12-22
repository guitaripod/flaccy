import Combine
import MidgarCore
import FlaccyCore
import UIKit
import UniformTypeIdentifiers

extension LibraryViewController {

    /// Adds the Debut only when no earlier launch ever indexed a library.
    ///
    /// The question is answered from `UserDefaults` rather than the database,
    /// because by the time a `SELECT` could answer it the first frame is already
    /// on screen — which is how a relaunch used to get a 1% ring it then had to
    /// crossfade away. A returning library never puts the view in the hierarchy
    /// at all, so there is nothing to flash.
    func installDebutViewIfNeeded() {
        guard !LibraryStartupProbe.hadIndexedLibrary else { return }
        MidgarLog.info("Debut installed: no earlier launch recorded an indexed library", category: .content)
        let debut = makeDebutView()
        pin(debut, to: debutHost)
        debutView = debut
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    /// Begins the Debut of a library whose songs came to an app already open,
    /// after a first look that found none, as a computer's do. It starts where
    /// any other goes once there is a library: behind its line.
    private func beginDebutBehindItsLineIfDue() {
        guard debutView == nil, viewModel.debutIsPending, viewModel.debutHasSomethingToShow else { return }
        MidgarLog.info("Debut begun behind its line: the music came to an open app", category: .content)
        debutView = makeDebutView()
    }

    private func makeDebutView() -> LibraryDebutView {
        let debut = LibraryDebutView()
        debut.translatesAutoresizingMaskIntoConstraints = false
        debut.accessibilityIdentifier = "library.debut"
        debut.onDismiss = { [weak self] in self?.finishDebut() }
        debut.onShowPaywall = { [weak debut] in
            guard let top = TrialRunwayPresenter.topmostViewController(in: debut?.window) else { return }
            PaywallViewController.presentSheet(from: top, placement: .onboarding)
        }
        return debut
    }

    /// Takes the root container's view as the Debut's host.
    ///
    /// The root builds the tab bar, and the tab bar loads the Library, before
    /// the root has a view to offer, so a Debut installed at launch first goes
    /// up in the Library's own view. It is moved here, before the first frame:
    /// left behind, every later `superview === debutHost` test missed it, and
    /// the Debut stood over a loaded library with nothing left to take it down.
    func adoptDebutHost(_ host: UIView) {
        let previous = debutHost
        adoptedDebutHost = host
        guard previous !== host, let debut = debutView, debut.superview === previous else { return }
        debut.removeFromSuperview()
        pin(debut, to: host)
        MidgarLog.info("Debut moved over the whole app", category: .content)
    }

    private func pin(_ debut: LibraryDebutView, to host: UIView) {
        host.addSubview(debut)
        NSLayoutConstraint.activate([
            debut.topAnchor.constraint(equalTo: host.topAnchor),
            debut.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            debut.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            debut.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }

    /// The Debut has left the screen, for now or for good, which frees whatever
    /// waited behind it: the runway banner and a paywall somebody asked for.
    func noteDebutLeftScreen() {
        applyRunwayBannerVisibility(animated: true)
        NotificationCenter.default.post(name: Self.debutDidLeaveScreen, object: self)
    }

    /// A sheet closed on the summary card has been read, and ends the Debut as
    /// the card's own button does. Before the card it only goes back behind its
    /// line.
    func noteDebutSheetSwipedAway() {
        guard debutSummary == nil else {
            finishDebut()
            return
        }
        noteDebutLeftScreen()
    }

    /// Takes the Debut off the screen the moment the library behind it is worth
    /// looking at, without throwing away what it still has to show. The view
    /// keeps living — the mosaic keeps filling, the countdown keeps counting —
    /// but from here it is only reached through its line, never left standing
    /// in the reader's way.
    func demoteDebutToSheet() {
        guard let debut = debutView, debutCoversApp else { return }
        MidgarLog.info("Debut stepped aside for the loaded library", category: .content)
        debut.removeFromSuperview()
        navigationController?.setNavigationBarHidden(false, animated: true)
        noteDebutLeftScreen()
    }

    /// Opens the Debut over whatever the reader is doing, on their say-so.
    func presentDebutSheet(over presenter: UIViewController) {
        guard let debut = debutView, presenter.presentedViewController == nil else { return }
        let sheet = LibraryDebutSheetController(debutView: debut)
        sheet.presentationController?.delegate = self
        debutSheet = sheet
        presenter.present(sheet, animated: true)
    }

    private func dismissDebutSheet(completion: @escaping () -> Void) {
        guard let presenter = debutSheet?.presentingViewController else {
            completion()
            return
        }
        presenter.dismiss(animated: true, completion: completion)
    }

    func updateDebut(with state: LibraryViewModel.LibraryLoadState) {
        beginDebutBehindItsLineIfDue()
        guard let debutView else { return }
        let act = viewModel.debutAct
        debutView.update(
            progress: state.progress, fraction: state.fraction, job: state.job, act: act,
            albumCount: viewModel.library.albums.count
        )
        feedDebutMosaic()
        guard renderedDebutAct != act else { return }
        renderedDebutAct = act
        enter(act)
    }

    /// Pours the artwork the built library holds into the mosaic — the backstop
    /// for anything Act I's live feed missed, and the only source once the scan
    /// found no new files to read. An album without a cover holds no place, and
    /// is asked again once one is found for it.
    func feedDebutMosaic() {
        for album in viewModel.mosaicAlbums() where fedMosaicKeys.count < LibraryViewModel.mosaicCoverBudget {
            guard !HoistedAlbumCover.isShown(album, among: fedMosaicKeys),
                  !AlbumArtworkCache.shared.isKnownCoverless(album.title) else { continue }
            let tileKey = HoistedAlbumCover.tileKey(for: album)
            fedMosaicKeys.insert(tileKey)
            loadMosaicCover(albumTitle: album.title, artist: album.artist, tileKey: tileKey)
        }
    }

    /// Fills the mosaic *during* Act I, from the covers the scan is hoisting out
    /// of the tags as it reads them. This is the act's whole show: the album
    /// model does not exist until the phase after it, so without this the grid
    /// stays a wall of gradients for the entire scan and then fills all at once.
    func absorbHoistedCovers(_ notification: Notification) {
        guard debutView != nil,
              let covers = notification.userInfo?[Library.CoverKey.covers] as? [HoistedAlbumCover]
        else { return }
        for cover in covers where fedMosaicKeys.count < LibraryViewModel.mosaicCoverBudget {
            guard fedMosaicKeys.insert(cover.tileKey).inserted else { continue }
            loadMosaicCover(albumTitle: cover.albumTitle, artist: cover.artist, tileKey: cover.tileKey)
        }
    }

    /// Decodes one cover off the main thread and places it under the key both the
    /// live feed and the post-build pass know the album by, so they cannot tile
    /// the same album twice.
    func loadMosaicCover(albumTitle: String, artist: String, tileKey: String) {
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: albumTitle, artist: artist) { [weak self] image in
            guard let self, let debutView else { return }
            guard let image else {
                fedMosaicKeys.remove(tileKey)
                return
            }
            debutView.insert(cover: image, forKey: tileKey)
        }
    }

    /// Moves the Debut into an act. No haptic fires here: the Debut's single
    /// haptic belongs to `LibraryDebutView.presentSummary(_:aiSkippedForEntitlement:)`, which plays it
    /// at the moment the card actually rises rather than one database pass
    /// earlier. Acts I and II are background work, and the HIG is explicit that
    /// background work does not get repeated feedback.
    func enter(_ act: LibraryDebutAct) {
        switch act {
        case .indexing, .finishing:
            break
        case .summary:
            concludeDebut()
        case .done:
            finishDebut()
        }
    }

    /// Ends the show with what it built. Whoever is watching gets the card; it
    /// never comes up by itself over a library already in use, so a Debut that
    /// has stepped aside records its figures for Settings and is gone.
    private func concludeDebut() {
        Task { [weak self] in
            guard let self else { return }
            let summary = await viewModel.debutSummary()
            debutSummary = summary
            guard debutOwnsScreen else {
                finishDebut()
                return
            }
            debutView?.presentSummary(summary, aiSkippedForEntitlement: viewModel.aiSkippedForEntitlement)
        }
    }

    /// Leaves the Debut. One with a summary leaves it for good, recording the
    /// figures so no later launch can offer the showpiece again; one whose build
    /// found no album fades from over the app and is begun again by the next.
    ///
    /// Nilling the property up front makes `updateDebut` a no-op while the view
    /// is on its way out.
    func finishDebut() {
        guard let debut = debutView else { return }
        let coversApp = debutCoversApp
        debutView = nil
        if let debutSummary { viewModel.completeDebut(with: debutSummary) }
        guard coversApp else {
            dismissDebutSheet { [weak self] in
                debut.removeFromSuperview()
                self?.retireDebutState()
            }
            return
        }
        navigationController?.setNavigationBarHidden(false, animated: false)
        debut.dissolve { [weak self] in
            debut.removeFromSuperview()
            self?.retireDebutState()
        }
    }

    /// Drops everything the Debut was holding — thirty-six decoded covers, the
    /// summary it read from, and the keys that stopped it tiling an album twice.
    func retireDebutState() {
        renderedDebutAct = nil
        debutSummary = nil
        fedMosaicKeys.removeAll()
        noteDebutLeftScreen()
    }

    func showDebut() {
        guard let debutView, debutView.isHidden || debutView.alpha < 1 else { return }
        debutView.isHidden = false
        debutView.alpha = 1
        debutHost.bringSubviewToFront(debutView)
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    /// The quiet surface: one line under the segments reporting work going on
    /// behind a library the person can already use. A live disk scan wins the
    /// line, because it is the thing that changes what is on screen; the job
    /// gets it the rest of the time.
    func showRemoteSync(_ progress: RemoteSyncProgress, animated: Bool) {
        if statusBannerHeight.constant == 0 { statusBanner.prepareForShow() }
        statusBanner.update(.server(progress))
        setStatusBanner(visible: true, animated: animated)
    }

    func showAmbient(_ state: LibraryViewModel.LibraryLoadState, animated: Bool) {
        if statusBannerHeight.constant == 0 { statusBanner.prepareForShow() }
        statusBanner.update(for: state)
        setStatusBanner(visible: true, animated: animated)
    }
}
