import AppKit
import SwiftUI
import FlaccyCore
import MidgarCore
import MidgarPortal
import MidgarStage
import Combine
import UniformTypeIdentifiers
import UserNotifications

@main
final class MacAppDelegate: NSObject, NSApplicationDelegate {

    private static let delegate = MacAppDelegate()

    private(set) var mainWindowController: MainWindowController?
    private let folderWatcher = FolderWatcher()
    private let folderReturns = FolderReturnObserver()
    private(set) var settingsWindowController: SettingsWindowController?
    private let menuBarExtra = MenuBarExtraController()
    private let trialAccessory = TrialStatusAccessoryController()
    private let syncAccessory = SyncTitlebarAccessoryController()
    private var deferredPaywall: AnyCancellable?
    private var deferredPaywallSheetObserver: NSObjectProtocol?
    private var flaccyLinkWindow: NSWindow?
    private var musicOpenedBeforeLaunch: [URL] = []
    /// The word that the music folder is not there, while it is up, which its return takes back.
    private var offlineAlert: NSAlert?
    private lazy var joinAlert = MacServerJoinAlert { [weak self] in self?.mainWindowController?.window }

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
        ReviewPrompt.start()
        MidgarLog.info("Flaccy for Mac launched (root: \(LibraryRoot.current.path))", category: .general)
        guard openLibrary() else { return NSApp.terminate(nil) }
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
        DiskCaches.keepTidy()
        installPlayOnNotices()
        joinAlert.start()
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
        SeekExercise.runIfRequested()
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
        #if DEBUG
        MidgarPassDoor.rehearse()
        #endif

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
        MacFloatingLyrics.shared.start()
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

    /// Opens the library before anything uses it. While it cannot be opened an alert says why, and false means that the
    /// person would rather quit than try again.
    private func openLibrary() -> Bool {
        var isOpen = LibraryGate.shared.open()
        while !isOpen {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = ClosedLibraryCopy.title
            alert.informativeText = ClosedLibraryCopy.message(LibraryGate.shared.obstacle)
            alert.addButton(withTitle: String(localized: "Try Again"))
            alert.addButton(withTitle: String(localized: "Quit Flaccy"))
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            isOpen = LibraryGate.shared.tryAgain()
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard LibraryGate.shared.isOpen, MacServerSync.shared.needsGracefulShutdown else { return .terminateNow }
        MidgarLog.info("Quit requested; stopping the library server first", category: .sync)
        Task {
            await MacServerSync.shared.shutDown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard LibraryGate.shared.isOpen else { return }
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

    /// Music picked up from another device through Handoff, or a flaccy.link page opened in the app.
    func application(
        _ application: NSApplication, continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == PlayOnHandoff.activityType else {
            guard userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL else { return false }
            LibraryGate.shared.whenOpen { [self] in open(links: [url]) }
            return true
        }
        LibraryGate.shared.whenOpen { PlayOnHandoff.shared.take(userActivity) }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard LibraryGate.shared.isOpen else { return nil }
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
        if let playOn = MacPlayOnMenu.item() {
            menu.addItem(.separator())
            menu.addItem(playOn)
        }
        return menu
    }

    private func startLibraryPipeline() {
        folderWatcher.onChange = { isStillChanging in
            Task { await Self.reloadAndEnrich(whileSongsArrive: isStillChanging) }
        }
        folderWatcher.start(watching: LibraryRoot.current)
        folderReturns.start()

        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryRootChanged), name: LibraryRoot.didChange, object: nil
        )
        Task { await Self.reloadAndEnrich() }
    }

    /// Every rescan ends by asking the enrichment queue to look again: files that
    /// just arrived have no `enrichmentState` row, so they are due, and a pass
    /// that finds nothing due costs one `count(*)` and raises no surface. While
    /// songs are still being copied in it waits for the rest of their albums.
    private static func reloadAndEnrich(whileSongsArrive: Bool = false) async {
        await Library.shared.reload(leavingFreshFiles: whileSongsArrive)
        await Library.shared.resumeLookups()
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

    /// Opens the letter a friend's pass or gift is, the Add Flaccy Server or Add Server sheet filled in from a `flaccy://server` link, a flaccy.link page on
    /// its song or album, or the page itself when the lookup cannot answer, and lands a widget click on what the
    /// widget showed. A link that comes ahead of the library waits for it.
    func application(_ application: NSApplication, open urls: [URL]) {
        openMusic(urls.filter(\.isFileURL))
        LibraryGate.shared.whenOpen { [self] in open(links: urls.filter { !$0.isFileURL }) }
    }

    private func open(links: [URL]) {
        for url in links {
            if MidgarPassDoor.open(url, from: mainWindowController?.contentViewController) {
                MidgarLog.info("Opened a friend's pass or gift", category: .ui)
                continue
            }
            #if !LEGACY_MAC_HANDOFF
            if let route = WidgetRoute(url: url) {
                Task { await MacWidgetRouteOpener.open(route, window: mainWindowController) }
                continue
            }
            #endif
            if DiscoverLink.matches(url) {
                openDiscover()
                continue
            }
            if let link = FlaccyLink(url: url) {
                openFlaccyLink(link)
                continue
            }
            guard let link = ParsedServerLink(url: url) else { continue }
            MidgarLog.info("Opened a server link", category: .ui)
            showServersSettings(link: link)
        }
    }

    /// Shows Discover in the window, where the day's album is.
    private func openDiscover() {
        MidgarLog.info("Opened a link to Discover", category: .ui)
        mainWindowController?.showWindow(nil)
        LibraryNavigator.show(.discover)
    }

    /// Songs and folders opened from the Finder, dropped on the Dock icon or sent by another app join the library and
    /// play, and a playlist opens as one of the library's own. The Finder can hand them over before the window exists on a
    /// cold launch; those wait for it.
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
        MidgarPassDoor.presentInvitation(from: mainWindowController?.contentViewController)
    }

    @objc private func entitlementsDidLoad() {
        MacTrialRunwayPresenter.refresh(in: mainWindowController?.window)
    }

    @objc private func libraryRootChanged() {
        if let alert = offlineAlert { alert.window.sheetParent?.endSheet(alert.window) }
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
        alert.informativeText = String(localized: "Flaccy plays \(ImportOutcomeCopy.playableFormats) files, and found none in this folder or the folders inside it. Choose the folder your music is in. Music from the Music app is in Music \u{203A} Music \u{203A} Media.")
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

    /// A drive that is only slow to answer, or a network drive that is being connected, is given a while before the person is
    /// told that the music folder is not there.
    private func notifyLibraryRootFallbackIfNeeded() {
        guard LibraryRoot.shared.isFallbackActive, !HandoffFolderPrompt.isPending else { return }
        Task {
            for _ in 0..<30 where LibraryRoot.shared.isLookingForFolder { try? await Task.sleep(for: .milliseconds(500)) }
            guard LibraryRoot.shared.isFallbackActive, let window = mainWindowController?.window else { return }
            showOfflineAlert(in: window)
        }
    }

    private func showOfflineAlert(in window: NSWindow) {
        MidgarLog.notice("Library root offline at launch; prompting user", category: .content)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Music Folder Unavailable")
        alert.informativeText = String(localized: "Your music folder couldn't be reached — reconnect the drive to pick up where you left off, or choose a new folder. Your library, playlists and stats stay intact until it's back.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Choose New Folder…"))
        offlineAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.offlineAlert = nil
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
    /// tap, the pill, the ribbon and a gated play all behave alike.
    func presentPaywall(placement: MidgarSignal.Placement = .paywall) {
        guard let windowController = mainWindowController,
              let host = windowController.contentViewController,
              let window = windowController.window
        else { return }
        windowController.showWindow(nil)
        NSApp.activate()
        guard MacLibrarySurfaceModel.shared.state.value.surface != .debut else {
            deferPaywallUntilDebutEnds(placement)
            return
        }
        guard host.presentedViewControllers?.contains(where: { $0 is PaywallViewController }) != true else { return }
        guard window.sheets.isEmpty else {
            deferPaywallUntilSheetEnds(on: window, placement)
            return
        }
        let paywall = PaywallViewController()
        paywall.placement = placement
        host.presentAsSheet(paywall)
    }

    private func deferPaywallUntilSheetEnds(on window: NSWindow, _ placement: MidgarSignal.Placement) {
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
                self.presentPaywall(placement: placement)
            }
        }
    }

    private func deferPaywallUntilDebutEnds(_ placement: MidgarSignal.Placement) {
        guard deferredPaywall == nil else { return }
        MidgarLog.info("Paywall deferred until the Debut ends", category: .purchases)
        deferredPaywall = MacLibrarySurfaceModel.shared.state
            .map(\.surface)
            .filter { $0 != .debut }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.deferredPaywall = nil
                self?.presentPaywall(placement: placement)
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
        panel.allowedContentTypes = [.audio, .folder] + PlaylistImporter.contentTypes
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Copies files into Flaccy's library folder, preserving folder structure.")
        FunnelSignals.shared.noteAddMusicOpened()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, !panel.urls.isEmpty else {
                FunnelSignals.shared.notePickerCancelled()
                return
            }
            let (playlists, music) = PlaylistImporter.split(panel.urls)
            guard !music.isEmpty else { return MacPlaylistImport.run(playlists, in: window) }
            let toast = MacToast.showImport(in: window)
            Task {
                async let files = PlaylistImporter.read(playlists)
                let outcome = await Library.shared.importFiles(
                    from: music,
                    progress: { toast.update($0) },
                    decideReplacements: { prompt in await ImportReplacementAlert.ask(prompt, in: window) }
                )
                toast.finish(reporting: outcome)
                await MacPlaylistImport.finish(await files, after: outcome, in: window)
            }
        }
    }

    @objc func importPlaylist(_ sender: Any?) {
        MacPlaylistImport.choose(in: mainWindowController?.window)
    }

    @objc func revealLibraryFolder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([LibraryRoot.current])
    }

    @objc func cleanUpLibrary(_ sender: Any?) {
        LibraryCleanup.run(in: mainWindowController?.window)
    }

    /// Shows what Play On says (music arriving, a move that failed) as a toast in the main window.
    private func installPlayOnNotices() {
        PlayOnService.shared.present = { [weak self] message, style in
            let toast: MacToast.Style = switch style {
            case .info: .info
            case .success: .success
            case .error: .error
            }
            MacToast.show(message, style: toast, in: self?.mainWindowController?.window)
        }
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
        if !PreviewPlayer.shared.obey(.toggle) { AudioPlayer.shared.togglePlayPause() }
    }

    @objc func nextTrack(_ sender: Any?) {
        if !PreviewPlayer.shared.obey(.next) { AudioPlayer.shared.nextTrack() }
    }

    @objc func previousTrack(_ sender: Any?) {
        if !PreviewPlayer.shared.obey(.previous) { AudioPlayer.shared.previousTrack() }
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

    @objc func editArtwork(_ sender: Any?) {
        MacArtworkEditor.presentForPlayingSong()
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

    @objc func toggleFloatingLyrics(_ sender: Any?) {
        MacFloatingLyrics.shared.toggle()
    }

    @objc func toggleBehindTheSong(_ sender: Any?) {
        NotificationCenter.default.post(name: .flaccyToggleBehindTheSong, object: nil)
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
             #selector(getInfo(_:)), #selector(editArtwork(_:)):
            return AudioPlayer.shared.currentTrack != nil
        case #selector(togglePlayPause(_:)), #selector(nextTrack(_:)), #selector(previousTrack(_:)):
            return PreviewPlayer.shared.current != nil || !AudioPlayer.shared.queue.isEmpty
        case #selector(toggleFloatingLyrics(_:)):
            menuItem.state = MacFloatingLyrics.shared.isOn ? .on : .off
            return MacFloatingLyrics.shared.isOn || AudioPlayer.shared.currentTrack != nil
        case #selector(toggleShuffle(_:)), #selector(cycleRepeatMode(_:)):
            return !AudioPlayer.shared.queue.isEmpty
        default:
            return true
        }
    }
}
