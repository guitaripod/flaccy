import Foundation

/// One row of a grid of equal tiles, filled from end to end: as many tiles as come closest to the width they should have, each
/// then a little wider or narrower than that. A grid that keeps its tiles at one width leaves the rest of the row between them.
public struct TileRow: Equatable, Sendable {

    public let columns: Int
    /// How wide a tile is, in whole points, so that no picture is drawn across the edge of a pixel.
    public let side: Double
    /// What whole points leave over at the row's end, less than a point a tile.
    public let leftover: Double

    /// A row `width` points long for tiles that should be `wanted` points wide and never less than `least`, unless one alone is.
    public init(width: Double, wanted: Double, gap: Double, least: Double) {
        let room = max(width.rounded(.down), 1)
        let side = { (columns: Int) in ((room - Double(columns - 1) * gap) / Double(columns)).rounded(.down) }
        var fitting = max(Int(((room + gap) / (wanted + gap)).rounded()), 1)
        while fitting > 1, side(fitting) < least { fitting -= 1 }
        columns = fitting
        self.side = max(side(fitting), 1)
        leftover = max(room - Double(fitting) * self.side - Double(fitting - 1) * gap, 0)
    }
}
