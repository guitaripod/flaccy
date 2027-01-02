import AppKit
import MidgarCore
import FlaccyCore

/// Builds the canonical right-click menus for tracks and albums so every
/// surface — grid, songs table, details, playlists — offers the identical
/// action set, mirroring the iOS TrackContextMenu vocabulary.
enum MacTrackMenuFactory {

    struct TrackOptions {
        var includePlay = true
        var includeQueueActions = true
        var includeGoToAlbum = true
        var includeGoToArtist = true
        var includeDelete = true
        /// The songs Hide Song takes, when more than the one the menu is for are selected.
        var selection: [Track] = []
        var removeFromPlaylist: (() -> Void)?
        var removeFromQueue: (() -> Void)?

        init() {}
    }

    static func menu(for track: Track, anchor: NSView?, options: TrackOptions = TrackOptions()) -> NSMenu {
        let menu = NSMenu()
        let window = anchor?.window

        if let badge = track.qualityBadge {
            menu.addItem(disabledHeader(badge))
            menu.addItem(.separator())
        }

        if options.includePlay {
            menu.addItem(ClosureMenuItem(title: String(localized: "Play"), systemImage: "play.fill") {
                AudioPlayer.shared.play([track], startingAt: 0)
            })
        }
        if options.includeQueueActions {
            menu.addItem(ClosureMenuItem(title: String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
                AudioPlayer.shared.insertNext(track)
                MacToast.show(String(localized: "Playing next"), style: .success, in: window)
            })
            menu.addItem(ClosureMenuItem(title: String(localized: "Add to Queue"), systemImage: "text.append") {
                AudioPlayer.shared.addToQueue(track)
                MacToast.show(String(localized: "Added to queue"), style: .success, in: window)
            })
        }
        if options.includePlay || options.includeQueueActions { menu.addItem(.separator()) }

        menu.addItem(ClosureMenuItem(title: String(localized: "Start Station"), systemImage: "dot.radiowaves.left.and.right") {
            AudioPlayer.shared.startStation(seedTrack: track)
            MacToast.show(String(localized: "Station started from \u{201C}\(track.title)\u{201D}"), style: .success, in: window)
        })
        let loved = LovedTracksService.shared.isLoved(track: track)
        menu.addItem(ClosureMenuItem(
            title: loved ? String(localized: "Unlove") : String(localized: "Love"),
            systemImage: loved ? "heart.slash" : "heart"
        ) {
            Task { _ = await LovedTracksService.shared.toggleLove(track: track) }
        })

        let playlistItem = NSMenuItem(title: String(localized: "Add to Playlist"), action: nil, keyEquivalent: "")
        playlistItem.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil)
        playlistItem.submenu = PlaylistActions.addToPlaylistSubmenu(for: [track], in: window)
        menu.addItem(playlistItem)
        if let download = MacRemoteDownloadActions.menuItem(for: [track], window: window) {
            menu.addItem(download)
        }
        menu.addItem(songVolumeItem(for: track))
        menu.addItem(ClosureMenuItem(title: TrackInfoCopy.menuTitle, systemImage: "info.circle") {
            MacTrackInfoViewController.present(tracks: [track], in: window)
        })
        if options.includeGoToAlbum {
            menu.addItem(ClosureMenuItem(title: MacArtworkEditor.menuTitle, systemImage: "photo") {
                MacArtworkEditor.present(forAlbumOf: track, from: window)
            })
        }
        menu.addItem(.separator())

        if options.includeGoToAlbum {
            menu.addItem(ClosureMenuItem(title: String(localized: "Go to Album"), systemImage: "square.stack") {
                LibraryNavigator.revealAlbum(of: track, in: window)
            })
        }
        if options.includeGoToArtist {
            menu.addItem(ClosureMenuItem(title: String(localized: "Go to Artist"), systemImage: "music.microphone") {
                LibraryNavigator.revealArtist(track.artist)
            })
        }
        menu.addItem(ClosureMenuItem(title: String(localized: "View Lyrics"), systemImage: "quote.bubble") {
            NotificationCenter.default.post(name: .flaccyToggleLyrics, object: nil)
        })
        menu.addItem(.separator())

        menu.addItem(shareSubmenuItem(
            subject: .track(title: track.title, artist: track.artist), anchor: anchor
        ))
        if track.remoteSong == nil, let file = RemoteStreamCache.shared.readableFile(for: track.fileURL) {
            menu.addItem(ClosureMenuItem(title: String(localized: "Show in Finder"), systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            })
        }
        if PreviousMix.isAvailable(for: track) {
            menu.addItem(restorePreviousMixItem(for: track, in: window))
        }
        if let versions = preferredVersionItem(for: track) {
            menu.addItem(versions)
        }

        if let removeFromQueue = options.removeFromQueue {
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: String(localized: "Remove from Queue"), systemImage: "minus.circle") {
                removeFromQueue()
            })
        }
        if let removeFromPlaylist = options.removeFromPlaylist {
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: String(localized: "Remove from Playlist"), systemImage: "minus.circle") {
                removeFromPlaylist()
            })
        }
        menu.addItem(.separator())
        menu.addItem(hideItem(for: options.selection.count > 1 ? options.selection : [track], in: window))
        if options.includeDelete, track.fileURL.isFileURL {
            menu.addItem(ClosureMenuItem(
                title: LibraryRoot.shared.isUsingDefaultRoot ? String(localized: "Move to Trash…") : String(localized: "Remove from Library…"),
                systemImage: "trash"
            ) {
                TrackDeletion.confirmAndDelete([track], in: window)
            })
        }
        return menu
    }

    /// Takes songs out of the library and leaves their files where they are. Undo, and Hidden Songs in Settings, bring them back.
    private static func hideItem(for tracks: [Track], in window: NSWindow?) -> NSMenuItem {
        ClosureMenuItem(title: HiddenSongsCopy.hide(tracks.count), systemImage: "eye.slash") {
            Task {
                do {
                    guard let change = try await HiddenSongs.hide(tracks) else { return }
                    MacToast.showAction(change.message, actionTitle: HiddenSongsCopy.undo, in: window) {
                        Task {
                            guard await !HiddenSongs.show(keys: change.keys) else { return }
                            MacToast.show(HiddenSongsCopy.failed, style: .error, in: window)
                        }
                    }
                } catch {
                    HiddenSongs.noteFailure(error)
                    MacToast.show(HiddenSongsCopy.failed, style: .error, in: window)
                }
            }
        }
    }

    /// What the song playing now offers wherever its cover is shown: everything but playing it and queueing it again.
    static func playingSongMenu(anchor: NSView?) -> NSMenu? {
        guard let track = AudioPlayer.shared.currentTrack else { return nil }
        var options = TrackOptions()
        options.includePlay = false
        options.includeQueueActions = false
        return menu(for: track, anchor: anchor, options: options)
    }

    /// Opens the song's own volume, showing the level beneath the title when it has one.
    private static func songVolumeItem(for track: Track) -> NSMenuItem {
        let item = ClosureMenuItem(title: SongVolumeCopy.menuTitle, systemImage: "speaker.wave.2") {
            MacSongVolumePresenter.present(for: track)
        }
        let level = SongVolumeStore.shared.level(for: track)
        if level != 0 { item.subtitle = SongVolumeCopy.level(level) }
        return item
    }

    /// Opens the album's own volume, showing the level beneath the title when it has one.
    private static func albumVolumeItem(for album: Album, anchor: NSView?) -> NSMenuItem {
        let item = ClosureMenuItem(title: SongVolumeCopy.albumMenuTitle, systemImage: "speaker.wave.2") { [weak anchor] in
            MacSongVolumePresenter.present(for: album, from: anchor)
        }
        let level = AlbumVolumeStore.shared.level(for: album)
        if level != 0 { item.subtitle = SongVolumeCopy.level(level) }
        return item
    }

    /// Swaps the song back to the version it had before it was last replaced.
    private static func restorePreviousMixItem(for track: Track, in window: NSWindow?) -> NSMenuItem {
        ClosureMenuItem(title: String(localized: "Restore Previous Mix"), systemImage: "arrow.uturn.backward.circle") {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            Task {
                switch await PreviousMix.restore(track) {
                case .success:
                    MacToast.show(
                        String(localized: "Restored the previous mix of \u{201C}\(track.title)\u{201D}"),
                        style: .success, in: window
                    )
                case .failure(let error):
                    MacToast.show(
                        String(localized: "Couldn't restore the previous mix of \u{201C}\(track.title)\u{201D} — \(error.localizedDescription.withoutFullStop). Nothing was changed; try again."),
                        style: .error, in: window
                    )
                }
            }
        }
    }

    /// The copies of this song across its releases, with the one that stands for it on artist pages, the Songs list
    /// and stations checked, and Automatic to hand the choice back to the ranking. Nil when the song has one copy.
    private static func preferredVersionItem(for track: Track) -> NSMenuItem? {
        let copies = SongVersions.shared.copies(of: track)
        guard copies.count > 1, let work = SongVersions.shared.work(for: track) else { return nil }
        let submenu = NSMenu()
        let automatic = ClosureMenuItem(title: String(localized: "Automatic")) {
            SongVersions.shared.choose(nil, for: work)
        }
        automatic.subtitle = copies.first { $0.version.copy.id == work.automatic }?.track.albumTitle
        automatic.state = work.userChosen ? .off : .on
        submenu.addItem(automatic)
        submenu.addItem(.separator())
        for entry in copies {
            let item = ClosureMenuItem(title: entry.track.albumTitle) {
                SongVersions.shared.choose(entry.track, for: work)
            }
            item.subtitle = Duration.seconds(entry.track.duration).formatted(.time(pattern: .minuteSecond))
            item.state = work.userChosen && work.preferred == entry.version.copy.id ? .on : .off
            submenu.addItem(item)
        }
        let item = NSMenuItem(title: String(localized: "Preferred Version"), action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "star.square.on.square", accessibilityDescription: nil)
        item.submenu = submenu
        return item
    }

    static func menu(for album: Album, anchor: NSView?, includeViewAlbum: Bool = true) -> NSMenu {
        let menu = NSMenu()
        let window = anchor?.window

        if let summary = DetailChip.albumQualitySummary(tracks: album.tracks) {
            menu.addItem(disabledHeader(summary))
            menu.addItem(.separator())
        }

        if includeViewAlbum {
            menu.addItem(ClosureMenuItem(title: String(localized: "View Album"), systemImage: "square.stack") {
                LibraryNavigator.revealAlbum(title: album.title, artist: album.artist)
            })
            menu.addItem(.separator())
        }

        menu.addItem(ClosureMenuItem(title: String(localized: "Play"), systemImage: "play.fill") {
            AudioPlayer.shared.play(album.tracks, startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Shuffle"), systemImage: "shuffle") {
            AudioPlayer.shared.play(album.tracks.shuffled(), startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
            for track in album.tracks.reversed() {
                AudioPlayer.shared.insertNext(track)
            }
            MacToast.show(String(localized: "Playing \u{201C}\(album.title)\u{201D} next"), style: .success, in: window)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Add to Queue"), systemImage: "text.append") {
            for track in album.tracks {
                AudioPlayer.shared.addToQueue(track)
            }
            MacToast.show(String(localized: "Added \u{201C}\(album.title)\u{201D} to queue"), style: .success, in: window)
        })
        menu.addItem(.separator())

        let playlistItem = NSMenuItem(title: String(localized: "Add to Playlist"), action: nil, keyEquivalent: "")
        playlistItem.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil)
        playlistItem.submenu = PlaylistActions.addToPlaylistSubmenu(for: album.tracks, in: window)
        menu.addItem(playlistItem)
        if let download = MacRemoteDownloadActions.menuItem(for: album.tracks, window: window) {
            menu.addItem(download)
        }
        menu.addItem(.separator())

        menu.addItem(shareSubmenuItem(
            subject: .album(title: album.title, artist: album.artist), anchor: anchor
        ))
        menu.addItem(ClosureMenuItem(title: String(localized: "Enrich Metadata"), systemImage: "sparkles") {
            enrichAlbum(album, in: window)
        })
        menu.addItem(ClosureMenuItem(title: TrackInfoCopy.menuTitle, systemImage: "info.circle") {
            MacTrackInfoViewController.present(tracks: album.tracks, album: album, in: window)
        })
        menu.addItem(ClosureMenuItem(title: MacArtworkEditor.menuTitle, systemImage: "photo") {
            MacArtworkEditor.present(for: album, from: window)
        })
        menu.addItem(albumVolumeItem(for: album, anchor: anchor))
        if album.tracks.contains(where: { $0.fileURL.isFileURL }) {
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(
                title: LibraryRoot.shared.isUsingDefaultRoot ? String(localized: "Move to Trash…") : String(localized: "Remove from Library…"),
                systemImage: "trash"
            ) {
                TrackDeletion.confirmAndDelete(album.tracks, in: window)
            })
        }
        return menu
    }

    private static func shareSubmenuItem(subject: MacSonglinkSharing.Subject, anchor: NSView?) -> NSMenuItem {
        let share = NSMenu()
        share.addItem(ClosureMenuItem(title: String(localized: "Share"), systemImage: "square.and.arrow.up") { [weak anchor] in
            MacSonglinkSharing.share(subject, from: anchor)
        })
        share.addItem(ClosureMenuItem(title: String(localized: "Copy Link"), systemImage: "link") { [weak anchor] in
            MacSonglinkSharing.copyLink(subject, from: anchor)
        })
        let item = NSMenuItem(title: String(localized: "Share"), action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        item.submenu = share
        return item
    }

    /// Hands the album to the coordinator rather than fetching and writing it
    /// here: one durable queue, one write transaction, one place that decides
    /// whether an album has been settled or given up on. This is the Mac's
    /// per-album Try Again, so it forces: an explicit command may ignore the
    /// backoff — and pay for it with an attempt — where passive browsing may not.
    private static func enrichAlbum(_ album: Album, in window: NSWindow?) {
        MacToast.show(String(localized: "Enriching \u{201C}\(album.title)\u{201D}…"), style: .info, in: window)
        Task {
            let changed = await EnrichmentCoordinator.shared.requestNow(
                title: album.title, artist: album.artist, force: true
            )
            guard changed else {
                MacToast.show(offlineOrEmptyMessage(for: album), style: .info, in: window)
                return
            }
            await Library.shared.reload()
            MacToast.show(String(localized: "Metadata updated"), style: .success, in: window)
        }
    }

    /// Nothing changed for one of two very different reasons, and the persisted
    /// record is what tells them apart.
    private static func offlineOrEmptyMessage(for album: Album) -> String {
        let record = (try? DatabaseManager.shared.fetchEnrichmentRecord(
            scope: .album, key: EnrichmentKey.album(title: album.title, artist: album.artist)
        )) ?? nil
        let title = album.title
        switch record?.lastFailure {
        case .transport:
            return String(localized: "Couldn't reach the metadata sources for \u{201C}\(title)\u{201D}. Check your connection and try again.")
        case .rateLimited:
            return String(localized: "The metadata sources are busy. Try \u{201C}\(title)\u{201D} again in a few minutes.")
        case .unauthorized:
            return String(localized: "A metadata source refused the request for \u{201C}\(title)\u{201D}. Try again later.")
        case .notFound, nil:
            return String(localized: "The metadata sources have nothing new for \u{201C}\(title)\u{201D}.")
        }
    }

    private static func disabledHeader(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}

/// Removal flow shared by the songs table, details, and menus: files under the
/// managed default root are trashed silently on confirm; user-chosen folders
/// get an explicit warning because Flaccy indexes them in place.
enum TrackDeletion {

    static func confirmAndDelete(_ allTracks: [Track], in window: NSWindow?) {
        let tracks = allTracks.filter { $0.fileURL.isFileURL }
        guard !tracks.isEmpty else { return }
        let usingDefaultRoot = LibraryRoot.shared.isUsingDefaultRoot
        let subject = tracks.count == 1
            ? "\u{201C}\(tracks[0].title)\u{201D}"
            : String(localized: "\(tracks.count) songs")

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Move \(subject) to the Trash?")
        let single = tracks.count == 1
        alert.informativeText = usingDefaultRoot
            ? (single
                ? String(localized: "The audio file will be moved to the Trash and removed from your library.")
                : String(localized: "The audio files will be moved to the Trash and removed from your library."))
            : (single
                ? String(localized: "Flaccy indexes your music folder in place, so removing from the library moves the original file to the Trash.")
                : String(localized: "Flaccy indexes your music folder in place, so removing from the library moves the original files to the Trash."))
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        let respond: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            performDeletion(tracks, in: window)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: respond)
        } else {
            respond(alert.runModal())
        }
    }

    private static func performDeletion(_ tracks: [Track], in window: NSWindow?) {
        var trashed = 0
        for track in tracks {
            do {
                try FileManager.default.trashItem(at: track.fileURL, resultingItemURL: nil)
                trashed += 1
            } catch {
                MidgarLog.error(
                    "Trash failed for \(track.fileURL.lastPathComponent): \(error.localizedDescription)",
                    category: .content
                )
            }
        }
        AudioPlayer.shared.handleDeletedTracks(Set(tracks.map(\.fileURL)))
        MidgarLog.info("Moved \(trashed) track(s) to Trash", category: .content)
        MacToast.show(
            trashed == tracks.count
                ? String(localized: "Moved to Trash")
                : String(localized: "Removed \(trashed) of \(tracks.count) — see log"),
            style: trashed == tracks.count ? .success : .error,
            in: window
        )
        Task { await Library.shared.reload() }
    }
}
