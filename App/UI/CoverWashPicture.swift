import CoreGraphics
import FlaccyCore

extension CoverWash {

    /// `cover`, a small picture blurred already, as the wash it leaves on a light page.
    nonisolated static func picture(of cover: CGImage) -> CGImage? {
        let (width, height) = (cover.width, cover.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ),
              let pixels = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4)
        else { return nil }
        context.draw(cover, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = UnsafeMutableBufferPointer(start: pixels, count: width * height * 4)
        let wash = CoverWash(average: average(of: bytes))
        for start in stride(from: 0, to: bytes.count, by: 4) {
            let color = wash.color(color(in: bytes, at: start)) * 255
            for channel in 0..<3 { bytes[start + channel] = UInt8(color[channel].rounded()) }
        }
        return context.makeImage()
    }

    nonisolated private static func average(of bytes: UnsafeMutableBufferPointer<UInt8>) -> SIMD3<Double> {
        guard bytes.count >= 4 else { return .zero }
        let sum = stride(from: 0, to: bytes.count, by: 4).reduce(SIMD3<Double>.zero) { $0 + color(in: bytes, at: $1) }
        return sum / Double(bytes.count / 4)
    }

    nonisolated private static func color(in bytes: UnsafeMutableBufferPointer<UInt8>, at start: Int) -> SIMD3<Double> {
        SIMD3(Double(bytes[start]), Double(bytes[start + 1]), Double(bytes[start + 2])) / 255
    }
}
