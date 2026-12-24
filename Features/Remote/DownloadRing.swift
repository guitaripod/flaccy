import CoreGraphics
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A ring that fills clockwise, as a symbol: it takes the colour of the text beside it.
enum DownloadRing {

    #if canImport(UIKit)
    static func image(fraction: Double, side: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            draw(fraction: fraction, side: side, in: context.cgContext)
        }.withRenderingMode(.alwaysTemplate)
    }
    #else
    static func image(fraction: Double, side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(fraction: fraction, side: side, in: context)
            return true
        }
        image.isTemplate = true
        return image
    }
    #endif

    /// Draws into a context whose y axis points down, where a growing angle runs clockwise.
    private nonisolated static func draw(fraction: Double, side: CGFloat, in context: CGContext) {
        let line = max(2, side / 7)
        let centre = CGPoint(x: side / 2, y: side / 2)
        let radius = (side - line) / 2
        let start = -CGFloat.pi / 2
        let turn = 2 * CGFloat.pi * CGFloat(min(max(fraction, 0.03), 1))
        context.setLineWidth(line)
        context.setLineCap(.round)
        context.setStrokeColor(CGColor(gray: 0, alpha: 0.28))
        context.addArc(center: centre, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        context.strokePath()
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.addArc(center: centre, radius: radius, startAngle: start, endAngle: start + turn, clockwise: false)
        context.strokePath()
    }
}
