import CarPlay
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// Album covers for CarPlay rows, decoded straight from the stored bytes at the size the car draws a row image, so
/// a long Albums list never fills the phone's own cover cache with images a hundred times larger than the car needs.
/// Each list gets its own job, which stops the moment the list leaves the screen for good.
@MainActor
final class CarPlayArtwork {

    nonisolated struct Cover: Hashable, Sendable {
        let title: String
        let artist: String
    }

    private let images = NSCache<NSString, UIImage>()
    private var jobs: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let pixelSize: CGFloat
    private let scale: CGFloat

    init(scale: CGFloat) {
        let side = max(CPListItem.maximumImageSize.width, CPListItem.maximumImageSize.height)
        self.scale = max(scale, 1)
        pixelSize = ceil(side * self.scale)
        images.countLimit = 800
    }

    static var placeholder: UIImage? {
        UIImage(systemName: "music.note", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .regular))
    }

    /// Gives every row its cover, the ones already decoded at once and the rest in list order, two at a time.
    func fill(_ rows: [(item: CPListItem, cover: Cover?)], for template: CPTemplate) {
        cancel(template)
        var waiting: [(item: CPListItem, cover: Cover)] = []
        for row in rows {
            guard let cover = row.cover else {
                row.item.setImage(Self.placeholder)
                continue
            }
            if let image = images.object(forKey: Self.key(cover)) {
                row.item.setImage(image)
            } else {
                waiting.append((row.item, cover))
            }
        }
        guard !waiting.isEmpty else { return }
        let size = pixelSize
        let scale = scale
        jobs[ObjectIdentifier(template)] = Task { [weak self] in
            var index = 0
            while index < waiting.count, !Task.isCancelled {
                let batch = Array(waiting[index..<min(index + 2, waiting.count)])
                index += batch.count
                let decoded = await withTaskGroup(of: (Int, UIImage?).self) { group in
                    for (offset, row) in batch.enumerated() {
                        let cover = row.cover
                        group.addTask { (offset, Self.decode(cover, pixelSize: size, scale: scale)) }
                    }
                    var results: [Int: UIImage?] = [:]
                    for await (offset, image) in group { results[offset] = image }
                    return results
                }
                guard let self, !Task.isCancelled else { return }
                for (offset, row) in batch.enumerated() {
                    let image = decoded[offset] ?? nil
                    if let image { self.images.setObject(image, forKey: Self.key(row.cover)) }
                    row.item.setImage(image ?? Self.placeholder)
                }
            }
        }
    }

    /// One cover, for the Now Playing album button and single rows.
    func image(for cover: Cover) async -> UIImage? {
        if let cached = images.object(forKey: Self.key(cover)) { return cached }
        let size = pixelSize
        let scale = scale
        let image = await Task.detached(priority: .userInitiated) { Self.decode(cover, pixelSize: size, scale: scale) }.value
        if let image { images.setObject(image, forKey: Self.key(cover)) }
        return image
    }

    func cancel(_ template: CPTemplate) {
        jobs.removeValue(forKey: ObjectIdentifier(template))?.cancel()
    }

    func cancelAll() {
        jobs.values.forEach { $0.cancel() }
        jobs.removeAll()
        images.removeAllObjects()
    }

    private static func key(_ cover: Cover) -> NSString {
        "\(cover.title)|\(cover.artist)" as NSString
    }

    /// Decodes at the car's pixel size and marks the image with the car screen's scale, so CarPlay draws it at the
    /// row's point size instead of blowing up a 1x bitmap.
    nonisolated private static func decode(_ cover: Cover, pixelSize: CGFloat, scale: CGFloat) -> UIImage? {
        guard let data = try? DatabaseManager.shared.fetchAlbumArtwork(title: cover.title, artist: cover.artist),
              let decoded = AlbumArtworkCache.decodeSquare(data, maxPixelSize: pixelSize) else { return nil }
        guard let cgImage = decoded.cgImage else { return decoded }
        return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
    }
}
