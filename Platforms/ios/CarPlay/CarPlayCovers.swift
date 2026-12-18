import CarPlay
import UIKit

/// Album and playlist pictures for CarPlay rows, read from `AlbumArtworkCache`'s thumbnails and drawn at the size
/// and scale of the car's screen off the main thread, so a page of five hundred rows never costs the phone a frame.
@MainActor
final class CarPlayCovers {

    private let size: CGSize
    private let scale: CGFloat
    private let cache = NSCache<NSString, UIImage>()

    init(scale: CGFloat) {
        self.size = CPListItem.maximumImageSize
        self.scale = max(1, scale)
        cache.countLimit = 800
    }

    var placeholder: UIImage? { UIImage(systemName: "music.note") }

    func cached(_ cover: CarPlayCover) -> UIImage? {
        cache.object(forKey: Self.key(cover))
    }

    func image(for cover: CarPlayCover) async -> UIImage? {
        if let hit = cached(cover) { return hit }
        let source = await withCheckedContinuation { (done: CheckedContinuation<UIImage?, Never>) in
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: cover.title, artist: cover.artist) { done.resume(returning: $0) }
        }
        guard let source else { return nil }
        let size = size
        let scale = scale
        let fitted = await Task.detached(priority: .userInitiated) { Self.render(source, size: size, scale: scale) }.value
        cache.setObject(fitted, forKey: Self.key(cover))
        return fitted
    }

    /// Fills each row's picture in list order, one at a time so the first rows on screen come first, until the
    /// work is cancelled.
    func fill<Row>(_ rows: [(row: Row, cover: CarPlayCover)], apply: (Row, UIImage) -> Void) async {
        for entry in rows {
            guard !Task.isCancelled else { return }
            if let image = await image(for: entry.cover), !Task.isCancelled {
                apply(entry.row, image)
            }
        }
    }

    nonisolated private static func render(_ source: UIImage, size: CGSize, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func key(_ cover: CarPlayCover) -> NSString {
        "\(cover.title)\u{1F}\(cover.artist)" as NSString
    }
}
