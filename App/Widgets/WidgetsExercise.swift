#if DEBUG && os(iOS)
import AppIntents
import FlaccyCore
import FlaccyEngine
import MidgarCore
import SwiftUI
import UIKit
import WidgetKit

/// Proves the widgets end to end on a real library: the shelf in the App Group container follows the song and its
/// play state, the cover and the Jump Back In entries are written beside it, each widget intent drives the player
/// and the shelf with it, redraws stay within one a second, and every widget link lands where it points. The queue
/// the person left is the one exercised, and playback is left paused or playing as it was found. Launch with
/// `--exercise-widgets` (on a device `FLACCY_ARGS`) and read the app log for `WIDGETS EXERCISE PASSED`.
/// `--shoot-widgets` instead renders every widget family from the shelf into `Documents/WidgetShots`.
@MainActor
enum WidgetsExercise {

    static let launchArgument = "--exercise-widgets"
    static let shootArgument = "--shoot-widgets"
    private static var failures = 0

    static func runIfRequested(tabs: AppTabBarController, player: PlayerContainerViewController) {
        if requested(launchArgument) {
            Task { await run(tabs: tabs, player: player) }
        } else if requested(shootArgument) {
            Task { await WidgetShots.shoot() }
        }
    }

    private static func requested(_ argument: String) -> Bool {
        CommandLine.arguments.contains(argument)
            || ProcessInfo.processInfo.environment["FLACCY_ARGS"]?.contains(argument) == true
    }

    private static func run(tabs: AppTabBarController, player container: PlayerContainerViewController) async {
        let started = Date()
        let publisher = WidgetShelfPublisher.shared
        let firstReload = publisher.reloadCount
        report("the App Group container is reachable", WidgetShelfStore.folder != nil)
        let ready = await waitUntil(seconds: 60) { !Library.shared.allTracks.isEmpty && !Library.shared.isLoading }
        report("the library loaded (\(Library.shared.allTracks.count) songs)", ready)
        guard ready else { return finish() }

        let player = AudioPlayer.shared
        await IntentLibrary.restoreSavedQueue()
        if player.queue.isEmpty, let album = Library.shared.albums.first {
            MidgarLog.info("WidgetsExercise: no saved queue, loading \(album.tracks.count) songs", category: .ui)
            player.play(album.tracks, startingAt: 0, context: nil)
        }
        let wasPlaying = player.isPlaying
        guard let first = player.currentTrack else {
            report("a song is loaded", false)
            return finish()
        }

        report(
            "the shelf names \(first.title)",
            await waitUntil(seconds: 3) { stored.nowPlaying?.title == first.title && stored.isPlaying == player.isPlaying }
        )
        let hasCover = await cover(for: first) != nil
        if hasCover {
            report(
                "the cover is written beside the shelf",
                await waitUntil(seconds: 10) { coverExists(stored.nowPlaying?.artworkFile) && stored.nowPlaying?.tint != nil }
            )
        } else {
            MidgarLog.info("WidgetsExercise: \(first.albumTitle) has no cover, the widget keeps its placeholder", category: .ui)
        }
        report("what is on disk is what the app last published", stored == publisher.shelf)

        await perform("Play or Pause", TogglePlaybackIntent())
        report(
            "Play or Pause turns playback \(wasPlaying ? "off" : "on") and the shelf follows",
            await waitUntil(seconds: 3) { player.isPlaying != wasPlaying && stored.isPlaying == player.isPlaying }
        )
        await set(playing: true)
        report("the Control Center toggle starts playback", await waitUntil(seconds: 3) { player.isPlaying && stored.isPlaying })

        if player.currentIndex + 1 < player.queue.count {
            let upcoming = player.queue[player.currentIndex + 1]
            await skip("Next Song", NextSongIntent(), to: upcoming, label: "moves to")
            await skip("Previous Song", PreviousSongIntent(), to: first, label: "comes back to")
        } else if player.currentIndex > 0 {
            let earlier = player.queue[player.currentIndex - 1]
            let position = player.currentTime
            player.seek(to: 0)
            _ = await waitUntil(seconds: 2) { player.currentTime < 3 }
            await skip("Previous Song", PreviousSongIntent(), to: earlier, label: "goes back to")
            await skip("Next Song", NextSongIntent(), to: first, label: "returns to")
            player.seek(to: position)
        } else {
            MidgarLog.info("WidgetsExercise: \(first.title) is the whole queue, skipping Next and Previous", category: .ui)
        }

        await set(playing: false)
        report("the Control Center toggle pauses", await waitUntil(seconds: 3) { !player.isPlaying && !stored.isPlaying })

        let recentsReady = await waitUntil(seconds: 20) { !stored.recents.isEmpty }
        let recents = stored.recents
        report("Jump Back In reaches the shelf (\(recents.count) entries)", recentsReady || RecentContextStore.shared.recents.entries.isEmpty)
        report(
            "every Jump Back In link reads back as its own entry",
            recents.allSatisfy { WidgetRoute(url: $0.link) == .context(kind: $0.kind, id: $0.contextID) }
        )
        let covered = recents.filter { $0.artworkFile != nil }
        report(
            "\(covered.count) of \(recents.count) entries carry a cover on disk",
            covered.allSatisfy { coverExists($0.artworkFile) }
        )

        if let page = recents.first(where: { $0.kind == "album" || $0.kind == "playlist" }) {
            container.collapseIfExpanded()
            await UIApplication.shared.open(page.link)
            let landed = await waitUntil(seconds: 8) {
                let top = tabs.selectedNavigation.topViewController
                return page.kind == "album" ? top is AlbumDetailViewController : top is PlaylistDetailViewController
            }
            report("tapping \(page.kind) \(page.title) opens its page", landed)
            tabs.selectedNavigation.popToRootViewController(animated: false)
        }
        await UIApplication.shared.open(WidgetRoute.nowPlaying.url)
        report("tapping Now Playing opens the full player", await waitUntil(seconds: 5) { container.isExpanded })
        container.collapseIfExpanded()

        let seconds = Date().timeIntervalSince(started)
        let redraws = publisher.reloadCount - firstReload
        report(
            "redraws stayed within one a second (\(redraws) in \(Int(seconds)) s)",
            redraws >= 1 && Double(redraws) <= seconds + 1
        )
        let configured = (try? await WidgetCenter.shared.currentConfigurations()) ?? []
        MidgarLog.info("WidgetsExercise: \(configured.count) Flaccy widgets on this device's screens", category: .ui)

        if wasPlaying { await set(playing: true) }
        finish()
    }

    private static var stored: WidgetShelf { WidgetShelfStore.read() }

    private static func skip<Intent: AppIntent>(_ name: String, _ intent: Intent, to track: Track, label: String) async {
        await perform(name, intent)
        report(
            "\(name) \(label) \(track.title) and the shelf follows",
            await waitUntil(seconds: 4) {
                AudioPlayer.shared.currentTrack?.id == track.id && stored.nowPlaying?.title == track.title
            }
        )
    }

    private static func perform<Intent: AppIntent>(_ name: String, _ intent: Intent) async {
        do {
            _ = try await intent.perform()
        } catch {
            report("\(name) ran", false)
        }
    }

    private static func set(playing: Bool) async {
        var intent = SetPlaybackIntent()
        intent.value = playing
        await perform(playing ? "Play" : "Pause", intent)
    }

    private static func cover(for track: Track) async -> PlatformImage? {
        await withCheckedContinuation { continuation in
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) {
                continuation.resume(returning: $0)
            }
        }
    }

    private static func coverExists(_ name: String?) -> Bool {
        guard let name, let url = WidgetShelfStore.artworkURL(named: name) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func finish() {
        MidgarLog.info(failures == 0 ? "WIDGETS EXERCISE PASSED" : "WIDGETS EXERCISE FAILED (\(failures))", category: .ui)
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        if !passed { failures += 1 }
        MidgarLog.info("WidgetsExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .ui)
    }
}

/// Renders each widget family from the real shelf at its point size and three times the pixels, on a wallpaper-like
/// backdrop with the system's corner radius, so a change to a widget can be looked at without a home screen.
@MainActor
enum WidgetShots {

    private struct Shot {
        let name: String
        let family: WidgetFamily
        let size: CGSize
        let recents: Bool
    }

    private static let shots = [
        Shot(name: "now-playing-small", family: .systemSmall, size: CGSize(width: 170, height: 170), recents: false),
        Shot(name: "now-playing-medium", family: .systemMedium, size: CGSize(width: 364, height: 170), recents: false),
        Shot(name: "now-playing-circular", family: .accessoryCircular, size: CGSize(width: 76, height: 76), recents: false),
        Shot(name: "now-playing-rectangular", family: .accessoryRectangular, size: CGSize(width: 172, height: 76), recents: false),
        Shot(name: "now-playing-inline", family: .accessoryInline, size: CGSize(width: 257, height: 26), recents: false),
        Shot(name: "jump-back-in-medium", family: .systemMedium, size: CGSize(width: 364, height: 170), recents: true),
        Shot(name: "jump-back-in-large", family: .systemLarge, size: CGSize(width: 364, height: 382), recents: true),
    ]

    static func shoot() async {
        _ = await waitUntil(seconds: 60) { !Library.shared.allTracks.isEmpty && !Library.shared.isLoading }
        let player = AudioPlayer.shared
        if player.currentTrack == nil, let album = Library.shared.albums.dropFirst(2).first ?? Library.shared.albums.first {
            for older in Library.shared.albums.prefix(7).reversed() where older.id != album.id {
                RecentContextStore.shared.record(HomeFeedBuilder.albumContext(older))
            }
            player.play(album.tracks, startingAt: 0, context: HomeFeedBuilder.albumContext(album))
        }
        _ = await waitUntil(seconds: 20) {
            let shelf = WidgetShelfStore.read()
            return shelf.nowPlaying?.artworkFile != nil && shelf.recents.count >= 4
        }
        let playing = ProcessInfo.processInfo.environment["FLACCY_WIDGET_PAUSED"] == nil
        if player.isPlaying != playing { player.togglePlayPause() }
        _ = await waitUntil(seconds: 3) { WidgetShelfStore.read().isPlaying == playing }
        let shelf = WidgetShelfStore.read()
        let empty = ProcessInfo.processInfo.environment["FLACCY_WIDGET_EMPTY"] != nil
        let shown = empty ? WidgetShelf.empty : shelf
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("WidgetShots", isDirectory: true)
        else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for shot in shots {
            let renderer = ImageRenderer(content: frame(shot, shelf: shown))
            renderer.scale = 3
            guard let data = renderer.uiImage?.pngData() else {
                MidgarLog.error("WidgetShots: \(shot.name) did not render", category: .ui)
                continue
            }
            try? data.write(to: folder.appendingPathComponent("\(shot.name).png"))
        }
        MidgarLog.info("WIDGET SHOTS WRITTEN \(folder.path)", category: .ui)
    }

    @ViewBuilder
    private static func frame(_ shot: Shot, shelf: WidgetShelf) -> some View {
        let accessory = shot.family == .accessoryCircular || shot.family == .accessoryRectangular || shot.family == .accessoryInline
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.2, green: 0.24, blue: 0.36), Color(red: 0.08, green: 0.09, blue: 0.14)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Group {
                if accessory {
                    NowPlayingWidgetView(shelf: shelf, family: shot.family)
                        .foregroundStyle(.white)
                } else if shot.recents {
                    RecentsWidgetView(shelf: shelf, family: shot.family)
                        .padding(16)
                        .background(WidgetBackdrop(tint: shelf.nowPlaying?.tint))
                } else {
                    NowPlayingWidgetView(shelf: shelf, family: shot.family)
                        .padding(16)
                        .background(WidgetBackdrop(tint: shelf.nowPlaying?.tint))
                }
            }
            .frame(width: shot.size.width, height: shot.size.height)
            .clipShape(RoundedRectangle(cornerRadius: accessory ? 0 : 22, style: .continuous))
            .environment(\.colorScheme, .dark)
        }
        .frame(width: shot.size.width + 48, height: shot.size.height + 48)
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return condition()
    }
}
#endif
