import Foundation
import Metal

/// The sound around this moment as the graphics chip reads it: a loop of columns, each a 120th of a second on the
/// display's own clock, written ahead of time. A frame needs nothing from the processor but the column it shows, and what
/// was heard stays where it was heard: after a pause or a jump in the song the waves already on the water run out while new
/// ones follow them.
public final class ResonanceTape: @unchecked Sendable {
    public static let columns = 2048
    static let rows = 128

    let bands: MTLTexture
    let pulses: MTLTexture

    public init?(device: MTLDevice) {
        guard let bands = Self.texture(device, .rg16Unorm, height: Self.rows), let pulses = Self.texture(device, .rgba16Unorm, height: 1) else { return nil }
        self.bands = bands
        self.pulses = pulses
        bands.label = "Resonance bands"
        pulses.label = "Resonance drums"
        silence(from: 0, columns: Self.columns)
    }

    private static func texture(_ device: MTLDevice, _ format: MTLPixelFormat, height: Int) -> MTLTexture? {
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: columns, height: height, mipmapped: false)
        shape.storageMode = .shared
        shape.usage = .shaderRead
        return device.makeTexture(descriptor: shape)
    }

    private static let quiet = ResonanceStretch.silence(columns: columns)

    /// Lays a stretch down so that its first column is heard at `column`, without the first `skipping` of its columns.
    public func write(_ stretch: ResonanceStretch, at column: Int, skipping: Int = 0) {
        lay(stretch, at: column, from: max(skipping, 0), until: min(stretch.columns, Self.columns))
    }

    /// Nothing is heard for `columns` columns from `column` on.
    public func silence(from column: Int, columns: Int) {
        lay(Self.quiet, at: column, from: 0, until: min(columns, Self.columns))
    }

    private func lay(_ stretch: ResonanceStretch, at column: Int, from: Int, until: Int) {
        guard from < until else { return }
        for part in Self.parts(from: column + from, columns: until - from) {
            stretch.bands.withUnsafeBytes {
                guard let base = $0.baseAddress else { return }
                bands.replace(
                    region: MTLRegionMake2D(part.place, 0, part.count, ResonanceStretch.bandCount), mipmapLevel: 0,
                    withBytes: base + (from + part.offset) * 4, bytesPerRow: stretch.columns * 4
                )
            }
            stretch.pulses.withUnsafeBytes {
                guard let base = $0.baseAddress else { return }
                pulses.replace(
                    region: MTLRegionMake2D(part.place, 0, part.count, 1), mipmapLevel: 0,
                    withBytes: base + (from + part.offset) * 8, bytesPerRow: stretch.columns * 8
                )
            }
        }
    }

    /// Where `columns` columns from `column` on lie in the loop, in one piece or two.
    static func parts(from column: Int, columns: Int) -> [(place: Int, offset: Int, count: Int)] {
        let first = ((column % Self.columns) + Self.columns) % Self.columns
        let head = min(columns, Self.columns - first)
        return [(first, 0, head), (0, head, columns - head)].filter { $0.2 > 0 }
    }
}
