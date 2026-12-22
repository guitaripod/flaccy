import CryptoKit
import MidgarCore
import ImageIO

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A disk and memory image cache. The memory half is an `NSCache` and every disk write goes through `ioQueue`, so the
/// cache is safe to use from any thread. `DiskCaches` bounds the disk half.
nonisolated final class ImageCache: @unchecked Sendable {

    static let shared = ImageCache()

    #if os(macOS)
    nonisolated private static let maxPixelSize: CGFloat = 1024
    #else
    nonisolated private static let maxPixelSize: CGFloat = 1600
    #endif

    private let memoryCache = NSCache<NSString, PlatformImage>()
    private let diskCacheURL = DiskCaches.images.url
    private let fileManager = FileManager.default
    private let ioQueue = DispatchQueue(label: "com.midgarcorp.flaccy.imagecache", qos: .utility)
    private let readQueue = DispatchQueue(
        label: "com.midgarcorp.flaccy.imagecache.read",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private init() {
        memoryCache.totalCostLimit = 50 * 1024 * 1024

        if !fileManager.fileExists(atPath: diskCacheURL.path) {
            do {
                try fileManager.createDirectory(at: diskCacheURL, withIntermediateDirectories: true)
            } catch {
                MidgarLog.error("Failed to create image cache directory: \(error.localizedDescription)", category: .content)
            }
        }
    }

    func image(forKey key: String) -> PlatformImage? {
        let cacheKey = key as NSString
        if let cached = memoryCache.object(forKey: cacheKey) {
            return cached
        }

        let filePath = diskPath(forKey: key)
        guard let data = try? Data(contentsOf: filePath),
              let decoded = PlatformImage(data: data)
        else {
            return nil
        }

        let diskImage = Self.downsampled(decoded)
        let cost = estimateCost(of: diskImage)
        memoryCache.setObject(diskImage, forKey: cacheKey, cost: cost)
        touchDiskFile(filePath)
        return diskImage
    }

    /// Off-main variant of `image(forKey:)`: on a memory miss, performs the disk read,
    /// decode, and `preparingForDisplay()` on a background queue so main-actor callers
    /// never block on I/O or contend with pending compression writes.
    func loadImage(forKey key: String) async -> PlatformImage? {
        let cacheKey = key as NSString
        if let cached = memoryCache.object(forKey: cacheKey) {
            return cached
        }

        let filePath = diskPath(forKey: key)
        let diskImage = await withCheckedContinuation { (continuation: CheckedContinuation<PlatformImage?, Never>) in
            readQueue.async {
                guard let data = try? Data(contentsOf: filePath),
                      let image = PlatformImage(data: data)
                else {
                    continuation.resume(returning: nil)
                    return
                }
                let prepared = Self.downsampled(image)
                continuation.resume(returning: prepared.preparingForDisplay() ?? prepared)
            }
        }

        guard let diskImage else { return nil }
        let cost = estimateCost(of: diskImage)
        memoryCache.setObject(diskImage, forKey: cacheKey, cost: cost)
        touchDiskFile(filePath)
        return diskImage
    }

    /// Marks the file as used on a disk-cache hit, so an image displayed daily
    /// does not expire by the day it was written.
    private func touchDiskFile(_ url: URL) {
        ioQueue.async { CacheFolder.markUsed(url) }
    }

    /// Lets go of the image under `key`, in memory and on disk.
    func remove(forKey key: String) {
        memoryCache.removeObject(forKey: key as NSString)
        let filePath = diskPath(forKey: key)
        ioQueue.async { try? FileManager.default.removeItem(at: filePath) }
    }

    func store(_ image: PlatformImage, forKey key: String) {
        let stored = Self.downsampled(image)
        let cost = estimateCost(of: stored)
        memoryCache.setObject(stored, forKey: key as NSString, cost: cost)

        let filePath = diskPath(forKey: key)
        ioQueue.async {
            let fileManager = FileManager.default
            guard let data = stored.jpegData(compressionQuality: 0.85) else { return }
            do {
                try data.write(to: filePath, options: .atomic)
            } catch {
                Task { @MainActor in
                    MidgarLog.error("Failed to write image to disk: \(error.localizedDescription)", category: .content)
                }
                if !fileManager.fileExists(atPath: filePath.deletingLastPathComponent().path) {
                    try? fileManager.createDirectory(
                        at: filePath.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try? data.write(to: filePath, options: .atomic)
                }
            }
        }
    }

    func store(data: Data, forKey key: String) {
        guard let image = imageFromData(data) else { return }

        let cost = estimateCost(of: image)
        memoryCache.setObject(image, forKey: key as NSString, cost: cost)

        let filePath = diskPath(forKey: key)
        ioQueue.async {
            guard let stored = image.jpegData(compressionQuality: 0.85) else { return }
            do {
                try stored.write(to: filePath, options: .atomic)
            } catch {
                Task { @MainActor in
                    MidgarLog.error("Failed to write image data to disk: \(error.localizedDescription)", category: .content)
                }
            }
        }
    }

    func imageFromData(_ data: Data?) -> PlatformImage? {
        guard let data, let image = PlatformImage(data: data) else { return nil }
        return Self.downsampled(image)
    }

    private func diskPath(forKey key: String) -> URL {
        let hash = md5Hash(key)
        return diskCacheURL.appendingPathComponent(hash)
    }

    private func md5Hash(_ string: String) -> String {
        let data = Data(string.utf8)
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }

    #if DEBUG
    func debugCost(of image: PlatformImage) -> Int { estimateCost(of: image) }
    #endif

    private func estimateCost(of image: PlatformImage) -> Int {
        if let cgImage = Self.cgImage(of: image) {
            return cgImage.bytesPerRow * cgImage.height
        }
        #if canImport(UIKit)
        let pixels = Int(image.size.width * image.scale) * Int(image.size.height * image.scale)
        #else
        let pixels = image.representations.map { $0.pixelsWide * $0.pixelsHigh }.max()
            ?? Int(image.size.width * image.size.height)
        #endif
        return max(1, pixels) * 4
    }

    private nonisolated static func cgImage(of image: PlatformImage) -> CGImage? {
        #if canImport(UIKit)
        image.cgImage
        #else
        image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    private nonisolated static func downsampled(_ image: PlatformImage) -> PlatformImage {
        guard let source = cgImage(of: image) else { return image }
        let longest = max(source.width, source.height)
        guard longest > Int(maxPixelSize) else { return image }
        let scale = maxPixelSize / CGFloat(longest)
        let width = max(1, Int(CGFloat(source.width) * scale))
        let height = max(1, Int(CGFloat(source.height) * scale))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: source.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { return image }
        #if canImport(UIKit)
        return UIImage(cgImage: scaled, scale: image.scale, orientation: image.imageOrientation)
        #else
        let size = image.size.width > 0 && image.size.height > 0
            ? image.size
            : NSSize(width: width, height: height)
        return NSImage(cgImage: scaled, size: size)
        #endif
    }
}
