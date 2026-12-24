import FlaccyCore
import Foundation
import ImageIO

/// The covers Discover shows, each decoded to the size it is drawn at. What is fetched stays as it came in a folder
/// `DiskCaches` bounds; what is decoded stays in memory while there is room for it.
actor DiscoverCovers {

    static let shared = DiscoverCovers()

    private static let megabyte = 1_048_576

    /// A cover on its way and how many places wait for it.
    private struct Fetch {
        let task: Task<CGImage?, Never>
        var waiting: Int
    }

    /// `NSCache` does its own locking, so a cell asks it while the actor fills it.
    nonisolated(unsafe) private let decoded: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 96 * megabyte
        return cache
    }()

    private let client: DiscoverClient
    private let folder: URL
    private var fetches: [String: Fetch] = [:]

    init(client: DiscoverClient = DiscoverClient(), folder: URL = DiskCaches.discoverCovers.url) {
        self.client = client
        self.folder = folder
    }

    /// The cover as it is held in memory, for a cell that must show it at once.
    nonisolated func held(_ art: String, pixels: Int) -> CGImage? {
        decoded.object(forKey: Self.key(art, pixels) as NSString)
    }

    /// The cover `art` no wider than `pixels`, `nil` when there is none or it cannot be had. A caller that is cancelled
    /// gives up its place; a cover nobody waits for any more is not fetched.
    func cover(_ art: String, pixels: Int) async -> CGImage? {
        guard !art.isEmpty else { return nil }
        let key = Self.key(art, pixels)
        if let held = decoded.object(forKey: key as NSString) { return held }
        var fetch = fetches[key] ?? Fetch(task: Task.detached(priority: .userInitiated) { [client, folder] in
            await Self.read(art, pixels: pixels, client: client, folder: folder)
        }, waiting: 0)
        fetch.waiting += 1
        fetches[key] = fetch
        let image = await withTaskCancellationHandler {
            await fetch.task.value
        } onCancel: {
            Task { await self.leave(key) }
        }
        if fetches[key]?.task == fetch.task { fetches[key] = nil }
        if let image { decoded.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }

    /// Those of `arts` that would have to be fetched to be shown `pixels` wide.
    func missing(_ arts: [String], pixels: Int) -> [String] {
        arts.filter { art in Self.file(art, pixels: pixels, in: folder).map { !FileManager.default.fileExists(atPath: $0.kept.path) } ?? false }
    }

    private func leave(_ key: String) {
        guard var fetch = fetches[key] else { return }
        fetch.waiting -= 1
        fetches[key] = fetch.waiting > 0 ? fetch : nil
        if fetch.waiting <= 0 { fetch.task.cancel() }
    }

    private static func key(_ art: String, _ pixels: Int) -> String {
        "\(art)@\(pixels)"
    }

    private static func read(_ art: String, pixels: Int, client: DiscoverClient, folder: URL) async -> CGImage? {
        guard let (address, file) = file(art, pixels: pixels, in: folder) else { return nil }
        if let kept = try? Data(contentsOf: file), let image = decode(kept, pixels: pixels) {
            CacheFolder.markUsed(file)
            return image
        }
        guard !Task.isCancelled, let fresh = await client.picture(address), let image = decode(fresh, pixels: pixels) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fresh.write(to: file, options: .atomic)
        return image
    }

    /// Where a cover is fetched and where it is kept: "dd50c790-…-600x600bb.jpg", its own name and its size.
    private static func file(_ art: String, pixels: Int, in folder: URL) -> (address: URL, kept: URL)? {
        Discover.cover(art, pixels: pixels).map { address in
            (address, folder.appending(path: "\(Discover.coverName(art))-\(address.lastPathComponent)", directoryHint: .notDirectory))
        }
    }

    private static func decode(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}

extension ArtworkPalette {

    /// What an album's page wears until its cover has come: shades of the colour the cover is mostly in, where that is known.
    static func beginning(of album: Discover.Album) -> ArtworkPalette {
        album.colour == 0 ? ArtworkPaletteExtractor.fallbackPalette(seed: album.title) : shades(of: album.colour)
    }
}
