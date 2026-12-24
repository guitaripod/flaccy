#if !LEGACY_MAC_HANDOFF
import CryptoKit
import FlaccyCore
import FlaccyEngine
import Foundation
import ImageIO
import MidgarCore
import UniformTypeIdentifiers
import WidgetKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Keeps the widget shelf in the App Group container in step with the player and Home's Jump Back In, and asks
/// WidgetKit to redraw only the widgets whose content changed, at most once a second. A burst of player
/// notifications collapses into one write; the song keeps showing (paused) after the queue empties or the app quits,
/// so a widget always offers something to resume.
@MainActor
final class WidgetShelfPublisher {

    static let shared = WidgetShelfPublisher()
    /// Posted when the shelf holds something else than before, the cover of the song included.
    static let didChange = Notification.Name("com.midgarcorp.flaccy.WidgetShelfDidChange")

    private(set) var shelf: WidgetShelf
    private(set) var reloadCount = 0
    private var started = false
    private var observers: [NSObjectProtocol] = []
    private var publishTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var pendingKinds = Set<String>()
    private var pendingControls = false
    private var lastReload = Date.distantPast
    private var artworkKey: String?
    private var artworkObserver: ArtworkChangeObserver?
    private var recentEntries: [(context: PlaybackContext, albums: [Album])] = []
    private var recentsGeneration = 0

    private static let publishDelay: Duration = .milliseconds(250)
    private static let reloadInterval: TimeInterval = 1
    private static let recentLimit = 6
    private static let nowPlayingSide = 480
    private static let recentSide = 300

    private init() {
        shelf = WidgetShelfStore.read()
    }

    func start() {
        guard !started else { return }
        started = true
        for name in [AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedulePublish() }
            })
        }
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        publishNow()
    }

    /// Draws a cover that was found or changed. Its file goes by the album's name, which is still the same, so the shelf
    /// drops the old one first.
    private func coverChanged(_ change: CoverChange) {
        if let track = AudioPlayer.shared.currentTrack, change.concerns(track.albumTitle) {
            artworkKey = nil
            shelf.nowPlaying?.artworkFile = nil
            publishNow()
        }
        guard recentEntries.contains(where: { $0.albums.contains { change.concerns($0.title) } }) else { return }
        adopt(jumpBackIn: recentEntries, redrawing: change)
    }

    /// Writes what the player shows right now, without waiting for the burst a change sets off to settle.
    func publishNow() {
        publishTask?.cancel()
        publishTask = nil
        let player = AudioPlayer.shared
        var next = shelf
        if let track = player.currentTrack {
            let key = Self.albumKey(title: track.albumTitle, artist: track.artist)
            let name = Self.fileName("now", key)
            let kept = shelf.nowPlaying?.artworkFile == name && Self.fileExists(name) ? shelf.nowPlaying : nil
            next.nowPlaying = WidgetShelf.NowPlaying(
                title: track.title, artist: track.artist, album: track.albumTitle,
                artworkFile: kept?.artworkFile, tint: kept?.tint,
                device: PlayOnService.shared.target.map(PlayOnService.shared.name(of:))
            )
            if kept == nil, artworkKey != key {
                artworkKey = key
                loadArtwork(for: track, key: key, name: name)
            }
        }
        next.isPlaying = player.isPlaying
        commit(next)
    }

    /// Shows the music as stopped once the app goes away, so no widget offers Pause for a player that is gone.
    func markStopped() {
        guard shelf.isPlaying else { return }
        var next = shelf
        next.isPlaying = false
        commit(next)
        flushReloads()
    }

    /// Takes the entries Home's Jump Back In shows, newest first, with the albums behind each one's cover. The pictures
    /// holding a cover `redrawing` names are put together again.
    func adopt(jumpBackIn entries: [(context: PlaybackContext, albums: [Album])], redrawing change: CoverChange? = nil) {
        recentsGeneration += 1
        let generation = recentsGeneration
        recentEntries = Array(entries.prefix(Self.recentLimit))
        Task {
            var recents: [WidgetShelf.Recent] = []
            for entry in recentEntries {
                let isStale = entry.albums.contains { change?.concerns($0.title) ?? false }
                recents.append(await recent(for: entry.context, albums: entry.albums, isStale: isStale))
            }
            guard generation == recentsGeneration else { return }
            var next = shelf
            next.recents = recents
            let isRedrawn = change != nil && recents == shelf.recents
            commit(next)
            if isRedrawn { requestReload([WidgetKind.recents], controls: false) }
            pruneArtwork()
        }
    }

    private func schedulePublish() {
        guard publishTask == nil else { return }
        publishTask = Task { [weak self] in
            try? await Task.sleep(for: Self.publishDelay)
            guard !Task.isCancelled else { return }
            self?.publishTask = nil
            self?.publishNow()
        }
    }

    private func commit(_ next: WidgetShelf) {
        guard next != shelf else { return }
        do {
            try WidgetShelfStore.write(next)
        } catch {
            MidgarLog.error("Widget shelf not written: \(error.localizedDescription)", category: .ui)
            return
        }
        var kinds = Set<String>()
        if next.nowPlaying != shelf.nowPlaying || next.isPlaying != shelf.isPlaying { kinds.insert(WidgetKind.nowPlaying) }
        if next.recents != shelf.recents { kinds.insert(WidgetKind.recents) }
        let controls = next.isPlaying != shelf.isPlaying
        shelf = next
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        requestReload(kinds, controls: controls)
    }

    /// Redraws at once when the last redraw is a second old, otherwise once that second is up, with every widget
    /// kind asked for in between.
    private func requestReload(_ kinds: Set<String>, controls: Bool) {
        pendingKinds.formUnion(kinds)
        pendingControls = pendingControls || controls
        guard reloadTask == nil else { return }
        let wait = Self.reloadInterval - Date().timeIntervalSince(lastReload)
        guard wait > 0 else { return flushReloads() }
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.reloadTask = nil
            self?.flushReloads()
        }
    }

    private func flushReloads() {
        reloadTask?.cancel()
        reloadTask = nil
        guard !pendingKinds.isEmpty || pendingControls else { return }
        lastReload = Date()
        for kind in pendingKinds.sorted() {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        if pendingControls {
            ControlCenter.shared.reloadControls(ofKind: WidgetKind.playPauseControl)
        }
        reloadCount += 1
        MidgarLog.info("Widgets redrawn: \(pendingKinds.sorted().map { $0.components(separatedBy: ".").last ?? $0 }.joined(separator: ", "))\(pendingControls ? " + controls" : "")", category: .ui)
        pendingKinds = []
        pendingControls = false
    }

    /// The cover the player itself shows, falling back to the thumbnail; a song whose album has no art keeps the
    /// widget's own placeholder.
    private func loadArtwork(for track: Track, key: String, name: String) {
        let cache = AlbumArtworkCache.shared
        let finish: (PlatformImage?) -> Void = { [weak self] image in
            guard let self, self.artworkKey == key, let image, let cgImage = WidgetArtwork.cgImage(image) else { return }
            Task { await self.storeNowPlayingArtwork(cgImage, key: key, name: name) }
        }
        if let image = track.artwork ?? cache.nowPlayingArtwork(forAlbum: track.albumTitle, artist: track.artist) {
            return finish(image)
        }
        cache.loadNowPlayingArtwork(forAlbum: track.albumTitle, artist: track.artist) { image in
            guard image == nil else { return finish(image) }
            cache.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist, completion: finish)
        }
    }

    private func storeNowPlayingArtwork(_ image: CGImage, key: String, name: String) async {
        guard let tint = await store([image], name: name, side: Self.nowPlayingSide), artworkKey == key,
              shelf.nowPlaying != nil
        else { return }
        var next = shelf
        next.nowPlaying?.artworkFile = name
        next.nowPlaying?.tint = tint
        commit(next)
        pruneArtwork()
    }

    private func recent(for context: PlaybackContext, albums: [Album], isStale: Bool) async -> WidgetShelf.Recent {
        let covers = albums.count >= 4 ? Array(albums.prefix(4)) : Array(albums.prefix(1))
        let custom = context.kind == .playlist ? Int64(context.id).flatMap { try? DatabaseManager.shared.playlistCover(id: $0) } : nil
        let identity = [context.key] + covers.map { Self.albumKey(title: $0.title, artist: $0.artist) }
            + [custom.map { SHA256.hash(data: $0).description } ?? ""]
        let name = Self.fileName("recent", identity.joined(separator: "\u{1E}"))
        var file: String?
        if !isStale, Self.fileExists(name) {
            file = name
        } else {
            var images: [CGImage] = []
            if let custom, let source = CGImageSourceCreateWithData(custom as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                images = [image]
            } else {
                for album in covers {
                    if let image = await thumbnail(of: album) { images.append(image) }
                }
            }
            let usable = images.count >= 4 ? images : Array(images.prefix(1))
            if !usable.isEmpty, await store(usable, name: name, side: Self.recentSide) != nil {
                file = name
            }
        }
        return WidgetShelf.Recent(
            key: context.key, kind: context.kind.rawValue, contextID: context.id, title: context.title,
            subtitle: context.subtitle, artworkFile: file, glyph: Self.glyph(for: context.kind)
        )
    }

    private func thumbnail(of album: Album) async -> CGImage? {
        let cache = AlbumArtworkCache.shared
        if let image = cache.thumbnail(forAlbum: album.title, artist: album.artist) { return WidgetArtwork.cgImage(image) }
        return await withCheckedContinuation { continuation in
            cache.loadThumbnail(forAlbum: album.title, artist: album.artist) { image in
                continuation.resume(returning: image.flatMap(WidgetArtwork.cgImage))
            }
        }
    }

    /// Renders `images` into one square JPEG off the main thread and returns the colour it leans towards.
    private func store(_ images: [CGImage], name: String, side: Int) async -> WidgetTint? {
        let rendered = await Task.detached(priority: .utility) { WidgetArtwork.render(images, side: side) }.value
        guard let rendered, let folder = WidgetShelfStore.folder, let url = WidgetShelfStore.artworkURL(named: name) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try rendered.data.write(to: url, options: .atomic)
        } catch {
            MidgarLog.error("Widget cover not written: \(error.localizedDescription)", category: .ui)
            return nil
        }
        return rendered.tint
    }

    /// Deletes covers the shelf no longer names.
    private func pruneArtwork() {
        guard let folder = WidgetShelfStore.folder,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return }
        let kept = Set([shelf.nowPlaying?.artworkFile].compactMap { $0 } + shelf.recents.compactMap(\.artworkFile))
        for name in names where name.hasSuffix(".jpg") && !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private static func albumKey(title: String, artist: String) -> String {
        "\(title)\u{0}\(artist)"
    }

    private static func fileName(_ prefix: String, _ identity: String) -> String {
        let digest = SHA256.hash(data: Data(identity.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "\(prefix)-\(digest).jpg"
    }

    private static func fileExists(_ name: String) -> Bool {
        guard let url = WidgetShelfStore.artworkURL(named: name) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func glyph(for kind: PlaybackContext.Kind) -> String {
        switch kind {
        case .album: "square.stack"
        case .playlist: "music.note.list"
        case .mix: "sparkles"
        case .radio: "dot.radiowaves.left.and.right"
        case .queue: "music.note"
        }
    }
}

/// Square covers for the widget shelf: one cover filled edge to edge, or four in a grid, encoded as JPEG together
/// with the average colour, all in Core Graphics so it runs off the main thread on either platform.
nonisolated enum WidgetArtwork {

    struct Rendered: Sendable {
        let data: Data
        let tint: WidgetTint
    }

    static func cgImage(_ image: PlatformImage) -> CGImage? {
        #if canImport(UIKit)
        image.cgImage
        #else
        image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    static func render(_ images: [CGImage], side: Int) -> Rendered? {
        guard !images.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        let cells = images.count >= 4 ? 2 : 1
        let cell = CGFloat(side) / CGFloat(cells)
        for (index, image) in images.prefix(cells * cells).enumerated() {
            let origin = CGPoint(x: CGFloat(index % cells) * cell, y: CGFloat(cells - 1 - index / cells) * cell)
            draw(image, filling: CGRect(origin: origin, size: CGSize(width: cell, height: cell)), in: context)
        }
        guard let output = context.makeImage(), let tint = averageColour(of: output, space: space) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Rendered(data: data as Data, tint: tint)
    }

    private static func draw(_ image: CGImage, filling rect: CGRect, in context: CGContext) {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0 else { return }
        let scale = max(rect.width / width, rect.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        context.saveGState()
        context.clip(to: rect)
        context.draw(image, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }

    /// Averages an 8 × 8 reduction, which every cover survives, where a single sampled pixel could land on a stray
    /// line of text.
    private static func averageColour(of image: CGImage, space: CGColorSpace) -> WidgetTint? {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var sums = [0.0, 0.0, 0.0]
        for index in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<3 { sums[channel] += Double(pixels[index + channel]) }
        }
        let count = Double(side * side) * 255
        return WidgetTint(red: sums[0] / count, green: sums[1] / count, blue: sums[2] / count)
    }
}
#endif
