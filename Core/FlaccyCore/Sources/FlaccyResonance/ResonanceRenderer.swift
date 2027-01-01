import Foundation
import Metal
import simd

/// What one frame of the water shows. Everything in it follows from the moment, so a frame the display dropped leaves no
/// trace in the next one.
struct ResonanceFrame {
    /// The tape's column on screen, counted on the display's own clock.
    var column = 0.0
    var layout: ResonanceLayout
    /// The sizes the cover and what the waves come from are shown at, when they are not the layout's own.
    var cover: ResonanceArea
    var source: ResonanceArea
    var look = ResonanceLook()
    /// The dark the water is made of.
    var ground = SIMD3<Float>(repeating: 0.01)
    var brightness: Float = 1
    /// How strongly the cover is mirrored, which a picture chosen for the background takes some of.
    var reflection: Float = 1
    /// How strongly the music bends the cover itself.
    var sheet: Float = 1
    /// How much of its height every wave has.
    var liveliness: Float = 1
    /// How far lyrics or the queue have taken the cover's place, from 0 to 1.
    var page: Float = 0
    /// How far the cover has come down on the water, from 0 to 1, which it takes the light from there.
    var landed: Float = 1
    var covers: ResonanceBlend
    var pictures: ResonanceBlend?
    var pictureStrength: Float = 0
    var pictureFit = SIMD4<Float>(1, 1, 0, 0)
    var drops: [ResonanceDropUniforms] = []
    /// How strong the grain on still water is.
    var grain: Float = 1
    /// How much of the cover shows that is drawn with the water, and not by a view that lies over it.
    var coverShows: Float = 0
    var lenses: [ResonanceLensUniforms] = []
    /// The words and the buttons, each with what the shader has to know of it just now.
    var prints: [(print: ResonancePrint, uniforms: ResonancePrintUniforms)] = []
    var string: ResonanceStringUniforms?
}

/// A picture and the one that is taking its place.
struct ResonanceBlend {
    var shown: MTLTexture
    var coming: MTLTexture?
    /// How much of the coming one shows, from 0 to 1.
    var share: Float = 0
}

/// Draws the water and everything that lies on it, in one picture: the cover, the words, the buttons with their glass and the
/// scrubber's string. First it works out the ripples for every distance from the cover, then how high the water stands in cells of a
/// couple of points, and last the light on it, pixel by pixel, which only reads what the cells say. It holds no actor and
/// draws one frame at a time.
public final class ResonanceRenderer: @unchecked Sendable {
    public enum Failure: Error {
        case noCommandQueue
        case noMemory
        case shaders(String)
    }

    public static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// Finer steps than the screen shows, for the dark the water is made of.
    private static let poolFormat = MTLPixelFormat.rgb10a2Unorm

    public let device: MTLDevice
    private let queue: MTLCommandQueue
    private let parts: Parts
    private let voices: MTLBuffer
    private let table: MTLTexture
    private let heights: MTLBuffer
    private var height: MTLTexture?
    private var slope: MTLTexture?
    private var pool: MTLTexture?

    private static let tableWidth = 864
    /// Cells around the screen that only the cubics between them read.
    private static let margin = 4
    private static let stringPlaces = 129
    /// Two at each of the string's places, and two more for either round end.
    private static let stringVertices = 2 * (stringPlaces + 2)
    /// The screen as a strip around the cover.
    private static let screenVertices = 10

    /// - Parameter library: the shaders, when they are not the ones built with the package.
    public init(device: MTLDevice, library: MTLLibrary? = nil) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw Failure.noCommandQueue }
        queue.label = "Resonance"
        self.queue = queue
        parts = try library.map { try Parts(device: device, library: $0) } ?? Parts.shared(device: device)
        let made = ResonanceVoice.all(speed: ResonanceLook().rippleSpeed)
        guard let voices = device.makeBuffer(bytes: made, length: MemoryLayout<ResonanceVoice>.stride * made.count, options: .storageModeShared),
              let heights = device.makeBuffer(length: MemoryLayout<Float>.stride * Self.stringPlaces, options: .storageModePrivate),
              let table = Self.map(device, .rgba16Float, Self.tableWidth, ResonanceVoice.orders)
        else { throw Failure.noMemory }
        self.voices = voices
        self.heights = heights
        self.table = table
    }

    /// Gets the shaders ready off the main thread, so the first player to open does not wait for them.
    public static func prepare() {
        DispatchQueue.global(qos: .utility).async {
            guard let device = MTLCreateSystemDefaultDevice() else { return }
            _ = try? Parts.shared(device: device)
        }
    }

    /// Draws a frame into `target`. The caller presents and commits.
    func draw(_ frame: ResonanceFrame, tape: ResonanceTape, into target: MTLTexture, pixelsPerPoint: Float) -> MTLCommandBuffer? {
        var uniforms = Self.uniforms(of: frame, pixelsPerPoint: pixelsPerPoint)
        let cells = Self.cells(of: frame)
        guard let (height, slope) = maps(width: cells.width, height: cells.height), let pool = pool(for: frame.layout.size * uniforms.poolPixels),
              let buffer = queue.makeCommandBuffer()
        else { return nil }
        buffer.label = "Resonance"
        shape(buffer, &uniforms, tape: tape, height: height, slope: slope, cells: cells, swings: frame.string != nil)
        pour(buffer, uniforms, frame, slope: slope, into: pool)
        lay(buffer, &uniforms, frame, height: height, slope: slope, pool: pool, into: target)
        return buffer
    }

    private func shape(
        _ buffer: MTLCommandBuffer, _ uniforms: inout ResonanceUniforms, tape: ResonanceTape, height: MTLTexture, slope: MTLTexture,
        cells: (width: Int, height: Int), swings: Bool
    ) {
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        let whole = MTLSize(width: cells.width, height: cells.height, depth: 1)
        let tile = MTLSize(width: 16, height: 16, depth: 1)
        encoder.setBytes(&uniforms, length: MemoryLayout<ResonanceUniforms>.stride, index: 0)
        encoder.setTexture(tape.bands, index: 0)
        if swings {
            encoder.setComputePipelineState(parts.string)
            encoder.setBuffer(heights, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: Self.stringPlaces, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        }
        encoder.setBuffer(voices, offset: 0, index: 1)
        encoder.setComputePipelineState(parts.voices)
        encoder.setTexture(table, index: 1)
        encoder.dispatchThreads(
            MTLSize(width: Self.tableWidth, height: ResonanceVoice.orders, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 4, depth: 1)
        )
        encoder.setComputePipelineState(parts.height)
        encoder.setTexture(table, index: 0)
        encoder.setTexture(tape.pulses, index: 1)
        encoder.setTexture(height, index: 2)
        encoder.dispatchThreads(whole, threadsPerThreadgroup: tile)
        encoder.setComputePipelineState(parts.slope)
        encoder.setTexture(height, index: 0)
        encoder.setTexture(slope, index: 1)
        encoder.dispatchThreads(whole, threadsPerThreadgroup: tile)
        encoder.endEncoding()
    }

    /// Draws the light on the water, in the pixels its picture has.
    private func pour(_ buffer: MTLCommandBuffer, _ uniforms: ResonanceUniforms, _ frame: ResonanceFrame, slope: MTLTexture, into pool: MTLTexture) {
        guard let encoder = pass(buffer, into: pool, loads: .dontCare) else { return }
        var uniforms = uniforms
        uniforms.pixelsPerPoint = uniforms.poolPixels
        let size = uniforms.size * uniforms.poolPixels
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: 0, zfar: 1))
        give(&uniforms, to: encoder)
        let shown = frame.covers.shown
        let pictures = [
            slope, shown, frame.covers.coming ?? shown, frame.pictures?.shown ?? shown, frame.pictures?.coming ?? frame.pictures?.shown ?? shown,
        ]
        encoder.setFragmentTextures(pictures, range: 0..<pictures.count)
        encoder.setRenderPipelineState(parts.water)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Self.screenVertices)
        encoder.endEncoding()
    }

    /// Lays the water on the screen and on it, in every pixel the screen has, the glass, the words, the cover and the string.
    private func lay(
        _ buffer: MTLCommandBuffer, _ uniforms: inout ResonanceUniforms, _ frame: ResonanceFrame, height: MTLTexture, slope: MTLTexture,
        pool: MTLTexture, into target: MTLTexture
    ) {
        guard let encoder = pass(buffer, into: target, loads: .clear) else { return }
        give(&uniforms, to: encoder)
        encoder.setVertexTexture(height, index: 0)
        encoder.setFragmentTextures([pool, slope], range: 0..<2)
        encoder.setRenderPipelineState(parts.surface)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Self.screenVertices)
        glass(frame.lenses, with: encoder)
        show(frame.prints, with: encoder)
        if frame.coverShows > 0 {
            let pictures = [slope, frame.covers.shown, frame.covers.coming ?? frame.covers.shown]
            encoder.setFragmentTextures(pictures, range: 0..<pictures.count)
            encoder.setRenderPipelineState(parts.sheet)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        if let string = frame.string { swing(string, with: encoder) }
        encoder.endEncoding()
    }

    private func pass(_ buffer: MTLCommandBuffer, into target: MTLTexture, loads: MTLLoadAction) -> MTLRenderCommandEncoder? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = loads
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        return buffer.makeRenderCommandEncoder(descriptor: pass)
    }

    private func give(_ uniforms: inout ResonanceUniforms, to encoder: MTLRenderCommandEncoder) {
        let length = MemoryLayout<ResonanceUniforms>.stride
        encoder.setVertexBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentBytes(&uniforms, length: length, index: 0)
    }

    private func glass(_ lenses: [ResonanceLensUniforms], with encoder: MTLRenderCommandEncoder) {
        guard !lenses.isEmpty else { return }
        encoder.setVertexBytes(lenses, length: MemoryLayout<ResonanceLensUniforms>.stride * lenses.count, index: 1)
        encoder.setRenderPipelineState(parts.lens)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: lenses.count)
    }

    private func show(_ prints: [(print: ResonancePrint, uniforms: ResonancePrintUniforms)], with encoder: MTLRenderCommandEncoder) {
        guard !prints.isEmpty else { return }
        encoder.setRenderPipelineState(parts.print)
        for (print, uniforms) in prints {
            var uniforms = uniforms
            let length = MemoryLayout<ResonancePrintUniforms>.stride
            encoder.setVertexBytes(&uniforms, length: length, index: 1)
            encoder.setFragmentBytes(&uniforms, length: length, index: 1)
            encoder.setVertexBuffer(print.cells, offset: 0, index: 2)
            encoder.setVertexBytes(print.middles, length: MemoryLayout<SIMD2<Float>>.stride * print.middles.count, index: 3)
            encoder.setFragmentTexture(print.picture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: print.count)
        }
    }

    private func swing(_ string: ResonanceStringUniforms, with encoder: MTLRenderCommandEncoder) {
        var string = string
        let length = MemoryLayout<ResonanceStringUniforms>.stride
        encoder.setVertexBytes(&string, length: length, index: 1)
        encoder.setFragmentBytes(&string, length: length, index: 1)
        encoder.setVertexBuffer(heights, offset: 0, index: 2)
        encoder.setRenderPipelineState(parts.line)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Self.stringVertices)
        encoder.setRenderPipelineState(parts.bead)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private static func uniforms(of frame: ResonanceFrame, pixelsPerPoint: Float) -> ResonanceUniforms {
        let look = frame.look
        var u = ResonanceUniforms()
        u.size = frame.layout.size
        u.pixelsPerPoint = pixelsPerPoint
        u.poolPixels = min(look.poolPixels, pixelsPerPoint)
        u.grain = frame.grain
        u.shade = pow(1 - frame.page, 4) * frame.landed
        u.pointsPerCell = look.cell
        u.coverCentre = frame.cover.centre
        u.coverHalf = frame.cover.half
        u.coverRadius = frame.cover.radius
        u.corner = frame.cover.corner
        u.sourceCentre = frame.source.centre
        u.sourceHalf = frame.source.half
        u.sourceRadius = frame.source.radius
        u.roundness = look.roundness
        u.roundReach = look.roundReach
        u.column = Float(frame.column.truncatingRemainder(dividingBy: Double(ResonanceTape.columns)))
        u.seconds = Float((frame.column / Double(ResonanceStretch.columnsPerSecond)).truncatingRemainder(dividingBy: 64))
        u.rippleSpeed = look.rippleSpeed
        u.ringSpeed = look.ringSpeed
        u.rippleLift = look.rippleLift * frame.liveliness
        u.kickLift = look.kickLift * frame.liveliness
        u.snareLift = look.snareLift * frame.liveliness
        u.dropLift = look.dropLift * frame.liveliness
        u.reach = look.reach
        u.stretch = look.stretch
        u.still = look.still
        u.bend = look.bend
        u.split = look.split
        u.crest = look.crest
        u.ringLight = look.ringLight * frame.liveliness
        u.brightness = frame.brightness
        u.coverBlend = frame.covers.coming == nil ? 0 : frame.covers.share
        u.pictureBlend = frame.pictures?.coming == nil ? 0 : frame.pictures?.share ?? 0
        u.pictureStrength = frame.pictures == nil ? 0 : frame.pictureStrength
        u.pictureFit = frame.pictureFit
        u.reflectionStrength = frame.reflection
        u.sheetBend = look.sheetBend * frame.sheet
        u.sheetLight = look.sheetLight * frame.sheet
        u.ground = frame.ground
        u.set(words: frame.layout.words, page: frame.layout.page)
        u.calmWords = 1 - frame.page
        u.calmPage = frame.page
        u.push = look.push * frame.liveliness
        u.rise = look.rise * frame.liveliness
        u.coverShows = frame.coverShows
        u.hole = frame.coverShows == 1 ? simd_max(frame.cover.half - max(frame.cover.radius * 0.35, 1), .zero) : .zero
        u.set(drops: frame.drops)
        return u
    }

    private static func cells(of frame: ResonanceFrame) -> (width: Int, height: Int) {
        let across = (frame.layout.size / frame.look.cell).rounded(.up)
        return (max(Int(across.x), 1) + margin, max(Int(across.y), 1) + margin)
    }

    /// The two maps of the water, made anew when the screen it covers has changed size.
    private func maps(width: Int, height tall: Int) -> (MTLTexture, MTLTexture)? {
        if let height, let slope, height.width == width, height.height == tall { return (height, slope) }
        guard let height = Self.map(device, .rgba16Float, width, tall), let slope = Self.map(device, .rgba16Float, width, tall) else { return nil }
        self.height = height
        self.slope = slope
        return (height, slope)
    }

    /// The picture the water is drawn in, made anew when the screen has changed size.
    private func pool(for size: SIMD2<Float>) -> MTLTexture? {
        let width = max(Int(size.x.rounded(.up)), 1), tall = max(Int(size.y.rounded(.up)), 1)
        if let pool, pool.width == width, pool.height == tall { return pool }
        pool = Self.map(device, Self.poolFormat, width, tall, usage: [.shaderRead, .renderTarget])
        return pool
    }

    private static func map(_ device: MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int, usage: MTLTextureUsage = [.shaderRead, .shaderWrite]) -> MTLTexture? {
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        shape.usage = usage
        shape.storageMode = .private
        return device.makeTexture(descriptor: shape)
    }

    /// The compiled shaders, made once for the whole app.
    private final class Parts: @unchecked Sendable {
        let voices: MTLComputePipelineState
        let height: MTLComputePipelineState
        let slope: MTLComputePipelineState
        let string: MTLComputePipelineState
        let water: MTLRenderPipelineState
        let surface: MTLRenderPipelineState
        let sheet: MTLRenderPipelineState
        let lens: MTLRenderPipelineState
        let print: MTLRenderPipelineState
        let line: MTLRenderPipelineState
        let bead: MTLRenderPipelineState

        private static let lock = NSLock()
        /// The one set of parts every water draws with. Safe: it is only read and written with `lock` held.
        nonisolated(unsafe) private static var made: Parts?

        static func shared(device: MTLDevice) throws -> Parts {
            try lock.withLock {
                if let made { return made }
                let parts = try Parts(device: device, library: device.makeDefaultLibrary(bundle: .module))
                made = parts
                return parts
            }
        }

        init(device: MTLDevice, library: MTLLibrary) throws {
            func function(_ name: String) throws -> MTLFunction {
                guard let function = library.makeFunction(name: "resonance_" + name) else { throw Failure.shaders("no resonance_\(name)") }
                return function
            }
            func kernel(_ name: String) throws -> MTLComputePipelineState {
                try device.makeComputePipelineState(function: function(name))
            }
            func drawing(_ vertex: String, _ fragment: String, into format: MTLPixelFormat = pixelFormat, blends: Bool = true) throws -> MTLRenderPipelineState {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.label = "Resonance \(fragment)"
                descriptor.vertexFunction = try function(vertex)
                descriptor.fragmentFunction = try function(fragment)
                descriptor.colorAttachments[0].pixelFormat = format
                descriptor.colorAttachments[0].isBlendingEnabled = blends
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
                descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: descriptor)
            }
            voices = try kernel("voices")
            height = try kernel("height")
            slope = try kernel("slope")
            string = try kernel("string")
            water = try drawing("screen_vertex", "water_fragment", into: poolFormat, blends: false)
            surface = try drawing("screen_vertex", "surface_fragment", blends: false)
            sheet = try drawing("sheet_vertex", "sheet_fragment")
            lens = try drawing("lens_vertex", "lens_fragment")
            print = try drawing("print_vertex", "print_fragment")
            line = try drawing("string_vertex", "string_fragment")
            bead = try drawing("bead_vertex", "bead_fragment")
        }
    }
}
