import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore

/// Headless verification harness for development builds: launched with
/// `--exercise-transport`, it waits for the library, then drives the exact
/// code paths the transport bar uses — play, seek, pause, resume, next,
/// window resize — so an agent can validate playback and hunt leaks without
/// clicking. Compiled out of Release entirely.
enum DebugDrive {

    static func runIfRequested(window: NSWindow?) {
        if CommandLine.arguments.contains("--memory-audit") {
            Task { await MemoryAudit.run(window: window) }
        }
        if let layout = value(after: "--detail-layout") {
            UserDefaults.standard.set(layout, forKey: TrackPageSongs.layoutKey)
        }
        DebugStatsDrive.runIfRequested()
        DebugArtworkDrive.runIfRequested(window: window)
        DebugSmartPlaylistDrive.runIfRequested(window: window)
        DebugServerMoveDrive.runIfRequested(window: window)
        ServerMoveExercise.runIfRequested()
        PlayOnExercise.runIfRequested()
        LocalMusicRemovalExercise.runIfRequested()
        if let target = value(after: "--dump-log") {
            Task {
                try? await Task.sleep(for: .seconds(8))
                dumpLog(to: target)
            }
        }
        if CommandLine.arguments.contains("--capture-window") {
            Task {
                try? await Task.sleep(for: .seconds(3))
                capture(window: window, name: "flaccy-window")
            }
        }
        if let shot = plannedShot() {
            Task {
                await drive(shot: shot, window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-library") {
            Task {
                await exerciseLibrary(window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-sidebar-search") {
            Task {
                await exerciseSidebarSearch(window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-songs") {
            Task {
                await exerciseSongs(window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-import") {
            Task {
                await exerciseFolderImport()
            }
        }
        if let paths = value(after: "--open-files") {
            Task {
                await openFiles(paths, window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-zoom") {
            Task {
                await exerciseZoom(window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-onboarding") {
            Task {
                await exerciseOnboarding(window: window)
            }
        }
        if let folder = value(after: "--exercise-first-folder") {
            Task {
                await exerciseFirstFolder(folder, window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-home") {
            DebugHomeDrive.exercise()
        }
        if CommandLine.arguments.contains("--exercise-player-panels") {
            Task {
                await exercisePlayerPanels(window: window)
            }
        }
        if CommandLine.arguments.contains("--exercise-stack") {
            Task {
                await exerciseStack(window: window)
            }
        }
        DebugEmbeddedServerDrive.runIfRequested()
        DebugPanelDrive.runIfRequested(window: window)
        DebugShareLibraryDrive.runIfRequested(window: window)
        ServerSyncExercise.runIfRequested()
        ServerSyncReseedExercise.runIfRequested()
        guard CommandLine.arguments.contains("--exercise-transport") else { return }
        MidgarLog.info("DebugDrive: transport exercise armed", category: .general)
        Task {
            await exercise(window: window)
        }
    }

    enum Shot {
        case section(SidebarSection)
        case album(String)
        case artist(String)
        case genre(String)
        case onboarding
        case legacyMove
        case nowPlaying
        case player(String)
        case playlistDetail(String)
        case nowPlayingLyrics
        case floatingLyrics
        case lyricShare
        case lyricMeaning(line: Int?)
        case makePlaylist(request: String?)
        case queuePanel(deep: Bool)
        case behindTheSong(scene: String?)
        case settings(paneIndex: Int)
        case addFlaccyServerSheet
        case paywall
        case equalizer(String)
        case stats(ChartPeriod)
        case chartShare(ChartShareKind)
        case songs(SongsTableViewModel.Filter, ChartPeriod?)
        case home(String)
        case songVolume
        case guideCard(Int)
        case trackInfo(album: Bool)
        case playOn
        case discover(String)
    }

    static func plannedShot() -> Shot? {
        if let variant = DebugHomeDrive.variant { return .home(variant) }
        if CommandLine.arguments.contains("--shot-onboarding") { return .onboarding }
        if CommandLine.arguments.contains("--shot-legacy-move") { return .legacyMove }
        if CommandLine.arguments.contains("--shot-paywall") { return .paywall }
        if CommandLine.arguments.contains("--shot-song-volume") { return .songVolume }
        if CommandLine.arguments.contains("--shot-play-on") { return .playOn }
        if let screen = value(after: "--shot-discover") { return .discover(screen) }
        if CommandLine.arguments.contains("--shot-track-info") { return .trackInfo(album: value(after: "--shot-track-info") == "album") }
        if CommandLine.arguments.contains("--shot-playlists") { return .section(.playlists) }
        if let name = value(after: "--shot-playlist") { return .playlistDetail(name) }
        if CommandLine.arguments.contains("--shot-lyric-share") { return .lyricShare }
        if let line = value(after: "--shot-lyric-meaning") { return .lyricMeaning(line: Int(line)) }
        if CommandLine.arguments.contains(makePlaylistFlag) { return .makePlaylist(request: makePlaylistRequest) }
        if let state = value(after: "--shot-player") { return .player(state) }
        if CommandLine.arguments.contains("--shot-nowplaying-lyrics") { return .nowPlayingLyrics }
        if CommandLine.arguments.contains("--shot-floating-lyrics") { return .floatingLyrics }
        if CommandLine.arguments.contains("--shot-nowplaying") { return .nowPlaying }
        if CommandLine.arguments.contains("--shot-behind-the-song") { return .behindTheSong(scene: value(after: "--shot-behind-the-song")) }
        if CommandLine.arguments.contains("--shot-queue-deep") { return .queuePanel(deep: true) }
        if CommandLine.arguments.contains("--shot-queue") { return .queuePanel(deep: false) }
        if let scene = value(after: "--shot-equalizer") { return .equalizer(scene) }
        if let kind = value(after: "--shot-chart-share") { return .chartShare(ChartShareKind(rawValue: kind) ?? .artists) }
        if let period = value(after: "--shot-stats") { return .stats(ChartPeriod(rawValue: period) ?? .week) }
        if let filter = value(after: "--shot-songs").flatMap(SongsTableViewModel.Filter.init(rawValue:)) {
            return .songs(filter, value(after: "--songs-range").flatMap(ChartPeriod.init(rawValue:)))
        }
        if let pane = value(after: "--shot-settings") { return .settings(paneIndex: Int(pane) ?? 0) }
        if CommandLine.arguments.contains("--shot-add-flaccy-server") { return .addFlaccyServerSheet }
        if let card = value(after: "--shot-guide-card") { return .guideCard(Int(card) ?? 0) }
        if let name = value(after: "--shot-section") {
            let section: SidebarSection? = switch name {
            case "discover": .discover
            case "albums": .albums
            case "songs": .songs
            case "artists": .artists
            case "genres": .genres
            case "playlists": .playlists
            case "wantlist": .wantlist
            case "charts": .charts
            case "yearinmusic": .yearInMusic
            case "guide": .listeningGuide
            default: nil
            }
            if let section { return .section(section) }
        }
        if let title = value(after: "--shot-album") { return .album(title) }
        if let artist = value(after: "--shot-artist") { return .artist(artist) }
        if let genre = value(after: "--shot-genre") { return .genre(genre) }
        return nil
    }

    /// Copies the sandboxed file log somewhere a shell can read it — TCC keeps
    /// `~/Library/Containers` closed to Terminal, so headless verification asks
    /// the app to hand its own log out.
    static func dumpLog(to path: String) {
        let destination = URL(fileURLWithPath: path)
        try? FileManager.default.removeItem(at: destination)
        do {
            MidgarLog.flush()
            guard let current = MidgarLog.logFileURLs.first else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.copyItem(at: current, to: destination)
            MidgarLog.info("DebugDrive: log dumped to \(path)", category: .general)
        } catch {
            MidgarLog.error("DebugDrive: log dump failed: \(error.localizedDescription)", category: .general)
        }
    }

    static func value(after flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag),
              index + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[index + 1]
    }

    static func drive(shot: Shot, window: NSWindow?) async {
        if case .home(let variant) = shot {
            await DebugHomeDrive.run(variant: variant, window: window)
            return
        }
        if case .onboarding = shot {
            try? await Task.sleep(for: .seconds(3))
            capture(window: window, name: "flaccy-shot-onboarding")
            return
        }
        if case .legacyMove = shot {
            try? await Task.sleep(for: .seconds(6))
            captureSheet(of: window, name: "flaccy-shot-legacy-move")
            return
        }
        if case .songVolume = shot {
            await DebugSongVolumeShot.run(window: window)
            return
        }
        if case .trackInfo(let wholeAlbum) = shot {
            await shootTrackInfo(album: wholeAlbum, window: window)
            return
        }
        if case .playOn = shot {
            await shootPlayOn(window: window)
            return
        }
        if case .discover(let screen) = shot {
            await shootDiscover(screen, window: window)
            return
        }
        var attempts = 0
        while Library.shared.albums.isEmpty, attempts < 40 {
            try? await Task.sleep(for: .milliseconds(500))
            attempts += 1
        }
        try? await Task.sleep(for: .seconds(1))
        let name: String
        switch shot {
        case .section(let section):
            if section == .playlists {
                seedDemoPlaylists()
                if CommandLine.arguments.contains("--custom-cover") {
                    DebugArtworkDrive.seedCustomCover(forPlaylistNamed: "Late Shift")
                }
            }
            startHeroPlayback()
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil,
                userInfo: [SectionNotificationKey.section: section.rawValue]
            )
            if CommandLine.arguments.contains("--scroll-bottom") {
                try? await Task.sleep(for: .seconds(3))
                scrollPageToItsEnd(in: window)
            }
            name = "flaccy-shot-\(section.title.lowercased().replacingOccurrences(of: " ", with: "-"))"
        case .guideCard(let card):
            ListeningGuideFocus.open(card: card)
            try? await Task.sleep(for: .seconds(2))
            name = "flaccy-shot-guide-card-\(card)"
        case .album(let title):
            startHeroPlayback()
            try? await Task.sleep(for: .seconds(2))
            if let album = Library.shared.albums.first(where: { $0.title == title }) {
                LibraryNavigator.revealAlbum(title: album.title, artist: album.artist)
            } else {
                MidgarLog.error("DebugDrive: album not found: \(title)", category: .general)
            }
            await driveDetailPage(window: window)
            name = "flaccy-shot-album"
        case .artist(let artist):
            startHeroPlayback()
            try? await Task.sleep(for: .seconds(2))
            LibraryNavigator.revealArtist(artist, mbid: value(after: "--shot-artist-mbid"))
            try? await Task.sleep(for: .seconds(8))
            if let page: ArtistDetailViewController = findController(in: window?.contentViewController) {
                capture(window: window, name: "flaccy-shot-artist-0")
                var stop = 1
                while page.debugScrollOnePage() {
                    try? await Task.sleep(for: .seconds(1.5))
                    capture(window: window, name: "flaccy-shot-artist-\(stop)")
                    stop += 1
                }
                page.debugScrollToTop()
                try? await Task.sleep(for: .seconds(1))
            }
            name = "flaccy-shot-artist"
        case .genre(let genre):
            startHeroPlayback()
            try? await Task.sleep(for: .seconds(2))
            let genres = LibraryGenres.items(Library.shared.albums)
            if let match = genres.first(where: { $0.key == Genres.key(genre) }) ?? genres.max(by: { $0.albumCount < $1.albumCount }) {
                LibraryNavigator.revealGenre(key: match.key)
            }
            name = "flaccy-shot-genre"
        case .playlistDetail(let playlistName):
            seedDemoPlaylists()
            if CommandLine.arguments.contains("--custom-cover") {
                DebugArtworkDrive.seedCustomCover(forPlaylistNamed: playlistName)
            }
            startHeroPlayback()
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil,
                userInfo: [SectionNotificationKey.section: SidebarSection.playlists.rawValue]
            )
            try? await Task.sleep(for: .seconds(1))
            if let record = try? DatabaseManager.shared.fetchAllPlaylists()
                .first(where: { $0.name == playlistName }) {
                findStack(window: window)?.push(PlaylistDetailViewController(playlist: record))
            } else {
                MidgarLog.error("DebugDrive: playlist not found: \(playlistName)", category: .general)
            }
            await driveDetailPage(window: window)
            name = "flaccy-shot-playlist-detail"
        case .nowPlaying:
            startHeroPlayback()
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
            if await DebugArtworkDrive.reachForPencil(value(after: "--shot-nowplaying"), window: window) {
                captureSheet(of: window, name: "flaccy-shot-nowplaying-artwork")
                return
            }
            name = "flaccy-shot-nowplaying"
        case .player(let state):
            name = await drivePlayer(state, window: window)
        case .nowPlayingLyrics:
            // The panels persist now, so a shot has to state its own starting point.
            NowPlayingLayout.lyricsShown = false
            NowPlayingLayout.queueShown = false
            NowPlayingLayout.swapSides = CommandLine.arguments.contains("--swap")
            if CommandLine.arguments.contains("--deep") {
                startDeepPlayback()
            } else {
                let untimed = value(after: "--shot-nowplaying-lyrics") == "untimed"
                startHeroPlayback(of: untimed ? ScreenshotSeeder.untimedTrack : ScreenshotSeeder.heroTrack)
            }
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(name: .flaccyToggleNowPlaying, object: nil)
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(name: .flaccyToggleLyrics, object: nil)
            NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
            try? await Task.sleep(for: .seconds(2))
            name = "flaccy-shot-nowplaying-lyrics"
        case .floatingLyrics:
            await driveFloatingLyrics()
            return
        case .lyricShare:
            await driveLyricShare(window: window)
            return
        case .lyricMeaning(let line):
            await driveLyricMeaning(window: window, line: line)
            return
        case .makePlaylist(let request):
            await driveMakePlaylist(window: window, request: request)
            return
        case .behindTheSong(let scene):
            let overlay = scene == "overlay"
            NowPlayingLayout.lyricsShown = false
            NowPlayingLayout.queueShown = false
            NowPlayingLayout.notesShown = overlay
            startHeroPlayback(at: 54)
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(name: overlay ? .flaccyToggleNowPlaying : .flaccyToggleBehindTheSong, object: nil)
            try? await Task.sleep(for: .seconds(3))
            if scene == "end", let panel: BehindTheSongPanelViewController = findController(in: window?.contentViewController) {
                panel.scrollToEndForCapture()
                try? await Task.sleep(for: .seconds(1))
            }
            name = "flaccy-shot-behind-the-song" + (scene.map { "-\($0)" } ?? "")
        case .queuePanel(let deep):
            if deep { startDeepPlayback() } else { startHeroPlayback() }
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(name: .flaccyToggleQueue, object: nil)
            name = deep ? "flaccy-shot-queue-deep" : "flaccy-shot-queue"
        case .settings(let paneIndex):
            if CommandLine.arguments.contains("--seed-song-volumes") {
                for (track, tenths) in zip(Library.shared.allTracks.prefix(3), [35, -20, 10]) {
                    _ = try? SongVolumeStore.shared.set(tenths, for: track)
                }
            }
            NSApp.delegate?.perform(NSSelectorFromString("showSettings:"), with: nil)
            try? await Task.sleep(for: .seconds(2))
            let settingsWindow = NSApp.windows.first {
                $0.contentViewController is SettingsTabViewController
            }
            if let tabs = settingsWindow?.contentViewController as? SettingsTabViewController {
                tabs.selectedTabViewItemIndex = paneIndex
            }
            if let text = value(after: "--settings-search") {
                (settingsWindow?.contentViewController as? SettingsTabViewController)?.debugSearch(text)
            }
            if let distance = value(after: "--settings-scroll").flatMap(Double.init) {
                scrollSettings(settingsWindow, by: distance)
            }
            try? await Task.sleep(for: .seconds(3))
            capture(window: settingsWindow, name: "flaccy-shot-settings-\(paneIndex)")
            return
        case .addFlaccyServerSheet:
            (NSApp.delegate as? MacAppDelegate)?.showServersSettings()
            try? await Task.sleep(for: .seconds(2))
            let settingsWindow = NSApp.windows.first {
                $0.contentViewController is SettingsTabViewController
            }
            let pane = (settingsWindow?.contentViewController as? SettingsTabViewController)?
                .tabViewItems.compactMap { $0.viewController as? ServersSettingsPane }.first
            pane?.presentAddFlaccyServer(link: nil)
            try? await Task.sleep(for: .seconds(3))
            captureSheet(of: settingsWindow, name: "flaccy-shot-add-flaccy-server")
            return
        case .equalizer(let scene):
            let engine = EqualizerEngine.shared
            engine.start()
            engine.isDemoSignal = true
            let isSimple = scene != "advanced"
            engine.seedDemo(
                activeProfileID: isSimple ? EqualizerPresets.id(forKey: "rock") : "demo.warm",
                pretendOutput: EqualizerOutput(
                    id: isSimple ? "builtin.speaker.demo" : "bluetooth.demo",
                    name: isSimple ? "MacBook Pro Speakers" : "AirPods Pro",
                    kind: isSimple ? .speaker : .bluetooth
                )
            )
            let controller = MacEqualizerWindowController.shared
            controller.show()
            let room = controller.window?.screen?.visibleFrame.size ?? NSSize(width: 1280, height: 760)
            controller.window?.setContentSize(NSSize(
                width: min(1280 * MacInterfaceScale.current, room.width), height: min(760 * MacInterfaceScale.current, room.height)
            ))
            reassertWindowSizeIfRequested(controller.window)
            controller.window?.center()
            if scene == "hover", let screen = controller.contentViewController as? MacEqualizerViewController {
                await exerciseDeck(screen, engine: engine)
            }
            try? await Task.sleep(for: .seconds(3))
            if scene == "presets", let screen = controller.contentViewController as? MacEqualizerViewController {
                screen.auditionForCapture(profileID: EqualizerPresets.id(forKey: "bassBoost"))
                try? await Task.sleep(for: .seconds(1))
            }
            if scene == "describe", let screen = controller.contentViewController as? MacEqualizerViewController {
                await driveDescribe(on: screen)
            }
            capture(window: controller.window, name: "flaccy-shot-equalizer-\(scene)")
            return
        case .stats(let period):
            await seedRecentListeningIfRequested()
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil,
                userInfo: [SectionNotificationKey.section: SidebarSection.charts.rawValue]
            )
            try? await Task.sleep(for: .seconds(3))
            if let charts: ChartsViewController = findController(in: window?.contentViewController) {
                charts.selectPeriodForCapture(period)
            }
            try? await Task.sleep(for: .seconds(3))
            if CommandLine.arguments.contains("--scroll-bottom") {
                scrollPageToItsEnd(in: window)
                try? await Task.sleep(for: .seconds(1))
            }
            name = "flaccy-shot-stats-\(period.rawValue)"
        case .chartShare(let kind):
            await driveChartShare(window: window, kind: kind)
            return
        case .songs(let filter, let range):
            await seedRecentListeningIfRequested()
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil,
                userInfo: [SectionNotificationKey.section: SidebarSection.songs.rawValue]
            )
            try? await Task.sleep(for: .seconds(3))
            if let songs: SongsTableViewController = findController(in: window?.contentViewController) {
                songs.selectFilterForCapture(filter, range: range)
            }
            try? await Task.sleep(for: .seconds(2))
            name = "flaccy-shot-songs-\(filter.rawValue)"
        case .paywall:
            (NSApp.delegate as? MacAppDelegate)?.presentPaywall()
            try? await Task.sleep(for: .seconds(3))
            captureSheet(of: window, name: "flaccy-shot-paywall")
            guard CommandLine.arguments.contains("--paywall-cancel-drill"),
                  let paywall = window?.sheets.first?.contentViewController as? PaywallViewController
            else { return }
            paywall.drillCancelledLifetime()
            try? await Task.sleep(for: .seconds(1.5))
            captureSheet(of: window, name: "flaccy-shot-paywall-cancel")
            return
        case .onboarding, .home, .songVolume, .trackInfo, .playOn, .discover:
            return
        case .legacyMove:
            return
        }
        try? await Task.sleep(for: .seconds(3))
        reassertWindowSizeIfRequested(window)
        try? await Task.sleep(for: .seconds(1))
        capture(window: window, name: name)
        if let size = value(after: "--resize-after") {
            resize(window, to: size)
            try? await Task.sleep(for: .seconds(3))
            capture(window: window, name: name + "-resized")
        }
    }

    static func resize(_ window: NSWindow?, to size: String) {
        let parts = size.lowercased().split(separator: "x")
        guard let window, parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]) else { return }
        window.setContentSize(NSSize(width: width, height: height))
    }


    /// Opens Get Info for the first song (or with `album`, the first album) and saves the sheet as
    /// `flaccy-shot-track-info.png` in the temp folder.
    private static func shootTrackInfo(album wholeAlbum: Bool, window: NSWindow?) async {
        var attempts = 0
        while Library.shared.albums.isEmpty, attempts < 40 {
            try? await Task.sleep(for: .milliseconds(500))
            attempts += 1
        }
        guard let album = Library.shared.albums.first(where: { $0.tracks.count > 1 }) ?? Library.shared.albums.first else {
            MidgarLog.error("DebugDrive: no album for the Get Info shot", category: .general)
            return
        }
        MidgarLog.info("DebugDrive: Get Info shot, album \(wholeAlbum)", category: .general)
        if wholeAlbum {
            MacTrackInfoViewController.present(tracks: album.tracks, album: album, in: window)
        } else if let track = album.tracks.first {
            MacTrackInfoViewController.present(tracks: [track], in: window)
        }
        try? await Task.sleep(for: .seconds(2.5))
        captureSheet(of: window, name: wholeAlbum ? "flaccy-shot-album-info" : "flaccy-shot-track-info")
    }
}
#endif
