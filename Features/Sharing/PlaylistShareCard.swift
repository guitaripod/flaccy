import CoreGraphics
import CoreText
import FlaccyCore
import FlaccyEngine
import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A playlist as a picture to send someone: a four-cover mosaic over a dark
/// foot that names the playlist, says how long it runs and lists its first
/// songs. 1080 × 1350, drawn with the same code on the iPhone and the Mac.
nonisolated enum PlaylistShareCard {

    static let size = CGSize(width: 1080, height: 1_350)
    private static let coverHeight: CGFloat = 810
    private static let songsShown = 5

    static func image(name: String, entries: [PlaylistShare.Entry], covers: [PlatformImage?]) -> PlatformImage? {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        draw(into: context, name: name, entries: entries, covers: covers)
        guard let cgImage = context.makeImage() else { return nil }
        return platformImage(cgImage)
    }

    static func pngData(name: String, entries: [PlaylistShare.Entry], covers: [PlatformImage?]) -> Data? {
        guard let image = image(name: name, entries: entries, covers: covers) else { return nil }
        #if canImport(UIKit)
        return image.pngData()
        #else
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
        #endif
    }

    static func draw(into context: CGContext, name: String, entries: [PlaylistShare.Entry], covers: [PlatformImage?]) {
        let canvas = CGRect(origin: .zero, size: size)
        context.setFillColor(red: 0.035, green: 0.035, blue: 0.05, alpha: 1)
        context.fill(canvas)

        drawCovers(context, covers: covers)
        drawFootShade(context)
        drawWords(context, name: name, entries: entries)
    }

    private static func drawCovers(_ context: CGContext, covers: [PlatformImage?]) {
        let images = covers.prefix(4).compactMap { image -> CGImage? in
            guard let image else { return nil }
            #if canImport(UIKit)
            return image.cgImage
            #else
            var rect = CGRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            #endif
        }
        guard !images.isEmpty else {
            drawFallbackMosaic(context)
            return
        }
        let tile = CGSize(width: size.width / 2, height: coverHeight / 2)
        for position in 0..<4 {
            let column = CGFloat(position % 2)
            let row = CGFloat(position / 2)
            let rect = CGRect(
                x: column * tile.width, y: size.height - (row + 1) * tile.height,
                width: tile.width, height: tile.height
            )
            guard position < images.count else {
                fillTile(context, rect: rect, tone: position)
                continue
            }
            drawAspectFill(context, image: images[position], in: rect)
        }
    }

    private static func drawAspectFill(_ context: CGContext, image: CGImage, in rect: CGRect) {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0 else { return }
        let scale = max(rect.width / width, rect.height / height)
        let drawn = CGSize(width: width * scale, height: height * scale)
        let frame = CGRect(
            x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
            width: drawn.width, height: drawn.height
        )
        context.saveGState()
        context.clip(to: rect)
        context.draw(image, in: frame)
        context.restoreGState()
    }

    private static func fillTile(_ context: CGContext, rect: CGRect, tone: Int) {
        let shades: [(CGFloat, CGFloat, CGFloat)] = [(0.10, 0.10, 0.14), (0.08, 0.09, 0.12), (0.12, 0.10, 0.16), (0.07, 0.08, 0.11)]
        let shade = shades[tone % shades.count]
        context.setFillColor(red: shade.0, green: shade.1, blue: shade.2, alpha: 1)
        context.fill(rect)
    }

    private static func drawFallbackMosaic(_ context: CGContext) {
        let tile = CGSize(width: size.width / 2, height: coverHeight / 2)
        for position in 0..<4 {
            let column = CGFloat(position % 2)
            let row = CGFloat(position / 2)
            fillTile(
                context,
                rect: CGRect(
                    x: column * tile.width, y: size.height - (row + 1) * tile.height,
                    width: tile.width, height: tile.height
                ),
                tone: position
            )
        }
    }

    private static func drawFootShade(_ context: CGContext) {
        let colors = [
            CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 0),
            CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 0.92),
            CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1),
        ] as CFArray
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]
        ) else {
            return
        }
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: size.width, height: coverHeight))
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: coverHeight), end: CGPoint(x: 0, y: coverHeight - 420),
            options: []
        )
        context.restoreGState()
        context.setFillColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height - coverHeight))
    }

    private static func drawWords(_ context: CGContext, name: String, entries: [PlaylistShare.Entry]) {
        let accent = CGColor(red: 0.42, green: 0.86, blue: 0.62, alpha: 1)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let dim = CGColor(red: 1, green: 1, blue: 1, alpha: 0.66)
        context.setFillColor(accent)
        context.fill(CGRect(x: 72, y: 460, width: 56, height: 7))

        drawText(context, name, in: CGRect(x: 72, y: 340, width: 936, height: 110), size: 68, color: white, weight: "HelveticaNeue-Bold")
        drawText(
            context, PlaylistShare.summary(entries),
            in: CGRect(x: 72, y: 300, width: 936, height: 40), size: 30, color: dim, weight: "HelveticaNeue-Medium"
        )
        var y: CGFloat = 250
        for (index, entry) in entries.prefix(songsShown).enumerated() {
            let line = "\((index + 1).formatted()). \(entry.title) — \(entry.artist)"
            drawText(context, line, in: CGRect(x: 72, y: y, width: 936, height: 40), size: 28, color: dim, weight: "HelveticaNeue")
            y -= 38
        }
        drawText(context, "Flaccy", in: CGRect(x: 72, y: 40, width: 200, height: 40), size: 26, color: accent, weight: "HelveticaNeue-Medium")
    }

    private static func drawText(
        _ context: CGContext, _ text: String, in rect: CGRect, size: CGFloat, color: CGColor, weight: String
    ) {
        let font = CTFontCreateWithName(weight as CFString, size, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
        ]
        let attributed = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)
        guard let attributed else { return }
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), path, nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    #if canImport(UIKit)
    private static func platformImage(_ cgImage: CGImage) -> PlatformImage {
        UIImage(cgImage: cgImage)
    }
    #else
    private static func platformImage(_ cgImage: CGImage) -> PlatformImage {
        NSImage(cgImage: cgImage, size: size)
    }
    #endif
}
