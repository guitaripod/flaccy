import AppKit
import SwiftUI
import FlaccyCore
import MidgarCore
import MidgarStage
import Combine
import UniformTypeIdentifiers
import UserNotifications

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
