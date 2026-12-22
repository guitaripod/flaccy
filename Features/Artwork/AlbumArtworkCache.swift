import FlaccyCore
import ImageIO

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Three-tier artwork cache. List and grid cells use the thumbnail tier, decoded
/// straight from the source bytes at a small pixel size via ImageIO so a
/// 3000×3000 embedded FLAC cover never gets fully decoded just to fill a 44pt
/// row. The now-playing tier feeds the system media panel and palette
/// extraction, and the full tier serves album headers and the artwork editor.
nonisolated final class AlbumArtworkCache: @unchecked Sendable {

    static let shared = AlbumArtworkCache()

    /// Posted when covers were found or changed; `CoverChange(_:)` reads which.
    static let didChangeNotification = Notification.Name("AlbumArtworkDidChange")
    fileprivate static let changeKey = "change"

    private static let thumbnailMaxPixelSize: CGFloat = 480
    private static let nowPlayingMaxPixelSize: CGFloat = 800
    private static let fullMaxPixelSize: CGFloat = 1600

    private let memoryCache = NSCache<NSString, PlatformImage>()
    private let loadQueue = DispatchQueue(label: "com.midgarcorp.flaccy.artwork", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()

    /// The covers being read, each with the release it belongs to, and those of them that changed since the reading began.
    private var pending = [String: String]()
    private var outdated = Set<String>()
    private var completionsByKey = [String: [(PlatformImage?) -> Void]]()

    /// The releases somebody asked about and was told have no cover.
    private var coverless = Set<String>()

    /// How often each release's cover was changed for another. A picture is kept under that number too, so none of those kept
    /// under any of the release's names is shown again.
    private var changesByRelease = [String: Int]()
    private var replaced = 0

    private let stored: @Sendable (_ title: String, _ artist: String) -> Data?

    /// `stored` is where the covers are kept: the library's database, or a stand-in under test.
    init(stored: @escaping @Sendable (_ title: String, _ artist: String) -> Data? = {
        try? DatabaseManager.shared.fetchAlbumArtwork(title: $0, artist: $1)
    }) {
        self.stored = stored
        memoryCache.countLimit = 600
        memoryCache.totalCostLimit = 100 * 1024 * 1024
    }

    func artwork(forAlbum title: String, artist: String) -> PlatformImage? {
        memoryCache.object(forKey: cacheKey(title: title, artist: artist, tier: .full) as NSString)
    }

    func thumbnail(forAlbum title: String, artist: String) -> PlatformImage? {
        memoryCache.object(forKey: cacheKey(title: title, artist: artist, tier: .thumbnail) as NSString)
    }

    func nowPlayingArtwork(forAlbum title: String, artist: String) -> PlatformImage? {
        memoryCache.object(forKey: cacheKey(title: title, artist: artist, tier: .nowPlaying) as NSString)
    }

    func loadArtwork(forAlbum title: String, artist: String, completion: @escaping (PlatformImage?) -> Void) {
        load(title: title, artist: artist, tier: .full, completion: completion)
    }

    func loadNowPlayingArtwork(forAlbum title: String, artist: String, completion: @escaping (PlatformImage?) -> Void) {
        load(title: title, artist: artist, tier: .nowPlaying, completion: completion)
    }

    func loadThumbnail(forAlbum title: String, artist: String, completion: @escaping (PlatformImage?) -> Void) {
        load(title: title, artist: artist, tier: .thumbnail, completion: completion)
    }

    func preloadThumbnail(forAlbum title: String, artist: String) {
        load(title: title, artist: artist, tier: .thumbnail, completion: nil)
    }

    func preloadArtwork(forAlbum title: String, artist: String) {
        load(title: title, artist: artist, tier: .full, completion: nil)
    }

    /// Forgets what was decoded of these covers, under whichever name their release is shown, and tells every surface to ask
    /// again.
    func invalidate(keys: [(title: String, artist: String)]) {
        let change = CoverChange(titles: keys.map(\.title))
        let releases = Set(keys.map { CoverChange.release($0.title) })
        lock.withLock {
            for release in releases { changesByRelease[release, default: 0] += 1 }
            noteChange(change)
            replaced += 1
        }
        announce(change)
    }

    /// Tells the surfaces that these albums, which had no cover, have one now. Only a cover somebody asked for in vain is
    /// news: a first pass finds hundreds, most of them for albums nobody has scrolled to yet.
    func coversFound(for albums: [(title: String, artist: String)]) {
        let change = CoverChange(titles: albums.map(\.title))
        guard lock.withLock({ noteChange(change) }) else { return }
        announce(change)
    }

    /// Whether the last answer about `title` was that it has no cover, with none found since.
    func isKnownCoverless(_ title: String) -> Bool {
        lock.withLock { coverless.contains(CoverChange.release(title)) }
    }

    /// How many times a cover was changed for another, for a cache that keeps copies of its own.
    var replacements: Int { lock.withLock { replaced } }

    /// Has the covers `change` concerns read again when they are being read right now, and no longer taken for missing.
    /// Answers whether somebody was told that one of them is. Called with the lock held.
    @discardableResult
    private func noteChange(_ change: CoverChange) -> Bool {
        for (key, release) in pending where change.includes(release: release) { outdated.insert(key) }
        let known = coverless.count
        coverless = coverless.filter { !change.includes(release: $0) }
        return coverless.count < known
    }

    private func announce(_ change: CoverChange) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.announce(change) }
            return
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil, userInfo: [Self.changeKey: change])
    }

    private enum Tier {
        case thumbnail
        case nowPlaying
        case full

        var maxPixelSize: CGFloat {
            switch self {
            case .thumbnail: AlbumArtworkCache.thumbnailMaxPixelSize
            case .nowPlaying: AlbumArtworkCache.nowPlayingMaxPixelSize
            case .full: AlbumArtworkCache.fullMaxPixelSize
            }
        }

        var cachePrefix: String {
            switch self {
            case .thumbnail: "t"
            case .nowPlaying: "n"
            case .full: "f"
            }
        }
    }

    private func load(title: String, artist: String, tier: Tier, completion: ((PlatformImage?) -> Void)?) {
        let key = cacheKey(title: title, artist: artist, tier: tier)

        if let cached = memoryCache.object(forKey: key as NSString) {
            completion?(cached)
            return
        }

        let isBeingRead = lock.withLock {
            if let completion { completionsByKey[key, default: []].append(completion) }
            guard pending[key] == nil else { return true }
            pending[key] = CoverChange.release(title)
            return false
        }
        guard !isBeingRead else { return }

        loadQueue.async { [weak self] in
            guard let self else { return }
            var image: PlatformImage?
            var callbacks: [(PlatformImage?) -> Void]?
            while callbacks == nil {
                image = read(title: title, artist: artist, tier: tier)
                callbacks = settle(key, with: image)
            }
            guard let callbacks, !callbacks.isEmpty else { return }
            DispatchQueue.main.async {
                for callback in callbacks { callback(image) }
            }
        }
    }

    private func read(title: String, artist: String, tier: Tier) -> PlatformImage? {
        guard let data = stored(title, artist) else { return nil }
        return tier == .thumbnail
            ? Self.decodeSquare(data, maxPixelSize: tier.maxPixelSize)
            : Self.decode(data, maxPixelSize: tier.maxPixelSize)
    }

    /// Keeps what was read under `key` and returns who asked for it, or nil when the cover changed while it was being read,
    /// which the reading may have missed.
    private func settle(_ key: String, with image: PlatformImage?) -> [(PlatformImage?) -> Void]? {
        lock.withLock {
            guard outdated.remove(key) == nil else { return nil }
            if let image {
                memoryCache.setObject(image, forKey: key as NSString, cost: image.memoryCost)
            } else if let release = pending[key] {
                coverless.insert(release)
            }
            pending[key] = nil
            return completionsByKey.removeValue(forKey: key) ?? []
        }
    }

    /// Decodes at most `maxPixelSize` on the longest edge without ever
    /// materializing the full-resolution bitmap, and returns an image that is
    /// already decoded so first display costs nothing on the main thread.
    static func decode(_ data: Data, maxPixelSize: CGFloat) -> PlatformImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return PlatformImage(data: data)
        }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            return PlatformImage(data: data)
        }
        return PlatformImage(cgImage: cgImage)
    }

    /// The centered square of the decoded cover. List rows draw a thumbnail at its own aspect
    /// ratio inside a 44 pt square, so a cover scanned at 1200×1000 showed as a rectangle there,
    /// and as an oval under the Artists tab's round mask, while every grid cell crops it square.
    static func decodeSquare(_ data: Data, maxPixelSize: CGFloat) -> PlatformImage? {
        guard let image = decode(data, maxPixelSize: maxPixelSize) else { return nil }
        guard let cgImage = image.cgImage, cgImage.width != cgImage.height else { return image }
        let side = min(cgImage.width, cgImage.height)
        let square = CGRect(x: (cgImage.width - side) / 2, y: (cgImage.height - side) / 2, width: side, height: side)
        guard let cropped = cgImage.cropping(to: square) else { return image }
        return PlatformImage(cgImage: cropped)
    }

    private func cacheKey(title: String, artist: String, tier: Tier) -> String {
        "\(tier.cachePrefix)\(changes(of: title))\0\(title)\0\(artist)"
    }

    private func changes(of title: String) -> Int {
        guard lock.withLock({ !changesByRelease.isEmpty }) else { return 0 }
        let release = CoverChange.release(title)
        return lock.withLock { changesByRelease[release, default: 0] }
    }
}

nonisolated extension CoverChange {

    /// What `didChangeNotification` tells of; everything, when it names nothing.
    init(_ notification: Notification) {
        self = notification.userInfo?[AlbumArtworkCache.changeKey] as? CoverChange ?? .anywhere
    }
}

nonisolated private extension PlatformImage {
    var memoryCost: Int {
        if let cgImage { return cgImage.bytesPerRow * cgImage.height }
        #if canImport(UIKit)
        let pixels = Int(size.width * scale) * Int(size.height * scale)
        #else
        let pixels = representations.map { $0.pixelsWide * $0.pixelsHigh }.max()
            ?? Int(size.width * size.height)
        #endif
        return max(1, pixels) * 4
    }
}
