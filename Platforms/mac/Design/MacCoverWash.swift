import CoreImage

/// Turns a cover into the wash of colour a page or a card wears behind it. It is made once for a cover and never for a
/// frame, so nothing scrolls over a live blur.
nonisolated enum MacCoverWash {

    private static let side: CGFloat = 96
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// The cover at 96 px with a heavy Gaussian blur and a lift in colour.
    static func of(_ cover: CGImage) -> CGImage? {
        let source = CIImage(cgImage: cover)
        let scale = side / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let clamped = small.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: clamped, kCIInputRadiusKey: 9]),
              let blurred = blur.outputImage,
              let lift = CIFilter(name: "CIColorControls", parameters: [
                  kCIInputImageKey: blurred, kCIInputSaturationKey: 1.35, kCIInputBrightnessKey: 0.02,
              ]),
              let output = lift.outputImage?.cropped(to: small.extent)
        else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}
