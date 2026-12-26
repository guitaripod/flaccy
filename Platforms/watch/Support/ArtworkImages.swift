import ImageIO
import UIKit

/// Covers decoded once, off the main thread and no larger than they are drawn, so neither a scrolling list nor the
/// playhead's tick ever decodes a full-size cover again. The system empties the cache when memory runs short.
@MainActor
enum ArtworkImages {

    private static let decoder = ArtworkDecoder()
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 12_000_000
        return cache
    }()

    static func key(seed: String, data: Data, pixels: Int) -> String {
        "\(seed)|\(data.count)|\(pixels)"
    }

    static func cached(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func image(for key: String, data: Data, pixels: Int) async -> UIImage? {
        if let image = cached(key) { return image }
        guard let image = await decoder.decode(data, pixels: pixels) else { return nil }
        let size = image.size
        cache.setObject(image, forKey: key as NSString, cost: Int(size.width * size.height) * 4)
        return image
    }
}

private actor ArtworkDecoder {

    func decode(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
