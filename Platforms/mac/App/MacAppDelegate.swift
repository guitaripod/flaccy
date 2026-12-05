import AppKit
import SwiftUI
import FlaccyCore
import MidgarCore
import MidgarStage
import Combine
import UniformTypeIdentifiers
import UserNotifications

@main
final class MacAppDelegate: NSObject, NSApplicationDelegate {

    private static let delegate = MacAppDelegate()

    private var mainWindowController: MainWindowController?
    private let folderWatcher = FolderWatcher()
    private var settingsWindowController: SettingsWindowController?
    private let menuBarExtra = MenuBarExtraController()
    private let trialAccessory = TrialStatusAccessoryController()
    private let syncAccessory = SyncTitlebarAccessoryController()
    private var deferredPaywall: AnyCancellable?
    private var deferredPaywallSheetObserver: NSObjectProtocol?
    private var flaccyLinkWindow: NSWindow?
    private var musicOpenedBeforeLaunch: [URL] = []

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FlaccyMidgar.configureLogging()
        #if !LEGACY_MAC_HANDOFF
        UniversalMacHandoff.importIfNeeded()
        #endif
        FlaccyMidgar.shared.start()
        MidgarHeroRenderer.prepare()
        ReviewPrompt.beginSession()
        MidgarLog.info("Flaccy for Mac launched (root: \(LibraryRoot.current.path))", category: .general)
        #if DEBUG
        ScreenshotSeeder.seedIfRequested()
        DebugLayoutFixtures.seedIfRequested()
        DebugHomeDrive.seedIfRequested()
        DebugThemeDrive.prepareIfRequested()
        #endif

        NSApp.mainMenu = MainMenu.build()
        MacTheme.shared.start()
        PurchaseManager.shared.start()
        EqualizerEngine.shared.start()
        SoundCheckStore.shared.start()
        PlaylistPlayheadRecorder.shared.start()
        SongVersions.shared.start()
        #if !LEGACY_MAC_HANDOFF
        WidgetShelfPublisher.shared.start()
        #endif
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--shot-flaccy-link"),
           index + 1 < CommandLine.arguments.count {
            let id = CommandLine.arguments[index + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                openFlaccyLink(FlaccyLink(kind: .song, id: id))
                try? await Task.sleep(for: .seconds(3))
                DebugDrive.capture(window: flaccyLinkWindow, name: "flaccy-link")
            }
        }
        EqualizerExercise.runIfRequested()
        SongVolumeExercise.runIfRequested()
        TrackInfoExercise.runIfRequested()
        SmartPlaylistExercise.runIfRequested()
        GenresExercise.runIfRequested()
        SoundCheckExercise.runIfRequested()
        #if !LEGACY_MAC_HANDOFF
        IntentsExercise.runIfRequested()
        #endif
        SecondLookExercise.runIfRequested()
        LyricShareExercise.runIfRequested()
        LyricsMeaningExercise.runIfRequested()
        PlaylistMakerExercise.runIfRequested()
        PlaylistShareExercise.runIfRequested()
        EqualizerDescribeExercise.runIfRequested()
        RemoteExercise.runIfRequested()
        RemoteStreamDrill.runIfRequested()
        #endif
        MacLibrarySurfaceModel.shared.start()

        let windowController = MainWindowController()
        mainWindowController = windowController
        windowController.showWindow(nil)
        windowController.window?.addTitlebarAccessoryViewController(trialAccessory)
        windowController.window?.addTitlebarAccessoryViewController(syncAccessory)
        NSApp.activate()

        menuBarExtra.onOpenApp = { [weak self] in
            self?.mainWindowController?.showWindow(nil)
        }
        menuBarExtra.bootstrap()

        UNUserNotificationCenter.current().delegate = self
        Task {
            await MacRecapNotificationScheduler.shared.refreshSchedule()
        }

        AudioPlayer.shared.restoreQueueState()
        Task {
            await AudioPlayer.shared.retryPendingScrobbles()
            ListenHistorySync.shared.start()
        }

        startLibraryPipeline()
        openMusic(musicOpenedBeforeLaunch)
        musicOpenedBeforeLaunch = []
        RemoteLaunch.start()
        MacServerSync.shared.start()
        #if !LEGACY_MAC_HANDOFF
        ShortcutParameterRefresh.shared.start()
        #endif
        #if LEGACY_MAC_HANDOFF
        LegacyMacHandoff.exportAtLaunch()
        LegacyMoveCardPresenter.presentOncePerLaunch(over: windowController)
        #endif
        MacShowcase.presentIfNeeded(over: windowController)
        observeAppEvents()
        notifyLibraryRootFallbackIfNeeded()
        MacTrialRunwayPresenter.refresh(in: windowController.window)
        #if DEBUG
        DebugDrive.runIfRequested(window: windowController.window)
        DebugThemeDrive.runIfRequested(window: windowController.window)
        runStageBDriveIfRequested()
        ReexportExercise.runIfRequested()
        HandoffExercise.runIfRequested(window: windowController.window)
        DebugDrive.runNewMixShotIfRequested(window: windowController.window)
        DebugDrive.runRemoteShotIfRequested(window: windowController.window)
        #endif
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard MacServerSync.shared.needsGracefulShutdown else { return .terminateNow }
        MidgarLog.info("Quit requested; stopping the library server first", category: .sync)
        Task {
            await MacServerSync.shared.shutDown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioPlayer.shared.saveQueueState()
        #if !LEGACY_MAC_HANDOFF
        WidgetShelfPublisher.shared.markStopped()
        #endif
        folderWatcher.stop()
        MidgarLog.info("Flaccy for Mac terminating", category: .general)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Brings the main window forward, reopening it when it was closed, for Settings links that
    /// show something in it.
    func showMainWindow() {
        mainWindowController?.showWindow(nil)
        mainWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if mainWindow?.isVisible != true {
            mainWindowController?.showWindow(nil)
        }
        return true
    }

    private var mainWindow: NSWindow? {
        mainWindowController?.window
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let playPause = menu.addItem(
            withTitle: AudioPlayer.shared.isPlaying ? String(localized: "Pause") : String(localized: "Play"),
            action: #selector(togglePlayPause(_:)), keyEquivalent: ""
        )
        playPause.target = self
        let next = menu.addItem(withTitle: String(localized: "Next Track"), action: #selector(nextTrack(_:)), keyEquivalent: "")
        next.target = self
        let previous = menu.addItem(withTitle: String(localized: "Previous Track"), action: #selector(previousTrack(_:)), keyEquivalent: "")
        previous.target = self
        if let track = AudioPlayer.shared.currentTrack {
            menu.addItem(.separator())
            let love = menu.addItem(withTitle: String(localized: "Love \u{201C}\(track.title)\u{201D}"), action: #selector(toggleLove(_:)), keyEquivalent: "")
            love.target = self
        }
        return menu
    }

    private func startLibraryPipeline() {
        folderWatcher.onChange = {
            Task { await Self.reloadAndEnrich() }
        }
        folderWatcher.start(watching: LibraryRoot.current)

        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryRootChanged), name: LibraryRoot.didChange, object: nil
        )
        Task { await Self.reloadAndEnrich() }
    }

    /// Every rescan ends by asking the enrichment queue to look again: files that
    /// just arrived have no `enrichmentState` row, so they are due, and a pass
    /// that finds nothing due costs one `count(*)` and raises no surface.
    private static func reloadAndEnrich() async {
        await Library.shared.reload()
        await EnrichmentCoordinator.shared.resume()
    }

    private func observeAppEvents() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(paywallRequired), name: PurchaseManager.paywallRequired, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementsDidLoad), name: PurchaseManager.entitlementsDidLoad, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackUnavailable(_:)), name: RemoteAvailability.playbackUnavailable, object: nil
        )
    }

    @objc private func playbackUnavailable(_ notification: Notification) {
        guard let message = notification.userInfo?[RemoteAvailability.messageKey] as? String else { return }
        MacToast.show(message, style: .error, in: mainWindowController?.window)
    }

    /// Opens the Add Flaccy Server or Add Server sheet filled in from a `flaccy://server` link, a flaccy.link page on
    /// its song or album, or the page itself when the lookup cannot answer, and lands a widget click on what the
    /// widget showed.
    func application(_ application: NSApplication, open urls: [URL]) {
        openMusic(urls.filter(\.isFileURL))
        for url in urls where !url.isFileURL {
            #if !LEGACY_MAC_HANDOFF
            if let route = WidgetRoute(url: url) {
                Task { await MacWidgetRouteOpener.open(route, window: mainWindowController) }
                continue
            }
            #endif
            if let link = FlaccyLink(url: url) {
                openFlaccyLink(link)
                continue
            }
            guard let link = ParsedServerLink(url: url) else { continue }
            MidgarLog.info("Opened a server link", category: .ui)
            showServersSettings(link: link)
        }
    }

    /// Songs and folders opened from the Finder, dropped on the Dock icon or sent by another app join the library and
    /// play. The Finder can hand them over before the window exists on a cold launch; those wait for it.
    private func openMusic(_ urls: [URL]) {
        let music = OpenedMusic.ordered(AudioDropView.importable(urls))
        guard !music.isEmpty else { return }
        guard let window = mainWindowController else {
            musicOpenedBeforeLaunch += music
            return
        }
        window.showWindow(nil)
        window.importOpened(music)
    }

    private func openFlaccyLink(_ link: FlaccyLink) {
        Task { @MainActor in
            switch await FlaccyLinkService.shared.load(link) {
            case .found(let entity):
                present(link: link, entity: entity)
            case .missing, .unreachable:
                MacToast.show(
                    String(localized: "Couldn’t open this link. Check your connection and try again."),
                    style: .error,
                    in: mainWindowController?.window
                )
            }
        }
    }

    /// The page someone sent: a song or album already in this library opens on its own page with the
    /// shared song in view; anything else gets the page in a window of its own with the services.
    private func present(link: FlaccyLink, entity: FlaccyLinkEntity) {
        flaccyLinkWindow?.close()
        let content = FlaccyShareContent.opened(link: link, entity: entity)
        if revealInLibrary(content) { return }
        let play: (() -> Void)? = {
            if let track = content.libraryTrack {
                return { AudioPlayer.shared.play([track], startingAt: 0) }
            }
            if let album = content.libraryAlbum, !album.tracks.isEmpty {
                return {
                    let context = PlaybackContext(kind: .album, id: album.id, title: album.title, subtitle: album.artist)
                    AudioPlayer.shared.play(album.tracks, startingAt: 0, context: context)
                }
            }
            return nil
        }()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 660),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Flaccy"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: MacFlaccyLinkSheet(content: content, onPlay: play, onClose: { window.close() })
        )
        window.center()
        flaccyLinkWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Opens what a link names where it already lives: the album page, scrolled to the shared song.
    private func revealInLibrary(_ content: FlaccyShareContent) -> Bool {
        guard let album = content.libraryAlbum else { return false }
        let trackPath = content.libraryTrack.map { LibraryPathResolver.relativePath(for: $0.fileURL) }
        mainWindowController?.window?.makeKeyAndOrderFront(nil)
        LibraryNavigator.revealAlbum(title: album.title, artist: album.artist, trackPath: trackPath)
        return true
    }

    func showServersSettings(link: ParsedServerLink? = nil) {
        showSettings(nil)
        guard let tabs = settingsWindowController?.contentViewController as? SettingsTabViewController,
              let index = tabs.tabViewItems.firstIndex(where: { $0.viewController is ServersSettingsPane })
        else { return }
        tabs.selectedTabViewItemIndex = index
        guard let link, let pane = tabs.tabViewItems[index].viewController as? ServersSettingsPane else { return }
        DispatchQueue.main.async { pane.present(link: link) }
    }

    @objc private func appDidBecomeActive() {
        MacTheme.shared.reloadLibrary()
        RemoteLaunch.becameActive()
        LibraryRoot.shared.retryFallbackResolutionIfNeeded()
        Task { await FlaccyModelRegion.refresh() }
        Task {
            await MacRecapNotificationScheduler.shared.refreshSchedule()
        }
        MacTrialRunwayPresenter.refresh(in: mainWindowController?.window)
    }

    @objc private func entitlementsDidLoad() {
        MacTrialRunwayPresenter.refresh(in: mainWindowController?.window)
    }

    @objc private func libraryRootChanged() {
        folderWatcher.start(watching: LibraryRoot.current)
        let folder = LibraryRoot.current
        MacToast.show(
            String(localized: "Music folder: \(folder.lastPathComponent)"),
            style: .success, in: mainWindowController?.window
        )
        Task {
            await Self.reloadAndEnrich()
            self.reportEmptyFolderIfNeeded(folder)
        }
    }

    /// A folder the person chose that holds no music gets a word instead of silence: what Flaccy plays, and a way to pick again.
    private func reportEmptyFolderIfNeeded(_ folder: URL) {
        guard !LibraryRoot.shared.isUsingDefaultRoot, Library.shared.allTracks.isEmpty, LibraryRoot.current == folder,
              let window = mainWindowController?.window
        else { return }
        MidgarLog.notice("The chosen music folder holds no music", category: .content)
        let alert = NSAlert()
        alert.messageText = String(localized: "No music in \u{201C}\(folder.lastPathComponent)\u{201D}")
        alert.informativeText = String(localized: "Flaccy plays FLAC, ALAC, MP3, AAC, WAV and AIFF files, and found none in this folder or the folders inside it. Choose the folder your music is in. Music from the Music app is in Music \u{203A} Music \u{203A} Media.")
        alert.addButton(withTitle: String(localized: "Choose Another Folder\u{2026}"))
        alert.addButton(withTitle: String(localized: "OK"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.chooseMusicFolder(nil)
        }
    }

    /// Where the folder picker opens: the folder of a moved library, else the person's Music folder, where the Music app keeps
    /// its media. The sandbox hides the real home from the app's own paths, so it is read from the account.
    private static var initialMusicFolder: URL? {
        if let suggested = HandoffFolderPrompt.suggestedFolder { return suggested }
        guard let home = getpwuid(getuid())?.pointee.pw_dir.map({ String(cString: $0) }) else { return nil }
        return URL(fileURLWithPath: home, isDirectory: true).appending(path: "Music", directoryHint: .isDirectory)
    }

    private func notifyLibraryRootFallbackIfNeeded() {
        guard LibraryRoot.shared.isFallbackActive, !HandoffFolderPrompt.isPending,
              let window = mainWindowController?.window
        else { return }
        MidgarLog.notice("Library root offline at launch; prompting user", category: .content)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Music Folder Unavailable")
        alert.informativeText = String(localized: "Your music folder couldn't be reached — reconnect the drive to pick up where you left off, or choose a new folder. Your library, playlists and stats stay intact until it's back.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Choose New Folder…"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn {
                self?.chooseMusicFolder(nil)
            }
        }
    }

    private func libraryRootIsWritableForImport(in window: NSWindow?) -> Bool {
        guard !LibraryRoot.shared.isFallbackActive else {
            MacToast.show(String(localized: "Music folder unavailable — reconnect the drive or choose a new folder."), style: .error, in: window)
            return false
        }
        return true
    }

    @objc private func paywallRequired() {
        presentPaywall()
    }

    /// The single way the paywall appears. It never lands on the Debut — a
    /// request made while the showpiece is up waits for the surface to leave
    /// `.debut` and presents then — never stacks on itself, and waits for any
    /// other sheet to end rather than dropping the request, so a notification
    /// tap, the pill and a gated play all behave alike.
    func presentPaywall() {
        guard let windowController = mainWindowController,
              let host = windowController.contentViewController,
              let window = windowController.window
        else { return }
        windowController.showWindow(nil)
        NSApp.activate()
        guard MacLibrarySurfaceModel.shared.state.value.surface != .debut else {
            deferPaywallUntilDebutEnds()
            return
        }
        guard host.presentedViewControllers?.contains(where: { $0 is PaywallViewController }) != true else { return }
        guard window.sheets.isEmpty else {
            deferPaywallUntilSheetEnds(on: window)
            return
        }
        host.presentAsSheet(PaywallViewController())
    }

    private func deferPaywallUntilSheetEnds(on window: NSWindow) {
        guard deferredPaywallSheetObserver == nil else { return }
        MidgarLog.info("Paywall deferred until the current sheet ends", category: .purchases)
        deferredPaywallSheetObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndSheetNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.deferredPaywallSheetObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.deferredPaywallSheetObserver = nil
                }
                self.presentPaywall()
            }
        }
    }

    private func deferPaywallUntilDebutEnds() {
        guard deferredPaywall == nil else { return }
        MidgarLog.info("Paywall deferred until the Debut ends", category: .purchases)
        deferredPaywall = MacLibrarySurfaceModel.shared.state
            .map(\.surface)
            .filter { $0 != .debut }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.deferredPaywall = nil
                self?.presentPaywall()
            }
    }

    @objc func chooseMusicFolder(_ sender: Any?) {
        guard let window = mainWindowController?.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Use This Folder")
        panel.message = String(localized: "Flaccy indexes the folder in place, nothing copied or moved. Music from the Music app is in Music \u{203A} Music \u{203A} Media.")
        panel.directoryURL = Self.initialMusicFolder
        FunnelSignals.shared.noteAddMusicOpened()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else {
                FunnelSignals.shared.notePickerCancelled()
                return
            }
            do {
                try LibraryRoot.shared.chooseFolder(url)
                FunnelSignals.shared.noteFolderChosen()
            } catch {
                MidgarLog.error("Bookmark creation failed: \(error.localizedDescription)", category: .content)
                MacToast.show(String(localized: "Couldn't use \u{201C}\(url.lastPathComponent)\u{201D} as your music folder — macOS wouldn't grant Flaccy lasting access: \(error.localizedDescription)"), style: .error, in: window)
            }
        }
    }

    @objc func importFiles(_ sender: Any?) {
        guard let window = mainWindowController?.window else { return }
        guard libraryRootIsWritableForImport(in: window) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .folder]
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Copies files into Flaccy's library folder, preserving folder structure.")
        FunnelSignals.shared.noteAddMusicOpened()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, !panel.urls.isEmpty else {
                FunnelSignals.shared.notePickerCancelled()
                return
            }
            let urls = panel.urls
            let toast = MacToast.showImport(in: window)
            Task {
                let outcome = await Library.shared.importFiles(
                    from: urls,
                    progress: { toast.update($0) },
                    decideReplacements: { prompt in await ImportReplacementAlert.ask(prompt, in: window) }
                )
                toast.finish(reporting: outcome)
            }
        }
    }

    @objc func revealLibraryFolder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([LibraryRoot.current])
    }

    @objc func cleanUpLibrary(_ sender: Any?) {
        LibraryCleanup.run(in: mainWindowController?.window)
    }

    @objc func showSettings(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyShowSettings, object: nil)
        let controller = settingsWindowController ?? SettingsWindowController()
        settingsWindowController = controller
        controller.onClose = { [weak self] in self?.settingsWindowController = nil }
        controller.show()
    }

    /// Every download back at once, with the numbers in the alert: a promise about a quarter of a
    /// terabyte is only taken back with the space it frees named beside it.
    @objc func removeAllDownloads(_ sender: Any?) {
        let usage = RemoteDownloads.usage()
        guard usage.songs > 0, let window = mainWindowController?.window else {
            MacToast.show(RemoteCopy.downloadsRemoved(songs: 0, bytes: 0), style: .info, in: mainWindowController?.window)
            return
        }
        let alert = NSAlert()
        alert.messageText = RemoteCopy.removeAllDownloads
        alert.informativeText = RemoteCopy.downloadsFooter(usage)
        alert.addButton(withTitle: RemoteCopy.removeAllDownloads)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                let outcome = await RemoteDownloads.removeAll()
                MacToast.show(
                    RemoteCopy.downloadsRemoved(songs: outcome.songs, bytes: outcome.bytes),
                    style: .success, in: self?.mainWindowController?.window)
            }
        }
    }

    /// Opens Settings already on the Library pane, which is where everything the
    /// enrichment job reports lives.
    @objc func showLibrarySettings(_ sender: Any?) {
        showSettings(sender)
        guard let tabs = settingsWindowController?.contentViewController as? SettingsTabViewController,
              let index = tabs.tabViewItems.firstIndex(where: { $0.viewController is LibrarySettingsPane })
        else { return }
        tabs.selectedTabViewItemIndex = index
    }

    @objc func focusSearch(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyFocusSearch, object: nil)
    }

    @objc func togglePlayPause(_ sender: Any?) {
        AudioPlayer.shared.togglePlayPause()
    }

    @objc func nextTrack(_ sender: Any?) {
        AudioPlayer.shared.nextTrack()
    }

    @objc func previousTrack(_ sender: Any?) {
        AudioPlayer.shared.previousTrack()
    }

    @objc func toggleEqualizer(_ sender: Any?) {
        MacEqualizerWindowController.shared.toggle()
    }

    @objc func toggleShuffle(_ sender: Any?) {
        AudioPlayer.shared.toggleShuffle()
    }

    @objc func cycleRepeatMode(_ sender: Any?) {
        AudioPlayer.shared.cycleRepeatMode()
    }

    @objc func toggleLove(_ sender: Any?) {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        Task { _ = await LovedTracksService.shared.toggleLove(track: track) }
    }

    @objc func jumpToCurrentSong(_ sender: Any?) {
        guard AudioPlayer.shared.currentTrack != nil else {
            MidgarLog.info("Jump to current song: nothing is playing", category: .ui)
            MacToast.show(String(localized: "Nothing playing"), style: .info, in: mainWindowController?.window)
            return
        }
        NotificationCenter.default.post(
            name: .flaccyShowSection,
            object: nil,
            userInfo: [SectionNotificationKey.section: SidebarSection.songs.rawValue]
        )
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .flaccyJumpToCurrentSong, object: nil)
        }
    }

    @objc func increaseVolume(_ sender: Any?) {
        AudioPlayer.shared.volume = min(1, AudioPlayer.shared.volume + 0.0625)
    }

    @objc func decreaseVolume(_ sender: Any?) {
        AudioPlayer.shared.volume = max(0, AudioPlayer.shared.volume - 0.0625)
    }

    @objc func getInfo(_ sender: Any?) {
        MacTrackInfoViewController.presentForPlayingSong()
    }

    @objc func showSongVolume(_ sender: Any?) {
        MacSongVolumePresenter.presentForPlayingSong()
    }

    @objc func songLouder(_ sender: Any?) {
        MacSongVolumePresenter.nudgePlayingSong(by: 1)
    }

    @objc func songQuieter(_ sender: Any?) {
        MacSongVolumePresenter.nudgePlayingSong(by: -1)
    }

    @objc func showSection(_ sender: NSMenuItem) {
        NotificationCenter.default.post(
            name: .flaccyShowSection,
            object: nil,
            userInfo: [SectionNotificationKey.section: sender.tag]
        )
    }

    @objc func customizeHome(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyCustomizeHome, object: nil)
    }

    @objc func toggleQueue(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
    }

    @objc func toggleLyrics(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyToggleLyrics, object: nil)
    }

    @objc func toggleNowPlaying(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
    }

    @objc func zoomIn(_ sender: Any?) {
        _ = MacInterfaceScale.zoomIn()
    }

    @objc func zoomOut(_ sender: Any?) {
        _ = MacInterfaceScale.zoomOut()
    }

    @objc func zoomReset(_ sender: Any?) {
        _ = MacInterfaceScale.reset()
    }
}

extension MacAppDelegate: UNUserNotificationCenterDelegate {

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        if userInfo[MacRecapNotificationScheduler.destinationUserInfoKey] as? String
            == MacRecapNotificationScheduler.yearInMusicDestination {
            mainWindowController?.showWindow(nil)
            NSApp.activate()
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil,
                userInfo: [SectionNotificationKey.section: SidebarSection.yearInMusic.rawValue]
            )
            MidgarLog.info("Recap notification opened Year in Music", category: .general)
        } else if userInfo[TrialReminderScheduler.destinationUserInfoKey] as? String
            == TrialReminderScheduler.paywallDestination {
            MidgarLog.info("Trial reminder opened the paywall", category: .purchases)
            PurchaseManager.shared.requestPaywall()
        }
    }
}

extension MacAppDelegate: NSMenuItemValidation {

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleLove(_:)), #selector(showSongVolume(_:)), #selector(songLouder(_:)), #selector(songQuieter(_:)),
             #selector(getInfo(_:)):
            return AudioPlayer.shared.currentTrack != nil
        case #selector(togglePlayPause(_:)), #selector(nextTrack(_:)), #selector(previousTrack(_:)),
             #selector(toggleShuffle(_:)), #selector(cycleRepeatMode(_:)):
            return !AudioPlayer.shared.queue.isEmpty
        default:
            return true
        }
    }
}

#if DEBUG
/// Headless Stage B verification: `--b2-capture` walks every B2 surface with
/// seeded data and writes window PNGs plus Year in Music exports to /tmp;
/// `--b2-stress` opens and closes every surface three times so `leaks` can
/// prove nothing accumulates. DEBUG-only.
extension MacAppDelegate {

    private var stageBWindow: NSWindow? { mainWindowController?.window }

    func runStageBDriveIfRequested() {
        let capture = CommandLine.arguments.contains("--b2-capture")
        let stress = CommandLine.arguments.contains("--b2-stress")
        guard capture || stress else { return }
        Task { [weak self] in
            guard let self else { return }
            await self.stageBWaitForLibrary()
            AudioPlayer.shared.volume = 0.02
            let hero = Library.shared.albums.first { $0.title == "Parallax Hours" } ?? Library.shared.albums.first
            if let hero, !hero.tracks.isEmpty {
                let heroIndex = hero.tracks.firstIndex { $0.title == "Slow Machine" } ?? 0
                AudioPlayer.shared.play(hero.tracks, startingAt: heroIndex)
                try? await Task.sleep(for: .seconds(1))
                AudioPlayer.shared.seek(to: 58)
            }
            try? await Task.sleep(for: .seconds(2))
            if stress {
                await self.stageBStress()
            }
            if capture {
                await self.stageBCapture()
            }
            MidgarLog.info("StageBDrive: complete", category: .general)
        }
    }

    private func stageBWaitForLibrary() async {
        var attempts = 0
        while Library.shared.albums.isEmpty, attempts < 60 {
            try? await Task.sleep(for: .milliseconds(500))
            attempts += 1
        }
    }

    private func stageBCapture() async {
        let sections: [(SidebarSection, String)] = [
            (.charts, "charts"), (.yearInMusic, "yim"), (.wantlist, "wantlist"), (.listeningGuide, "guide"),
        ]
        for (section, name) in sections {
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil,
                userInfo: [SectionNotificationKey.section: section.rawValue]
            )
            try? await Task.sleep(for: .seconds(name == "charts" ? 5 : 3))
            stageBCaptureWindow(stageBWindow, name: name)
        }

        NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
        try? await Task.sleep(for: .seconds(2))
        stageBCaptureWindow(stageBWindow, name: "queue-inspector")
        let root = mainWindowController?.contentViewController as? RootContainerViewController
        stageBCaptureView(root?.splitViewController.inspectorContentView, name: "queue-inspector-panel")
        NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)

        AudioPlayer.shared.setSleepTimer(minutes: 15)
        try? await Task.sleep(for: .seconds(2))
        stageBCaptureWindow(stageBWindow, name: "transport-sleep")
        MidgarLog.info("StageBDrive: sleep timer remaining after 2s = \(AudioPlayer.shared.sleepTimerRemaining ?? -1)", category: .playback)

        NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
        try? await Task.sleep(for: .seconds(3))
        stageBCaptureWindow(stageBWindow, name: "nowplaying")
        NotificationCenter.default.post(name: .flaccyToggleLyrics, object: nil)
        try? await Task.sleep(for: .seconds(3))
        stageBCaptureWindow(stageBWindow, name: "nowplaying-lyrics")
        NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
        try? await Task.sleep(for: .seconds(2))
        stageBCaptureWindow(stageBWindow, name: "nowplaying-queue")
        NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
        try? await Task.sleep(for: .seconds(1))
        AudioPlayer.shared.cancelSleepTimer()

        showSettings(nil)
        try? await Task.sleep(for: .seconds(2))
        if let tabController = settingsTabController() {
            MidgarLog.info("StageBDrive: settings window frame \(settingsWindow()?.frame ?? .zero), tab view subviews \(tabController.view.subviews.count)", category: .general)
            for (index, name) in ["settings-general", "settings-lastfm", "settings-recap", "settings-library", "settings-about"].enumerated() {
                tabController.selectedTabViewItemIndex = index
                try? await Task.sleep(for: .seconds(1))
                stageBCaptureView(tabController.tabViewItems[index].viewController?.view, name: name)
            }
        }
        settingsWindow()?.close()

        mainWindowController?.contentViewController?.presentAsSheet(PaywallViewController())
        try? await Task.sleep(for: .seconds(3))
        stageBCaptureWindow(stageBWindow?.sheets.first ?? stageBWindow, name: "paywall")
        dismissPresentedSheets()
        try? await Task.sleep(for: .seconds(1))

        stageBExportYearInMusic()
        await stageBVerifyScrobble()
    }

    private func stageBVerifyScrobble() async {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let before = (try? DatabaseManager.shared.scrobbleCountInRange(from: dayStart, to: .distantFuture)) ?? -1
        let duration = AudioPlayer.shared.duration
        AudioPlayer.shared.seek(to: max(0, duration - 30))
        try? await Task.sleep(for: .seconds(4))
        let after = (try? DatabaseManager.shared.scrobbleCountInRange(from: dayStart, to: .distantFuture)) ?? -1
        MidgarLog.info("StageBDrive: scrobble eligibility check — rows today before=\(before) after=\(after) (duration \(duration))", category: .playback)
    }

    private func stageBStress() async {
        for round in 1...3 {
            MidgarLog.info("StageBDrive: stress round \(round)", category: .general)
            for section in [SidebarSection.charts, .yearInMusic, .wantlist, .listeningGuide, .albums] {
                NotificationCenter.default.post(
                    name: .flaccyShowSection, object: nil,
                    userInfo: [SectionNotificationKey.section: section.rawValue]
                )
                try? await Task.sleep(for: .seconds(1))
            }
            NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
            try? await Task.sleep(for: .seconds(1))
            NotificationCenter.default.post(name: .flaccyToggleLyrics, object: nil)
            try? await Task.sleep(for: .milliseconds(700))
            NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
            try? await Task.sleep(for: .milliseconds(700))
            NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
            try? await Task.sleep(for: .milliseconds(700))
            NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
            try? await Task.sleep(for: .milliseconds(700))
            NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
            try? await Task.sleep(for: .milliseconds(500))
            showSettings(nil)
            try? await Task.sleep(for: .milliseconds(800))
            settingsWindow()?.close()
            mainWindowController?.contentViewController?.presentAsSheet(PaywallViewController())
            try? await Task.sleep(for: .milliseconds(900))
            dismissPresentedSheets()
            try? await Task.sleep(for: .milliseconds(600))
        }
        MidgarLog.info("StageBDrive: stress complete", category: .general)
    }

    private func settingsWindow() -> NSWindow? {
        settingsWindowController?.window
    }

    private func settingsTabController() -> SettingsTabViewController? {
        settingsWindowController?.contentViewController as? SettingsTabViewController
    }

    private func dismissPresentedSheets() {
        guard let host = mainWindowController?.contentViewController else { return }
        for presented in host.presentedViewControllers ?? [] {
            host.dismiss(presented)
        }
    }

    private func stageBCaptureView(_ view: NSView?, name: String) {
        guard let view else {
            MidgarLog.error("StageBDrive: no view for \(name)", category: .general)
            return
        }
        view.layoutSubtreeIfNeeded()
        let scale = view.window?.backingScaleFactor ?? 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = view.bounds.size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.flaccyWindowBackground.setFill()
            view.bounds.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        view.displayIgnoringOpacity(view.bounds, in: context)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let path = NSTemporaryDirectory() + "flaccy-b2-\(name).png"
        do {
            try data.write(to: URL(fileURLWithPath: path))
            MidgarLog.info("StageBDrive: captured \(path) (\(view.bounds.size))", category: .general)
        } catch {
            MidgarLog.error("StageBDrive: write failed for \(name): \(error.localizedDescription)", category: .general)
        }
    }

    private func stageBCaptureWindow(_ window: NSWindow?, name: String) {
        window?.contentView?.layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        guard let view = window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            MidgarLog.error("StageBDrive: capture failed for \(name)", category: .general)
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let path = NSTemporaryDirectory() + "flaccy-b2-\(name).png"
        do {
            try data.write(to: URL(fileURLWithPath: path))
            MidgarLog.info("StageBDrive: captured \(path)", category: .general)
        } catch {
            MidgarLog.error("StageBDrive: write failed for \(name): \(error.localizedDescription)", category: .general)
        }
    }

    private func stageBExportYearInMusic() {
        let year = Calendar.current.component(.year, from: Date())
        let data = YearInMusicService.shared.compute(year: year)
        guard data.hasContent else {
            MidgarLog.error("StageBDrive: no YIM data to export", category: .general)
            return
        }
        let artwork = StoryArtwork.resolve(for: data)
        let seed = data.topArtists.first.map { "\($0.name)\(year)" } ?? "flaccy\(year)"
        let theme = StoryTheme.all(seedPalette: ArtworkPaletteExtractor.fallbackPalette(seed: seed))[0]
        for (format, suffix) in [(StoryFormat.story, "story"), (.post, "post")] {
            for slide in StorySlide.allCases {
                guard let image = StoryCardRenderer.makeImage(
                    slide: slide, data: data, artwork: artwork, theme: theme, format: format
                ), let png = image.pngData() else { continue }
                let path = NSTemporaryDirectory() + "flaccy-b2-yim-\(slide.displayName.lowercased().replacingOccurrences(of: " ", with: "-"))-\(suffix).png"
                try? png.write(to: URL(fileURLWithPath: path))
                MidgarLog.info("StageBDrive: exported \(path)", category: .general)
            }
        }
        if let recap = ChartsViewModelSnapshotForDrive() {
            let palette = ArtworkPaletteExtractor.fallbackPalette(seed: "drive")
            if let card = RecapShareCardRenderer.makeImage(data: recap, palette: palette),
               let png = card.pngData() {
                let cardPath = NSTemporaryDirectory() + "flaccy-b2-recap-card.png"
                try? png.write(to: URL(fileURLWithPath: cardPath))
                MidgarLog.info("StageBDrive: exported \(cardPath)", category: .general)
            }
        }
    }

    private func ChartsViewModelSnapshotForDrive() -> RecapData? {
        let metrics = LastFMStatsService.shared.recapMetrics(period: .allTime)
        return RecapData(
            userInfo: nil, period: .allTime,
            totalPlays: metrics.totalPlays, totalMinutes: metrics.totalMinutes,
            topArtists: metrics.topArtists, topAlbums: metrics.topAlbums, topTracks: metrics.topTracks,
            listeningClock: metrics.listeningClock, streak: metrics.streakDays,
            heatmap: metrics.heatmap, persona: metrics.persona
        )
    }
}
#endif
