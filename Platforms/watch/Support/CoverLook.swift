import FlaccyCore
import ImageIO
import SwiftUI

extension ArtworkTint {

    func color(brightness: Double) -> Color {
        Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    /// A soft top-to-bottom wash that stays dark enough for white text.
    var gradient: LinearGradient {
        LinearGradient(
            colors: [color(brightness: 0.5), color(brightness: 0.16)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// What a cover lends to the screens about it: its colour, and how pale it is where white words have to be read on it.
struct CoverLook: Sendable, Equatable {
    var tint: ArtworkTint?
    /// From 0 for a black cover to 1 for a white one.
    var lightness = 0.0
}

/// Finds each cover's look once, off the main thread, and remembers it.
actor CoverLooks {

    static let shared = CoverLooks()

    private var looks: [String: CoverLook] = [:]
    private var order: [String] = []
    private static let capacity = 24

    func look(of item: MediaItem) -> CoverLook {
        if let cached = looks[item.id] { return cached }
        let look = item.artworkData.flatMap(Self.look(in:)) ?? CoverLook()
        remember(look, for: item.id)
        return look
    }

    private func remember(_ look: CoverLook, for id: String) {
        looks[id] = look
        order.append(id)
        if order.count > Self.capacity {
            looks.removeValue(forKey: order.removeFirst())
        }
    }

    private static let sampleSide = ArtworkTint.sampleSide

    /// Downsamples to a swatch the size `ArtworkTint.dominant(inRGBA:)` reads.
    private static func look(in data: Data) -> CoverLook? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 32,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        var pixels = [UInt8](repeating: 0, count: sampleSide * sampleSide * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: sampleSide,
                height: sampleSide,
                bitsPerComponent: 8,
                bytesPerRow: sampleSide * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))
            return true
        }
        guard drawn else { return nil }
        return CoverLook(tint: ArtworkTint.dominant(inRGBA: pixels), lightness: lightness(ofRGBA: pixels))
    }

    /// The mean luma of the swatch.
    private static func lightness(ofRGBA pixels: [UInt8]) -> Double {
        let luma = stride(from: 0, to: pixels.count, by: 4).reduce(0.0) { sum, index in
            sum + 0.299 * Double(pixels[index]) + 0.587 * Double(pixels[index + 1]) + 0.114 * Double(pixels[index + 2])
        }
        return min(1, luma / (255 * Double(max(1, pixels.count / 4))))
    }
}
