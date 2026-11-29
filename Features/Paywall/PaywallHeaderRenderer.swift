import CoreGraphics
import Metal
import MetalKit
import MidgarCore
import simd

/// Where the crisp cover sits in the header's Metal stage, in the stage's own unit square: the light is drawn
/// pouring out from behind it.
nonisolated struct PaywallHeaderGeometry: Equatable, Sendable {
    var coverCenter = SIMD2<Float>(0.5, 0.5)
    var coverHalf: Float = 0.28
    var coverRadius: Float = 0.03
}

/// The moving parts of one frame: how far the light has flowed, where the rings are, how lively the music makes
/// it and how far it has faded in.
nonisolated struct PaywallHeaderFrame: Sendable {
    var flow: Float
    var rings: Float
    var energy: Float
    var level: Float
    var fade: Float
}

/// Draws the paywall header's light: the listener's cover, blurred, pouring out from behind the cover itself as a
/// slow flow with rays, specks of dust and rings that travel outward while music plays. One fragment pass over a
/// full-screen triangle into a transparent drawable, so the paywall's own backdrop shows wherever there is no light.
nonisolated final class PaywallHeaderRenderer: @unchecked Sendable {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private let loader: MTKTextureLoader
    private var cover: MTLTexture?
    private var blurLevel: Float = 4

    private struct Uniforms {
        var size: SIMD2<Float>
        var coverCenter: SIMD2<Float>
        var coverHalf: Float
        var coverRadius: Float
        var flow: Float
        var rings: Float
        var energy: Float
        var level: Float
        var fade: Float
        var blurLevel: Float
    }

    init?(pixelFormat: MTLPixelFormat) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "paywall_header_vertex"),
              let fragment = library.makeFunction(name: "paywall_header_fragment")
        else {
            MidgarLog.error("Paywall header could not load its shader", category: .ui)
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.mipFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            MidgarLog.error("Paywall header pipeline failed: \(error.localizedDescription)", category: .ui)
            return nil
        }
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.sampler = sampler
        self.loader = MTKTextureLoader(device: device)
    }

    var hasCover: Bool { cover != nil }

    /// Uploads the cover with its smaller copies, which the light samples as a blur. Called off the main thread;
    /// the caller hands the texture to `hang(_:)` under its lock.
    func texture(for image: CGImage) -> MTLTexture? {
        do {
            return try loader.newTexture(cgImage: image, options: [
                .generateMipmaps: true,
                .SRGB: false,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
                .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue),
            ])
        } catch {
            MidgarLog.error("Paywall header cover upload failed: \(error.localizedDescription)", category: .ui)
            return nil
        }
    }

    /// Hangs a cover. The blur is taken from the copy about 24 pixels across, whatever size the cover came in.
    func hang(_ texture: MTLTexture) {
        cover = texture
        let levels = Float(texture.mipmapLevelCount - 1)
        blurLevel = min(max(levels - log2(24), 0), levels)
    }

    func render(_ frame: PaywallHeaderFrame, geometry: PaywallHeaderGeometry, to drawable: CAMetalDrawable) {
        let target = drawable.texture
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        if let cover {
            var uniforms = Uniforms(
                size: SIMD2(Float(target.width), Float(target.height)),
                coverCenter: geometry.coverCenter,
                coverHalf: geometry.coverHalf,
                coverRadius: geometry.coverRadius,
                flow: frame.flow,
                rings: frame.rings,
                energy: frame.energy,
                level: frame.level,
                fade: frame.fade,
                blurLevel: blurLevel
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(cover, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}
