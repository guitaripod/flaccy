import Foundation
import QuartzCore

/// How much of a page of lyrics shows at each place: all of it but at its top and its foot, where the lines come and go, and
/// around the buttons in its corner, which the lines pass behind on their way up. Counted from the page's top left.
nonisolated struct LyricsEdgeFade: Equatable {

    /// How far in from the top and the foot a line has come up to its full strength.
    static let edge: CGFloat = 24
    /// The same for the way out from the buttons. A line fades along its own length first, so that takes longer.
    static let beside: CGFloat = 32
    static let below: CGFloat = 16

    /// The points one sample of the mask stands for. Every edge in it is soft, so a finer one looks the same.
    private static let step: CGFloat = 4

    var size: CGSize
    var buttons: CGRect?

    func strength(at point: CGPoint) -> CGFloat {
        let ends = min(point.y, size.height - point.y) / Self.edge
        return Self.eased(ends) * Self.eased(distanceFromButtons(point))
    }

    /// Nothing over the buttons and one where they no longer matter.
    private func distanceFromButtons(_ point: CGPoint) -> CGFloat {
        guard let buttons else { return 1 }
        let across = max(buttons.minX - point.x, point.x - buttons.maxX, 0) / Self.beside
        let down = max(buttons.minY - point.y, point.y - buttons.maxY, 0) / Self.below
        return hypot(across, down)
    }

    private static func eased(_ share: CGFloat) -> CGFloat {
        let share = min(max(share, 0), 1)
        return share * share * (3 - 2 * share)
    }

    /// How far down the page the buttons and the top's own fade reach; below it only the foot fades.
    var topStrip: CGFloat {
        max(Self.edge, buttons.map { $0.maxY + Self.below } ?? 0)
    }

    /// The page as a picture whose opacity is the strength of the words at each place, or only its first `strip` points
    /// from the top, for a page that fades its foot itself.
    func mask(strip: CGFloat? = nil) -> CGImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let height = strip ?? size.height
        let columns = Int((size.width / Self.step).rounded(.up)), rows = Int((height / Self.step).rounded(.up))
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        for row in 0..<rows {
            for column in 0..<columns {
                let place = CGPoint(
                    x: (CGFloat(column) + 0.5) / CGFloat(columns) * size.width,
                    y: (CGFloat(row) + 0.5) / CGFloat(rows) * height
                )
                pixels[(row * columns + column) * 4 + 3] = UInt8((strength(at: place) * 255).rounded())
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
