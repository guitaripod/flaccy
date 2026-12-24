import CoreGraphics
import FlaccyCore

/// How light a cover's wash is, read off the wash itself, for whoever lays words on it.
nonisolated enum CoverLight {

    /// The colours a wash is read in, on each side: it is a blur, which holds no more.
    private static let side = 16

    static func of(_ wash: CGImage) -> Double {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { room in
            let canvas = CGContext(
                data: room.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            canvas?.draw(wash, in: CGRect(x: 0, y: 0, width: side, height: side))
            return canvas != nil
        }
        guard isDrawn else { return 0 }
        return Discover.Wash.light(stride(from: 0, to: bytes.count, by: 4).lazy.map { (red: bytes[$0], green: bytes[$0 + 1], blue: bytes[$0 + 2]) })
    }

    /// How light one colour is, as the catalogue writes a cover's.
    static func of(_ colour: UInt32) -> Double {
        Discover.Wash.light([(red: UInt8(colour >> 16 & 0xff), green: UInt8(colour >> 8 & 0xff), blue: UInt8(colour & 0xff))])
    }
}
