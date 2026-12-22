import Foundation

/// How long a message that goes away by itself stays up: long enough to read it once without hurrying. Mirrored in
/// `linux/shared/src/reading_pace.rs`.
public enum ReadingPace {

    public static let shortest: TimeInterval = 2.5
    public static let longest: TimeInterval = 10
    static let lettersPerSecond = 15.0

    public static func seconds(for message: String) -> TimeInterval {
        let letters = message.unicodeScalars.reduce(0.0) { $0 + weight(of: $1) }
        return min(max(letters / lettersPerSecond, shortest), longest)
    }

    /// A Chinese, Japanese or Korean character says about as much as two letters and takes as long to read.
    private static func weight(of scalar: Unicode.Scalar) -> Double {
        switch scalar.value {
        case 0x1100...0x11FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF: 2
        default: 1
        }
    }
}
