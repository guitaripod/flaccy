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

    /// The page as a picture whose opacity is the strength of the words at each place.
    func mask() -> CGImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let columns = Int((size.width / Self.step).rounded(.up)), rows = Int((size.height / Self.step).rounded(.up))
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        for row in 0..<rows {
            for column in 0..<columns {
                let place = CGPoint(
                    x: (CGFloat(column) + 0.5) / CGFloat(columns) * size.width,
                    y: (CGFloat(row) + 0.5) / CGFloat(rows) * size.height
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

/// The layer that masks a page of lyrics, drawn again only when the page or the buttons over it have another size.
final class LyricsEdgeFadeMask {

    let layer = CALayer()
    private var shown: LyricsEdgeFade?

    func fit(_ size: CGSize, around buttons: CGRect) {
        let fade = LyricsEdgeFade(size: size, buttons: buttons.width > 0 && buttons.height > 0 ? buttons : nil)
        guard fade != shown, let mask = fade.mask() else { return }
        shown = fade
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(origin: .zero, size: size)
        layer.contents = mask
        CATransaction.commit()
    }
}
