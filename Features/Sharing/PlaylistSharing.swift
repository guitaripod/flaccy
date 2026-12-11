import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCommerce
import MidgarCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Sends a playlist to someone: a rendered card, the readable list and an M3U
/// file, through the system share sheet on both Apple clients.
enum PlaylistSharing {

    static func entries(for tracks: [Track]) -> [PlaylistShare.Entry] {
        tracks.map { track in
            PlaylistShare.Entry(
                title: track.title, artist: track.artist, seconds: track.duration,
                path: LibraryPaths.relativePath(of: track.fileURL)
            )
        }
    }

    static func albumCovers(for tracks: [Track]) -> [PlatformImage?] {
        let albums = PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.artist) })
        return albums.prefix(4).map { AlbumArtworkCache.shared.thumbnail(forAlbum: $0.title, artist: $0.artist) }
    }

    static func writeFile(_ contents: String, name: String, kind: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FlaccyShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(PlaylistShare.fileName(name: name, kind: kind))
        guard let data = contents.data(using: .utf8) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            MidgarLog.error("A shared playlist file was not written: \(error.localizedDescription)", category: .ui)
            return nil
        }
    }

    static func image(for name: String, tracks: [Track], completion: @escaping (PlatformImage?) -> Void) {
        let entries = entries(for: tracks)
        let covers = albumCovers(for: tracks)
        if covers.count == 4, covers.allSatisfy({ $0 != nil }) {
            completion(PlaylistShareCard.image(name: name, entries: entries, covers: covers))
            return
        }
        let albums = PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.artist) })
            .prefix(4)
        let group = DispatchGroup()
        var loaded: [Int: PlatformImage] = [:]
        let lock = NSLock()
        for (index, album) in albums.enumerated() {
            group.enter()
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { image in
                if let image { lock.withLock { loaded[index] = image } }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let ordered = (0..<albums.count).map { loaded[$0] }
            completion(PlaylistShareCard.image(name: name, entries: entries, covers: ordered))
        }
    }

    #if canImport(UIKit)
    @MainActor
    static func present(name: String, tracks: [Track], from host: UIViewController, source: UIView?) {
        guard !tracks.isEmpty else { return }
        let entries = entries(for: tracks)
        let m3u = writeFile(PlaylistShare.m3u(entries: entries), name: name, kind: "m3u")
        image(for: name, tracks: tracks) { [weak host] card in
            guard let host else { return }
            var items: [Any] = [PlaylistShare.text(name: name, entries: entries)]
            if let card { items.insert(card, at: 0) }
            if let m3u { items.append(m3u) }
            let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let source, let popover = sheet.popoverPresentationController {
                popover.sourceView = source
                popover.sourceRect = source.bounds
            }
            sheet.completionWithItemsHandler = { [weak host] _, completed, _, _ in
                guard completed, let host else { return }
                ReviewPrompt.note(.good(.advocacy), from: host)
            }
            host.present(sheet, animated: true)
        }
    }
    #else
    @MainActor
    static func present(name: String, tracks: [Track], from view: NSView, source: NSView?) {
        guard !tracks.isEmpty else { return }
        let entries = entries(for: tracks)
        let m3u = writeFile(PlaylistShare.m3u(entries: entries), name: name, kind: "m3u")
        image(for: name, tracks: tracks) { card in
            var items: [Any] = [PlaylistShare.text(name: name, entries: entries)]
            if let card { items.insert(card, at: 0) }
            if let m3u { items.append(m3u) }
            let picker = NSSharingServicePicker(items: items)
            let anchor = source ?? view
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
    }
    #endif

    #if canImport(UIKit)
    @MainActor
    static func present(name: String, tracks: [Track], from host: UIViewController) {
        present(name: name, tracks: tracks, from: host, source: nil)
    }
    #endif
}
