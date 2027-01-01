import CoreGraphics
import Foundation
import Metal
import Testing
@testable import FlaccyResonance

/// The water as it is drawn, looked at pixel by pixel.
@Suite(.serialized, .enabled(if: MTLCreateSystemDefaultDevice() != nil)) struct ResonanceWaterTests {

    /// A phone's screen with a cover on it, and the shaders compiled from their source, which a package that is built outside
    /// Xcode goes without.
    private final class Rig {
        static let size = SIMD2<Float>(376, 812)
        static let cover = ResonanceArea(centre: SIMD2(188, 210), half: SIMD2(160, 160), radius: 20)

        let device: MTLDevice
        let tape: ResonanceTape
        let target: MTLTexture
        private let renderer: ResonanceRenderer
        private let scale: Float

        init(scale: Float) throws {
            self.scale = scale
            device = try #require(MTLCreateSystemDefaultDevice())
            let shaders = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/FlaccyResonance/Shaders/Resonance.metal")
            renderer = try ResonanceRenderer(device: device, library: device.makeLibrary(source: String(contentsOf: shaders, encoding: .utf8), options: nil))
            tape = try #require(ResonanceTape(device: device))
            let shape = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: ResonanceRenderer.pixelFormat, width: Int(Self.size.x * scale), height: Int(Self.size.y * scale), mipmapped: true
            )
            shape.usage = [.renderTarget, .shaderRead]
            shape.storageMode = .shared
            target = try #require(device.makeTexture(descriptor: shape))
        }

        func frame(_ cover: ResonancePicture, at second: Double, look: ResonanceLook = ResonanceLook()) -> ResonanceFrame {
            var frame = ResonanceFrame(
                layout: ResonanceLayout(size: Self.size, cover: Self.cover), cover: Self.cover, source: Self.cover, covers: ResonanceBlend(shown: cover.texture)
            )
            frame.column = second * Double(ResonanceStretch.columnsPerSecond)
            frame.look = look
            frame.ground = cover.ground
            frame.coverShows = 1
            return frame
        }

        /// The pixels of `frame`, each the mean of a square of four to the power of `level`.
        func pixels(of frame: ResonanceFrame, level: Int = 0) throws -> [SIMD4<UInt8>] {
            let buffer = try #require(renderer.draw(frame, tape: tape, into: target, pixelsPerPoint: scale))
            let blit = try #require(buffer.makeBlitCommandEncoder())
            blit.generateMipmaps(for: target)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            #expect(buffer.error == nil)
            let width = target.width >> level, height = target.height >> level
            var pixels = [SIMD4<UInt8>](repeating: .zero, count: width * height)
            target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: level)
            return pixels
        }
    }

    private static func picture(side: Int, device: MTLDevice, _ draw: (CGContext) -> Void) throws -> ResonancePicture {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        draw(context)
        let image = try #require(context.makeImage())
        return try #require(ResonancePicture.cover(image, side: side, device: device))
    }

    /// Squares of many colours, which show a cover that is off by a pixel at once.
    private static func patchwork(side: Int, device: MTLDevice) throws -> ResonancePicture {
        try picture(side: side, device: device) { context in
            for row in 0..<(side / 8) {
                for column in 0..<(side / 8) {
                    context.setFillColor(CGColor(
                        colorSpace: context.colorSpace!,
                        components: [CGFloat(row * 37 % 64) / 63, CGFloat(column * 23 % 64) / 63, CGFloat((row + column) * 11 % 64) / 63, 1]
                    )!)
                    context.fill(CGRect(x: column * 8, y: row * 8, width: 8, height: 8))
                }
            }
        }
    }

    /// The loudest dance music: a kick four times a second, a snare to every second one, hats between them and a chord.
    private static func dance(seconds: Double) throws -> ResonanceStretch {
        let rate = 44_100.0, count = Int((seconds + 1) * rate)
        var sound = (0..<count).map { place -> Float in
            let moment = Double(place) / rate
            return Float([110.0, 220, 277.2, 329.6, 440, 554.4, 659.3, 880].map { sin(2 * .pi * $0 * moment) }.reduce(0, +) * 0.05)
        }
        var noise = UInt32(1)
        func hiss() -> Double {
            noise = noise &* 1_664_525 &+ 1_013_904_223
            return Double(noise) / Double(UInt32.max) * 2 - 1
        }
        for beat in 0..<Int((seconds + 1) * 8) {
            let first = Int(Double(beat) / 8 * rate)
            for offset in 0..<Int(0.2 * rate) where first + offset < count {
                let age = Double(offset) / rate
                var blow = hiss() * exp(-age / 0.012) * 0.25
                if beat % 2 == 0 { blow += 0.9 * exp(-age / 0.08) * sin(2 * .pi * (48 + 90 * exp(-age / 0.02)) * age) }
                if beat % 4 == 2 { blow += 0.5 * exp(-age / 0.06) * (hiss() + sin(2 * .pi * 190 * age)) }
                sound[first + offset] = min(max(sound[first + offset] + Float(blow), -1), 1)
            }
        }
        let analyzer = try #require(ResonanceAnalyzer())
        let reference = try #require(analyzer.reference(left: sound, right: sound, rate: rate))
        return analyzer.stretch(
            left: sound, right: sound, rate: rate, origin: 0, firstColumn: 0, columns: Int(seconds) * ResonanceStretch.columnsPerSecond, reference: reference
        )
    }

    /// Whatever was drawn before, a frame follows from its moment alone: one that the display drops leaves no trace.
    @Test func theSameMomentIsAlwaysTheSamePicture() throws {
        let rig = try Rig(scale: 1), cover = try Self.patchwork(side: 320, device: rig.device)
        rig.tape.write(try Self.dance(seconds: 2), at: 0)
        let once = try rig.pixels(of: rig.frame(cover, at: 1.3))
        let later = try rig.pixels(of: rig.frame(cover, at: 1.31))
        #expect(once != later)
        #expect(try rig.pixels(of: rig.frame(cover, at: 1.3)) == once)
    }

    /// The water takes the cover's place on the screen, and nobody may see it do so.
    @Test func aCoverTheMusicHasLetGoOfLiesThereDotForDot() throws {
        let rig = try Rig(scale: 3), side = 960, cover = try Self.patchwork(side: side, device: rig.device)
        rig.tape.write(try Self.dance(seconds: 2), at: 0)
        var frame = rig.frame(cover, at: 1.3)
        frame.sheet = 0
        let shown = try rig.pixels(of: frame)
        var wanted = [SIMD4<UInt8>](repeating: .zero, count: side * side)
        cover.texture.getBytes(&wanted, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        let left = Int((Rig.cover.centre.x - Rig.cover.half.x) * 3), top = Int((Rig.cover.centre.y - Rig.cover.half.y) * 3)
        var furthest = 0
        for y in stride(from: 72, to: side - 72, by: 3) {
            for x in stride(from: 4, to: side - 4, by: 3) {
                let one = shown[(top + y) * rig.target.width + left + x], other = wanted[y * side + x]
                for part in 0..<3 { furthest = max(furthest, abs(Int(one[part]) - Int(other[part]))) }
            }
        }
        #expect(furthest <= 1)
    }

    @Test func wordsTheMusicHasLetGoOfLieThereDotForDot() throws {
        let rig = try Rig(scale: 3), cover = try Self.patchwork(side: 320, device: rig.device)
        rig.tape.write(try Self.dance(seconds: 2), at: 0)
        let place = CGRect(x: 40, y: 500, width: 120, height: 40), space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let print = try #require(ResonancePrint(over: place, scale: 3, device: rig.device) { context in
            context.setFillColor(CGColor(colorSpace: space, components: [1, 0.5, 0, 1])!)
            for stripe in 0..<20 { context.fill(CGRect(x: 40 + stripe * 6, y: 500, width: 2, height: 40)) }
        })
        var frame = rig.frame(cover, at: 1.3)
        frame.prints = [(print, print.uniforms(at: 1.3, looseness: 0))]
        let shown = try rig.pixels(of: frame)
        for stripe in 0..<20 {
            for x in 0..<6 {
                let pixel = shown[1_560 * rig.target.width + 120 + stripe * 18 + x]
                #expect(pixel.z == 255 && abs(Int(pixel.y) - 128) <= 1 && pixel.x == 0)
            }
        }
    }

    /// Light that flashes more than three times a second can bring on a seizure once a quarter of what the eye sees sharply
    /// flashes at the same time (WCAG 2.3.1: a field of 10 degrees, which is 4.65 centimetres square on a phone held 30 away).
    /// A flash is a rise or a fall by a tenth of full light. The worst there is for it is a white cover with a kick four times a
    /// second.
    @Test(arguments: [(ResonanceLook(), 0.25), (.dimmed, 0.1)])
    func theWaterFlashesInNoMoreOfTheEyeThanIsSafe(look: ResonanceLook, allowed: Double) throws {
        let rig = try Rig(scale: 2), level = 3, field = Int(4.65 * 60.2 / 4)
        let cover = try Self.picture(side: 640, device: rig.device) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 640))
        }
        let dance = try Self.dance(seconds: 6)
        rig.tape.write(dance, at: 0)
        var rain = ResonanceRain()
        rain.fall(dance.blows, shift: 0)
        let shots = try (0..<150).map { shot -> [Float] in
            var frame = rig.frame(cover, at: 1.5 + Double(shot) / 60, look: look)
            frame.drops = rain.rings(at: frame.column, over: frame.layout)
            return try rig.pixels(of: frame, level: level).map(Self.light)
        }
        var shares: [Double] = []
        for shot in stride(from: 6, to: shots.count, by: 2) {
            var most = 0
            for span in [2, 4, 6] {
                for way in [Float(1), -1] {
                    let flashes = zip(shots[shot], shots[shot - span]).map { now, before in (now - before) * way >= 0.1 && min(now, before) < 0.8 }
                    most = max(most, Self.fullest(of: flashes, width: rig.target.width >> level, field: field))
                }
            }
            shares.append(Double(most) / Double(field * field))
        }
        shares.sort()
        let usual = shares[Int(Double(shares.count) * 0.95)]
        #expect(usual <= allowed, "\(usual) of the field, \(shares.last ?? 0) at most")
    }

    /// How many of `places` are set in the square of `field` by `field` that has most of them.
    private static func fullest(of places: [Bool], width: Int, field: Int) -> Int {
        let height = places.count / width
        var sums = [Int](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height {
            var row = 0
            for x in 0..<width {
                row += places[y * width + x] ? 1 : 0
                sums[(y + 1) * (width + 1) + x + 1] = sums[y * (width + 1) + x + 1] + row
            }
        }
        var most = 0
        for y in stride(from: 0, through: height - field, by: 4) {
            for x in stride(from: 0, through: width - field, by: 4) {
                let top = y * (width + 1) + x, bottom = (y + field) * (width + 1) + x
                most = max(most, sums[bottom + field] - sums[bottom] - sums[top + field] + sums[top])
            }
        }
        return most
    }

    /// How light a pixel is to the eye, from 0 to 1.
    private static func light(_ pixel: SIMD4<UInt8>) -> Float {
        func linear(_ value: UInt8) -> Float {
            let share = Float(value) / 255
            return share <= 0.04045 ? share / 12.92 : pow((share + 0.055) / 1.055, 2.4)
        }
        return 0.0722 * linear(pixel.x) + 0.7152 * linear(pixel.y) + 0.2126 * linear(pixel.z)
    }
}
