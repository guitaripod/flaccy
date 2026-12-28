import UIKit

/// The menu an album opens on a long press wherever it appears as a tile or a
/// row, so the Library and Search offer the same actions on the same release.
enum AlbumContextMenu {

    static func build(for album: Album, in host: UIViewController & SonglinkShareable) -> UIMenu {
        let playAction = UIAction(title: String(localized: "Play"), image: UIImage(systemName: "play.fill")) { _ in
            AudioPlayer.shared.play(album.tracks, startingAt: 0)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let shuffleAction = UIAction(title: String(localized: "Shuffle"), image: UIImage(systemName: "shuffle")) { _ in
            var shuffled = album.tracks
            shuffled.shuffle()
            AudioPlayer.shared.play(shuffled, startingAt: 0)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let playNextAction = UIAction(title: String(localized: "Play Next"), image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { _ in
            for track in album.tracks.reversed() {
                AudioPlayer.shared.insertNext(track)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let addToQueueAction = UIAction(title: String(localized: "Add to Queue"), image: UIImage(systemName: "text.append")) { _ in
            for track in album.tracks {
                AudioPlayer.shared.addToQueue(track)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let shareAlbum = UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { [weak host] _ in
            guard let host else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            host.shareAlbumViaSonglink(album, from: host.view)
        }
        let editArtwork = UIAction(title: ArtworkEditorViewController.menuTitle, image: UIImage(systemName: "photo")) { [weak host] _ in
            guard let host else { return }
            ArtworkEditorViewController.edit(ArtworkSubject(album: album), from: host)
        }
        let getInfo = UIAction(title: TrackInfoCopy.menuTitle, image: UIImage(systemName: "info.circle")) { [weak host] _ in
            guard let host else { return }
            TrackInfoViewController.present(tracks: album.tracks, album: album, from: host)
        }
        let shareMenu = UIMenu(options: .displayInline, children: [getInfo, editArtwork, volumeAction(for: album, in: host), shareAlbum])
        let localTracks = album.tracks.filter { $0.remoteSong == nil }
        let deleteAlbum = UIAction(title: String(localized: "Delete from Library"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak host] _ in
            guard let host else { return }
            TrackContextMenu.confirmDelete(
                title: String(localized: "Delete \u{201C}\(album.title)\u{201D}?"),
                message: String(localized: "All \(localTracks.count) tracks will be removed from this device."),
                in: host
            ) { [weak host] in
                Task { @MainActor in
                    await Library.shared.deleteTracks(localTracks)
                    if let host {
                        ToastView.show(String(localized: "Deleted \(album.title)"), in: host.view, style: .info)
                    }
                }
            }
        }
        let tracks = album.tracks
        let addToPlaylist = PlaylistWriter.addMenu(for: { tracks }, in: host)
        var sections: [UIMenuElement] = [playAction, shuffleAction, playNextAction, addToQueueAction, addToPlaylist]
        if let download = RemoteDownloadActions.action(for: album.tracks, in: host) {
            sections.append(UIMenu(options: .displayInline, children: [download]))
        }
        sections.append(shareMenu)
        if !localTracks.isEmpty { sections.append(UIMenu(options: .displayInline, children: [deleteAlbum])) }
        return UIMenu(children: sections)
    }

    /// Opens the album's own volume, showing the level beneath the title when it has one.
    static func volumeAction(for album: Album, in host: UIViewController) -> UIAction {
        let action = UIAction(title: SongVolumeCopy.albumMenuTitle, image: UIImage(systemName: "speaker.wave.2")) { [weak host] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            host?.present(SongVolumeViewController.makePresented(for: album), animated: true)
        }
        let level = AlbumVolumeStore.shared.level(for: album)
        if level != 0 { action.subtitle = SongVolumeCopy.level(level) }
        return action
    }
}
