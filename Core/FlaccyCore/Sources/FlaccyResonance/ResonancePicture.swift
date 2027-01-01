import CoreGraphics
import Metal
import simd

/// A cover or a background, uploaded for the water with its smaller copies. Making one draws and uploads a whole picture,
/// so it is made off the main thread and handed over; nothing touches it afterwards.
public struct ResonancePicture: @unchecked Sendable {
    let texture: MTLTexture
    /// Width over height.
    let shape: Float
    /// The dark of water under this picture: a breath of its own colour.
    let ground: SIMD3<Float>

    /// A cover cut to a square `side` pixels wide, or its own size when that is smaller.
    public static func cover(_ image: CGImage, side: Int, device: MTLDevice) -> ResonancePicture? {
        let shorter = min(image.width, image.height)
        let edge = min(max(side, 16), max(shorter, 16))
        let scale = Double(edge) / Double(max(shorter, 1))
        let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
        let place = CGRect(x: (Double(edge) - size.width) / 2, y: (Double(edge) - size.height) / 2, width: size.width, height: size.height)
        return picture(width: edge, height: edge, device: device) { $0.draw(image, in: place) }
    }

    /// A whole picture, no edge of it longer than `longest` pixels.
    public static func background(_ image: CGImage, longest: Int, device: MTLDevice) -> ResonancePicture? {
        let scale = min(1, Double(longest) / Double(max(image.width, image.height, 1)))
        let width = max(Int((Double(image.width) * scale).rounded()), 1), height = max(Int((Double(image.height) * scale).rounded()), 1)
        return picture(width: width, height: height, device: device) { $0.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
    }

    /// What the water mirrors under a song that has no cover: its colours, each from a corner and running into the others.
    public static func colours(_ colours: [SIMD3<Float>], device: MTLDevice) -> ResonancePicture? {
        let edge = 64
        guard !colours.isEmpty else { return nil }
        let corners = (0..<4).map { simd_clamp(colours[$0 % colours.count], .zero, .one) * 255 }
        return picture(width: edge, height: edge, device: device) { context in
            guard let pixels = context.data?.bindMemory(to: SIMD4<UInt8>.self, capacity: edge * edge) else { return }
            for y in 0..<edge {
                for x in 0..<edge {
                    let share = simd_smoothstep(SIMD2(repeating: 0), SIMD2(repeating: Float(edge - 1)), SIMD2(Float(x), Float(y)))
                    let across = SIMD3(repeating: share.x)
                    let colour = simd_mix(simd_mix(corners[0], corners[1], across), simd_mix(corners[2], corners[3], across), SIMD3(repeating: share.y))
                    pixels[y * edge + x] = SIMD4(UInt8(colour.z), UInt8(colour.y), UInt8(colour.x), 255)
                }
            }
        }
    }

    /// Draws into the screen's own colours, so the sheet made of a cover looks exactly like the cover.
    private static func picture(width: Int, height: Int, device: MTLDevice, _ draw: (CGContext) -> Void) -> ResonancePicture? {
        let order = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: order),
              let pixels = context.data
        else { return nil }
        context.interpolationQuality = .high
        draw(context)
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
        shape.usage = .shaderRead
        shape.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: shape) else { return nil }
        texture.label = "Resonance picture"
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        let mean = shrink(texture, device: device) ? average(of: texture) : SIMD3(repeating: 0.3)
        return ResonancePicture(texture: texture, shape: Float(width) / Float(height), ground: dark(mean))
    }

    /// Makes the smaller copies, which the water reads where the mirror image is blurred.
    private static func shrink(_ texture: MTLTexture, device: MTLDevice) -> Bool {
        guard texture.mipmapLevelCount > 1, let buffer = device.makeCommandQueue()?.makeCommandBuffer(), let encoder = buffer.makeBlitCommandEncoder()
        else { return false }
        encoder.generateMipmaps(for: texture)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        return buffer.status == .completed
    }

    /// The colour of the smallest copy, which is the whole picture in one pixel.
    private static func average(of texture: MTLTexture) -> SIMD3<Float> {
        var pixel: [UInt8] = [0, 0, 0, 0]
        texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: texture.mipmapLevelCount - 1)
        return SIMD3(Float(pixel[2]), Float(pixel[1]), Float(pixel[0])) / 255
    }

    private static func dark(_ colour: SIMD3<Float>) -> SIMD3<Float> {
        colour / max(colour.max(), 0.001) * 0.028 + SIMD3(repeating: 0.008)
    }
}
