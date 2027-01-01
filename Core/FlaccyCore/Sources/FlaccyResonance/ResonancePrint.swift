import CoreGraphics
import Foundation
import Metal
import simd

/// A picture of what lies on the water in a view's place: words, buttons, a bar. What is soft in it bends where a ring runs
/// through, and what is stiff rides on the ring in one piece. Only the cells of it that have something in them are drawn.
public struct ResonancePrint: @unchecked Sendable {
    let picture: MTLTexture
    let cells: MTLBuffer
    let count: Int
    /// The first corner of what shows of it, in the water's points.
    private(set) var corner: SIMD2<Float>
    /// How far that corner lies inside the picture, in its pixels.
    let inset: SIMD2<Float>
    /// The middles of its stiff parts, which its cells know by their numbers.
    private(set) var middles: [SIMD2<Float>]
    let scale: Float
    let slide: ResonanceSlide?

    /// Mirrors `Cell` in Shaders/Resonance.metal byte for byte.
    struct Cell {
        var corner: SIMD2<UInt16>
        var size: SIMD2<UInt16>
        /// The number of the stiff part it belongs to, counted from one.
        var stiff: UInt16
        var spare: (UInt16, UInt16, UInt16) = (0, 0, 0)
    }

    /// How wide a cell is, in points: no button is nearer to the next one.
    private static let cell: CGFloat = 8
    /// The longest side a picture may have, in pixels.
    private static let longest = 8_192

    /// Makes the picture dot for dot with the screen.
    /// - Parameters:
    ///   - frame: what it covers of the water, in points.
    ///   - window: what shows of it, when that is not all of it, as of a title that runs through its place.
    ///   - scale: how many pixels the screen has along a point.
    ///   - stiff: the parts that ride in one piece.
    ///   - draw: draws it in the water's points, whose beginning is at the top left.
    public init?(
        over frame: CGRect, window: CGRect? = nil, scale: CGFloat, stiff: [CGRect] = [], slide: ResonanceSlide? = nil, device: MTLDevice,
        _ draw: (CGContext) -> Void
    ) {
        let place = Self.pixels(frame, scale), shown = window.map { Self.pixels($0, scale) } ?? place
        let width = Int(place.width), height = Int(place.height)
        guard (1...Self.longest).contains(width), (1...Self.longest).contains(height), shown.width > 0, shown.height > 0,
              max(shown.width, shown.height) <= CGFloat(Self.longest),
              let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ), let pixels = context.data
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -place.minX / scale, y: -place.minY / scale)
        draw(context)
        let found = Self.cells(
            of: shown.size, scale: scale, ink: window == nil ? pixels : nil, rowLength: width * 4,
            stiff: stiff.map { $0.applying(CGAffineTransform(scaleX: scale, y: scale)).offsetBy(dx: -shown.minX, dy: -shown.minY) }
        )
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        shape.usage = .shaderRead
        shape.storageMode = .shared
        guard !found.isEmpty, let picture = device.makeTexture(descriptor: shape),
              let cells = device.makeBuffer(bytes: found, length: MemoryLayout<Cell>.stride * found.count, options: .storageModeShared)
        else { return nil }
        picture.label = "Resonance print"
        picture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        self.picture = picture
        self.cells = cells
        count = found.count
        corner = SIMD2(Float(shown.minX / scale), Float(shown.minY / scale))
        inset = SIMD2(Float(shown.minX - place.minX), Float(shown.minY - place.minY))
        middles = stiff.isEmpty ? [.zero] : stiff.map { SIMD2(Float($0.midX), Float($0.midY)) }
        self.scale = Float(scale)
        self.slide = slide
    }

    /// The same picture at a place so many whole pixels away.
    public func moved(byPixels across: Int, _ down: Int) -> ResonancePrint {
        let way = SIMD2(Float(across), Float(down)) / scale
        var moved = self
        moved.corner += way
        moved.middles = middles.map { $0 + way }
        return moved
    }

    /// The whole pixels a rectangle of points touches, a rectangle that is off by less than a hundredth of one counting as even.
    private static func pixels(_ frame: CGRect, _ scale: CGFloat) -> CGRect {
        let left = (frame.minX * scale + 0.01).rounded(.down), top = (frame.minY * scale + 0.01).rounded(.down)
        let right = (frame.maxX * scale - 0.01).rounded(.up), bottom = (frame.maxY * scale - 0.01).rounded(.up)
        return CGRect(x: left, y: top, width: max(right - left, 0), height: max(bottom - top, 0))
    }

    /// The cells of a picture that have `ink` in them, or all of them without any, each with the stiff part its middle lies in.
    private static func cells(of size: CGSize, scale: CGFloat, ink: UnsafeMutableRawPointer?, rowLength: Int, stiff: [CGRect]) -> [Cell] {
        let side = Int((cell * scale).rounded()), width = Int(size.width), height = Int(size.height)
        let nothing = [UInt8](repeating: 0, count: side * 4)
        var found: [Cell] = []
        for top in stride(from: 0, to: height, by: side) {
            for left in stride(from: 0, to: width, by: side) {
                let across = min(side, width - left), down = min(side, height - top)
                let isEmpty = ink.map { ink in
                    (top..<top + down).allSatisfy { memcmp(ink + $0 * rowLength + left * 4, nothing, across * 4) == 0 }
                }
                guard isEmpty != true else { continue }
                let middle = CGPoint(x: left + across / 2, y: top + down / 2)
                let part = stiff.firstIndex { $0.contains(middle) }.map { $0 + 1 } ?? 0
                found.append(Cell(corner: SIMD2(UInt16(left), UInt16(top)), size: SIMD2(UInt16(across), UInt16(down)), stiff: UInt16(part)))
            }
        }
        return found
    }

    /// What the shader has to know of it at `moment`.
    func uniforms(at moment: Double, looseness: Float, strength: Float = 1) -> ResonancePrintUniforms {
        let along = Float(slide?.offset(at: moment) ?? 0) * scale
        return ResonancePrintUniforms(
            corner: corner, offset: inset + SIMD2(along, 0), turn: Float(slide?.distance ?? 0) * scale, looseness: looseness, strength: strength
        )
    }
}

/// How words that are longer than their place run through it: from a moment on, so many points in so many seconds, over and
/// over, always to the next copy of themselves.
public struct ResonanceSlide: Sendable, Equatable {
    public var began: Double
    public var seconds: Double
    public var distance: Double

    public init(began: Double, seconds: Double, distance: Double) {
        self.began = began
        self.seconds = seconds
        self.distance = distance
    }

    func offset(at moment: Double) -> Double {
        guard moment > began, seconds > 0 else { return 0 }
        return ((moment - began) / seconds).truncatingRemainder(dividingBy: 1) * distance
    }
}

/// What the water draws in place of a part of the player.
public struct ResonanceLoad: Sendable {
    public var prints: [ResonancePrint]
    /// Whether the cover is in it, which the water draws as a sheet of its own.
    public var hasCover: Bool
    /// The place of the scrubber's line, which the water draws as a string.
    public var line: ResonanceArea?

    public init(prints: [ResonancePrint] = [], hasCover: Bool = false, line: ResonanceArea? = nil) {
        self.prints = prints
        self.hasCover = hasCover
        self.line = line
    }
}
