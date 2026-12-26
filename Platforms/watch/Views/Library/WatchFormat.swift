import FlaccyCore
import Foundation

/// The wrist's numbers as words: sizes, counts and runtimes, spelled once so
/// the library, the storage screen and VoiceOver can never disagree.
enum WatchFormat {

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()

    private static let runtimeFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    private static let shortRuntimeFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .short
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    /// A size with its unit held on the same line.
    static func bytes(_ count: Int64) -> String {
        byteFormatter.size(max(0, count)).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    static func songs(_ count: Int) -> String {
        count == 1 ? String(localized: "1 song") : String(localized: "\(count) songs")
    }

    static func albums(_ count: Int) -> String {
        count == 1 ? String(localized: "1 album") : String(localized: "\(count) albums")
    }

    static func artists(_ count: Int) -> String {
        count == 1 ? String(localized: "1 artist") : String(localized: "\(count) artists")
    }

    static func genres(_ count: Int) -> String {
        count == 1 ? String(localized: "1 genre") : String(localized: "\(count) genres")
    }

    static func playlists(_ count: Int) -> String {
        count == 1 ? String(localized: "1 playlist") : String(localized: "\(count) playlists")
    }

    static func reviews(_ count: Int) -> String {
        count == 1 ? String(localized: "1 review") : String(localized: "\(count) reviews")
    }

    /// The Wantlist on a button beside a plus or a checkmark, where a language whose name for it is long has a shorter word.
    static var wantlist: String {
        String(localized: "discover.button.wantlist", defaultValue: "Wantlist", comment: "On a narrow button beside a plus or a checkmark: puts an album on the Wantlist")
    }

    static func runtime(_ interval: TimeInterval) -> String {
        let minutes = max(1, (interval / 60).rounded())
        return runtimeFormatter.string(from: minutes * 60) ?? ""
    }

    /// The runtime as a page's head shows it, "1 hr, 26 min", in the space beside a cover.
    static func shortRuntime(_ interval: TimeInterval) -> String {
        shortRuntimeFormatter.string(from: max(1, (interval / 60).rounded()) * 60) ?? ""
    }

    static func inventory(albums: Int, songs songCount: Int) -> String {
        [Self.albums(albums), songs(songCount)].joinedByDots()
    }
}
