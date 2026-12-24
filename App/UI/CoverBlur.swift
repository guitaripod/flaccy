import CoreImage
import UIKit

/// Turns a cover into the wash of colour a page or a card wears behind it. It is made once for a cover and never for a
/// frame, so nothing scrolls over a live blur.
nonisolated enum CoverBlur {

    private static let side: CGFloat = 96
    private static let radius: CGFloat = 10
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func blurred(_ image: UIImage) -> UIImage? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let small = renderer.image { _ in image.draw(in: aspectFillRect(for: image.size)) }
        guard let input = CIImage(image: small), let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = context.createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// The rect that covers the square with `size` without distorting it, centred so the square crops the overflow the way
    /// every cover view does.
    private static func aspectFillRect(for size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: side, height: side) }
        let scale = side / min(size.width, size.height)
        let (width, height) = (size.width * scale, size.height * scale)
        return CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height)
    }
}
