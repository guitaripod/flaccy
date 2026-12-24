import Foundation

/// How a table's columns of words share the room its other columns leave. Each has its natural width where that fits exactly,
/// gains in proportion to it where there is more room, and gives way down to its least width where there is less.
public enum ColumnSpread {

    public struct Column: Equatable, Sendable {
        public let natural: Double
        public let least: Double

        public init(natural: Double, least: Double) {
            self.natural = natural
            self.least = min(least, natural)
        }
    }

    /// The columns' widths in whole points. They fill `room` together, unless even their least widths need more than that.
    public static func widths(of columns: [Column], filling room: Double) -> [Double] {
        let room = room.rounded(.down)
        let natural = columns.reduce(0) { $0 + $1.natural }
        let givable = columns.reduce(0) { $0 + $1.natural - $1.least }
        guard natural > 0 else { return columns.map(\.natural) }
        let spare = room - natural
        let given = givable > 0 ? min(max(-spare, 0) / givable, 1) : 0
        var widths = columns.map { column in
            let width = spare > 0
                ? column.natural * (1 + spare / natural)
                : column.natural - given * (column.natural - column.least)
            return max(width.rounded(.down), column.least)
        }
        widths[0] += max(room - widths.reduce(0, +), 0)
        return widths
    }
}
