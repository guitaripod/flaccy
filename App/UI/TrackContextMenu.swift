import FlaccyCore
import MidgarCore
import UIKit

/// Shared context-menu builder so every place a track appears — library,
/// album, playlist, queue, now playing — offers the same rich set of actions.
/// Screens tailor it through `Context` (hide redundant navigation, drop
/// playback actions for the playing track, append screen-specific items).
enum TrackContextMenu {

    struct Context {
        var includeQueueActions = true
        var hideGoToAlbum = false
        var hideGoToArtist = false
        var hideLyrics = false
        var extraSections: [UIMenuElement] = []
        var otherCopies: [Track] = []
    }

    static func build(
        for track: Track,
        in host: UIViewController & SonglinkShareable,
        push: @escaping (UIViewController) -> Void,
        context: Context = Context()
    ) -> UIMenu {
        var sections: [UIMenuElement] = []

        var playback: [UIMenuElement] = context.includeQueueActions ? queueActions(for: track, in: host) : []
        playback.append(stationAction(for: track, in: host))
        sections.append(UIMenu(options: .displayInline, children: playback))
        var collection = collectionActions(for: track, in: host)
        collection.append(songVolumeAction(for: track, in: host))
        collection.append(getInfoAction(for: track, in: host))
        if !context.hideGoToAlbum { collection.append(editArtworkAction(for: track, in: host)) }
        if let download = RemoteDownloadActions.action(for: [track], in: host) { collection.append(download) }
        sections.append(UIMenu(options: .displayInline, children: collection))

        let navigation = navigationActions(for: track, in: host, push: push, context: context)
        if !navigation.isEmpty {
            sections.append(UIMenu(options: .displayInline, children: navigation))
        }
        sections.append(UIMenu(options: .displayInline, children: shareActions(for: track, in: host)))
        var copies: [UIMenuElement] = []
        if !context.otherCopies.isEmpty { copies.append(copiesAction(for: track, others: context.otherCopies, in: host)) }
        if let versions = preferredVersionMenu(for: track) { copies.append(versions) }
        if !copies.isEmpty { sections.append(UIMenu(options: .displayInline, children: copies)) }
        if PreviousMix.isAvailable(for: track) {
            sections.append(UIMenu(options: .displayInline, children: [restorePreviousMixAction(for: track, in: host)]))
        }
        sections.append(contentsOf: context.extraSections)
        var leaving = [hideAction(for: track, in: host)]
        if track.remoteSong == nil { leaving.append(deleteAction(for: track, in: host)) }
        sections.append(UIMenu(options: .displayInline, children: leaving))

        return UIMenu(title: track.qualityBadge ?? "", children: sections)
    }

    /// The copies of this song across its releases, with the one that stands for it on artist pages, the Songs list
    /// and stations checked, and Automatic to hand the choice back to the ranking. Nil when the song has one copy.
    private static func preferredVersionMenu(for track: Track) -> UIMenuElement? {
        let copies = SongVersions.shared.copies(of: track)
        guard copies.count > 1, let work = SongVersions.shared.work(for: track) else { return nil }
        let automaticAlbum = copies.first { $0.version.copy.id == work.automatic }?.track.albumTitle
        let automatic = UIAction(
            title: String(localized: "Automatic"),
            subtitle: automaticAlbum,
            state: work.userChosen ? .off : .on
        ) { _ in
            UISelectionFeedbackGenerator().selectionChanged()
            SongVersions.shared.choose(nil, for: work)
        }
        let picks = copies.map { entry in
            UIAction(
                title: entry.track.albumTitle,
                subtitle: Duration.seconds(entry.track.duration).formatted(.time(pattern: .minuteSecond)),
                state: work.userChosen && work.preferred == entry.version.copy.id ? .on : .off
            ) { _ in
                UISelectionFeedbackGenerator().selectionChanged()
                SongVersions.shared.choose(entry.track, for: work)
            }
        }
        return UIMenu(
            title: String(localized: "Preferred Version"),
            image: UIImage(systemName: "star.square.on.square"),
            children: [UIMenu(options: .displayInline, children: [automatic]), UIMenu(options: .displayInline, children: picks)]
        )
    }

    private static func copiesAction(for track: Track, others: [Track], in host: UIViewController) -> UIMenuElement {
        UIAction(
            title: String(localized: "Show \(others.count + 1) Copies"),
            image: UIImage(systemName: "square.on.square")
        ) { [weak host] _ in
            guard let host else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            DuplicateCopiesViewController.present(shown: track, others: others, from: host)
        }
    }

    /// Swaps the song back to the version it had before it was last replaced.
    private static func restorePreviousMixAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        UIAction(
            title: String(localized: "Restore Previous Mix"),
            image: UIImage(systemName: "arrow.uturn.backward.circle")
        ) { [weak host] _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            Task { @MainActor in
                let result = await PreviousMix.restore(track)
                guard let host else { return }
                switch result {
                case .success:
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    ToastView.show(
                        String(localized: "Restored the previous mix of \u{201C}\(track.title)\u{201D}"),
                        in: host.view, style: .success
                    )
                case .failure(let error):
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    ToastView.show(
                        String(localized: "Couldn't restore the previous mix of \u{201C}\(track.title)\u{201D} — \(error.localizedDescription.withoutFullStop). Nothing was changed; try again."),
                        in: host.view, style: .error
                    )
                }
            }
        }
    }

    /// Takes the song out of the library and leaves its file where it is. Undo, and Hidden Songs in Settings, bring it back.
    private static func hideAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        UIAction(title: HiddenSongsCopy.hide, image: UIImage(systemName: "eye.slash")) { [weak host] _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let navigation = host?.navigationController
            Task { @MainActor [weak navigation] in
                do {
                    let change = try await HiddenSongs.hide([track])
                    guard let change, let page = pageInFront(of: navigation, or: host) else { return }
                    ToastView.showAction(change.message, actionTitle: HiddenSongsCopy.undo, in: page, style: .info) {
                        Task { @MainActor in
                            guard await !HiddenSongs.show(keys: change.keys) else { return }
                            noteHideFailed(in: pageInFront(of: navigation, or: host))
                        }
                    }
                } catch {
                    HiddenSongs.noteFailure(error)
                    noteHideFailed(in: pageInFront(of: navigation, or: host))
                }
            }
        }
    }

    /// The page on show once a song was hidden: an album's page is made anew without the song, or left when it was the last.
    private static func pageInFront(of navigation: UINavigationController?, or host: UIViewController?) -> UIView? {
        navigation?.topViewController?.view ?? host?.view
    }

    private static func noteHideFailed(in page: UIView?) {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        if let page { ToastView.show(HiddenSongsCopy.failed, in: page, style: .error) }
    }

    private static func deleteAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        UIAction(title: String(localized: "Delete from Library"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak host] _ in
            guard let host else { return }
            confirmDelete(
                title: String(localized: "Delete \u{201C}\(track.title)\u{201D}?"),
                message: String(localized: "The audio file will be removed from this device."),
                in: host
            ) { [weak host] in
                Task { @MainActor in
                    await Library.shared.deleteTracks([track])
                    if let host {
                        ToastView.show(String(localized: "Deleted \(track.title)"), in: host.view, style: .info)
                    }
                }
            }
        }
    }

    static func confirmDelete(title: String, message: String, in host: UIViewController, onConfirm: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { _ in
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onConfirm()
        })
        host.present(alert, animated: true)
    }

    private static func queueActions(for track: Track, in host: UIViewController) -> [UIMenuElement] {
        [
            UIAction(title: String(localized: "Play Next"), image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { [weak host] _ in
                AudioPlayer.shared.insertNext(track)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if let host { ToastView.show(String(localized: "Playing next"), in: host.view, style: .info) }
            },
            UIAction(title: String(localized: "Add to Queue"), image: UIImage(systemName: "text.append")) { [weak host] _ in
                AudioPlayer.shared.addToQueue(track)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if let host { ToastView.show(String(localized: "Added to queue"), in: host.view, style: .info) }
            },
        ]
    }

    private static func stationAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        UIAction(title: String(localized: "Start Station"), image: UIImage(systemName: "dot.radiowaves.left.and.right")) { [weak host] _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            AudioPlayer.shared.startStation(seedTrack: track)
            if let host { ToastView.show(String(localized: "Station started"), in: host.view, style: .success) }
        }
    }

    private static func collectionActions(for track: Track, in host: UIViewController) -> [UIMenuElement] {
        let loved = LovedTracksService.shared.isLoved(track: track)
        let love = UIAction(
            title: loved ? String(localized: "Unlove") : String(localized: "Love"),
            image: UIImage(systemName: loved ? "heart.slash" : "heart")
        ) { _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            Task { await LovedTracksService.shared.toggleLove(track: track) }
        }

        let playlistMenu = PlaylistWriter.addMenu(for: { [track] }, in: host)
        return [love, playlistMenu]
    }

    private static func getInfoAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        UIAction(title: TrackInfoCopy.menuTitle, image: UIImage(systemName: "info.circle")) { [weak host] _ in
            guard let host else { return }
            TrackInfoViewController.present(tracks: [track], from: host)
        }
    }

    /// Changes the cover of the album the song is on.
    private static func editArtworkAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        UIAction(title: ArtworkEditorViewController.menuTitle, image: UIImage(systemName: "photo")) { [weak host] _ in
            guard let host else { return }
            ArtworkEditorViewController.editAlbum(of: track, from: host)
        }
    }

    private static func songVolumeAction(for track: Track, in host: UIViewController) -> UIMenuElement {
        let level = SongVolumeStore.shared.level(for: track)
        let action = UIAction(title: SongVolumeCopy.menuTitle, image: UIImage(systemName: "speaker.wave.2")) { [weak host] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            host?.present(SongVolumeViewController.makePresented(for: track), animated: true)
        }
        if level != 0 { action.subtitle = SongVolumeCopy.level(level) }
        return action
    }

    private static func navigationActions(
        for track: Track,
        in host: UIViewController,
        push: @escaping (UIViewController) -> Void,
        context: Context
    ) -> [UIMenuElement] {
        var actions: [UIMenuElement] = []

        if !context.hideGoToAlbum {
            actions.append(UIAction(title: String(localized: "Go to Album"), image: UIImage(systemName: "square.stack")) { [weak host] _ in
                guard let host else { return }
                openAlbum(of: track, in: host, push: push)
            })
        }

        if !context.hideGoToArtist {
            actions.append(UIAction(title: String(localized: "Go to Artist"), image: UIImage(systemName: "music.microphone")) { _ in
                openArtist(of: track, push: push)
            })
        }

        if !context.hideLyrics {
            actions.append(UIAction(title: String(localized: "View Lyrics"), image: UIImage(systemName: "text.quote")) { [weak host] _ in
                guard let host else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                presentLyrics(for: track, in: host)
            })
        }
        return actions
    }

    /// Opens the album a song is filed under, or says the song has left the library, the one way a song has no album.
    static func openAlbum(of track: Track, in host: UIViewController, push: (UIViewController) -> Void) {
        guard let album = album(of: track, in: host) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        push(AlbumDetailViewController(album: album))
    }

    /// The album a song is filed under. `host` says so when the song has left the library.
    static func album(of track: Track, in host: UIViewController) -> Album? {
        if let album = Library.shared.album(holding: track) { return album }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        ToastView.show(
            String(localized: "This song is no longer in your library. Refresh the library to update the list."),
            in: host.view, style: .error
        )
        return nil
    }

    /// Opens the page of a song's artist with the albums they made and the ones they play on.
    static func openArtist(of track: Track, push: (UIViewController) -> Void) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        push(ArtistDetailViewController(artist: track.artist))
    }

    private static func shareActions(for track: Track, in host: UIViewController & SonglinkShareable) -> [UIMenuElement] {
        [
            UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { [weak host] _ in
                guard let host else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                host.shareTrackViaSonglink(track, from: host.view)
            },
            UIAction(title: String(localized: "Copy Song Info"), image: UIImage(systemName: "doc.on.doc")) { [weak host] _ in
                UIPasteboard.general.string = "\(track.title) — \(track.artist)"
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if let host { ToastView.show(String(localized: "Copied"), in: host.view, style: .info) }
            },
        ]
    }

    static func presentLyrics(for track: Track, in host: UIViewController) {
        let lyrics = LyricsViewController(track: track.title, artist: track.artist, album: track.albumTitle)
        let container = UINavigationController(rootViewController: lyrics)
        lyrics.view.backgroundColor = .black
        lyrics.title = track.title
        container.overrideUserInterfaceStyle = .dark
        container.navigationBar.tintColor = .white
        lyrics.navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak container] _ in container?.dismiss(animated: true) }
        )
        if let sheet = container.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        host.present(container, animated: true)
    }

    static func relativePath(for track: Track) -> String {
        if let song = track.remoteSong { return song.path }
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL
        let trackPath = track.fileURL.standardizedFileURL.path
        let docsPath = docsDir.path
        guard trackPath.hasPrefix(docsPath) else { return track.fileURL.lastPathComponent }
        let rel = String(trackPath.dropFirst(docsPath.count))
        return rel.hasPrefix("/") ? String(rel.dropFirst()) : rel
    }
}
